// 범위·확정 경계 회귀(세션): 무변경 확정, 부모 메모를 사이에 둔 범위, 범위 이동 뒤 선택, 한 노드 범위. 기대값·id는 직접 지정한다.
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

const L = '# R\n\n- a\n- b\n- c\n- d\n';
String id(Session s, List<int> path) => s.idAt(path)!;

void main() {
  test('읽은 제목 그대로 확정: 무변경(이력·바이트 불변), CRLF·탭 원문 유지', () {
    final src = crlf('- a  \n\tb\n- [a](url "one\n  two")\n- a<br/>b\n- lazy\nline\n');
    final s = open(src);
    for (final n in [...s.tree.children]) {
      final r = cmd.rename(s, s.idOf(n)!, n.title);
      expect(r, like({'ok': true, 'changed': false}));
    }
    expect(saved(s), src);
    expect(depth(s), [0, 0]);
  });

  test('부모 메모를 사이에 둔 범위: 삭제 한 번·실행 취소 한 번, 복사는 선택 하위 트리만', () {
    const md = '# R\n\n- a\n\n중간 메모\n\n- b\n\n## H\n';
    final s = open(md);
    final r = RangeSel(anchor: id(s, [0]), focus: id(s, [1]));
    expect(cmd.copyRange(s, r), '- a\n\n- b\n');
    expect(cmd.removeRange(s, r).ok, true);
    expect(saved(s), '# R\n\n중간 메모\n\n## H\n');
    expect(depth(s), [1, 0]);
    cmd.undo(s);
    expect(saved(s), md);
  });

  test('범위 이동 뒤 선택: 구독 이벤트·반환값·다시 실행 모두 focus c와 범위 [b, c]', () {
    final s = open(L);
    final b = id(s, [1]), c = id(s, [2]);
    final r = RangeSel(anchor: b, focus: c);
    expect(s.setRange(r), true);
    final seen = <(String?, RangeSel?)>[];
    s.subscribe((e) => seen.add((e.focusId, s.range)));
    final res = cmd.moveRangeUp(s, r);
    expect(res, like({'ok': true, 'focusId': c}));
    expect(seen, [(c, RangeSel(anchor: b, focus: c))]);
    expect([s.selection, s.range], [c, RangeSel(anchor: b, focus: c)]);
    cmd.undo(s); // 명령 전 선택·범위로
    expect([saved(s), s.selection, s.range], [L, c, RangeSel(anchor: b, focus: c)]);
    cmd.redo(s); // 명령 뒤 선택·범위로
    expect([saved(s), s.selection, s.range], ['# R\n\n- b\n- c\n- a\n- d\n', c, RangeSel(anchor: b, focus: c)]);
    expect(seen.map((x) => x.$1), [c, c, c]);
  });

  test('한 노드 범위는 단일 선택: 효과 없는 Shift 방향키·같은 노드 Shift+클릭·anchor까지 축소', () {
    final s = open(L);
    final a = id(s, [0]);
    s.select(a);
    final up = extendRange(s, -1);
    if (up != null) s.setRange(up);
    expect([s.selection, s.range], [a, null]);
    final same = rangeTo(s, a);
    if (same != null) s.setRange(same);
    expect(s.range, isNull);
    s.setRange(extendRange(s, 1)!);
    expect(s.range, RangeSel(anchor: a, focus: id(s, [1])));
    s.setRange(extendRange(s, -1)!);
    expect([s.selection, s.range], [a, null]);
  });
}
