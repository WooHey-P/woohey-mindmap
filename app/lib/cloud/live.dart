// 3단계 실시간: 클라우드 맵 하나의 서버 방(server/src/room.ts)과 묶음을 주고받는다.
// 상태 = 확정본(confirmed, 서버 순서) + pending(보냈고 결과 기다림) + outbox(아직 안 보냄). 화면 = 확정본 위에 pending·outbox 재적용.
// 묶음은 번호를 매겨 기록(백업 저장소 'live-<mapId>')에 쓴 뒤에만 보낸다(강제 종료 뒤 번호 재사용·유실 없음, 설계 §8·§9).
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mindmap_core/model.dart' as m;

import '../file/store.dart' show Store;

/// 서버와의 연결 하나(테스트는 가짜). 닫히면 messages가 끝난다
abstract class LiveSocket {
  Stream<String> get messages;
  void send(String text);
  Future<void> close();
}

/// 입장권을 받아 연결. 실패는 예외(오프라인과 같게 다룬다)
typedef LiveConnect = Future<LiveSocket> Function();

/// 실시간 기록 저장(백업 저장소). null = 없음
abstract class LiveStore {
  Future<Map<String, Object?>?> read();
  Future<void> write(Map<String, Object?> rec);
  Future<void> delete();

  /// 아직 올리지 못한 그림 바이트(오프라인에서 넣은 그림이 다시 켜도 남게). 올린 뒤 지운다
  Future<void> putRes(String name, Uint8List bytes);
  Future<Uint8List?> getRes(String name);
  Future<void> deleteRes(String name);
}

enum LiveState { connecting, synced, sending, offline, closed }

/// 연결을 다시 시도해도 소용없음(입장권 401·404 등) — 서버 bye와 같은 이유 이름으로 끝낸다
class LiveEnded implements Exception {
  final String reason;
  const LiveEnded(this.reason);
}

/// 다른 기기(같은 계정) 한 연결
class LivePeer {
  final String conn;
  final String device;
  final List<String> ids;
  const LivePeer(this.conn, this.device, this.ids);
}

class _Batch {
  final int n;
  final List<m.Op> ops;
  const _Batch(this.n, this.ops);
  Map<String, Object?> toJson() => {'n': n, 'ops': ops};
  static _Batch of(Object? j) {
    final o = j as Map;
    return _Batch(o['n'] as int, [for (final x in o['ops'] as List) Map<String, Object?>.from(x as Map)]);
  }
}

/// LIVE 빌드(--dart-define=LIVE=true)에서만 실시간. 끄면 1단계 저장 흐름 그대로(롤백 게이트)
bool liveEnabled = const bool.fromEnvironment('LIVE'); // 테스트는 켜서 쓴다

/// 실제 연결(테스트는 가짜 방으로 바꾼다)
Future<LiveSocket> Function(Uri uri) liveOpen = liveOpenDefault;
Future<LiveSocket> liveOpenDefault(Uri uri) => throw UnsupportedError('기본 연결은 live_socket.dart');

/// 다른 기기 화면에 보일 이 기기 이름
String get liveDevice => kIsWeb
    ? '웹'
    : switch (defaultTargetPlatform) {
        TargetPlatform.iOS => 'iPhone',
        TargetPlatform.android => 'Android',
        TargetPlatform.macOS => 'Mac',
        TargetPlatform.windows => 'Windows',
        TargetPlatform.linux => 'Linux',
        TargetPlatform.fuchsia => 'Fuchsia',
      };

final _resRef = RegExp(r'resources/[0-9a-f]{16,64}\.(?:png|jpg|gif|webp)');

class CloudLive extends ChangeNotifier {
  final m.TreeSession t;
  final LiveConnect connect;
  final LiveStore store;

  /// 이 기기에 있는 그림 바이트(없으면 null) / 서버에 올리기 / 서버에서 받아 넣기
  final Uint8List? Function(String name) resource;
  final Future<void> Function(String name, Uint8List bytes) upload;
  final Future<void> Function(String name) fetch;

  /// 사용자에게 알릴 말(토스트)
  final void Function(String msg) notice;

  /// 서버가 연결을 끝냄(맵 삭제·로그아웃 등) — 이유 그대로
  final void Function(String reason) onBye;

