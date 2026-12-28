// 공용 연산 벡터 만들기: OPS_GEN=1 fvm dart test test/ops_vectors_gen_test.dart
// 정답 = 앱 명령(TreeSession) 결과. 원격 시나리오는 Dart applyBatch 결과를 고정해 서버 ops.ts가 같은지 본다.
// 평소 실행에선 아무것도 쓰지 않는다(벡터 검사는 model_ops_test.dart).
import 'dart:convert';
import 'dart:io';

import 'package:mindmap_core/model.dart';
import 'package:mindmap_core/mindmap_core.dart' show RangeSel;
import 'package:test/test.dart';

import 'model_ops_test.dart' show randomCmd, start;
import 'dart:math';

TNode n(String id, [List<TNode> c = const [], Map<String, Object?>? style]) => TNode(id: id, title: id, children: [...c], style: style);

/// R ─ a(a1, a2, a3), b(b1), c — b는 자유 배치 자리 있음
TDoc base() => TDoc(
      documentId: 'd_vec',
      root: n('R', [
        n('a', [n('a1'), n('a2'), n('a3')]),
        n('b', [n('b1')], {'offset': {'dx': 10, 'dy': 0}, 'fill': '#ff0000'}),
        n('c'),
      ]),
    );

Object? j(TDoc d) => jsonDecode(encodeContent(d));

