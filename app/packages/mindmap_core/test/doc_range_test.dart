// 형제 범위 선택·범위 명령(이력 1단계)과 여러 줄 제목 명령. 기대값은 문자열을 직접 적는다.
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

const L = '# R\n\n- a\n- b\n- c\n- d\n';
String id(Session s, List<int> path) => s.idAt(path)!;
List<String?> titles(Session s, List<String> ids) => [for (final x in ids) s.nodeOf(x)?.title];
List<String> nodeTitles(List<MNode>? ns) => [for (final n in ns!) n.title];

void main() {
  test('extendRange: Shift+↓ 확장, Shift+↑ 축소, 끝에서는 그대로, 루트면 null', () {
    final s = open(L);
    s.select(id(s, [1]));
    final r1 = extendRange(s, 1)!;
    expect(titles(s, [r1.anchor, r1.focus]), ['b', 'c']);
    expect(s.setRange(r1), true);
    expect(s.selection, r1.focus);
    final r2 = extendRange(s, 1)!;
    expect(nodeTitles(s.rangeNodes(r2)), ['b', 'c', 'd']);
    s.setRange(r2);
    expect(extendRange(s, 1), r2); // 더 갈 형제 없음
    final r3 = extendRange(s, -1)!;
    expect(nodeTitles(s.rangeNodes(r3)), ['b', 'c']);
    s.select(s.idOf(s.tree)!);
    expect(extendRange(s, 1), isNull);
  });

  test('rangeTo(Shift+클릭): 같은 부모면 범위, 다른 부모·루트면 null', () {
    final s = open('# R\n\n- a\n  - a1\n- b\n- c\n');
    s.select(id(s, [0]));
    final r = rangeTo(s, id(s, [2]))!;
    expect(nodeTitles(s.rangeNodes(r)), ['a', 'b', 'c']);
    expect(rangeTo(s, id(s, [0, 0])), isNull);
    expect(rangeTo(s, s.idOf(s.tree)!), isNull);
    expect(s.setRange(RangeSel(anchor: id(s, [0]), focus: id(s, [0, 0]))), false);
    expect(s.range, isNull);
    // 위로 고른 범위(anchor가 아래)도 문서 순서
    s.select(id(s, [2]));
    expect(nodeTitles(s.rangeNodes(rangeTo(s, id(s, [1])))), ['b', 'c']);
  });

  test('removeRange: 한 번에 삭제 → 다음 형제 선택·범위 해제, 실행 취소 1회로 원본 바이트', () {
    final s = open(L);
    s.setRange(RangeSel(anchor: id(s, [1]), focus: id(s, [2])));
    final r = cmd.removeRange(s, s.range!);
    expect(r.ok, true);
    expect(saved(s), '# R\n\n- a\n- d\n');
    expect(s.nodeOf(s.selection)!.title, 'd');
    expect(s.range, isNull);
    expect(depth(s), [1, 0]);
    cmd.undo(s);
    expect(saved(s), L);
    expect(depth(s), [0, 1]);
    cmd.redo(s);
    expect(saved(s), '# R\n\n- a\n- d\n');
    invariants(s);
  });

  test('moveRangeUp·Down: 같은 범위(같은 id) 유지, 실행 취소 1회로 원본 바이트', () {
    final s = open(L);
    final r = RangeSel(anchor: id(s, [1]), focus: id(s, [2]));
    s.setRange(r);
    expect(cmd.moveRangeUp(s, r).ok, true);
    expect(saved(s), '# R\n\n- b\n- c\n- a\n- d\n');
    expect(s.range, r);
    expect(nodeTitles(s.rangeNodes()), ['b', 'c']);
    expect(cmd.moveRangeDown(s, r).ok, true);
    expect(cmd.moveRangeDown(s, r).ok, true);
    expect(saved(s), '# R\n\n- a\n- d\n- b\n- c\n');
    expect(s.range, r);
    cmd.undo(s);
    expect(saved(s), L);
    cmd.undo(s);
    expect(saved(s), '# R\n\n- b\n- c\n- a\n- d\n');
    invariants(s);
  });

  test('indentRange·outdentRange: 범위째 들여/내어쓰기, 같은 id, 실행 취소 1회로 원본 바이트', () {
    final s = open(L);
    final r = RangeSel(anchor: id(s, [1]), focus: id(s, [2]));
    s.setRange(r);
    expect(cmd.indentRange(s, r).ok, true);
    expect(saved(s), '# R\n\n- a\n  - b\n  - c\n- d\n');
    expect(nodeTitles(s.rangeNodes()), ['b', 'c']);
    expect(s.pathOf(r.anchor), [0, 0]);
    expect(cmd.outdentRange(s, r).ok, true);
    expect(saved(s), L);
    expect(s.range, r);
    cmd.undo(s);
    expect(saved(s), '# R\n\n- a\n  - b\n  - c\n- d\n');
    cmd.undo(s);
    expect(saved(s), L);
    expect(depth(s), [0, 2]);
    invariants(s);
  });

  test('copyRange: 범위 원문, 사이에 낀 부모 메모는 빼고 선택 하위 트리만', () {
    final s = open(L);
    expect(cmd.copyRange(s, RangeSel(anchor: id(s, [1]), focus: id(s, [3]))), '- b\n- c\n- d\n');
    final t = open('# R\n\n## A\n\n- a\n\n중간 메모\n\n- b\n');
    expect(cmd.copyRange(t, RangeSel(anchor: id(t, [0, 0]), focus: id(t, [0, 1]))), '- a\n\n- b\n');
    expect(cmd.removeRange(t, RangeSel(anchor: id(t, [0, 0]), focus: id(t, [0, 1]))).ok, true);
    expect(saved(t), '# R\n\n## A\n\n중간 메모\n');
  });

  test('CRLF 세션: 범위 삭제·여러 줄 제목 저장 바이트는 CRLF', () {
    final s = open(crlf(L));
    cmd.removeRange(s, RangeSel(anchor: id(s, [0]), focus: id(s, [1])));
    expect(saved(s), '# R\r\n\r\n- c\r\n- d\r\n');
    cmd.rename(s, id(s, [0]), '첫\n둘');
    expect(saved(s), '# R\r\n\r\n- 첫\\\r\n  둘\r\n- d\r\n');
    cmd.undo(s);
    cmd.undo(s);
    expect(saved(s), crlf(L));
  });

  test('여러 줄 제목 명령: rename·addChild·addSibling이 `\\n` 제목을 받는다, 공백뿐이면 빈 제목 거부', () {
    final s = open('# R\n\n## A\n\n- x\n');
    expect(cmd.rename(s, id(s, [0]), '첫\n둘').ok, true);
    expect(saved(s), '# R\n\n## 첫<br>둘\n\n- x\n');
    expect(cmd.addChild(s, id(s, [0, 0]), '자식\n둘째 줄').ok, true);
    expect(cmd.addSibling(s, id(s, [0, 0]), ' 형제 \n\n 끝 ').ok, true);
    // 안쪽 빈 줄은 연속 줄바꿈으로 보존, 줄 앞뒤 공백은 다듬는다
    expect(saved(s), '# R\n\n## 첫<br>둘\n\n- x\n  - 자식\\\n    둘째 줄\n- 형제\\\n  \\\n  끝\n');
    expect(s.nodeOf(s.selection)!.title, '형제\n\n끝');
    for (final t in ['\n', ' \n\t\n ', '\r\n']) {
      expect(cmd.rename(s, id(s, [0]), t), like({'ok': false, 'reason': 'empty-title'}));
    }
    expect(depth(s), [3, 0]);
    cmd.undo(s);
    cmd.undo(s);
    cmd.undo(s);
    expect(saved(s), '# R\n\n## A\n\n- x\n');
  });
}
