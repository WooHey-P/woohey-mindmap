import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/map/layout.dart';

LNode n(String id, [List<LNode> c = const []]) => LNode(id, const Size(80, 24), c);

void main() {
  // r ─ a(a1, a2), b(b1), c
  final tree = n('r', [n('a', [n('a1'), n('a2')]), n('b', [n('b1')]), n('c')]);

  test('오른쪽 트리: 모두 오른쪽, 자식은 부모 오른쪽, 형제는 위→아래, 겹침 없음', () {
    final m = layoutMap(tree, side: false);
    final r = m.nodes['r']!.rect, a = m.nodes['a']!.rect, b = m.nodes['b']!.rect, a1 = m.nodes['a1']!.rect, a2 = m.nodes['a2']!.rect;
    expect(m.nodes.values.every((p) => !p.left), true);
    expect(a.left, r.right + mainGapX);
    expect(a1.left, a.right + gapX);
    expect(a.top < b.top && a1.top < a2.top, true);
    final rects = m.nodes.values.map((p) => p.rect).toList();
    for (var i = 0; i < rects.length; i++) {
      for (var j = i + 1; j < rects.length; j++) {
        expect(rects[i].overlaps(rects[j]), false, reason: '$i $j');
      }
    }
    expect((a.center.dy - (a1.center.dy + a2.center.dy) / 2).abs() < 1e-9, true); // 부모는 자식 묶음 가운데
  });

  test('양쪽 방사형 쪽 배정: 새 주가지는 적은 쪽(같으면 왼쪽), 이전 쪽 승계, 임시 노드는 넘기지 않음', () {
    final s1 = assignSides(['a', 'b', 'c'], {});
    expect(s1.all, {'a': true, 'b': false, 'c': true});
    final s2 = assignSides(['x', 'a', 'b', 'c'], s1.keep, transient: {'x'});
    expect(s2.all['x'], false); // 왼 2 · 오 1 → 오른쪽
    expect(s2.keep.containsKey('x'), false);
    final m = layoutMap(tree, side: true, sides: s1.all);
    expect(m.nodes['a']!.left && m.nodes['a1']!.left && !m.nodes['b']!.left, true);
    expect(m.nodes['a1']!.rect.right, m.nodes['a']!.rect.left - gapX);
  });

  test('방향키: 형제·경계 넘어 이웃 가지 자식·바깥쪽 첫 자식·안쪽 부모·루트에서 가운데 주가지', () {
    final m = layoutMap(tree, side: false);
    expect(navigate(m, 'a1', NavKey.down), 'a2');
    expect(navigate(m, 'a2', NavKey.down), 'b1'); // 끝 → 이웃 가지 b의 첫 자식
    expect(navigate(m, 'b1', NavKey.up), 'a2'); // 위로 넘으면 이웃 가지의 마지막 자식
    expect(navigate(m, 'b1', NavKey.down), 'c'); // c는 자식이 없어 가지 자체
    expect(navigate(m, 'c', NavKey.down), null); // 주가지 끝
    expect(navigate(m, 'a', NavKey.right), 'a1');
    expect(navigate(m, 'a1', NavKey.left), 'a');
    expect(navigate(m, 'a', NavKey.left), 'r');
    expect(navigate(m, 'r', NavKey.right), 'b'); // 3개 중 ceil(3/2)-1 = 1번째
    expect(navigate(m, 'r', NavKey.left), null);
    expect(navigate(m, 'r', NavKey.up), null);
    final s = layoutMap(tree, side: true, sides: assignSides(['a', 'b', 'c'], {}).all);
    expect(navigate(s, 'r', NavKey.left), 'a'); // 왼쪽 a, c → ceil(2/2)-1 = 0
    expect(navigate(s, 'a', NavKey.left), 'a1'); // 왼쪽 가지는 왼쪽이 바깥
    expect(navigate(s, 'a', NavKey.right), 'r');
    expect(navigate(s, 'a', NavKey.down), 'c'); // 같은 쪽 주가지
  });
}