void main() {
  final gen = Platform.environment['OPS_GEN'] == '1';
  test('공용 벡터 만들기', () {
    final out = <Map<String, Object?>>[];
    void cmd(String name, void Function(TreeSession s) f, {void Function(TreeSession s)? setup}) {
      final s = TreeSession(base(), name: 'v');
      setup?.call(s);
      final before = cloneDoc(s.doc);
      f(s);
      final ops = diffDocs(before, s.doc);
      final r = applyBatch(before, ops);
      expect(r, isNotNull, reason: name);
      out.add({'name': name, 'doc': j(before), 'ops': ops, 'expect': j(r!.doc), 'skipped': r.skipped});
    }

    void raw(String name, TDoc doc, List<Op> ops) {
      final r = applyBatch(doc, ops);
      out.add({'name': name, 'doc': j(doc), 'ops': ops, 'expect': r == null ? null : j(r.doc), 'skipped': r?.skipped ?? 0});
    }

    cmd('offset 있는 형제 앞에 추가 — 이웃 자리 유지', (s) => s.addSibling('b', '새', false));
    cmd('offset 있는 노드 moveUp — 자리 유지', (s) => s.moveUp('b'));
    cmd('addParent — 빈 새 노드 ins + 자식 mov', (s) => s.addParent('a2', '새 부모'));
    cmd('addParent 구간', (s) => s.addParent('a1', '묶음', const RangeSel(anchor: 'a1', focus: 'a2')));
    cmd('outdent', (s) => s.outdent('a2'));
    cmd('moveTo 다른 부모 — offset 지움', (s) => s.moveTo('b', 'c', 0));
    cmd('떠 있는 토픽을 같은 부모(루트) 안에서 이동 — float 지움', (s) => s.moveTo('c', 'R', 0), setup: (s) => s.detach('c', 30, 40));
    cmd('moveMany 구간 장식 걸친 이동', (s) => s.moveMany(['a2', 'a3'], 'a', beforeId: 'a1'),
        setup: (s) => s.setRangeDeco('a', 'a1', 'a2', boundary: () => '범위', summary: () => '요약'));
    cmd('붙여넣기 하위 포함', (s) => s.paste('c', [TNode(id: 'p1', title: '붙1', children: [TNode(id: 'p2', title: '붙2')])]));
    cmd('삭제 + 관계선 정리', (s) => s.remove('a'), setup: (s) => s.addRelationship('a1', 'c', '선'));
    cmd('style 마지막 키 지움 → style 없음', (s) {
      s.decorate('b', style: {'fill': null});
      s.setOffset('b', 0, 0);
    });
    cmd('일정·체크·메모·제목', (s) {
      s.setSchedule('a1', '2027-01-02', null);
      s.setChecked('a1', true);
      s.setNote('a1', '메모\n\n- 항목');
      s.rename('a1', '**굵게**');
    });
    cmd('layout 키(null도 값)', (s) => s.setLayout('dir', null));

    // 원격 시나리오(서버 순서에서 다른 기기 묶음 뒤에 내 묶음)
    final gone = applyBatch(base(), [{'op': 'del', 'id': 'a'}])!.doc;
    raw('원격이 지운 토픽에 한 편집은 건너뜀', gone, [
      {'op': 'set', 'id': 'a1', 'key': 'title', 'value': '내 편집'},
      {'op': 'set', 'id': 'c', 'key': 'title', 'value': '살아남음'},
      {'op': 'mov', 'id': 'a2', 'parent': 'c', 'after': null},
    ]);
    raw('원격이 지운 앞 형제 뒤에 넣기 → 맨 뒤', gone, [
      {'op': 'ins', 'parent': 'R', 'after': 'a', 'node': {'id': 'x', 'title': 'x', 'note': '', 'checked': null, 'folded': false, 'children': []}},
    ]);
    raw('자기 하위로 이동은 건너뜀(순환)', base(), [{'op': 'mov', 'id': 'a', 'parent': 'a1', 'after': null}]);
    raw('자기 뒤로 이동은 건너뜀', base(), [{'op': 'mov', 'id': 'a2', 'parent': 'a', 'after': 'a2'}]);
    raw('같은 id ins는 건너뜀', base(), [
      {'op': 'ins', 'parent': 'R', 'after': null, 'node': {'id': 'c', 'title': '중복', 'note': '', 'children': []}},
    ]);
    raw('조건 set 맞음/틀림', base(), [
      {'op': 'set', 'id': 'a', 'key': 'title', 'value': 'A', 'if': 'a'},
      {'op': 'set', 'id': 'b', 'key': 'style.fill', 'value': null, 'if': '#00ff00'},
    ]);
    raw('조건 mov 맞음/틀림(부모만 비교)', base(), [
      {'op': 'mov', 'id': 'a3', 'parent': 'R', 'after': null, 'if': 'a'},
      {'op': 'mov', 'id': 'a1', 'parent': 'R', 'after': null, 'if': 'R'},
    ]);
    raw('조건 비교는 수 값으로(10.0 == 10)', base(), [
      {'op': 'set', 'id': 'b', 'key': 'style.offset', 'value': null, 'if': {'dx': 10.0, 'dy': 0}},
    ]);
    final b = base();
    raw('조건 del 맞음', b, [{'op': 'del', 'id': 'b', 'if': subtreeJson(b.byId('b')!)}]);
    raw('조건 del 틀림(원격이 자식 붙임)', applyBatch(b, [
      {'op': 'ins', 'parent': 'b', 'after': 'b1', 'node': {'id': 'r1', 'title': '원격', 'note': '', 'children': []}},
    ])!.doc, [{'op': 'del', 'id': 'b', 'if': subtreeJson(b.byId('b')!)}]);
    raw('묶음 원자성: 중간 상태에서 구간이 뒤집혀도 끝이 맞으면 유지', applyBatch(base(), [
      {'op': 'put', 'list': 'boundaries', 'item': {'id': 'bd', 'parent': 'a', 'from': 'a1', 'to': 'a2', 'label': '범위'}},
    ])!.doc, [
      {'op': 'mov', 'id': 'a1', 'parent': 'a', 'after': 'a3'},
      {'op': 'mov', 'id': 'a1', 'parent': 'a', 'after': null},
    ]);
    raw('불변식 위반이면 묶음 전체 거절(한 노드에 요약 둘)', base(), [
      {'op': 'set', 'id': 'c', 'key': 'title', 'value': '같이 버려짐'},
      {'op': 'put', 'list': 'summaries', 'item': {'id': 's1', 'parent': 'a', 'label': '하나'}},
      {'op': 'put', 'list': 'summaries', 'item': {'id': 's2', 'parent': 'a', 'label': '둘'}},
    ]);
    raw('ins에 자식이 있으면 형식 오류 → 거절', base(), [
      {'op': 'ins', 'parent': 'R', 'after': null, 'node': {'id': 'x', 'title': 'x', 'note': '', 'children': [{'id': 'y', 'title': 'y', 'note': '', 'children': []}]}},
    ]);
    raw('제목에 CR → 거절', base(), [{'op': 'set', 'id': 'a', 'key': 'title', 'value': 'a\rb'}]);
    raw('모르는 연산 → 거절', base(), [{'op': 'zap'}]);
    final rel = {'id': 'r1', 'from': 'a', 'to': 'c', 'label': 'L'};
    final withRel = applyBatch(base(), [{'op': 'put', 'list': 'relationships', 'item': rel}])!.doc;
    raw('조건 lay·put·drop 맞음/틀림(되돌리기)', withRel, [
      {'op': 'lay', 'key': 'structure', 'value': 'org', 'if': null},
      {'op': 'lay', 'key': 'structure', 'value': 'tree', 'if': 'x'},
      {'op': 'put', 'list': 'relationships', 'item': {...rel, 'label': 'M'}, 'if': rel},
      {'op': 'put', 'list': 'relationships', 'item': {...rel, 'label': 'N'}, 'if': rel},
      {'op': 'drop', 'list': 'relationships', 'id': 'r1', 'if': rel},
      {'op': 'put', 'list': 'relationships', 'item': {'id': 'r2', 'from': 'b', 'to': 'c'}, 'if': null},
      {'op': 'drop', 'list': 'relationships', 'id': 'r2', 'if': {'id': 'r2', 'from': 'b', 'to': 'c'}},
    ]);
    final proto = applyBatch(base(), [{'op': 'set', 'id': 'b', 'key': 'extra.__proto__', 'value': {'v': 1}}])!.doc;
    raw('JS 특수 키: ins 노드·조건 del(하위 JSON)에서도 보존', proto, [
      {'op': 'ins', 'parent': 'c', 'after': null, 'node': {'id': 'x', 'title': 'x', 'note': '', 'children': [], '__proto__': {'k': 1}, 'constructor': 2}},
      {'op': 'del', 'id': 'b', 'if': subtreeJson(proto.byId('b')!)},
    ]);
    raw('JS 특수 키도 보통 JSON 키(__proto__·constructor)', base(), [
      {'op': 'set', 'id': 'a', 'key': 'extra.__proto__', 'value': {'v': 1}},
      {'op': 'set', 'id': 'a', 'key': 'style.constructor', 'value': 'x'},
      {'op': 'set', 'id': 'b', 'key': 'extra.__proto__', 'value': 2, 'if': null},
      {'op': 'set', 'id': 'a', 'key': 'extra.__proto__', 'value': 3, 'if': {'v': 1}},
    ]);

    raw('접기: 접고, 없는 토픽은 건너뜀', base(), [
      {'op': 'set', 'id': 'a', 'key': 'folded', 'value': true},
      {'op': 'set', 'id': '없음', 'key': 'folded', 'value': true},
    ]);
    raw('접기: 펼침, 조건 맞음/틀림', applyBatch(base(), [
      {'op': 'set', 'id': 'a', 'key': 'folded', 'value': true},
      {'op': 'set', 'id': 'b', 'key': 'folded', 'value': true},
    ])!.doc, [
      {'op': 'set', 'id': 'a', 'key': 'folded', 'value': false, 'if': true},
      {'op': 'set', 'id': 'b', 'key': 'folded', 'value': false, 'if': false},
    ]);
    raw('접기 값이 참·거짓이 아니면 거절', base(), [{'op': 'set', 'id': 'a', 'key': 'folded', 'value': null}]);

    // 교차 퍼즈: 두 기기 무작위 묶음을 섞인 순서로(다른 기기 문서에 적용 — 건너뜀·거절 포함)
    final fuzz = <Map<String, Object?>>[];
    for (var seed = 0; seed < 20; seed++) {
      final r = Random(5000 + seed);
      final b0 = cloneDoc(start().doc);
      final x = TreeSession(cloneDoc(b0), name: 'x'), y = TreeSession(cloneDoc(b0), name: 'y');
      final bx = <List<Op>>[], by = <List<Op>>[];
      for (var step = 0; step < 6; step++) {
        for (final (s, o) in [(x, bx), (y, by)]) {
          final before = cloneDoc(s.doc);
          randomCmd(s, r);
          final ops = diffDocs(before, s.doc);
          if (ops.isNotEmpty) o.add(ops);
        }
      }
      var server = b0;
      final order = [...List.filled(bx.length, 0), ...List.filled(by.length, 1)]..shuffle(r);
      var ix = 0, iy = 0;
      for (final w in order) {
        final ops = w == 0 ? bx[ix++] : by[iy++];
        final res = applyBatch(server, ops);
        fuzz.add({'name': 'fuzz $seed-${fuzz.length}', 'doc': j(server), 'ops': ops, 'expect': res == null ? null : j(res.doc), 'skipped': res?.skipped ?? 0});
        if (res != null) server = res.doc;
      }
    }
    expect(fuzz.where((v) => (v['skipped'] as int) > 0), isNotEmpty, reason: '건너뜀이 나오는 경우도 섞여야');

    expect(out.length, greaterThan(20));
    if (!gen) return;
    final dir = Directory('../../../server/test/fixtures/ops')..createSync(recursive: true);
    for (final f in dir.listSync().whereType<File>()) {
      f.deleteSync();
    }
    for (var i = 0; i < out.length; i++) {
      File('${dir.path}/${(i + 1).toString().padLeft(2, '0')}.json').writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(out[i])}\n');
    }
    File('${dir.path}/90-fuzz.json').writeAsStringSync('${jsonEncode(fuzz)}\n');
  });
}
