// 마감일 알림(이 기기): 권한 → 토큰 → 서버 등록. 켜기는 계정별(CloudAccount), 기기 등록은 로그인 세션에 묶인다
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../file/access.dart';
import 'cloud_account.dart';
import 'cloud_api.dart';
import 'serial.dart';

/// 알림 기능을 켠 빌드인가(--dart-define=PUSH=true, CLOUD도 켜져야 함)
const pushEnabled = bool.fromEnvironment('PUSH');

enum PushPerm { granted, denied, notDetermined }

/// 이 기기는 알림을 받을 수 없음(예: Android에 Google Play 서비스 없음) — token()이 던진다
class PushUnsupported implements Exception {
  const PushUnsupported();
}

class PushMessage {
  final String? title;
  final String? body;
  final Map<String, String> data;
  const PushMessage({this.title, this.body, this.data = const {}});
}

/// 플랫폼 알림(Firebase Messaging 등). 테스트는 가짜로
abstract class PushPort {
  /// 이 기기에서 알림을 받을 수 있나(초기화 포함). false면 unsupported
  Future<bool> init();

  /// ios · android (서버 등록 값)
  String get platform;
  Future<PushPerm> permission();
  Future<PushPerm> request();

  /// 알림 토큰. 받지 못하면 null(iOS는 APNs 토큰을 기다린 뒤)
  Future<String?> token();
  Stream<String> get tokenRefresh;

  /// 앱이 앞에 있을 때 온 알림(OS 알림은 뜨지 않는다)
  Stream<PushMessage> get foreground;

  /// 알림을 눌러 앱이 앞으로 옴
  Stream<PushMessage> get opened;

  /// 알림을 눌러 앱이 처음 켜짐
  Future<PushMessage?> initial();

  /// 기기 시간대(IANA)
  Future<String> timeZone();
}

/// 알림을 받을 수 없는 기기(macOS·웹·Windows·Linux)
class NoPush implements PushPort {
  const NoPush();
  @override
  Future<bool> init() async => false;
  @override
  String get platform => '';
  @override
  Future<PushPerm> permission() async => PushPerm.denied;
  @override
  Future<PushPerm> request() async => PushPerm.denied;
  @override
  Future<String?> token() async => null;
  @override
  Stream<String> get tokenRefresh => const Stream.empty();
  @override
  Stream<PushMessage> get foreground => const Stream.empty();
  @override
  Stream<PushMessage> get opened => const Stream.empty();
  @override
  Future<PushMessage?> initial() async => null;
  @override
  Future<String> timeZone() async => 'UTC';
}

enum PushState {
  /// 확인 전
  idle,
  unsupported,
  off,
  asking,
  waitingToken,
  registering,
  turningOff,
  on,

  /// 켜짐이지만 서버 등록을 확인하지 못함(연결되면 다시)
  offline,
  denied,
  failed,
}

class CloudPush extends ChangeNotifier {
  final CloudAccount account;
  final PushPort port;
  CloudPush(this.account, this.port);

  PushState state = PushState.idle;

  /// failed 이유
  String? why;

  /// 실패한 작업이 끄기였나(다시 시도 = 끄기)
  bool failedOff = false;

  /// 알림 처리(컨트롤러가 단다)
  void Function(PushMessage m)? onForeground;
  void Function(PushMessage m)? onOpen;

  String? _token;
  String? _uid;
  bool _started = false;
  final _subs = <StreamSubscription<Object?>>[];

  /// 흐름 세대: 계정 바뀜·켜기·끄기·sync가 올리면 그 전 흐름은 await 뒤 아무것도 바꾸지 않는다
  int _gen = 0;

  /// 서버 등록·해제 차례(PUT 뒤에 DELETE가 먼저 닿아 다시 등록되는 일이 없게)
  final _serial = Serial();

  Future<void> _queue(Future<void> Function() f) => _serial.run(f);

  bool get working => switch (state) {
        PushState.asking || PushState.waitingToken || PushState.registering || PushState.turningOff => true,
        PushState.idle || PushState.unsupported || PushState.off || PushState.on || PushState.offline || PushState.denied || PushState.failed => false,
      };

  /// 시작에 한 번: 지원 확인, 알림 스트림 연결, 처음 연 알림 전달, 계정 상태에 맞춰 등록
  Future<void> start() async {
    if (_started) return;
    _started = true;
    var ok = false;
    try {
      ok = await port.init();
    } catch (_) {}
    if (!ok) return _set(PushState.unsupported);
    _subs
      ..add(port.foreground.listen((m) => onForeground?.call(m)))
      ..add(port.opened.listen((m) => onOpen?.call(m)))
      ..add(port.tokenRefresh.listen((t) {
        _token = t;
        if (account.signedIn && account.pushOn && (state == PushState.on || state == PushState.offline)) _register(_gen);
      }));
    _uid = account.userId;
    account.addListener(_accountChanged);
    try {
      final first = await port.initial();
      if (first != null) onOpen?.call(first);
    } catch (_) {}
    await sync();
  }

