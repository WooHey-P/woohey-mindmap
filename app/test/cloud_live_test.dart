// 3단계 CloudLive: 가짜 방(server/src/room.ts와 같은 순서·중복·거절 규칙)으로 두 기기 수렴·오프라인·재시작·기록 뒤 보내기·
// 원격 삭제 건너뜀·선택적 되돌리기·거절·bye·다른 기기 선택·접기·그림.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/cloud/live.dart';
import 'package:woohey_mindmap/file/io/io_store.dart';

class FakeRoom {
  m.TDoc doc;
  int seq = 0, epoch = 1;
  final last = <String, int>{};
  final results = <String, Map<String, Object?>>{};
  final log = <int, Map<String, Object?>>{};
  final socks = <FakeSock>[];
  final res = <String, Uint8List>{};
  int pushes = 0;
  bool down = false;
  String? rejectNext;
  FakeRoom(this.doc);

  Future<LiveSocket> connect(String device) async {
    if (down) throw StateError('offline');
    final s = FakeSock(this, device);
    socks.add(s);
    return s;
  }

  void dropAll() {
    for (final s in [...socks]) {
      s.kill();
    }
  }

  void bcast(Map<String, Object?> msg) {
    for (final s in socks) {
      s.out(msg);
    }
  }

  void peers() => bcast({
        't': 'peers',
        'list': [for (final s in socks) if (s.client != null) {'conn': s.conn, 'device': s.device, 'ids': s.sel}],
      });

  void handle(FakeSock s, Map<String, Object?> msg) {
    switch (msg['t']) {
      case 'hello':
        s.client = msg['client'] as String;
        s.out({'t': 'acked', 'lastBatch': last[s.client] ?? 0});
        final have = msg['have'] as int;
        if (msg['epoch'] == epoch && have >= 0 && have <= seq) {
          for (var i = have + 1; i <= seq; i++) {
            s.out(log[i]!);
          }
        } else {
          s.out({'t': 'snapshot', 'epoch': epoch, 'seq': seq, 'part': 0, 'parts': 1, 'chunk': m.encodeContent(doc)});
        }
        s.out({'t': 'ready', 'epoch': epoch, 'seq': seq, 'conn': s.conn});
        peers();
      case 'push':
        pushes++;
        final c = msg['client'] as String, n = msg['batch'] as int, l = last[c] ?? 0;
        if (n <= l) {
          final r = results['$c/$n'];
          return s.out(r != null && r['seq'] != null ? log[r['seq']]! : (r != null ? {'t': 'reject', 'batch': n, 'why': r['why']} : {'t': 'acked', 'lastBatch': l}));
        }
        if (n > l + 1) return s.out({'t': 'reject', 'batch': n, 'why': 'gap', 'lastBatch': l});
        final ops = [for (final o in msg['ops'] as List) Map<String, Object?>.from(o as Map)];
        final missing = RegExp(r'resources/[0-9a-f]{16,64}\.(?:png|jpg|gif|webp)').allMatches(jsonEncode(ops)).map((x) => x[0]!).where((x) => !res.containsKey(x));
        if (missing.isNotEmpty) return s.out({'t': 'reject', 'batch': n, 'why': 'res-missing', 'name': missing.first});
        final r = rejectNext == null ? m.applyBatch(doc, ops) : null;
        if (r == null) {
          final why = rejectNext ?? 'invariant';
          rejectNext = null;
          last[c] = n;
          results['$c/$n'] = {'why': why};
          return s.out({'t': 'reject', 'batch': n, 'why': why});
        }
        doc = r.doc;
        seq++;
        last[c] = n;
        results['$c/$n'] = {'seq': seq};
        log[seq] = {'t': 'ops', 'seq': seq, 'client': c, 'batch': n, 'skipped': r.skipped, 'ops': ops};
        bcast(log[seq]!);
      case 'sel':
        s.sel = [for (final x in msg['ids'] as List) x as String];
        peers();
    }
  }
}

int _conns = 0;

