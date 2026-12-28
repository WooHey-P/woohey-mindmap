// 실시간 연산(ops.dart): 공용 벡터(server/test/fixtures/ops — 서버 ops.ts와 같은 파일),
// 퍼즈 ① 무작위 명령 → diff 묶음 적용 == 명령 결과(접기 제외), ② 두 복제본 동시 편집 → 서버 순서 재적용 → 같은 문서.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:mindmap_core/model.dart';
import 'package:mindmap_core/mindmap_core.dart' show RangeSel;
import 'package:test/test.dart';

TNode n(String t, [List<TNode> c = const []]) => TNode(title: t, children: [...c]);

/// 접기는 이력 밖(diffDocs에 없음) — 비교에서 뺀다
String plain(TDoc d) {
  final c = cloneDoc(d);
  c.root.walk((x) => x.folded = false);
  return encodeContent(c);
}

const _titles = ['가', '나 😀', '**굵게**', '첫 줄\n둘째 줄', ''];

/// 무작위 명령 하나(실패해도 됨 — 실패면 문서 그대로)
void randomCmd(TreeSession s, Random r) {
  final ids = s.doc.nodes.map((x) => x.id).toList()..sort();
  String pick() => ids[r.nextInt(ids.length)];
  String nonRoot() {
    final xs = ids.where((i) => i != s.tree.id).toList();
    return xs.isEmpty ? s.tree.id : xs[r.nextInt(xs.length)];
  }

  RangeSel? range() {
    final a = s.nodeOf(nonRoot())!;
    final sib = a.parent?.children ?? const <TNode>[];
    if (sib.isEmpty) return null;
    return RangeSel(anchor: a.id, focus: sib[r.nextInt(sib.length)].id);
  }

  final t = _titles[r.nextInt(_titles.length)].isEmpty ? 'x' : _titles[r.nextInt(_titles.length)];
  switch (r.nextInt(24)) {
    case 0 || 1:
      s.addChild(pick(), t);
    case 2:
      s.addSibling(nonRoot(), t, r.nextBool());
    case 3:
      s.rename(pick(), t);
    case 4:
      s.setNote(pick(), r.nextBool() ? '메모 ${r.nextInt(9)}' : '');
    case 5:
      s.setChecked(pick(), [null, true, false][r.nextInt(3)]);
    case 6:
      s.setSchedule(pick(), r.nextBool() ? '2027-01-0${1 + r.nextInt(8)}' : null, null);
    case 7:
      s.decorate(pick(), style: {'fill': r.nextBool() ? '#ff0000' : null, 'shape': r.nextBool() ? 'round' : null});
    case 8:
      s.remove(nonRoot());
    case 9:
      final rg = range();
      if (rg != null) s.removeRange(rg);
    case 10:
      s.moveUp(nonRoot(), r.nextBool() ? range() : null);
    case 11:
      s.moveDown(nonRoot(), r.nextBool() ? range() : null);
    case 12:
      s.indent(nonRoot(), r.nextBool() ? range() : null);
    case 13:
      s.outdent(nonRoot(), r.nextBool() ? range() : null);
    case 14:
      s.moveTo(nonRoot(), pick(), r.nextInt(4));
    case 15:
      s.moveMany([nonRoot(), nonRoot(), nonRoot()], pick());
    case 16:
      s.addParent(nonRoot(), t, r.nextBool() ? range() : null);
    case 17:
      s.paste(pick(), [n('붙1', [n('붙2')]), n('붙3')]);
    case 18:
      final rg = range();
      if (rg == null) break;
      final a = s.nodeOf(rg.anchor)!, f = s.nodeOf(rg.focus)!;
      final (x, y) = a.index <= f.index ? (a, f) : (f, a);
      s.setRangeDeco(a.parent!.id, x.id, y.id, boundary: r.nextBool() ? () => '범위' : null, summary: r.nextBool() ? () => '요약' : null);
    case 19:
      s.addRelationship(pick(), pick(), r.nextBool() ? '선' : null);
    case 20:
      if (s.doc.relationships.isNotEmpty) s.removeRelationship(s.doc.relationships[r.nextInt(s.doc.relationships.length)]['id'] as String);
    case 21:
      s.setOffset(nonRoot(), r.nextInt(3) * 10.0, 5);
    case 22:
      r.nextBool() ? s.addFloatingTopic('뜬 $t', 100, 50) : s.detach(nonRoot(), 30, 40);
    case 23:
      s.setLayout(r.nextBool() ? 'kind' : 'dir', r.nextBool() ? 'right' : null);
  }
}