  void _accountChanged() {
    if (state == PushState.unsupported) return;
    if (account.userId != _uid) {
      _uid = account.userId;
      sync(force: true); // 진행 중이던 흐름(토큰 대기 등)은 버리고 새 계정 기준으로
      return;
    }
    // 다시 연결됨(목록을 받음): 확인하지 못한 등록을 다시(켜기가 그대로일 때만)
    if (state == PushState.offline && account.pushOn && !account.busy && !account.listFailed && account.maps != null) _register(_gen);
  }

  /// 시작·재개(설정에서 권한을 바꾸고 돌아옴)·계정 바뀜: 켜져 있으면 권한을 다시 보고 등록(시간대가 바뀌었어도 반영),
  /// 끄기가 서버에 닿지 않았으면 다시 끈다. 권한을 묻는 중이면 그대로(그 대화상자가 재개를 일으킨다)
  Future<void> sync({bool force = false}) async {
    if (state == PushState.unsupported) return;
    if (!force && state == PushState.asking) return;
    final g = ++_gen;
    if (!account.signedIn) return _set(PushState.off);
    if (!account.pushOn) {
      final pending = account.offPending;
      if (pending == null) return _set(PushState.off);
      return _unregister(g, pending);
    }
    final PushPerm p;
    try {
      p = await port.permission();
    } catch (_) {
      if (g == _gen) _fail('알림 권한을 확인하지 못했습니다.');
      return;
    }
    if (g != _gen) return;
    switch (p) {
      case PushPerm.granted:
        await _tokenThenRegister(g);
      case PushPerm.notDetermined:
        await _enable(g);
      case PushPerm.denied:
        _set(PushState.denied);
    }
  }

  /// 「알림 받기」: 계정에 켜기를 기록하고 권한 → 토큰 → 등록
  Future<void> turnOn() async {
    if (state == PushState.unsupported || working || !account.signedIn) return;
    final g = ++_gen;
    await account.setPush(true);
    if (g == _gen) await _enable(g);
  }

  Future<void> _enable(int g) async {
    _set(PushState.asking);
    PushPerm p;
    try {
      p = await port.permission();
      if (p == PushPerm.notDetermined) p = await port.request();
    } catch (_) {
      if (g == _gen) _fail('알림 권한을 확인하지 못했습니다.');
      return;
    }
    if (g != _gen) return;
    if (p != PushPerm.granted) return _set(PushState.denied);
    await _tokenThenRegister(g);
  }

  Future<void> _tokenThenRegister(int g) async {
    _set(PushState.waitingToken);
    String? t;
    try {
      t = await port.token();
    } on PushUnsupported {
      if (g == _gen) _set(PushState.unsupported);
      return;
    } catch (_) {}
    if (g != _gen) return;
    if (t == null) return _fail('이 기기의 알림 토큰을 받지 못했습니다.');
    _token = t;
    await _register(g);
  }

  Future<void> _register(int g) async {
    final t = _token;
    if (t == null || !account.signedIn) return;
    _set(PushState.registering);
    await _queue(() async {
      if (g != _gen || !account.signedIn || !account.pushOn) return; // 차례를 기다리는 사이 끔·계정 바뀜
      try {
        await account.putDevice(t, port.platform, await port.timeZone());
        if (g == _gen) _set(PushState.on);
      } on AccessError catch (e) {
        if (g != _gen) return;
        switch (e.name) {
          case networkError:
            _set(PushState.offline);
          case 'NotAllowedError':
            _set(PushState.off); // 로그인이 끝남(계정이 로그아웃 상태로 바뀜)
          default:
            _fail('서버에 알림 기기를 등록하지 못했습니다.');
        }
      } catch (_) {
        if (g == _gen) _fail('서버에 알림 기기를 등록하지 못했습니다.');
      }
    });
  }

  /// 「끄기」: 계정의 켜기는 바로 끄고(끄기 대기를 함께 기록), 서버 기기 등록을 지운다. 지울 때까지 재개·시작마다 다시
  Future<void> turnOff() async {
    if (state == PushState.unsupported || !account.signedIn) return;
    final g = ++_gen;
    _set(PushState.turningOff);
    String? t = _token;
    if (t == null) {
      try {
        t = await port.token();
      } catch (_) {}
    }
    await account.setPush(false, offPending: t);
    if (g != _gen) return;
    if (t == null) return _set(PushState.off); // 토큰이 없으면 서버에 등록된 것도 없다
    await _unregister(g, t);
  }

  Future<void> _unregister(int g, String t) async {
    _set(PushState.turningOff);
    await _queue(() async {
      try {
        await account.deleteDevice(t);
      } on AccessError catch (e) {
        // 세션이 없으면 서버가 이미 기기를 지웠다
        if (e.name != 'NotAllowedError') {
          if (g == _gen) _fail('서버에서 알림을 끄지 못했습니다. 연결되면 다시 끕니다.', off: true);
          return;
        }
      }
      await account.clearOffPending();
      if (g == _gen) _set(PushState.off);
    });
  }

  /// failed에서 「다시 시도」
  Future<void> retry() => failedOff ? turnOff() : sync();

  void _fail(String why, {bool off = false}) {
    this.why = why;
    failedOff = off;
    _set(PushState.failed);
  }

  void _set(PushState s) {
    if (s != PushState.failed) {
      why = null;
      failedOff = false;
    }
    state = s;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    account.removeListener(_accountChanged);
    super.dispose();
  }
}