class FakeSock implements LiveSocket {
  final FakeRoom room;
  final String device;
  final conn = 'k${_conns++}';
  String? client;
  List<String> sel = const [];
  final _c = StreamController<String>();
  bool dead = false;
  FakeSock(this.room, this.device);
  @override
  Stream<String> get messages => _c.stream;
  void out(Map<String, Object?> msg) {
    if (!dead) _c.add(jsonEncode(msg));
  }

  @override
  void send(String text) {
    if (dead) return;
    scheduleMicrotask(() => room.handle(this, Map<String, Object?>.from(jsonDecode(text) as Map)));
  }

  void kill() {
    if (dead) return;
    dead = true;
    room.socks.remove(this);
    _c.close();
    room.peers();
  }

  @override
  Future<void> close() async => kill();
}

class MemLiveStore implements LiveStore {
  Map<String, Object?>? rec;
  Completer<void>? gate;
  int writes = 0;
  int failWrites = 0, failRes = 0; // 앞으로 실패할 횟수
  @override
  Future<Map<String, Object?>?> read() async => rec == null ? null : jsonDecode(jsonEncode(rec)) as Map<String, Object?>;
  @override
  Future<void> write(Map<String, Object?> r) async {
    await gate?.future;
    if (failWrites > 0) {
      failWrites--;
      throw StateError('disk');
    }
    writes++;
    rec = jsonDecode(jsonEncode(r)) as Map<String, Object?>;
  }

  @override
  Future<void> delete() async => rec = null;

  final res = <String, Uint8List>{};
  @override
  Future<void> putRes(String name, Uint8List bytes) async {
    if (failRes > 0) {
      failRes--;
      throw StateError('disk');
    }
    res[name] = bytes;
  }

  @override
  Future<Uint8List?> getRes(String name) async => res[name];
  @override
  Future<void> deleteRes(String name) async => res.remove(name);
}

m.TNode n(String id, [List<m.TNode> c = const []]) => m.TNode(id: id, title: id, children: [...c]);
m.TDoc base() => m.TDoc(documentId: 'd', root: n('R', [n('a', [n('a1')]), n('b'), n('c')]));

class Dev {
  final m.TreeSession t;
  final MemLiveStore store;
  final CloudLive live;
  final notices = <String>[];
  final byes = <String>[];
  final res = <String, Uint8List>{};
  Dev._(this.t, this.store, this.live);

  static Future<Dev> join(FakeRoom room, {MemLiveStore? store, String device = 'iPhone', m.TDoc? doc}) async {
    final t = m.TreeSession(doc ?? m.cloneDoc(room.doc), name: 'x')..selective = true;
    final st = store ?? MemLiveStore();
    late Dev d;
    final live = CloudLive(
      t: t,
      connect: () => room.connect(device),
      store: st,
      resource: (name) => d.res[name],
      upload: (name, b) async => room.res[name] = b,
      fetch: (name) async => d.res[name] = room.res[name]!,
      notice: (msg) => d.notices.add(msg),
      onBye: (r) => d.byes.add(r),
      retry: const [Duration(milliseconds: 5)],
    );
    d = Dev._(t, st, live);
    await live.start();
    await settle();
    return d;
  }

  String title(String id) => t.nodeOf(id)?.title ?? '(없음)';
}