  CloudLive({
    required this.t,
    required this.connect,
    required this.store,
    required this.resource,
    required this.upload,
    required this.fetch,
    required this.notice,
    required this.onBye,
    this.retry = const [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 5), Duration(seconds: 10), Duration(seconds: 30)],
  });

  final List<Duration> retry;

  LiveState get state => _state;
  LiveState _state = LiveState.connecting;
  List<LivePeer> get peers => _peers;
  List<LivePeer> _peers = const [];
  String? get conn => _conn;
  String? _conn;

  /// 아직 서버가 받지 않은 묶음 수(pending + outbox)
  int get unsent => _pending.length + _outbox.length;

  late String _client;
  int _epoch = 0, _seq = -1, _next = 1;
  m.TDoc? _confirmed;
  final _pending = <_Batch>[];
  final _outbox = <_Batch>[];
  final _uploaded = <String>{};
  final _kept = <String>{}; // 이 기기 저장소에 보관한 그림(올리면 지운다)
  int _writeFails = 0; // 이어서 실패한 기록 쓰기 수
  int _written = 0; // 기록에 쓴 마지막 묶음 번호 — 이 번호까지만 보낸다
  late m.TDoc _view; // 마지막으로 반영한 화면 문서(다음 diff의 기준)
  LiveSocket? _sock;
  StreamSubscription<String>? _sub;
  void Function()? _unsub;
  final _snap = <String>[];
  int _tries = 0;
  Timer? _retryT, _writeT, _selT;
  bool _disposed = false, _uploading = false, _ready = false;

  // ---------- 시작·끝 ----------
  /// 기록이 있으면 이어서(앱을 껐다 켜도 보낼 편집이 남는다), 없으면 새 기기 번호.
  /// 기록을 읽지 못하면 닫힘으로 두고 예외를 그대로 낸다 — 호출부가 실시간을 끄고 일반 저장으로 돌린다(기록을 덮어쓰지 않는다)
  Future<void> start() async {
    final base = m.cloneDoc(t.doc);
    final Map<String, Object?>? rec;
    try {
      rec = await store.read();
    } catch (_) {
      _set(LiveState.closed);
      rethrow;
    }
    if (_disposed) return;
    final early = [...m.diffDocs(base, t.doc), ...m.foldOps(base, t.doc)]; // 기록을 읽는 사이의 편집
    if (rec != null && rec['client'] is String) {
      _client = rec['client'] as String;
      _epoch = rec['epoch'] as int? ?? 0;
      _seq = rec['seq'] as int? ?? -1;
      _next = rec['next'] as int? ?? 1;
      final c = rec['confirmed'];
      _confirmed = c is String ? m.decodeContent(c) : null;
      _pending.addAll([for (final b in rec['pending'] as List? ?? const []) _Batch.of(b)]);
      _outbox.addAll([for (final b in rec['outbox'] as List? ?? const []) _Batch.of(b)]);
      _uploaded.addAll([for (final x in rec['uploaded'] as List? ?? const []) x as String]);
      _written = _next - 1;
      // 보내지 못한 편집은 확인 전까지 모두 outbox로(다시 연결하면 같은 번호로 다시 — 서버가 중복을 막는다)
      _outbox.insertAll(0, _pending);
      _pending.clear();
    } else {
      _client = _newClient();
    }
    if (early.isNotEmpty) {
      _outbox.add(_Batch(_next++, early)); // _queue는 연결 전 상태를 「끊김」으로 바꾸므로 직접
      _scheduleWrite();
    }
    if (_confirmed != null) {
      _show(_rebase());
    } else {
      _view = m.cloneDoc(t.doc);
    }
    _unsub = t.subscribe(_onLocal);
    if (unsent > 0) notice('보내지 못한 편집 $unsent개를 이어서 보냅니다.');
    _open();
  }

  @override
  void dispose() {
    _disposed = true;
    _unsub?.call();
    _retryT?.cancel();
    if (_writeT?.isActive ?? false) unawaited(_write()); // 모아 둔 기록 쓰기를 버리지 않는다(홈·다른 맵으로)
    _writeT?.cancel();
    _selT?.cancel();
    _sub?.cancel();
    _sock?.close();
    super.dispose();
  }

  /// 앱이 다시 앞으로(또는 사용자가 「다시 연결」): 기다리지 않고 바로 연결
  void reconnect() {
    if (_disposed || _state == LiveState.closed || _sock != null) return;
    _retryT?.cancel();
    _tries = 0;
    _open();
  }

  /// 기록을 바로 쓴다(앱이 뒤로 갈 때·넘겨주기 전)
  Future<void> flush() async {
    _writeT?.cancel();
    await _write();
  }

  static String _newClient() {
    final r = Random.secure();
    return 'c${List.generate(20, (_) => r.nextInt(36).toRadixString(36)).join()}';
  }

  // ---------- 연결 ----------
  Future<void> _open() async {
    if (_disposed || _state == LiveState.closed) return;
    if (_state != LiveState.offline) _set(LiveState.connecting); // 끊긴 뒤 재시도마다 표시가 깜빡이지 않게
    try {
      final s = await connect();
      if (_disposed) {
        await s.close();
        return;
      }
      _sock = s;
      _ready = false;
      _snap.clear();
      _sub = s.messages.listen(_onMessage, onDone: _lost, onError: (_) => _lost());
      _send({'t': 'hello', 'client': _client, 'epoch': _epoch, 'have': _seq, 'lastBatch': _next - 1});
    } on LiveEnded catch (e) {
      _end(e.reason);
    } catch (_) {
      _lost();
    }
  }

  void _lost() {
    _sub?.cancel();
    _sub = null;
    _sock = null;
    _ready = false;
    _peers = const [];
    if (_disposed || _state == LiveState.closed) return;
    _outbox.insertAll(0, _pending); // 결과를 못 받은 것은 다시(같은 번호)
    _pending.clear();
    _set(LiveState.offline);
    final d = retry[min(_tries++, retry.length - 1)];
    _retryT?.cancel();
    _retryT = Timer(d, _open);
  }

  void _end(String reason) {
    _state = LiveState.closed;
    _sock?.close();
    notifyListeners();
    onBye(reason);
  }

  void _send(Map<String, Object?> msg) => _sock?.send(jsonEncode(msg));

  void _set(LiveState s) {
    if (_state == s) return;
    _state = s;
    notifyListeners();
  }

  // ---------- 받기 ----------
  void _onMessage(String raw) {
    final Map<String, Object?> msg;
    try {
      msg = Map<String, Object?>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return;
    }
    switch (msg['t']) {
      case 'acked':
        final last = msg['lastBatch'] as int;
        _outbox.removeWhere((b) => b.n <= last); // 서버가 이미 처리 — 결과는 따라잡기(ops·snapshot)로 본다
        _pending.removeWhere((b) => b.n <= last);
        if (_next <= last) _next = last + 1;
      case 'snapshot':
        _snap.add(msg['chunk'] as String);
        if (_snap.length < (msg['parts'] as int)) return;
        _confirmed = m.decodeContent(_snap.join());
        _snap.clear();
        _epoch = msg['epoch'] as int;
        _seq = msg['seq'] as int;
        _show(_rebase());
        _scheduleWrite();
      case 'ready':
        _epoch = msg['epoch'] as int;
        _seq = msg['seq'] as int;
        _conn = msg['conn'] as String?;
        _ready = true;
        _tries = 0;
        if (_sel.isNotEmpty) _send({'t': 'sel', 'ids': _sel});
        _flush();
        _fetchMissing();
      case 'ops':
        _onOps(msg);
      case 'reject':
        _onReject(msg);
      case 'reset':
        _confirmed = null;
        _outbox.insertAll(0, _pending);
        _pending.clear();
        _ready = false;
        _send({'t': 'hello', 'client': _client, 'epoch': -1, 'have': -1, 'lastBatch': _next - 1});
      case 'peers':
        _peers = [
          for (final p in msg['list'] as List)
            if ((p as Map)['conn'] != _conn) LivePeer(p['conn'] as String, p['device'] as String? ?? '', [for (final x in p['ids'] as List) x as String]),
        ];
        notifyListeners();
      case 'bye':
        _end(msg['reason'] as String? ?? '');
    }
  }

  void _onOps(Map<String, Object?> msg) {
    final seq = msg['seq'] as int;
    if (seq <= _seq) return; // 이미 반영(따라잡기와 방송이 겹침)
    final base = _confirmed;
    final ops = [for (final o in msg['ops'] as List) Map<String, Object?>.from(o as Map)];
    final r = base == null ? null : m.applyBatch(base, ops);
    if (r == null || seq != _seq + 1) return _resync(); // 순서가 빠졌거나 서버와 다른 결과 — 처음부터 받는다
    _confirmed = r.doc;
    _seq = seq;
    if (msg['client'] == _client) {
      final n = msg['batch'] as int;
      _pending.removeWhere((b) => b.n <= n);
      final skipped = msg['skipped'] as int? ?? 0;
      if (skipped > 0) notice('다른 기기에서 지운 토픽에 한 편집 $skipped개는 반영되지 않았습니다.');
    }
    _show(_rebase(), folded: [if (msg['client'] != _client) for (final o in ops) if (o['key'] == 'folded' && o['value'] == true) o['id'] as String]);
    _scheduleWrite();
    _fetchMissing();
    _flush();
  }

  void _onReject(Map<String, Object?> msg) {
    final n = msg['batch'] as int;
    final why = msg['why'] as String?;
    switch (why) {
      case 'gap':
        _outbox.insertAll(0, _pending);
        _pending.clear();
        _flush();
        return;
      case 'res-missing':
        // 같은 번호부터 다시(그림을 다시 올린 뒤). 이 기기에도 바이트가 없으면 보낼 수 없다 — 그 묶음은 버리고 알린다(무한 반복 방지)
        final name = msg['name'] as String?;
        _outbox.insertAll(0, _pending);
        _pending.clear();
        _uploaded.remove(name);
        unawaited(() async {
          final has = name != null && (resource(name) ?? await store.getRes(name).catchError((_) => null)) != null;
          if (_disposed) return;
          if (has) return _flush();
          // 서버는 res-missing에 번호를 쓰지 않았다 — 같은 번호를 빈 묶음으로 보내 번호를 맞춘다(지우면 다음 묶음이 gap에 막힌다)
          final i = _outbox.indexWhere((b) => b.n == n);
          if (i >= 0) _outbox[i] = _Batch(n, const []);
          notice('그림을 찾지 못해 편집 하나를 보내지 못했습니다.');
          _redraw();
          _scheduleWrite();
          _flush();
        }());
        return;
    }
    _pending.removeWhere((b) => b.n == n);
    _outbox.removeWhere((b) => b.n == n);
    notice(switch (why) {
      'doc-too-big' => '맵이 너무 커서 이 편집을 저장하지 못했습니다.',
      'too-big' => '한 번에 너무 많이 바꿔 이 편집을 저장하지 못했습니다.',
      _ => '다른 기기의 편집과 겹쳐 이 편집을 저장하지 못했습니다.',
    });
    _redraw();
    _scheduleWrite();
  }

  /// 묶음을 뺀 뒤 다시 그린다. 확정본을 다시 받는 중이면 그것이 오면 그린다
  void _redraw() {
    if (_confirmed != null) _show(_rebase());
  }

  void _resync() {
    _confirmed = null;
    _outbox.insertAll(0, _pending);
    _pending.clear();
    _send({'t': 'hello', 'client': _client, 'epoch': -1, 'have': -1, 'lastBatch': _next - 1});
  }

  /// 확정본 위에 pending·outbox 재적용. 지금 문서에서 불변식을 어기는 묶음은 서버도 거절할 것 — 화면에서만 빼고 결과는 서버가 알린다
  m.TDoc _rebase() {
    var d = _confirmed!;
    for (final b in [..._pending, ..._outbox]) {
      final r = m.applyBatch(d, b.ops);
      if (r != null) d = r.doc;
    }
    return d;
  }

  /// 화면 반영: 실제로 달라졌을 때만(입력란·메모 초안은 컨트롤러가 그대로 둔다)
  /// folded = 다른 기기가 방금 접은 토픽: 문서로는 이미 접혀 있어도 내 화면에서 펼쳐 둔 것을 거둔다
  void _show(m.TDoc next, {List<String> folded = const []}) {
    final view = m.cloneDoc(next);
    final reopened = folded.where(t.revealed.contains).toList()..forEach(t.unpeek);
    if (reopened.isNotEmpty || m.encodeContent(view) != m.encodeContent(t.doc)) t.applyRemote(view);
    _view = m.cloneDoc(t.doc);
    _markSynced();
  }

  // ---------- 내 편집 ----------
  void _onLocal(m.DocChange c) {
    switch (c.reason) {
      case m.TReason.remote:
        return;
      case m.TReason.fold:
        final id = c.focusId!; // 값이 그대로여도 보낸다(화면에서만 펼쳐 두었던 가지를 다시 접은 것)
        _queue([{'op': 'set', 'id': id, 'key': 'folded', 'value': t.nodeOf(id)!.folded}]);
      case m.TReason.undo || m.TReason.redo:
        final ops = t.liveOps ?? const [];
        if (t.liveSkipped > 0) notice(ops.length == t.liveSkipped ? '다른 기기 편집으로 바뀌어 되돌릴 것이 없습니다.' : '다른 기기 편집과 겹치는 부분은 두고 일부만 되돌렸습니다.');
        _queue([...ops]);
      case m.TReason.cmd:
        _queue(m.diffDocs(_view, t.doc)); // 명령은 있던 토픽의 접힘을 바꾸지 않는다
      case m.TReason.restore:
        _queue([...m.diffDocs(_view, t.doc), ...m.foldOps(_view, t.doc)]);
    }
    _view = m.cloneDoc(t.doc);
  }

  void _queue(List<m.Op> ops) {
    if (ops.isEmpty) return;
    _outbox.add(_Batch(_next++, ops));
    _markSynced();
    _scheduleWrite();
  }

  /// 선택 알림(200ms 모아). 다른 기기 화면에 테두리
  void selected(Iterable<String> ids) {
    _selT?.cancel();
    _sel = ids.take(50).toList();
    _selT = Timer(const Duration(milliseconds: 200), () => _send({'t': 'sel', 'ids': _sel}));
  }

  /// 마지막 선택 — 끊긴 사이·연결 전에 고른 것을 ready 뒤 다시 알림
  List<String> _sel = const [];

  // ---------- 보내기 ----------
  Future<void> _flush() async {
    if (!_ready || _sock == null || _uploading) return;
    while (_outbox.isNotEmpty && _outbox.first.n <= _written && _sock != null && _ready) {
      final b = _outbox.first;
      if (!await _uploadFor(b)) return;
      if (_outbox.isEmpty || !identical(_outbox.first, b) || _sock == null) return;
      _outbox.removeAt(0);
      _pending.add(b);
      _send({'t': 'push', 'client': _client, 'batch': b.n, 'ops': b.ops});
    }
    _markSynced();
  }

  /// 묶음이 참조하는 그림 중 아직 안 올린 것을 먼저(설계 §7). 실패하면 이 묶음과 뒤 묶음은 기다린다
  Future<bool> _uploadFor(_Batch b) async {
    final names = {for (final x in _resRef.allMatches(jsonEncode(b.ops))) x[0]!}.difference(_uploaded);
    if (names.isEmpty) return true;
    _uploading = true;
    try {
      for (final name in names) {
        final bytes = resource(name) ?? await store.getRes(name);
        if (bytes != null) {
          await upload(name, bytes);
          _kept.remove(name);
          unawaited(store.deleteRes(name).catchError((_) {}));
        }
        _uploaded.add(name); // 내게 없는 그림(다른 기기가 올린 것)은 서버에 이미 있다 — 없으면 서버가 res-missing으로 알린다
      }
      _scheduleWrite();
      return true;
    } catch (_) {
      _retryT?.cancel();
      _retryT = Timer(retry[min(_tries++, retry.length - 1)], _flush);
      return false;
    } finally {
      _uploading = false;
    }
  }

  /// 사본(다른 이름 저장·내보내기) 전에: 참조하는 그림을 다 받았는가(못 받은 것은 지금 다시 받아 본다)
  Future<bool> imagesReady() async {
    await _fetchMissing();
    return _resRef.allMatches(m.encodeContent(t.doc)).every((x) => resource(x[0]!) != null);
  }

  /// 화면 문서가 참조하는데 내게 없는 그림은 받아 둔다(받기 전엔 자리 표시)
  Future<void> _fetchMissing() async {
    for (final x in _resRef.allMatches(m.encodeContent(t.doc))) {
      final name = x[0]!;
      if (resource(name) != null) continue;
      try {
        await fetch(name);
      } catch (_) {
        // 다음 변경 때 다시
      }
    }
  }

  void _markSynced() {
    final s = switch ((_sock != null && _ready, unsent)) {
      (false, _) => _state == LiveState.closed ? LiveState.closed : (_sock == null ? LiveState.offline : LiveState.connecting),
      (true, 0) => LiveState.synced,
      (true, _) => LiveState.sending,
    };
    if (unsent == 0 && _confirmed != null) t.markSaved(m.encodeContent(t.doc));
    _set(s);
  }

  // ---------- 기록 ----------
  void _scheduleWrite() {
    _writeT?.cancel();
    _writeT = Timer(const Duration(milliseconds: 50), _write);
  }

  Future<void> _write() async {
    final upTo = _next - 1;
    // 보낼 묶음이 쓰는 그림 바이트를 기록보다 먼저(기록에 들어간 묶음만 보내므로, 보낸 묶음의 그림은 늘 이 기기에 남아 있다)
    final need = {
      for (final b in [..._pending, ..._outbox]) ..._resRef.allMatches(jsonEncode(b.ops)).map((x) => x[0]!),
    }.difference(_uploaded).difference(_kept);
    for (final name in need) {
      final bytes = resource(name);
      if (bytes == null) continue;
      try {
        await store.putRes(name, bytes);
        _kept.add(name);
      } catch (_) {
        return _writeFailed('이 기기에 그림을 보관하지 못했습니다. 다시 시도하고, 되면 보냅니다.');
      }
    }
    final rec = {
      'client': _client,
      'epoch': _epoch,
      'seq': _seq,
      'next': _next,
      'confirmed': _confirmed == null ? null : m.encodeContent(_confirmed!),
      'pending': [for (final b in _pending) b.toJson()],
      'outbox': [for (final b in _outbox) b.toJson()],
      'uploaded': [..._uploaded],
    };
    try {
      await store.write(rec);
    } catch (_) {
      return _writeFailed('이 기기에 편집 기록을 쓰지 못했습니다. 다시 시도하고, 되면 보냅니다.');
    }
    _writeFails = 0;
    _written = max(_written, upTo);
    _flush();
  }

  /// 기록에 쓴 묶음만 보내므로, 실패하면 다시 쓴다(안 하면 다음 편집 전까지 전송이 멈춘다). 알림은 처음 한 번만
  void _writeFailed(String msg) {
    if (_disposed) return;
    if (_writeFails == 0) notice(msg);
    final d = retry[min(_writeFails++, retry.length - 1)];
    if (!(_writeT?.isActive ?? false)) _writeT = Timer(d, _write); // 새 편집이 예약한 쓰기가 있으면 그것이 다시 시도다
  }
}

