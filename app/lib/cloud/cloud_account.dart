// 클라우드 계정 상태(이 기기): 로그인 토큰·이메일·맵 목록. 서버가 401을 주면 로그아웃 상태로 바뀐다
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../file/access.dart';
import 'cloud_api.dart';
import 'serial.dart';
import 'tokens.dart';

/// 클라우드 기능을 켠 빌드인가(--dart-define=CLOUD=true). 서버를 운영에 올리기 전 배포 빌드에는 클라우드 입구가 없다
const cloudEnabled = bool.fromEnvironment('CLOUD');

/// 서버 주소: --dart-define=CLOUD_URL, 없으면 웹은 같은 출처(/api), 앱은 사이트 주소
Uri defaultCloudBase() {
  const u = String.fromEnvironment('CLOUD_URL');
  if (u.isNotEmpty) return Uri.parse(u);
  return kIsWeb ? Uri.parse(Uri.base.origin) : Uri.parse('https://woohey-mindmap.woohey-p.com');
}

class CloudAccount extends ChangeNotifier {
  final CloudApi api;
  final TokenStore tokens;
  CloudAccount(this.api, this.tokens);
  factory CloudAccount.create() => CloudAccount(CloudApi(defaultCloudBase(), http.Client()), createTokenStore());

  String? email;
  String? userId;
  int limit = 3;
  int maxBytes = 25 * 1024 * 1024;

  /// 마지막으로 받은 목록. null = 아직 못 받음
  List<CloudMap>? maps;

  /// 마지막 목록 요청이 실패(연결 등)
  bool listFailed = false;

  /// 계정별 마감 알림 켜기(이 기기). 로그아웃·401에도 남는다 — 다시 로그인하면 이어서
  final Map<String, bool> _push = {};

  /// 서버 로그아웃이 실패한 세션 토큰: 다음 시작·연결 때 다시 폐기한다(그 세션의 알림 기기도 서버에서 지워진다)
  final List<String> revoke = [];

  bool get pushOn => userId != null && _push[userId] == true;

  /// 계정별 끄기 대기: 서버에서 지우지 못한 알림 토큰(지울 때까지 재개·시작마다 다시)
  final Map<String, String> _offPending = {};
  String? get offPending => userId == null ? null : _offPending[userId];

  int _busy = 0;

  /// 계정 요청 진행 중(탭 넘김을 거절한다)
  bool get busy => _busy > 0;

  bool get signedIn => api.token != null && userId != null;

  /// 이 기기에 저장한 로그인을 읽는다(시작·다른 탭에서 넘겨받을 때)
  Future<void> load() async {
    _apply(await tokens.load());
    notifyListeners();
  }

