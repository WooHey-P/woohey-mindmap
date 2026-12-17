// 웹 단일 탭: Web Locks `woohey-mindmap:app`. 잠금은 탭이 닫히면(강제 종료 포함) 브라우저가 풀어 준다.
// 넘겨받기: BroadcastChannel로 묻고, 쥔 탭이 멈추고 백업한 뒤 잠금을 쥔 채 ok → 묻는 탭이 steal.
// 쥔 탭은 잠금을 잃은 뒤에만 떠난다(그 전에 놓으면 줄 선 셋째 탭이 끼어든다)
import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import '../instance.dart';

const _name = 'woohey-mindmap:app';

/// 잠금을 쥔 채 놓지 않는다(탭이 열려 있는 동안)
JSPromise<JSAny?> _hold() => Completer<JSAny?>().future.toJS;

class WebInstance implements AppInstance {
  WebInstance() {
    _ch.onmessage = ((web.MessageEvent e) => _onMessage(e.data.dartify())).toJS;
  }

  final _ch = web.BroadcastChannel(_name);
  final _tab = '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 30)}';
  var _seq = 0;

  bool _held = false; // 이 탭이 잠금을 쥐었다
  bool _stealing = false; // steal 요청 중(그 사이 자기 잠금을 잃는 것은 떠남이 아니다)
  final _got = Completer<void>(); // 쥔 순간(보통 대기·넘겨받기 중 먼저) — 활성화는 한 번
  web.AbortController? _waitAbort;
  void Function()? _lost;

  /// 잠금을 요청한다. 얻으면 true(ifAvailable로 못 얻으면 false). 얻은 뒤 promise가 거부되면 잃음(steal → AbortError)
  Future<bool> _take(web.LockOptions? opts) {
    final c = Completer<bool>();
    var granted = false;
    final cb = ((web.Lock? lock) {
      if (lock == null) {
        c.complete(false);
        return null;
      }
      granted = true;
      _held = true;
      c.complete(true);
      if (!_got.isCompleted) _got.complete();
      return _hold();
    }).toJS;
    final req = opts == null ? web.window.navigator.locks.request(_name, cb) : web.window.navigator.locks.request(_name, opts, cb);
    req.toDart.then((_) {}, onError: (Object e) {
      if (granted) return _onLost();
      if (!c.isCompleted) c.completeError(e); // 얻기 전 거부(우리가 취소한 대기 포함) — 잃음이 아니다
    });
    return c.future;
  }

  void _onLost() {
    if (_stealing) return; // 자기 대기 잠금을 자기 steal이 가져간 경우
    _held = false;
    _leaveTimer?.cancel();
    _lost?.call();
  }

  /// 지금 얻을 수 있으면 얻어 쥐고 true, 다른 탭이 쥐고 있으면 false
  @override
  Future<bool> acquireApp() => _take(web.LockOptions(ifAvailable: true));

  /// 다른 탭이 놓거나 넘겨줄 때까지 기다렸다가 얻어 쥔다(얻으면 완료 — 어느 길이든 한 번)
  @override
  Future<void> waitApp() {
    final ac = _waitAbort = web.AbortController();
    _take(web.LockOptions(signal: ac.signal)).then((_) {}, onError: (Object e) {
      if (!ac.signal.aborted && !_got.isCompleted) _got.completeError(e);
    });
    return _got.future;
  }

  @override
  String get busyTitle => webBusyTitle;
  @override
  String get busyBody => webBusyBody;

  // ---------- 넘겨받기 ----------
  @override
  bool get canHandOver => true;

  String? _asking;
  Completer<({HandOver answer, String? why})>? _answer;
  Timer? _askTimer;

  @override
  Future<({HandOver answer, String? why})> askHandOver() {
    if (_held) return Future.value((answer: HandOver.ok, why: null));
    final pending = _answer;
    if (pending != null && !pending.isCompleted) return pending.future; // 한 번에 하나
    final id = '$_tab-${++_seq}';
    final c = _answer = Completer();
    _asking = id;
    _askTimer = Timer(const Duration(seconds: 8), () => _settle(id, HandOver.timeout, null));
    _ch.postMessage({'t': 'ask', 'id': id}.jsify());
    return c.future;
  }

  void _settle(String id, HandOver a, String? why) {
    if (_asking != id) return; // 지난 요청·다른 탭의 답
    _asking = null;
    _askTimer?.cancel();
    _answer?.complete((answer: a, why: why));
  }

  Future<void> _stealFor(String id) async {
    if (_asking != id) return;
    if (_held) return _settle(id, HandOver.ok, null); // 그 사이 보통 대기로 얻었다 — 늦은 ok는 버린다
    _stealing = true;
    try {
      await _take(web.LockOptions(steal: true)); // signal 없이(표준상 steal+signal 금지)
      _waitAbort?.abort(); // 줄 서 있던 대기 요청은 거둔다
      _settle(id, HandOver.ok, null);
    } catch (_) {
      _settle(id, HandOver.timeout, null);
    } finally {
      _stealing = false;
    }
  }

  Future<String?> Function()? _prepare;
  void Function()? _resume;
  bool _serving = false;
  Timer? _leaveTimer;

  @override
  void serveHandOver(Future<String?> Function() prepare, void Function() resume) {
    _prepare = prepare;
    _resume = resume;
  }

  @override
  void onLost(void Function() f) => _lost = f;

  Future<void> _serve(String id) async {
    final prepare = _prepare;
    if (!_held || prepare == null) return; // 쥔 탭만 답한다(기다리는 탭·옛 버전은 조용)
    if (_serving) return _ch.postMessage({'t': 'no', 'id': id, 'why': '그 탭이 다른 탭에 넘기는 중입니다.'}.jsify());
    _serving = true;
    String? why;
    try {
      why = await prepare();
    } catch (_) {
      why = '그 탭이 준비하지 못했습니다.';
    }
    if (why != null || !_held) {
      _serving = false;
      if (_held) _ch.postMessage({'t': 'no', 'id': id, 'why': why}.jsify());
      return;
    }
    _ch.postMessage({'t': 'ok', 'id': id}.jsify());
    // 잠금을 쥔 채 멈춰 있다. 가져가지 않으면(묻던 탭이 닫힘 등) 풀고 편집을 잇는다
    _leaveTimer = Timer(const Duration(seconds: 10), () {
      _serving = false;
      if (_held) _resume?.call();
    });
  }

  void _onMessage(Object? data) {
    if (data is! Map) return;
    final id = data['id'];
    if (id is! String) return;
    switch (data['t']) {
      case 'ask':
        _serve(id);
      case 'ok':
        _stealFor(id);
      case 'no':
        _settle(id, HandOver.no, data['why'] as String?);
    }
  }
}