/// 실시간 기록을 백업 저장소에(키 `live-<mapId>`). 첫 화면 복구 목록은 untitled 백업만 보므로 섞이지 않는다
class BackupLiveStore implements LiveStore {
  final Store store;
  final String mapId;
  BackupLiveStore(this.store, this.mapId);
  String get _key => 'live-$mapId'; // io 백업 파일 이름 규칙([0-9A-Za-z_-])
  @override
  Future<Map<String, Object?>?> read() async => (await store.getBackup(_key))?['live'] as Map<String, Object?>?;
  @override
  Future<void> write(Map<String, Object?> rec) => store.putBackup({'docId': _key, 'live': rec, 'savedAt': DateTime.now().millisecondsSinceEpoch});
  @override
  Future<void> delete() => store.deleteBackup(_key);

  // 그림 키: live-<map>-<내용 해시 앞 최대 20자>(이름 해시는 16·64자, io 이름 규칙 64자 안)
  String _resKey(String name) {
    final h = name.substring('resources/'.length).split('.').first;
    return '$_key-${h.length > 20 ? h.substring(0, 20) : h}';
  }
  @override
  Future<void> putRes(String name, Uint8List bytes) => store.putBackup({'docId': _resKey(name), 'res': base64Encode(bytes), 'savedAt': DateTime.now().millisecondsSinceEpoch});
  @override
  Future<Uint8List?> getRes(String name) async {
    final b = (await store.getBackup(_resKey(name)))?['res'];
    return b is String ? base64Decode(b) : null;
  }

  @override
  Future<void> deleteRes(String name) => store.deleteBackup(_resKey(name));
}