TreeSession start() => TreeSession(TDoc(root: n('R', [n('a', [n('a1'), n('a2'), n('a3')]), n('b', [n('b1')]), n('c')])), name: 'x');

void main() {
  group('공용 벡터', () {
    final dir = Directory('../../../server/test/fixtures/ops');
    final files = dir.existsSync() ? (dir.listSync().whereType<File>().where((f) => f.path.endsWith('.json')).toList()..sort((a, b) => a.path.compareTo(b.path))) : <File>[];
    test('벡터 파일이 있다', () => expect(files, isNotEmpty));
    final vectors = [
      for (final f in files)
        for (final v in switch (jsonDecode(f.readAsStringSync())) { List l => l, final m => [m] }) v as Map<String, Object?>,
    ];
    for (final v in vectors) {
      test(v['name'], () {
        final doc = decodeContent(jsonEncode(v['doc']));
        final r = applyBatch(doc, [for (final o in v['ops'] as List) Map<String, Object?>.from(o as Map)]);
        if (v['expect'] == null) {
          expect(r, isNull, reason: '거절해야 함');
          return;
        }
        expect(r, isNotNull);
        expect(encodeContent(r!.doc), encodeContent(decodeContent(jsonEncode(v['expect']))));
        expect(r.skipped, v['skipped'] ?? 0);
      });
    }
  });

  test('퍼즈 ① 명령 결과 == diff 묶음 적용 결과', () {
    for (var seed = 0; seed < 60; seed++) {
      final r = Random(seed);
      final s = start();
      for (var step = 0; step < 60; step++) {
        final before = cloneDoc(s.doc);
        randomCmd(s, r);
        final ops = diffDocs(before, s.doc);
        final got = applyBatch(before, ops);
        expect(got, isNotNull, reason: 'seed $seed step $step 거절: $ops');
        expect(got!.skipped, 0, reason: 'seed $seed step $step');
        expect(plain(got.doc), plain(s.doc), reason: 'seed $seed step $step ops $ops');
      }
    }
  });

  test('퍼즈 ② 두 복제본 동시 편집 → 서버 순서로 재적용하면 수렴', () {
    for (var seed = 0; seed < 60; seed++) {
      final r = Random(1000 + seed);
      final base = cloneDoc(start().doc);
      final a = TreeSession(cloneDoc(base), name: 'a'), b = TreeSession(cloneDoc(base), name: 'b');
      final ba = <List<Op>>[], bb = <List<Op>>[];
      for (var step = 0; step < 8; step++) {
        for (final (s, out) in [(a, ba), (b, bb)]) {
          final before = cloneDoc(s.doc);
          randomCmd(s, r);
          final ops = diffDocs(before, s.doc);
          if (ops.isNotEmpty) out.add(ops);
        }
      }
      // 서버: 섞인 순서로 도착(각 기기 안 순서는 지킴), 거절된 묶음은 빠진다
      final order = [...List.filled(ba.length, 0), ...List.filled(bb.length, 1)]..shuffle(r);
      var ia = 0, ib = 0;
      var server = cloneDoc(base);
      final log = <List<Op>>[];
      for (final w in order) {
        final ops = w == 0 ? ba[ia++] : bb[ib++];
        final res = applyBatch(server, ops);
        if (res == null) continue;
        server = res.doc;
        log.add(ops);
      }
      // 다른 복제본(같은 시작 + 확정 로그)도 서버와 같은 글자
      var c = cloneDoc(base);
      for (final ops in log) {
        c = applyBatch(c, ops)!.doc;
      }
      expect(encodeContent(c), encodeContent(server), reason: 'seed $seed');
      // 내 편집 중 살아남은 것: a의 마지막 제목들은 b가 같은 토픽을 안 건드렸으면 서버에 있다 — 수렴만 여기서, 의미는 벡터로
    }
  });

  test('서버(room.ts writePackage)가 쓴 패키지를 앱이 읽는다 — deflate·UTF-8 이름·모르는 항목·manifest 키', () {
    final f = File('../../../server/test/fixtures/server-written.whmind');
    final p = decodePackage(f.readAsBytesSync());
    expect(p.doc.root.children.single.title, '가');
    expect(p.doc.root.children.single.checked, true);
    expect(utf8.decode(p.unknownEntries['notes/x.bin']!), 'x');
    expect(p.manifestExtra, {'custom': 1});
  });

  group('실시간 세션(선택적 되돌리기·원격 반영)', () {
    String id(TreeSession s, String t) => s.doc.nodes.firstWhere((x) => x.title == t).id;
    TreeSession live() => start()..selective = true;
    void remote(TreeSession s, List<Op> ops) => s.applyRemote(applyBatch(s.doc, ops)!.doc);

    test('되돌리기는 내 칸만: 원격이 다른 칸을 고쳐도 남는다', () {
      final s = live();
      final a = id(s, 'a'), b = id(s, 'b');
      s.rename(a, '내 것');
      remote(s, [{'op': 'set', 'id': b, 'key': 'title', 'value': '원격'}]);
      expect(s.undo(), true);
      expect(s.nodeOf(a)!.title, 'a');
      expect(s.nodeOf(b)!.title, '원격');
      expect(s.liveOps!.single, {'op': 'set', 'id': a, 'key': 'title', 'value': 'a', 'if': '내 것'});
      expect(s.redo(), true);
      expect(s.nodeOf(a)!.title, '내 것');
    });

    test('원격이 같은 칸을 덮었으면 되돌리지 않는다(건너뜀 수)', () {
      final s = live();
      final a = id(s, 'a');
      s.rename(a, '내 것');
      remote(s, [{'op': 'set', 'id': a, 'key': 'title', 'value': '원격'}]);
      s.undo();
      expect(s.nodeOf(a)!.title, '원격');
      expect(s.liveSkipped, 1);
    });

    test('추가 되돌리기: 원격이 그 아래 자식을 붙였으면 지우지 않는다', () {
      final s = live();
      final c = id(s, 'c');
      final r = s.addChild(c, '새') as dynamic;
      final n = r.focusId as String;
      remote(s, [{'op': 'ins', 'parent': n, 'after': null, 'node': {'id': 'n_r', 'title': '원격 자식', 'note': '', 'children': []}}]);
      s.undo();
      expect(s.nodeOf(n), isNotNull);
      expect(s.nodeOf('n_r'), isNotNull);
    });

    test('삭제 되돌리기는 하위째 되살린다, 이동 되돌리기는 원격이 다시 옮겼으면 건너뜀', () {
      final s = live();
      final a = id(s, 'a'), a1 = id(s, 'a1'), c = id(s, 'c');
      s.remove(a);
      s.undo();
      expect(s.nodeOf(a1)!.parent!.id, a);
      s.moveTo(a1, c, 0);
      remote(s, [{'op': 'mov', 'id': a1, 'parent': s.tree.id, 'after': null}]);
      s.undo();
      expect(s.nodeOf(a1)!.parent!.id, s.tree.id);
    });

    test('원격 반영: 이력·접힘·선택 유지, 선택이 지워지면 가까운 조상', () {
      final s = live();
      final a = id(s, 'a'), a1 = id(s, 'a1'), b = id(s, 'b');
      s.toggleFold(a);
      s.rename(b, 'B');
      s.select(a1);
      final reasons = <TReason>[];
      s.subscribe((c) => reasons.add(c.reason));
      remote(s, [{'op': 'del', 'id': a1}]);
      expect(reasons, [TReason.remote]);
      expect(s.selection, a);
      expect(s.nodeOf(a)!.folded, true);
      expect(s.canUndo, true);
    });

    Op fold(String id, bool v) => {'op': 'set', 'id': id, 'key': 'folded', 'value': v};

    test('foldOps: 접힘이 다른 토픽만, 새 토픽은 빼고', () {
      final s = live();
      final before = cloneDoc(s.doc);
      final a = id(s, 'a');
      s.addChild(id(s, 'c'), '새');
      s.toggleFold(a);
      expect(foldOps(before, s.doc), [fold(a, true)]);
      expect(diffDocs(before, s.doc).any((o) => o['key'] == 'folded'), false);
    });

    test('원격 접기: 내 선택이 그 아래면 내 화면에서만 펼쳐 두고, 선택이 떠난 뒤 다시 접으면 접힌다', () {
      final s = live();
      final a = id(s, 'a'), a1 = id(s, 'a1'), c = id(s, 'c');
      s.select(a1);
      remote(s, [fold(a, true)]);
      expect((s.nodeOf(a)!.folded, s.isFolded(s.nodeOf(a)!), s.selection), (true, false, a1));
      s.select(c);
      remote(s, [fold(a, false)]);
      remote(s, [fold(a, true)]);
      expect(s.isFolded(s.nodeOf(a)!), true);
    });

    test('원격 접기: 남길 토픽(remoteKeep)은 보인다', () {
      final s = live();
      final a = id(s, 'a'), a1 = id(s, 'a1');
      s.select(id(s, 'c'));
      s.remoteKeep = () => [a1];
      remote(s, [fold(a, true)]);
      expect(s.isFolded(s.nodeOf(a)!), false);
    });

    test('읽기 전용 문서는 접히지 않고 알림도 없다', () {
      final s = live()..readOnly = true;
      final a = id(s, 'a');
      var n = 0;
      s.subscribe((_) => n++);
      expect((s.toggleFold(a), s.nodeOf(a)!.folded, n), (false, false, 0));
    });

    test('editRev: 원격 접기만 세지 않는다(rev는 늘 는다)', () {
      final s = live();
      final a = id(s, 'a');
      final (r0, e0) = (s.rev, s.editRev);
      remote(s, [fold(a, true)]);
      expect((s.rev, s.editRev), (r0 + 1, e0));
      remote(s, [fold(a, false), {'op': 'set', 'id': a, 'key': 'title', 'value': 'A'}]);
      expect((s.rev, s.editRev), (r0 + 2, e0 + 1));
      s.toggleFold(a);
      expect((s.rev, s.editRev), (r0 + 3, e0 + 2));
    });

    test('되돌리기는 접기를 건드리지 않고, 지운 접힌 가지는 접힌 채 되살린다', () {
      final s = live();
      final a = id(s, 'a'), b = id(s, 'b');
      s.rename(b, 'B');
      s.toggleFold(a);
      s.undo();
      expect((s.nodeOf(b)!.title, s.nodeOf(a)!.folded), ('b', true));
      s.remove(a);
      s.undo();
      expect(s.nodeOf(a)!.folded, true);
    });

    test('부모 추가 되돌리기: 자식을 빼고 빈 부모도 지운다(조건은 묶음 중간 상태 기준)', () {
      final s = live();
      final a = id(s, 'a');
      final before = encodeContent(s.doc);
      s.addParent(a, 'P');
      expect(s.undo(), true);
      expect(s.liveSkipped, 0);
      expect(encodeContent(s.doc), before);
    });

    test('일부만 되돌린 뒤 다시 실행은 되돌린 칸만(건너뛴 칸을 다시 덮지 않음)', () {
      final s = live();
      final a = id(s, 'a'), b = id(s, 'b');
      s.batch([() => s.rename(a, 'x'), () => s.rename(b, 'y')]);
      remote(s, [{'op': 'set', 'id': b, 'key': 'title', 'value': '원격'}]);
      s.undo(); // a만 되돌림
      expect((s.nodeOf(a)!.title, s.nodeOf(b)!.title), ('a', '원격'));
      remote(s, [{'op': 'set', 'id': b, 'key': 'title', 'value': 'b'}]); // 원격이 b를 처음 값으로
      s.redo();
      expect((s.nodeOf(a)!.title, s.nodeOf(b)!.title), ('x', 'b'));
      expect(s.liveOps!.length, 1);
    });

    test('배치 설정·관계선 되돌리기도 원격이 다시 바꿨으면 건너뜀', () {
      final s = live();
      final a = id(s, 'a'), c = id(s, 'c');
      s.setLayout('structure', 'tree');
      remote(s, [{'op': 'lay', 'key': 'structure', 'value': 'org'}]);
      s.undo();
      expect(s.doc.layout['structure'], 'org');
      expect(s.liveSkipped, 1);
      s.addRelationship(a, c);
      final rel = Map<String, Object?>.from(s.doc.relationships.single);
      remote(s, [{'op': 'put', 'list': 'relationships', 'item': {...rel, 'label': '원격'}}]);
      s.undo();
      expect(s.doc.relationships.single['label'], '원격');
    });

    test('로컬 맵(selective 끔)은 스냅숏 되돌리기 그대로', () {
      final s = start();
      final a = id(s, 'a');
      s.rename(a, 'x');
      s.undo();
      expect(s.liveOps, isNull);
    });
  });

  test('노드 상한을 넘는 묶음은 거절', () {
    final d = TDoc(root: TNode(id: 'R', children: [for (var i = 0; i < maxNodes - 1; i++) TNode(id: 'n$i')]));
    Op ins(String id) => {'op': 'ins', 'parent': 'R', 'after': null, 'node': {'id': id, 'title': '', 'note': '', 'children': []}};
    expect(applyBatch(d, [ins('x')]), isNull);
    expect(applyBatch(d, [{'op': 'del', 'id': 'n0'}, ins('x')]), isNotNull);
  });

  test('조건 연산: 맞으면 적용, 틀리면 건너뜀', () {
    final d = cloneDoc(start().doc);
    final a = d.nodes.firstWhere((x) => x.title == 'a'), a2 = d.nodes.firstWhere((x) => x.title == 'a2');
    var r = applyBatch(d, [
      {'op': 'set', 'id': a.id, 'key': 'title', 'value': 'A', 'if': 'a'},
      {'op': 'set', 'id': a2.id, 'key': 'title', 'value': 'X', 'if': '다른 값'},
    ])!;
    expect(r.skipped, 1);
    expect(r.doc.byId(a.id)!.title, 'A');
    expect(r.doc.byId(a2.id)!.title, 'a2');
    final a1 = d.nodes.firstWhere((x) => x.title == 'a1').id;
    r = applyBatch(d, [
      {'op': 'mov', 'id': a2.id, 'parent': d.root.id, 'after': null, 'if': a.id},
      {'op': 'mov', 'id': a1, 'parent': d.root.id, 'after': null, 'if': d.root.id},
    ])!;
    expect(r.skipped, 1);
    expect(r.doc.root.children.first.id, a2.id);
    final b = d.nodes.firstWhere((x) => x.title == 'b');
    final snap = subtreeJson(b);
    final renamed = applyBatch(d, [{'op': 'set', 'id': b.id, 'key': 'title', 'value': '원격 이름'}])!.doc;
    expect(applyBatch(renamed, [{'op': 'del', 'id': b.id, 'if': snap}])!.skipped, 1); // 원격이 그 노드를 고쳤으면 지우지 않음
    expect(applyBatch(d, [{'op': 'del', 'id': b.id, 'if': snap}])!.doc.byId(b.id), isNull);
    final grown = applyBatch(d, [{'op': 'ins', 'parent': b.id, 'after': null, 'node': {'id': 'n_remote', 'title': '원격 자식', 'note': '', 'children': []}}])!.doc;
    final kept = applyBatch(grown, [{'op': 'del', 'id': b.id, 'if': snap}])!;
    expect(kept.skipped, 1);
    expect(kept.doc.byId('n_remote'), isNotNull);
  });

  test('addParent = 빈 새 노드 ins + 자식 mov, 원격이 그 자식을 고쳐도 둘 다 남음', () {
    final s = start();
    final a1 = s.doc.nodes.firstWhere((x) => x.title == 'a1').id;
    final before = cloneDoc(s.doc);
    s.addParent(a1, '새 부모');
    final ops = diffDocs(before, s.doc);
    expect(ops.map((o) => o['op']).toList(), ['ins', 'mov']);
    final remote = applyBatch(before, [{'op': 'set', 'id': a1, 'key': 'title', 'value': '원격'}])!.doc;
    final merged = applyBatch(remote, ops)!.doc;
    final np = merged.nodes.firstWhere((x) => x.title == '새 부모');
    expect(np.children.single.title, '원격');
  });

  test('떠 있는 토픽 앞 형제를 지워도 뒤 토픽은 옮기지 않는다(자리 유지)', () {
    final s = start();
    s.addFloatingTopic('뜬1', 10, 10);
    s.addFloatingTopic('뜬2', 20, 20);
    final f1 = s.doc.nodes.firstWhere((x) => x.title == '뜬1').id;
    final before = cloneDoc(s.doc);
    s.remove(f1);
    expect(diffDocs(before, s.doc).map((o) => o['op']), ['del']);
  });
}

