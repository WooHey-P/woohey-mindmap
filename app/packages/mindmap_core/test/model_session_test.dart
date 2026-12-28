// 트리 원본 세션: 명령·실행 취소·선택·접힘·dirty·불변식·JSON 왕복, 무작위 명령 fuzz.
import 'dart:convert';
import 'dart:math';

import 'package:mindmap_core/model.dart';
import 'package:mindmap_core/mindmap_core.dart' show RangeSel;
import 'package:mindmap_core/commands.dart' show CmdOk, CmdFail;
import 'package:test/test.dart';

TNode n(String t, [List<TNode> c = const []]) => TNode(title: t, children: [...c]);

/// 루트 R ─ a(a1, a2), b, c
TreeSession make() => TreeSession(TDoc(root: n('R', [n('a', [n('a1'), n('a2')]), n('b'), n('c')])), name: 'x');

String shape(TNode t) => t.children.isEmpty ? t.title : '${t.title}(${t.children.map(shape).join(',')})';

String idOfTitle(TreeSession s, String t) => s.doc.nodes.firstWhere((x) => x.title == t).id;

void main() {
  test('명령 기본: 자식·형제·이름·메모·삭제와 명령 뒤 선택', () {
    final s = make();
    final a = idOfTitle(s, 'a');
    final r1 = s.addChild(a, 'a3') as CmdOk;
    expect(shape(s.tree), 'R(a(a1,a2,a3),b,c)');
    expect(s.selection, r1.focusId);
    s.addSibling(idOfTitle(s, 'b'), 'b2');
    expect(shape(s.tree), 'R(a(a1,a2,a3),b,b2,c)');
    s.addSibling(idOfTitle(s, 'b'), 'b0', false);
    expect(shape(s.tree), 'R(a(a1,a2,a3),b0,b,b2,c)');
    expect(s.rename(a, 'A').ok, true);
    expect(s.setNote(a, '메모\n\n- 목록도 메모 글자\n').ok, true);
    expect(s.nodeOf(a)!.note, '메모\n\n- 목록도 메모 글자'); // Q10: 자식이 생기지 않는다
    // 삭제 뒤 선택: 뒤 형제 → 앞 형제 → 부모
    s.remove(idOfTitle(s, 'b'));
    expect(s.selectedNode.title, 'b2');
    s.remove(idOfTitle(s, 'c'));
    expect(s.selectedNode.title, 'b2');
    s.remove(idOfTitle(s, 'a3'));
    expect(s.selectedNode.title, 'a2');
    expect(s.remove(s.tree.id), isA<CmdFail>());
    expect(s.addChild(a, '  '), isA<CmdFail>());
  });

  test('이동·들여쓰기·내어쓰기·부모 삽입(범위 포함), 경계에서는 변화 없음', () {
    final s = make();
    final b = idOfTitle(s, 'b');
    s.moveUp(b);
    expect(shape(s.tree), 'R(b,a(a1,a2),c)');
    expect((s.moveUp(b) as CmdOk).changed, false);
    s.moveDown(b);
    s.indent(b);
    expect(shape(s.tree), 'R(a(a1,a2,b),c)');
    s.outdent(b);
    expect(shape(s.tree), 'R(a(a1,a2),b,c)');
    expect((s.outdent(b) as CmdOk).changed, false); // 루트의 자식은 그대로
    final r = RangeSel(anchor: b, focus: idOfTitle(s, 'c'));
    s.setRange(r);
    s.indentRange(r);
    expect(shape(s.tree), 'R(a(a1,a2,b,c))');
    expect(s.range, r); // 범위 이동 뒤에도 같은 범위
    s.addParent(b, 'P', r);
    expect(shape(s.tree), 'R(a(a1,a2,P(b,c)))');
    expect(s.selectedNode.title, 'P');
    expect(s.addParent(s.tree.id, 'X'), isA<CmdFail>());
  });

  test('실행 취소·다시 실행: 같은 id, 명령 전·후 선택, undo로 저장 상태면 dirty 해제', () {
    final s = make();
    expect(s.dirty, false);
    final a = idOfTitle(s, 'a');
    s.select(idOfTitle(s, 'a1'));
    s.remove(a);
    expect(s.dirty, true);
    expect(s.nodeOf(a), isNull);
    s.undo();
    expect(s.nodeOf(a)!.title, 'a'); // 되살린 노드 같은 id
    expect(s.selectedNode.title, 'a1'); // 명령 전 선택
    expect(s.dirty, false); // doc_session_test.dart:236-249 계약
    s.redo();
    expect(s.nodeOf(a), isNull);
    final rev = s.rev;
    s.undo();
    expect(s.rev, greaterThan(rev)); // 변경 번호는 되돌리지 않는다
  });

  test('접힘(E1): 사용자 접기는 dirty·이력 밖, 선택 때 펼침은 화면용', () {
    final s = make();
    final a = idOfTitle(s, 'a'), a1 = idOfTitle(s, 'a1');
    s.select(a1);
    s.toggleFold(a);
    expect(s.folded, {a});
    expect(s.selection, a); // 접힌 하위의 선택은 접힌 노드로
    expect(s.dirty, true); // 파일에 저장되는 상태
    expect(s.canUndo, false); // 이력 밖
    s.select(a1); // 숨은 노드 선택 → 화면에서만 펼침
    expect(s.folded, isEmpty);
    expect(s.nodeOf(a)!.folded, true); // 문서는 접힌 그대로
    // 접기 뒤 편집을 실행 취소해도 접힘은 유지
    s.toggleFold(a); // 보이는 상태 → 다시 접기
    s.rename(idOfTitle(s, 'b'), 'B');
    s.undo();
    expect(s.nodeOf(a)!.folded, true);
  });

  test('꾸밈 한 번 = 제목·스타일·경계·요약 함께, 실행 취소 한 단계, 노드 삭제 시 경계·요약도 삭제', () {
    final s = make();
    final a = idOfTitle(s, 'a');
    s.decorate(a, title: '⭐ a', style: {'fill': 'red', 'x-future': 1}, boundary: () => '경계', summary: () => '4~50');
    expect(s.nodeOf(a)!.style, {'fill': 'red'}); // style 인자는 알려진 키만
    expect(s.doc.boundaryOf(a)!['label'], '경계');
    expect(s.doc.summaryOf(a)!['label'], '4~50');
    s.undo();
    expect(s.nodeOf(a)!.title, 'a');
    expect(s.doc.boundaries, isEmpty);
    s.redo();
    s.remove(a);
    expect(s.doc.boundaries, isEmpty);
    expect(s.doc.summaries, isEmpty);
  });

  test('붙여넣기: id 새로, 경계·요약 참조 재매핑, 첫 노드 선택', () {
    final s = make();
    final clip = n('X', [n('x1')]);
    final r = s.paste(idOfTitle(s, 'b'), [clip], boundaries: [{'id': 'b_old', 'node': clip.id, 'label': 'L'}]) as CmdOk;
    final made = s.nodeOf(r.focusId)!;
    expect(made.title, 'X');
    expect(made.id, isNot(clip.id));
    expect(s.doc.boundaryOf(made.id)!['label'], 'L');
  });

  test('JSON 왕복: 모든 수준의 모르는 키 보존, null과 없음 구분, 같은 문서 같은 글자', () {
    final j = {
      'documentId': 'd_1',
      'root': {
        'id': 'n_r', 'title': 'R', 'note': '', 'checked': null, 'folded': false, 'zz': {'b': 1, 'a': null}, //
        'style': {'fill': 'red', 'glow': true},
        'children': [
          {'id': 'n_a', 'title': 'a', 'note': 'm', 'checked': true, 'folded': false, 'children': []},
        ],
      },
      'summaries': [], 'boundaries': [{'id': 'b_1', 'node': 'n_a', 'label': 'L', 'color': 'x'}],
      'relationships': [{'id': 'r_1', 'from': 'n_r', 'to': 'n_a'}], 'floating': [], 'layout': {'kind': 'right'},
      'theme': {'name': 'future'},
    };
    final d = decodeContent(jsonEncode(j));
    final out = jsonDecode(encodeContent(d)) as Map;
    expect(out['theme'], {'name': 'future'});
    expect((out['root'] as Map)['zz'], {'a': null, 'b': 1});
    expect((out['root'] as Map)['style'], {'fill': 'red', 'glow': true});
    expect((out['boundaries'] as List).single['color'], 'x');
    expect((out['relationships'] as List).single['to'], 'n_a');
    expect(encodeContent(decodeContent(encodeContent(d))), encodeContent(d));
  });

  test('불변식: 겹친 id·없는 노드 참조·한 노드 두 경계는 거부', () {
    Map<String, Object?> doc(List<Object?> kids, {List<Object?> boundaries = const []}) => {
          'documentId': 'd',
          'root': {'id': 'n_r', 'title': 'R', 'children': kids},
          'boundaries': boundaries,
        };
    expect(() => decodeContent(jsonEncode(doc([{'id': 'n_r', 'title': 'x'}]))), throwsA(isA<ContentError>()));
    expect(() => decodeContent(jsonEncode(doc([], boundaries: [{'id': 'b', 'node': 'nope'}]))), throwsA(isA<ContentError>()));
    expect(
      () => decodeContent(jsonEncode(doc([{'id': 'n_a', 'title': 'a'}], boundaries: [{'id': 'b1', 'node': 'n_a'}, {'id': 'b2', 'node': 'n_a'}]))),
      throwsA(isA<ContentError>()),
    );
    expect(() => decodeContent('{oops'), throwsA(isA<ContentError>()));
  });

  test('fuzz: 무작위 명령 400단계 — 불변식 유지, 모두 실행 취소하면 처음과 같은 글자, 다시 실행하면 끝과 같음', () {
    for (var seed = 1; seed <= 8; seed++) {
      final rnd = Random(seed);
      final s = make();
      final start = encodeContent(s.doc);
      for (var step = 0; step < 400; step++) {
        final ids = [for (final x in s.doc.nodes) x.id];
        final id = ids[rnd.nextInt(ids.length)];
        switch (rnd.nextInt(10)) {
          case 0:
            s.addChild(id, 't$step');
          case 1:
            s.addSibling(id, 's$step', rnd.nextBool());
          case 2:
            if (s.doc.nodes.length > 3) s.remove(id);
          case 3:
            s.moveUp(id);
          case 4:
            s.moveDown(id);
          case 5:
            s.indent(id);
          case 6:
            s.outdent(id);
          case 7:
            s.addParent(id, 'p$step');
          case 8:
            s.decorate(id, style: {'fill': 'blue'}, boundary: () => rnd.nextBool() ? 'b' : null);
          case 9:
            s.rename(id, 'r$step\n두 줄');
        }
        expect(checkInvariants(s.doc), isNull, reason: 'seed $seed step $step');
      }
      final end = encodeContent(s.doc);
      while (s.undo()) {}
      expect(encodeContent(s.doc), start, reason: 'seed $seed');
      while (s.redo()) {}
      expect(encodeContent(s.doc), end, reason: 'seed $seed');
    }
  });

  test('구조 명령은 저장된 접힘을 바꾸지 않는다 — 접고 저장 → 자식 추가 → 실행 취소하면 깨끗', () {
    final s = make();
    final a = idOfTitle(s, 'a');
    s.toggleFold(a);
    s.markSaved(s.snapshot().content);
    s.addChild(a, 'x');
    expect(s.nodeOf(a)!.folded, true);
    expect(s.folded, isNot(contains(a))); // 새 자식이 보이게 화면에서만 펼침
    s.undo();
    expect(s.dirty, false);
  });

  test('꾸밈 수정이 style·경계의 모르는 키와 경계 id를 지키고, 채우기 끄면 그 키만 빠진다', () {
    final s = make();
    final a = idOfTitle(s, 'a');
    s.nodeOf(a)!.style = {'fill': 'red', 'future': null};
    s.doc.boundaries.add({'id': 'b_x', 'node': a, 'label': 'old', 'future': 7});
    s.decorate(a, style: {'fill': 'blue'}, boundary: () => 'new');
    expect(s.nodeOf(a)!.style, {'future': null, 'fill': 'blue'});
    expect(s.doc.boundaryOf(a), {'id': 'b_x', 'node': a, 'label': 'new', 'future': 7});
    s.decorate(a, style: {});
    expect(s.nodeOf(a)!.style, {'future': null});
  });

  test('직렬화 실패(NaN)는 문서·선택·rev 모두 그대로', () {
    final s = make();
    final a = idOfTitle(s, 'a');
    final fp0 = s.fp, rev0 = s.rev;
    s.select(idOfTitle(s, 'b'));
    expect(s.setImage(a, {'src': 'x', 'w': double.nan}), isA<CmdFail>());
    expect(s.fp, fp0);
    expect(s.rev, rev0);
    expect(s.selectedNode.title, 'b');
    expect(s.canUndo, false);
  });

  test('통째 교체는 읽기 전용이면 거부, 실행 취소로 범위까지 복원', () {
    final s = make();
    final b = idOfTitle(s, 'b'), c = idOfTitle(s, 'c');
    s.setRange(RangeSel(anchor: b, focus: c));
    expect(s.replaceAll(TDoc(root: TNode(title: '새'))), true);
    s.undo();
    expect(s.range, RangeSel(anchor: b, focus: c));
    final ro = TreeSession(TDoc(root: TNode(title: 'R')), name: 'x', readOnly: true);
    expect(ro.replaceAll(TDoc(root: TNode(title: '새'))), false);
  });

  test('깊은 JSON·잘못된 체크 형식은 ContentError', () {
    Object deep = [];
    for (var i = 0; i < 2000; i++) {
      deep = [deep];
    }
    final j = {'documentId': 'd', 'root': {'id': 'r', 'title': 'R', 'future': deep}};
    expect(() => decodeContent(jsonEncode(j)), throwsA(isA<ContentError>()));
    final k = {'documentId': 'd', 'root': {'id': 'r', 'children': [{'id': 'a', 'checked': 'yes'}]}};
    expect(() => decodeContent(jsonEncode(k)), throwsA(isA<ContentError>()));
  });

  test('트리 깊이 512·JSON 컨테이너 깊이 1032 경계', () {
    Map<String, Object?> withJunk(int n) {
      Object junk = [];
      for (var i = 1; i < n; i++) {
        junk = [junk];
      }
      return {'documentId': 'd', 'root': {'id': 'r', 'title': 'R', 'future': junk}}; // 깊이 = 2 + n
    }

    expect(decodeContent(jsonEncode(withJunk(1030))).root.extra.containsKey('future'), true);
    expect(() => decodeContent(jsonEncode(withJunk(1031))), throwsA(isA<ContentError>()));
    Map<String, Object?> chain(int depth) {
      var n = <String, Object?>{'id': 'n$depth'};
      for (var i = depth - 1; i >= 0; i--) {
        n = {'id': 'n$i', 'children': [n]};
      }
      return {'documentId': 'd', 'root': n};
    }

    expect(decodeContent(jsonEncode(chain(512))).nodes.length, 513);
    expect(() => decodeContent(jsonEncode(chain(513))), throwsA(isA<ContentError>()));
  });

  test('들여쓰기가 JSON 깊이 1032를 넘기면 거부(문서 그대로)', () {
    Object junk = [];
    for (var i = 1; i < 1028; i++) {
      junk = [junk];
    }
    // content(1) > root(2) > children(3) > a(4) > future(5…) — a.future 안쪽 1028겹이면 전체 깊이 1032
    final j = {'documentId': 'd', 'root': {'id': 'r', 'children': [{'id': 'p'}, {'id': 'a', 'future': junk}]}};
    final s = TreeSession(decodeContent(jsonEncode(j)), name: 'x');
    final before = encodeContent(s.doc);
    expect(s.indent('a'), isA<CmdFail>());
    expect(encodeContent(s.doc), before);
    Object more = [];
    for (var i = 0; i < 1100; i++) {
      more = [more];
    }
    final deeper = TDoc(root: TNode(title: 'R', extra: {'future': more}));
    expect(s.replaceAll(deeper), false); // 트리는 맞지만 JSON 깊이 초과
    expect(encodeContent(s.doc), before);
  });

  test('형제 구간 요약·범위·관계선·떠 있는 토픽 — 명령·실행 취소·정리·형식 2', () {
    final d = TDoc(root: TNode(title: 'R', children: [TNode(title: 'a'), TNode(title: 'b'), TNode(title: 'c')]));
    final s = TreeSession(d, name: 'x');
    final r = s.doc.root, a = r.children[0].id, b = r.children[1].id, c = r.children[2].id;
    expect(s.setRangeDeco(r.id, a, b, summary: () => '앞 둘', boundary: () => ''), isA<CmdOk>());
    expect(s.doc.needsV2, true);
    expect(s.doc.summaryOf(r.id), isNull); // 자식 전체 요약과 구별
    expect(s.setRangeDeco(r.id, c, a), isA<CmdFail>()); // 순서 거꾸로
    expect(s.addRelationship(a, c, '참고'), isA<CmdOk>());
    expect(s.addRelationship(a, a), isA<CmdFail>());
    expect(s.addFloating('메모 쪽지', 100, -40), isA<CmdOk>());
    final fid = s.doc.floating.single['id'] as String;
    expect(s.updateFloating(fid, x: 120), isA<CmdOk>());
    expect(s.doc.floating.single['x'], 120);
    // 패키지: 형식 2, 다시 읽으면 그대로
    final p = decodePackage(encodePackage(Package(s.doc, const {})));
    expect(p.doc.summaries.single['from'], a);
    expect(p.doc.relationships.single['label'], '참고');
    expect(p.doc.floating.single['title'], '메모 쪽지');
    // b를 지우면 a..b 구간이 맞지 않게 되어 정리, c를 지우면 관계선도 정리
    expect(s.remove(b), isA<CmdOk>());
    expect(s.doc.summaries, isEmpty);
    expect(s.doc.boundaries, isEmpty);
    expect(s.remove(c), isA<CmdOk>());
    expect(s.doc.relationships, isEmpty);
    expect(s.doc.needsV2, false);
    s.undo();
    s.undo();
    expect(s.doc.summaries.single['label'], '앞 둘');
    expect(s.doc.relationships.single['to'], c);
  });

  test('구간 장식 불변식: 관계선 끝·떠 있는 토픽 형식·같은 구간 중복은 ContentError', () {
    Map<String, Object?> base(Map<String, Object?> more) => {'documentId': 'd', 'root': {'id': 'r', 'children': [{'id': 'a'}, {'id': 'b'}]}, ...more};
    for (final bad in [
      {'relationships': [{'id': 'x', 'from': 'a', 'to': 'zz'}]},
      {'relationships': [{'id': 'x', 'from': 'a', 'to': 'b', 'label': 3}]},
      {'floating': [{'id': 'f', 'title': 't', 'x': 'left', 'y': 0}]},
      {'summaries': [{'id': 's1', 'parent': 'r', 'from': 'a', 'to': 'b'}, {'id': 's2', 'parent': 'r', 'from': 'a', 'to': 'b'}]},
      {'boundaries': [{'id': 'b1', 'parent': 'r', 'from': 'b', 'to': 'a'}]},
    ]) {
      expect(() => decodeContent(jsonEncode(base(bad))), throwsA(isA<ContentError>()), reason: '$bad');
    }
  });

  test('경계·요약 label이 글자가 아니면 ContentError', () {
    final j = {'documentId': 'd', 'root': {'id': 'r'}, 'boundaries': [{'id': 'b', 'node': 'r', 'label': 7}]};
    expect(() => decodeContent(jsonEncode(j)), throwsA(isA<ContentError>()));
    final k = {'documentId': 'd', 'root': {'id': 'r'}, 'summaries': [{'id': 's', 'parent': 'r', 'label': []}]};
    expect(() => decodeContent(jsonEncode(k)), throwsA(isA<ContentError>()));
  });

  test('fuzz: 접기를 섞어도 불변식·전부 실행 취소 = 처음(접힘은 이력 밖이라 비교에서 뺀다)', () {
    String noFold(TDoc d) => encodeContent(d).replaceAll('"folded":true', '"folded":false');
    for (var seed = 1; seed <= 4; seed++) {
      final rnd = Random(seed);
      final s = make();
      final start = noFold(s.doc);
      for (var step = 0; step < 300; step++) {
        final ids = [for (final x in s.doc.nodes) x.id];
        final id = ids[rnd.nextInt(ids.length)];
        switch (rnd.nextInt(6)) {
          case 0:
            s.addChild(id, 't$step');
          case 1:
            s.toggleFold(id);
          case 2:
            if (s.doc.nodes.length > 3) s.remove(id);
          case 3:
            s.indent(id);
          case 4:
            s.undo();
          case 5:
            s.redo();
        }
        expect(checkInvariants(s.doc), isNull);
      }
      while (s.undo()) {}
      expect(noFold(s.doc), start, reason: 'seed $seed');
    }
  });

  test('moveTo(끌어 옮기기): 다른 부모의 n번째로, 같은 자리는 바뀐 것 없음, 자기·하위 아래·루트는 거부, 실행 취소 한 번', () {
    final s = make();
    final a = idOfTitle(s, 'a'), a1 = idOfTitle(s, 'a1'), c = idOfTitle(s, 'c');
    expect(s.moveTo(c, a, 1).ok, true);
    expect(shape(s.tree), 'R(a(a1,c,a2),b)');
    expect(s.selection, c);
    expect((s.moveTo(c, a, 1) as CmdOk).changed, false);
    expect(s.moveTo(a, a1, 0), isA<CmdFail>()); // 하위 아래
    expect(s.moveTo(a, a, 0), isA<CmdFail>()); // 자기 아래
    expect(s.moveTo(s.tree.id, a, 0), isA<CmdFail>()); // 루트
    expect(s.moveTo(a1, s.tree.id, 99).ok, true); // 넘치면 끝
    expect(shape(s.tree), 'R(a(c,a2),b,a1)');
    s.undo();
    s.undo();
    expect(shape(s.tree), 'R(a(a1,a2),b,c)');
  });

  test('removeMany·moveMany(상자 선택): 조상과 함께 고른 하위는 빼고 문서 순서로, 한 번 = 실행 취소 한 단계, 루트·자기 하위 거부', () {
    final s = make();
    final a = idOfTitle(s, 'a'), a1 = idOfTitle(s, 'a1'), a2 = idOfTitle(s, 'a2'), b = idOfTitle(s, 'b'), c = idOfTitle(s, 'c');
    expect(s.moveMany([c, a1], b).ok, true); // a1(먼저 나옴), c 순서로 b 아래 끝
    expect(shape(s.tree), 'R(a(a2),b(a1,c))');
    expect(s.selection, a1);
    s.undo();
    expect(shape(s.tree), 'R(a(a1,a2),b,c)');
    expect(s.moveMany([b, c], a, beforeId: a2).ok, true);
    expect(shape(s.tree), 'R(a(a1,b,c,a2))');
    s.undo();
    expect(s.moveMany([a, a1], a1), isA<CmdFail>()); // 자기 하위 아래
    expect(s.moveMany([b], s.tree.id, afterId: c).ok, true);
    expect(shape(s.tree), 'R(a(a1,a2),c,b)');
    s.undo();
    expect(s.removeMany([a, a1, c]).ok, true); // a1은 a와 함께
    expect(shape(s.tree), 'R(b)');
    expect(s.selection, b);
    s.undo();
    expect(shape(s.tree), 'R(a(a1,a2),b,c)');
    expect(s.removeMany([s.tree.id]), isA<CmdFail>());
  });

  test('떠 있는 토픽 = 루트의 자식 + style.float: 옛 floating 목록은 열 때 노드로(저장 안 됨 아님), 추가·자리 옮기기·자식 붙이기, 끌어 다른 부모로 가면 보통 토픽', () {
    final d = TDoc(root: n('R', [n('a')]), floating: [
      {'id': 'f_old', 'title': '쪽지', 'x': 10, 'y': -5},
    ]);
    final s = TreeSession(d, name: 'x');
    expect(s.dirty, false);
    expect(s.doc.floating, isEmpty);
    final old = s.nodeOf('f_old')!;
    expect(old.parent, s.tree);
    expect(floatPos(old), (x: 10.0, y: -5.0));
    final r = s.addFloatingTopic('새 쪽지', 100, 50) as CmdOk;
    final f = s.nodeOf(r.focusId)!;
    expect(floatPos(f), (x: 100.0, y: 50.0));
    expect(s.addChild(f.id, '자식').ok, true); // 다른 토픽처럼 자식
    expect(s.setFloatPos(f.id, 120, 60).ok, true);
    expect(floatPos(s.nodeOf(f.id)!), (x: 120.0, y: 60.0));
    expect(s.setFloatPos(idOfTitle(s, 'a'), 1, 1), isA<CmdFail>()); // 보통 토픽은 자리 없음
    expect(s.moveTo(f.id, idOfTitle(s, 'a'), 0).ok, true); // 다른 부모 아래로 = 보통 토픽
    expect(floatPos(s.nodeOf(f.id)!), isNull);
    expect(s.nodeOf(f.id)!.style?['float'], isNull);
    s.undo();
    expect(floatPos(s.nodeOf(f.id)!), (x: 120.0, y: 60.0));
  });

  test('떠 있는 토픽: 옛 목록 id가 노드와 겹치면 새 id로(버리지 않음), 모르는 키는 extra.floating으로 저장 왕복, 들여·내어쓰기로 부모가 바뀌면 자리를 버린다', () {
    final d = TDoc(root: n('R', [TNode(id: 'a', title: 'a')]), floating: [
      {'id': 'a', 'title': '겹침', 'x': 1, 'y': 2, 'color': 'red'},
    ]);
    final s = TreeSession(d, name: 'x');
    final f = s.tree.children.firstWhere((c) => c.title == '겹침');
    expect(f.id, isNot('a'));
    expect(f.extra['floating'], {'color': 'red'});
    final again = decodeContent(encodeContent(s.doc));
    expect(again.root.children.firstWhere((c) => c.title == '겹침').extra['floating'], {'color': 'red'});
    // [a, F] → F를 a 밑으로 들여쓰기 → 다시 내어쓰기: 보통 토픽(옛 자리 없음)
    expect(s.indent(f.id).ok, true);
    expect(floatPos(s.nodeOf(f.id)!), isNull);
    expect(s.outdent(f.id).ok, true);
    expect(s.nodeOf(f.id)!.parent, s.tree);
    expect(floatPos(s.nodeOf(f.id)!), isNull);
    s.undo();
    s.undo();
    expect(floatPos(s.nodeOf(f.id)!), (x: 1.0, y: 2.0));
  });

  test('떼어서 띄우기·맵에 붙이기·끌어 붙이기: detach는 하위째 루트로 + 자리, attach는 자리만 버림, moveTo는 루트에 붙여도 보통 토픽, 실행 취소 한 번씩', () {
    final s = make();
    final a1 = idOfTitle(s, 'a1'), b = idOfTitle(s, 'b');
    expect(s.detach(a1, 50, 60).ok, true);
    expect(shape(s.tree), 'R(a(a2),b,c,a1)');
    expect(floatPos(s.nodeOf(a1)!), (x: 50.0, y: 60.0));
    expect(s.attach(a1).ok, true);
    expect(floatPos(s.nodeOf(a1)!), isNull);
    s.undo();
    expect(floatPos(s.nodeOf(a1)!), (x: 50.0, y: 60.0));
    expect(s.moveTo(a1, b, 0).ok, true); // 떠 있는 토픽을 b에 붙이기
    expect(shape(s.tree), 'R(a(a2),b(a1),c)');
    expect(floatPos(s.nodeOf(a1)!), isNull);
    s.undo();
    expect(s.moveTo(a1, s.tree.id, 0).ok, true); // 루트에 붙여도 보통 토픽
    expect(floatPos(s.nodeOf(a1)!), isNull);
    expect(s.detach(s.tree.id, 0, 0), isA<CmdFail>());
  });

  test('루트의 마지막 자식인 떠 있는 토픽을 루트 끝에 붙이면(순서 그대로) 자리만 버려도 바뀐 것 — 실행 취소 한 번', () {
    final s = TreeSession(TDoc(root: n('R', [n('a'), TNode(id: 'f', title: 'F', style: {'float': {'x': 1, 'y': 2}})])), name: 'x');
    final r = s.moveTo('f', s.tree.id, 1 << 30) as CmdOk;
    expect(r.changed, true);
    expect(floatPos(s.nodeOf('f')!), isNull);
    expect(s.dirty, true);
    s.undo();
    expect(floatPos(s.nodeOf('f')!), (x: 1.0, y: 2.0));
  });

  // ---------- 자유 배치 자리 ----------
  TNode o(String id, String t, double dx, double dy, [List<TNode> c = const []]) => TNode(id: id, title: t, style: {'offset': {'dx': dx, 'dy': dy}, 'fill': 'red'}, children: [...c]);

  test('setOffset: 저장(0,0이면 지움·다른 style 키 보존)·같은 값은 단계 없음·루트·떠 있는 토픽·잘못된 수는 거부, clearOffsets 한 단계', () {
    final s = TreeSession(TDoc(root: n('R', [TNode(id: 'a', title: 'a', children: [TNode(id: 'a1', title: 'a1')]), TNode(id: 'f', title: 'F', style: {'float': {'x': 1, 'y': 2}})])), name: 'x');
    expect((s.setOffset('a', 10, -5) as CmdOk).changed, true);
    expect(nodeOffset(s.nodeOf('a')!), (dx: 10.0, dy: -5.0));
    expect((s.setOffset('a', 10, -5) as CmdOk).changed, false);
    expect(s.setOffset(s.tree.id, 1, 1), isA<CmdFail>());
    expect(s.setOffset('f', 1, 1), isA<CmdFail>());
    expect(s.setOffset('a', double.nan, 1), isA<CmdFail>());
    s.setOffset('a1', 3, 4);
    expect((s.clearOffsets() as CmdOk).changed, true);
    expect([nodeOffset(s.nodeOf('a')!), nodeOffset(s.nodeOf('a1')!)], [null, null]);
    s.undo();
    expect(nodeOffset(s.nodeOf('a1')!), (dx: 3.0, dy: 4.0));
    expect((s.setOffset('a1', 0, 0) as CmdOk).changed, true);
    expect(s.nodeOf('a1')!.style, isNull);
  });

  test('setOffsets: 여러 노드 한 단계(실행 취소 한 번에 모두), 같은 값은 단계 없음, 하나라도 못 받으면(루트·떠 있는 토픽·잘못된 수) 전체 거부', () {
    final s = TreeSession(TDoc(root: n('R', [TNode(id: 'a', title: 'a', children: [TNode(id: 'a1', title: 'a1')]), TNode(id: 'b', title: 'b'), TNode(id: 'f', title: 'F', style: {'float': {'x': 1, 'y': 2}})])), name: 'x');
    expect((s.setOffsets({'a': (dx: 10.0, dy: 0.0), 'b': (dx: 10.0, dy: 0.0)}) as CmdOk).changed, true);
    expect([nodeOffset(s.nodeOf('a')!), nodeOffset(s.nodeOf('b')!)], [(dx: 10.0, dy: 0.0), (dx: 10.0, dy: 0.0)]);
    expect((s.setOffsets({'a': (dx: 10.0, dy: 0.0), 'b': (dx: 10.0, dy: 0.0)}) as CmdOk).changed, false);
    expect(s.setOffsets({'a': (dx: 1.0, dy: 1.0), 'f': (dx: 1.0, dy: 1.0)}), isA<CmdFail>());
    expect(s.setOffsets({'a': (dx: 1.0, dy: 1.0), s.tree.id: (dx: 1.0, dy: 1.0)}), isA<CmdFail>());
    expect(s.setOffsets({'a': (dx: double.infinity, dy: 1.0)}), isA<CmdFail>());
    expect(nodeOffset(s.nodeOf('a')!), (dx: 10.0, dy: 0.0)); // 거부되면 아무것도 안 바뀜
    s.undo();
    expect([nodeOffset(s.nodeOf('a')!), nodeOffset(s.nodeOf('b')!)], [null, null]);
  });

  test('부모가 바뀌면 그 노드의 자유 배치 자리를 버린다 — 같은 자리 끌어 놓기도 바뀐 것, 하위의 자기 자리는 유지, 순서만 바꾸면 유지', () {
    TreeSession mk() => TreeSession(TDoc(root: n('R', [o('a', 'a', 5, 5, [o('a1', 'a1', 1, 1)]), TNode(id: 'b', title: 'b'), TNode(id: 'c', title: 'c')])), name: 'x');
    // 같은 부모 같은 자리 moveTo
    var s = mk();
    expect((s.moveTo('a', s.tree.id, 0) as CmdOk).changed, true);
    expect(nodeOffset(s.nodeOf('a')!), isNull);
    expect(s.nodeOf('a')!.style, {'fill': 'red'});
    expect(nodeOffset(s.nodeOf('a1')!), (dx: 1.0, dy: 1.0));
    s.undo();
    expect(nodeOffset(s.nodeOf('a')!), (dx: 5.0, dy: 5.0));
    // moveMany·indent·outdent·addParent·detach·paste
    s = mk();
    s.moveMany(['a'], 'b');
    expect(nodeOffset(s.nodeOf('a')!), isNull);
    s = TreeSession(TDoc(root: n('R', [TNode(id: 'x', title: 'x'), o('b', 'b', 3, 3)])), name: 'x');
    s.indent('b');
    expect([s.nodeOf('b')!.parent!.id, nodeOffset(s.nodeOf('b')!)], ['x', null]);
    s.setOffset('b', 4, 4);
    s.outdent('b');
    expect([s.nodeOf('b')!.parent!.id, nodeOffset(s.nodeOf('b')!)], [s.tree.id, null]);
    s = mk();
    s.addParent('a', '새 부모');
    expect(nodeOffset(s.nodeOf('a')!), isNull);
    s = mk();
    s.detach('a', 10, 10);
    expect(s.nodeOf('a')!.style?['offset'], isNull);
    s = mk();
    s.paste('b', [o('p', 'p', 7, 7, [o('p1', 'p1', 2, 2)])]);
    final pasted = s.nodeOf('b')!.children.single;
    expect([nodeOffset(pasted), nodeOffset(pasted.children.single)], [null, (dx: 2.0, dy: 2.0)]);
    // 순서만(같은 부모) moveDown: 유지
    s = mk();
    s.moveDown('a');
    expect(nodeOffset(s.nodeOf('a')!), (dx: 5.0, dy: 5.0));
  });

  test('clearOffsetsUnder: 고른 가지와 하위(접힌 하위·떠 있는 하위 포함)만, 다른 style·떠 있는 자리 보존, 범위 유지, 없으면 바뀐 것 없음', () {
    final s = TreeSession(TDoc(root: n('R', [
      o('a', 'a', 5, 5, [o('a1', 'a1', 1, 1)]),
      o('b', 'b', 2, 2),
      TNode(id: 'f', title: 'F', style: {'float': {'x': 1, 'y': 2}}, children: [o('f1', 'f1', 3, 3)]),
    ])), name: 'x');
    s.nodeOf('a')!.folded = true;
    final r = s.clearOffsetsUnder(['a', 'missing']) as CmdOk;
    expect(r.changed, true);
    expect([nodeOffset(s.nodeOf('a')!), nodeOffset(s.nodeOf('a1')!), nodeOffset(s.nodeOf('b')!)], [null, null, (dx: 2.0, dy: 2.0)]);
    expect(s.nodeOf('a')!.style, {'fill': 'red'});
    expect((s.clearOffsetsUnder(['a']) as CmdOk).changed, false);
    s.clearOffsetsUnder(['f']);
    expect([floatPos(s.nodeOf('f')!), nodeOffset(s.nodeOf('f1')!)], [(x: 1.0, y: 2.0), null]);
    s.undo();
    expect(nodeOffset(s.nodeOf('f1')!), (dx: 3.0, dy: 3.0));
    s.clearOffsetsUnder([s.tree.id]);
    expect(s.doc.nodes.any((x) => nodeOffset(x) != null), false);
  });

  test('clearOffsetsUnder는 형제 범위를 유지(바뀜·바뀐 것 없음·실행 취소·다시)', () {
    final s = TreeSession(TDoc(root: n('R', [o('a', 'a', 5, 5), o('b', 'b', 2, 2), TNode(id: 'c', title: 'c')])), name: 'x');
    s.select('a');
    s.setRange(RangeSel(anchor: 'a', focus: 'b'));
    expect((s.clearOffsetsUnder(['a', 'b']) as CmdOk).changed, true);
    expect([s.range?.anchor, s.range?.focus], ['a', 'b']);
    expect((s.clearOffsetsUnder(['a']) as CmdOk).changed, false);
    expect([s.range?.anchor, s.range?.focus], ['a', 'b']);
    s.undo();
    expect(nodeOffset(s.nodeOf('a')!), (dx: 5.0, dy: 5.0));
    s.redo();
    expect(nodeOffset(s.nodeOf('a')!), isNull);
  });

  test('batch: 알림은 끝에 한 번(성공·실패 모두), 바뀐 게 없으면 없음', () {
    final s = make();
    final a = idOfTitle(s, 'a'), b = idOfTitle(s, 'b');
    final got = <TReason>[];
    s.subscribe((c) => got.add(c.reason));
    s.batch([() => s.setChecked(a, false), () => s.setChecked(b, false)]);
    expect(got, [TReason.cmd]);
    got.clear();
    s.batch([() => s.setChecked(a, true), () => s.setSchedule(b, '2026-12-31', '2026-12-01')]);
    expect(got, [TReason.cmd]); // 되돌렸어도 문서 객체가 바뀌었으니 한 번
    got.clear();
    s.batch([() => s.setSchedule(b, '2026-12-31', '2026-12-01')]);
    expect(got, isEmpty);
  });

  test('batch: 선택은 고르던 토픽 그대로 — 실행 취소·다시 실행 뒤에도', () {
    final s = make();
    final a = idOfTitle(s, 'a'), b = idOfTitle(s, 'b');
    s.select(a);
    final r = s.batch([() => s.setChecked(a, false), () => s.setChecked(b, false)]);
    expect([s.selection, (r as CmdOk).focusId], [a, a]);
    s.undo();
    expect(s.selection, a);
    s.redo();
    expect(s.selection, a);
  });

  test('batch: 여러 명령 = 실행 취소 한 단계, 하나라도 실패하면 모두 되돌리고 그 실패, 바뀐 게 없으면 이력 없음', () {
    final s = make();
    final a = idOfTitle(s, 'a'), b = idOfTitle(s, 'b');
    expect(s.batch([() => s.setChecked(a, false), () => s.setChecked(b, false)]).ok, true);
    expect([s.nodeOf(a)!.checked, s.nodeOf(b)!.checked], [false, false]);
    expect(s.undo(), true);
    expect([s.nodeOf(a)!.checked, s.nodeOf(b)!.checked], [null, null]); // 한 번에
    expect(s.redo(), true);
    expect([s.nodeOf(a)!.checked, s.nodeOf(b)!.checked], [false, false]);
    s.undo();
    final r = s.batch([() => s.setChecked(a, true), () => s.setSchedule(b, '2026-12-31', '2026-12-01')]);
    expect(r, isA<CmdFail>());
    expect(s.nodeOf(a)!.checked, null); // 앞 명령도 되돌림
    expect(s.canRedo, true); // 실패한 batch는 이력을 바꾸지 않는다(앞의 다시 실행도 그대로)
    final r2 = s.batch([() => s.setChecked(a, null)]);
    expect([r2.ok, (r2 as CmdOk).changed], [true, false]);
    expect(checkInvariants(s.doc), isNull);
  });

  test('일정(날짜만): 시작·종료 하나만도, 거꾸로·없는 날짜는 거부, 다른 스타일 보존, 지우면 style도 비움, 실행 취소, JSON 왕복', () {
    final s = make();
    final a = idOfTitle(s, 'a'), b = idOfTitle(s, 'b');
    expect(s.setSchedule(a, '2026-12-20', '2026-12-31').ok, true);
    expect(scheduleOf(s.nodeOf(a)!), (start: '2026-12-20', end: '2026-12-31'));
    expect(s.setSchedule(b, null, '2027-01-05').ok, true); // 마감만
    expect(scheduleOf(s.nodeOf(b)!), (start: null, end: '2027-01-05'));
    expect(s.setSchedule(a, '2026-12-31', '2026-12-20'), isA<CmdFail>());
    expect(s.setSchedule(a, '2026-02-30', null), isA<CmdFail>());
    expect(s.setSchedule(a, '26-12-01', null), isA<CmdFail>());
    s.nodeOf(a)!.style = {...?s.nodeOf(a)!.style, 'fill': 'red'};
    expect(s.setSchedule(a, null, null).ok, true);
    expect(s.nodeOf(a)!.style, {'fill': 'red'});
    expect(s.setSchedule(b, null, null).ok, true);
    expect(s.nodeOf(b)!.style, isNull);
    s.undo();
    expect(scheduleOf(s.nodeOf(b)!)?.end, '2027-01-05');
    final back = cloneDoc(s.doc); // encodeContent → decodeContent
    expect(scheduleOf(back.nodes.firstWhere((x) => x.id == b))?.end, '2027-01-05');
    expect(checkInvariants(s.doc), isNull);
    expect(scheduleOf(TNode(title: 'x', style: {'schedule': {'start': 'bad'}})), isNull); // 손상 값은 없는 것으로(보존만)
  });
}