Future<void> settle([int ms = 120]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  test('실시간 기록을 실제 IoStore(앱 저장소)에 쓰고 읽는다 — 백업 파일 이름 규칙에 맞는 키', () async {
    final dir = await Directory.systemTemp.createTemp('live-store');
    addTearDown(() => dir.delete(recursive: true));
    final st = IoStore(() async => dir)..allowWrites();
    final ls = BackupLiveStore(st, '6f1c2a9e-1b2c-4d3e-8f90-123456789abc');
    await ls.write({'client': 'c1', 'next': 3, 'outbox': [{'n': 2, 'ops': []}]});
    final back = await BackupLiveStore(IoStore(() async => dir), '6f1c2a9e-1b2c-4d3e-8f90-123456789abc').read();
    expect(back?['client'], 'c1');
    expect((back?['outbox'] as List).single['n'], 2);
    await ls.delete();
    expect(await ls.read(), isNull);
    for (final ext in ['png', 'jpg']) {
      final bytes = Uint8List.fromList([1, 2, 3, ext.length]);
      final name = m.resourceName(bytes, ext); // 16자 해시
      await ls.putRes(name, bytes);
      expect(await ls.getRes(name), bytes);
      await ls.deleteRes(name);
      expect(await ls.getRes(name), isNull);
    }
    const long = 'resources/0123456789abcdef0123456789abcdef0123456789abcdef01234567.webp'; // 64자 해시
    await ls.putRes(long, Uint8List.fromList([9]));
    expect(await ls.getRes(long), [9]);
  });

  test('기록을 읽지 못하면 닫힘으로 두고 실패를 알린다(호출부가 일반 저장으로)', () async {
    final t = m.TreeSession(base(), name: 'x')..selective = true;
    final cl = CloudLive(t: t, connect: () => throw StateError('no'), store: _Broken(), resource: (_) => null, upload: (_, _) async {}, fetch: (_) async {}, notice: (_) {}, onBye: (_) {});
    await expectLater(cl.start(), throwsA(isA<FileSystemException>()));
    expect(cl.state, LiveState.closed);
    cl.dispose();
  });

  test('두 기기: 다른 토픽은 둘 다, 같은 칸은 서버 순서 나중 것', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room), b = await Dev.join(room, device: '웹');
    expect(a.live.state, LiveState.synced);
    a.t.rename('a', 'A');
    b.t.rename('b', 'B');
    await settle();
    expect([a.title('a'), a.title('b'), b.title('a'), b.title('b')], ['A', 'B', 'A', 'B']);
    a.t.rename('c', '가');
    b.t.rename('c', '나');
    await settle();
    expect(a.title('c'), b.title('c'));
    expect(m.encodeContent(room.doc), m.encodeContent(m.decodeContent(m.encodeContent(room.doc))));
    expect(a.t.dirty, false); // 다 확정되면 저장된 상태
  });

  test('끊김: 계속 편집 → 다시 연결되면 보내고 맞춤', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room);
    room.down = true;
    room.dropAll();
    await settle(20);
    expect(a.live.state, LiveState.offline);
    a.t.rename('a', '오프라인 편집');
    await settle(20);
    expect(a.live.unsent, 1);
    room.down = false;
    await settle();
    expect(a.live.state, LiveState.synced);
    expect(room.doc.byId('a')!.title, '오프라인 편집');
  });

  test('보내고 확인을 못 받은 채 앱 종료 → 기록에서 이어 보내고 서버는 한 번만 적용', () async {
    final room = FakeRoom(base());
    final store = MemLiveStore();
    final a = await Dev.join(room, store: store);
    a.t.rename('a', 'A1');
    await settle();
    // 서버는 받았지만 기록상 아직 pending인 것처럼(결과를 못 받고 종료)
    store.rec!['pending'] = [
      {'n': 1, 'ops': [{'op': 'set', 'id': 'a', 'key': 'title', 'value': 'A1'}]},
    ];
    store.rec!['seq'] = 0;
    a.live.dispose();
    room.dropAll();
    final again = await Dev.join(room, store: store, doc: base());
    expect(again.notices.first, contains('보내지 못한 편집 1개'));
    expect(again.title('a'), 'A1');
    expect(room.seq, 1); // 중복 적용 없음
    expect(again.live.unsent, 0);
  });

  test('기록에 쓰기 전에는 보내지 않는다', () async {
    final room = FakeRoom(base());
    final store = MemLiveStore();
    final a = await Dev.join(room, store: store), b = await Dev.join(room);
    store.gate = Completer<void>();
    a.t.rename('a', 'X');
    b.t.rename('b', 'Y'); // a가 원격 묶음을 받아 보내기를 다시 시도해도
    await settle();
    expect(room.pushes, 1); // b 것만
    store.gate!.complete();
    await settle();
    expect(room.pushes, 2);
    expect(room.doc.byId('a')!.title, 'X');
  });

  test('기록 쓰기가 실패하면 알림은 한 번, 다른 편집이 없어도 다시 써서 보낸다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room);
    a.store.failWrites = 3;
    a.t.toggleFold('a');
    await settle(200);
    expect([room.doc.byId('a')!.folded, a.live.unsent, a.live.state], [true, 0, LiveState.synced]);
    expect(a.notices.where((x) => x.contains('기록을 쓰지 못했습니다')).length, 1);
    a.store.failWrites = 1; // 회복한 뒤 다시 실패하면 다시 알린다
    a.t.rename('b', 'B');
    await settle(200);
    expect(room.doc.byId('b')!.title, 'B');
    expect(a.notices.where((x) => x.contains('기록을 쓰지 못했습니다')).length, 2);
  });

  test('그림 보관이 실패해도 다시 시도해 보낸다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room);
    const name = 'resources/0123456789abcdef.png';
    a.res[name] = Uint8List.fromList([1, 2, 3]);
    a.store.failRes = 2;
    a.t.setNote('a', '![]($name)');
    await settle(200);
    expect([room.res[name], a.live.unsent], [[1, 2, 3], 0]);
  });

  test('쓰기가 계속 실패하는 채 닫으면 재시도도 끝난다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room);
    a.store.failWrites = 1 << 30;
    a.t.rename('b', 'B');
    await settle(100);
    a.live.dispose();
    await settle(20);
    final left = a.store.failWrites;
    await settle(100);
    expect(a.store.failWrites, left);
    expect(room.pushes, 0); // 기록 없이 보내지 않는다
  });

  test('처음부터 다시 받는 중에 거절이 와도 예외 없이 이어진다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room), b = await Dev.join(room);
    final s = room.socks.first;
    s.out({'t': 'ops', 'seq': room.seq + 5, 'client': 'x', 'batch': 1, 'ops': const []}); // 순서가 빠짐 → 다시 받기
    s.out({'t': 'reject', 'batch': 99, 'why': 'invariant'});
    await settle();
    expect(a.notices.where((x) => x.contains('겹쳐')).length, 1);
    a.t.rename('b', 'B');
    b.t.rename('c', 'C');
    await settle();
    expect([a.title('c'), b.title('b'), a.live.state], ['C', 'B', LiveState.synced]);
  });

  test('다른 기기가 지운 토픽에 한 편집은 건너뛰고 알린다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room), b = await Dev.join(room);
    room.dropAll(); // a·b 모두 잠시 끊김
    room.down = true;
    await settle(20);
    a.t.remove('a');
    b.t.rename('a1', '지워질 편집');
    room.down = false;
    await settle(250);
    expect(b.t.nodeOf('a1'), isNull);
    expect([...a.notices, ...b.notices].any((x) => x.contains('반영되지 않았습니다')), true);
    expect(m.encodeContent(a.t.doc), m.encodeContent(b.t.doc));
  });

  test('되돌리기는 내 편집만, 서버에 조건과 함께', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room), b = await Dev.join(room);
    a.t.rename('a', '내 것');
    await settle();
    b.t.rename('b', '원격');
    await settle();
    a.t.undo();
    await settle();
    expect(room.doc.byId('a')!.title, 'a');
    expect(room.doc.byId('b')!.title, '원격');
    b.t.rename('c', 'C');
    await settle();
    a.t.redo();
    await settle();
    expect(b.title('a'), '내 것');
  });

  test('서버가 거절한 묶음은 화면에서 빠지고 알린다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room);
    room.rejectNext = 'doc-too-big';
    a.t.rename('a', '큰 편집');
    await settle();
    expect(a.title('a'), 'a');
    expect(a.notices.last, contains('너무 커서'));
    expect(a.live.unsent, 0);
  });

  test('bye(맵 삭제)는 그대로 알리고 닫힘', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room);
    room.bcast({'t': 'bye', 'reason': 'deleted'});
    await settle(20);
    expect(a.byes, ['deleted']);
    expect(a.live.state, LiveState.closed);
  });

  test('다른 기기 선택은 peers로(내 연결 제외)', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room, device: 'iPhone'), b = await Dev.join(room, device: '웹');
    a.live.selected(['a', 'b']);
    await settle(300);
    expect(b.live.peers.single.device, 'iPhone');
    expect(b.live.peers.single.ids, ['a', 'b']);
    expect(a.live.peers.single.device, '웹');
  });

  test('끊긴 사이 고른 선택도 다시 연결되면 다른 기기에 보인다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room, device: 'Android'), b = await Dev.join(room, device: '웹');
    room.down = true;
    room.socks.where((s) => s.device == 'Android').toList().forEach((s) => s.kill());
    await settle(20);
    a.live.selected(['c']);
    await settle(300);
    room.down = false;
    await settle(300);
    expect(b.live.peers.single.device, 'Android');
    expect(b.live.peers.single.ids, ['c']);
  });

  test('접기·펼치기는 다른 기기에도 바로, 원격 편집 뒤에도 그대로, 새로 연 기기도 접힌 채', () async {
    final room = FakeRoom(base());
    final store = MemLiveStore();
    final a = await Dev.join(room, store: store), b = await Dev.join(room);
    a.t.toggleFold('a');
    await settle();
    expect((room.pushes, room.doc.byId('a')!.folded), (1, true));
    expect(b.t.folded, {'a'});
    expect(store.rec!.containsKey('folds'), false);
    expect(a.t.dirty, false);
    b.t.rename('b', 'B');
    await settle();
    expect(a.t.folded, {'a'});
    final c = await Dev.join(room, doc: base()); // 옛 접힘을 가진 채 연 기기
    expect(c.t.folded, {'a'});
    b.t.toggleFold('a');
    await settle();
    expect([a.t.folded, c.t.folded], [isEmpty, isEmpty]);
    expect(room.pushes, 3); // 받은 접기를 되쏘지 않는다
  });

  test('입력 자리 때문에 둘 다 펼쳐 보이던 가지를 다시 접으면 다른 기기도 접힌다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room), b = await Dev.join(room), c = await Dev.join(room);
    a.t.select('a1');
    b.t.select('a1');
    c.t.toggleFold('a');
    await settle();
    expect([a.t.doc.byId('a')!.folded, a.t.folded, b.t.folded], [true, isEmpty, isEmpty]);
    a.t.select('b');
    b.t.select('b');
    a.t.toggleFold('a');
    await settle();
    expect([a.t.folded, b.t.folded, c.t.folded], [{'a'}, {'a'}, {'a'}]);
    expect(room.pushes, 2);
  });

  test('끊긴 채 접기만 하고 같은 앱에서 다시 연결되면 보낸다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room), b = await Dev.join(room);
    room.down = true;
    room.dropAll();
    a.t.toggleFold('a');
    await settle(20);
    room.down = false;
    await settle(300);
    expect([b.t.folded, a.live.unsent, a.live.state], [{'a'}, 0, LiveState.synced]);
  });

  test('다른 기기가 지운 토픽을 접어도 그 뒤 편집은 이어서 들어간다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room), b = await Dev.join(room);
    b.t.remove('a');
    a.t.toggleFold('a'); // 삭제를 아직 못 받은 채
    a.t.rename('b', 'B');
    await settle();
    expect([room.doc.byId('a'), room.doc.byId('b')!.title, a.live.unsent], [null, 'B', 0]);
    expect(m.encodeContent(a.t.doc), m.encodeContent(room.doc));
  });

  test('끊긴 채 접고 앱 종료 → 다시 열면 이어 보낸다(한 번만)', () async {
    final room = FakeRoom(base());
    final store = MemLiveStore();
    final a = await Dev.join(room, store: store), b = await Dev.join(room);
    room.down = true;
    room.dropAll();
    a.t.toggleFold('a');
    await settle();
    expect([a.t.folded, b.t.folded], [{'a'}, isEmpty]);
    a.live.dispose();
    room.down = false;
    final again = await Dev.join(room, store: store, doc: base());
    await settle();
    expect([again.t.folded, b.t.folded, room.seq, again.live.unsent], [{'a'}, {'a'}, 1, 0]);
  });

  test('기록을 읽는 사이 접고 고친 것도 보낸다', () async {
    final room = FakeRoom(base());
    final t = m.TreeSession(base(), name: 'x')..selective = true;
    final live = CloudLive(t: t, connect: () => room.connect('웹'), store: MemLiveStore(), resource: (_) => null, upload: (_, _) async {}, fetch: (_) async {}, notice: (_) {}, onBye: (_) {});
    final started = live.start();
    t.toggleFold('a');
    t.rename('b', 'B');
    await started;
    await settle();
    expect((room.doc.byId('a')!.folded, room.doc.byId('b')!.title), (true, 'B'));
    live.dispose();
  });

  test('옛 기록의 기기별 접힘(folds)은 무시하고 서버 접힘을 따른다', () async {
    final room = FakeRoom(base());
    final store = MemLiveStore();
    final a = await Dev.join(room, store: store);
    a.t.rename('b', 'B');
    await settle();
    a.live.dispose();
    store.rec!['folds'] = ['a'];
    final again = await Dev.join(room, store: store);
    expect(again.t.folded, isEmpty);
    expect(room.pushes, 1);
  });

  test('접기 → 편집 → 되돌리기: 접힘은 그대로, 백업 복원은 접힘도 간다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room), b = await Dev.join(room);
    a.t.rename('b', 'B');
    a.t.toggleFold('a');
    a.t.undo();
    await settle();
    expect([b.title('b'), b.t.folded], ['b', {'a'}]);
    a.t.replaceAll(base());
    await settle();
    expect(b.t.folded, isEmpty);
  });

  test('그림: 묶음보다 먼저 올리고, 다른 기기는 받아 둔다', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room), b = await Dev.join(room);
    const name = 'resources/0123456789abcdef.png';
    a.res[name] = Uint8List.fromList([1, 2, 3]);
    a.t.setNote('a', '![]($name)');
    await settle();
    expect(room.res[name], [1, 2, 3]);
    expect(room.doc.byId('a')!.note, contains(name));
    expect(b.res[name], [1, 2, 3]);
  });

  test('오프라인에서 넣은 그림: 앱을 다시 켜도 바이트가 기록에 남아 올리고 보낸다, 올린 뒤 보관본은 지운다', () async {
    final room = FakeRoom(base());
    final store = MemLiveStore();
    final a = await Dev.join(room, store: store);
    room.down = true;
    room.dropAll();
    await settle(20);
    final png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 7, 8, 9]);
    final name = m.resourceName(png, 'png'); // 실제 이름 규칙(16자 해시)
    a.res[name] = png;
    a.t.setNote('a', '![]($name)');
    await settle();
    expect(store.res[name], png);
    a.live.dispose(); // 앱 종료 — 화면 세션의 그림은 사라진다
    room.down = false;
    final again = await Dev.join(room, store: store, doc: base());
    await settle(250);
    expect(room.res[name], png);
    expect(room.doc.byId('a')!.note, contains(name));
    expect(store.res, isEmpty);
    expect(again.live.unsent, 0);
  });

  test('그림 바이트가 어디에도 없으면 그 묶음은 버리고 알린다(res-missing 무한 반복 없음)', () async {
    final room = FakeRoom(base());
    final a = await Dev.join(room);
    const name = 'resources/fedcba9876543210fedc.png';
    a.t.setNote('a', '![]($name)'); // 바이트 없는 그림 참조
    await settle(250);
    expect(room.pushes, lessThan(4));
    expect(a.notices.last, contains('그림을 찾지 못해'));
    expect(a.live.unsent, 0);
    expect(a.t.nodeOf('a')!.note, isNot(contains(name)));
    a.t.rename('b', '그 뒤 편집'); // 번호가 맞아 gap에 막히지 않는다
    await settle(250);
    expect(room.doc.byId('b')!.title, '그 뒤 편집');
    expect(a.live.unsent, 0);
  });
}

class _Broken implements LiveStore {
  @override
  Future<Map<String, Object?>?> read() async => throw const FileSystemException('broken');
  @override
  Future<void> write(Map<String, Object?> rec) async {}
  @override
  Future<void> delete() async {}
  @override
  Future<void> putRes(String name, Uint8List bytes) async {}
  @override
  Future<Uint8List?> getRes(String name) async => null;
  @override
  Future<void> deleteRes(String name) async {}
}