  void _apply(String? raw) {
    api.token = null;
    email = null;
    userId = null;
    maps = null;
    listFailed = false;
    _push.clear();
    _offPending.clear();
    revoke.clear();
    if (raw == null) return;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return;
      if (j['push'] case final Map p) {
        for (final e in p.entries) {
          if (e.key is String && e.value is bool) _push[e.key as String] = e.value as bool;
        }
      }
      if (j['revoke'] case final List r) revoke.addAll(r.whereType<String>());
      if (j['unreg'] case final Map u) {
        for (final e in u.entries) {
          if (e.key is String && e.value is String) _offPending[e.key as String] = e.value as String;
        }
      }
      if (j['token'] is! String || j['userId'] is! String) return;
      api.token = j['token'] as String;
      userId = j['userId'] as String;
      email = j['email'] is String ? j['email'] as String : null;
      // 마지막 목록: 오프라인으로 시작해도 행이 보여 그 맵의 이 기기 백업에 닿는다(최근 파일에서 밀려났어도)
      if (j['maps'] case final List l) {
        maps = [
          for (final m in l.whereType<Map>())
            if (m['id'] case final String id)
              if (m['name'] case final String name)
                CloudMap(id: id, name: name, rev: m['rev'] is int ? m['rev'] as int : 0, size: m['size'] is int ? m['size'] as int : 0, updatedAt: DateTime.fromMillisecondsSinceEpoch(m['at'] is int ? m['at'] as int : 0)),
        ];
      }
    } catch (_) {}
  }

  /// 저장 차례: 앞 저장이 늦게 끝나 새 상태(로그아웃 등)를 덮지 않게 한 줄로. 각 저장은 실행할 때의 최신 상태를 쓴다
  final _saving = Serial();

  /// 이 기기 기록(cloud.json)의 유일한 쓰기. [strict]면 실패를 던진다(로그인)
  Future<void> _persist({bool strict = false}) => _saving.run(() => _write(strict));

  Future<void> _write(bool strict) async {
    final t = api.token, u = userId;
    final j = <String, Object?>{
      if (t != null && u != null) ...{
        'token': t,
        'email': email,
        'userId': u,
        'maps': [for (final m in maps ?? const <CloudMap>[]) {'id': m.id, 'name': m.name, 'rev': m.rev, 'size': m.size, 'at': m.updatedAt.millisecondsSinceEpoch}],
      },
      if (_push.isNotEmpty) 'push': _push,
      if (revoke.isNotEmpty) 'revoke': revoke,
      if (_offPending.isNotEmpty) 'unreg': _offPending,
    };
    try {
      await tokens.save(j.isEmpty ? null : jsonEncode(j));
    } catch (_) {
      if (strict) rethrow; // 목록·설정 보관 실패는 로그인 상태에 영향 없음
    }
  }

  Future<T> _run<T>(Future<T> Function() f) async {
    _busy++;
    notifyListeners();
    try {
      return await f();
    } on AccessError catch (e) {
      if (e.name == 'NotAllowedError') await _drop();
      rethrow;
    } finally {
      _busy--;
      notifyListeners();
    }
  }

  Future<void> requestCode(String email) => _run(() => api.requestCode(email));

  Future<void> signIn(String email, String code) => _run(() async {
    final s = await api.verify(email, code);
    api.token = s.token;
    this.email = s.email;
    userId = s.userId;
    maps = null;
    await _retryRevoke();
    try {
      await _persist(strict: true);
    } catch (_) {
      api.token = null;
      userId = null;
      rethrow;
    }
    await _refresh();
  });

  /// 목록·한도를 다시 받는다. 실패는 [listFailed]로(예외를 내지 않는다). 남겨 둔 세션 폐기도 다시 시도
  Future<void> refresh() async {
    await _retryRevoke();
    try {
      await _run(_refresh);
    } on AccessError catch (_) {}
  }

  Future<void> _refresh() async {
    if (!signedIn) return;
    try {
      final m = await api.me();
      email = m.email;
      limit = m.limit;
      maxBytes = m.maxBytes;
      maps = await api.list();
      listFailed = false;
      await _persist();
    } on AccessError catch (e) {
      if (e.name == 'NotAllowedError') rethrow;
      listFailed = true;
    }
  }

  /// 서버 세션 폐기는 실패해도 이 기기의 로그인은 지운다. 실패한 세션은 [revoke]에 남겨 다시 보낸다. 서버에 닿았으면 true
  Future<bool> signOut() => _run(() async {
    final t = api.token;
    var reached = true;
    try {
      await api.logout();
    } on AccessError catch (e) {
      if (e.name != 'NotAllowedError' && t != null) {
        revoke.add(t);
        reached = false;
      }
    }
    await _drop();
    return reached;
  });

  Future<void> _retryRevoke() async {
    if (revoke.isEmpty) return;
    var changed = false;
    for (final t in [...revoke]) {
      try {
        await api.logout(as: t);
      } on AccessError catch (e) {
        if (e.name != 'NotAllowedError') continue; // 연결 실패: 다음에 다시
      }
      revoke.remove(t); // 폐기했거나 이미 없는 세션
      changed = true;
    }
    if (changed) await _persist();
  }

  /// 이 계정의 알림 켜기를 기록(서버 등록·해제는 CloudPush). 끌 때 [offPending]이면 서버 해제 대기로 함께 기록
  Future<void> setPush(bool on, {String? offPending}) async {
    final u = userId;
    if (u == null) return;
    _push[u] = on;
    if (on) {
      _offPending.remove(u);
    } else if (offPending != null) {
      _offPending[u] = offPending;
    }
    await _persist();
    notifyListeners();
  }

  Future<void> clearOffPending() async {
    final u = userId;
    if (u == null || _offPending.remove(u) == null) return;
    await _persist();
  }

  Future<void> putDevice(String token, String platform, String tz) => _run(() => api.putDevice(token, platform, tz));
  Future<void> deleteDevice(String token) => _run(() => api.deleteDevice(token));

  /// 실패하면 예외(상태 유지)
  Future<void> deleteAccount() => _run(() async {
    await api.deleteAccount();
    _push.remove(userId);
    _offPending.remove(userId);
    await _drop();
  });

  Future<void> deleteMap(String id) => _run(() async {
    await api.delete(id);
    await _refresh();
  });

  /// 파일 입출력이 401을 받음
  Future<void> unauthorized() => _drop();

  /// 로그인만 지운다(계정별 알림 켜기·revoke는 남김)
  Future<void> _drop() async {
    // 세션이 끝나면 그 세션의 기기는 서버가 지운다(로그아웃이 실패했으면 revoke가 지운다) — 끄기 대기도 끝
    _offPending.remove(userId);
    api.token = null;
    email = null;
    userId = null;
    maps = null;
    listFailed = false;
    await _persist();
    notifyListeners();
  }
}
