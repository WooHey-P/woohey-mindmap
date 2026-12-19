// 맵 움직임(motion.dart lerpLayout): 새 노드는 부모 가운데에서 자라 나오고, 사라지는 노드는 남은 조상으로 들어가며, 끝(t=1)은 새 배치 그대로
import 'dart:ui' show Offset, Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/map/layout.dart';
import 'package:woohey_mindmap/map/motion.dart';

Placed _p(String id, Rect r, String? parent, [List<String> kids = const []]) => Placed(id, r, false, parent, kids);
Map<String, Pose> _from(MapLayout m) => {for (final p in m.nodes.values) p.id: (p: p, a: 1, s: 1)};

void main() {
  const root = Rect.fromLTWH(0, 0, 100, 40);
  final before = MapLayout({
    'r': _p('r', root, null, ['a', 'b']),
    'a': _p('a', const Rect.fromLTWH(200, 0, 80, 30), 'r', ['a1']),
    'a1': _p('a1', const Rect.fromLTWH(350, 0, 60, 30), 'a'),
    'b': _p('b', const Rect.fromLTWH(200, 60, 80, 30), 'r'),
  }, 'r', const Rect.fromLTWH(0, 0, 410, 90));
  // a 삭제(하위 a1 포함), b 위로, c 새로
  final after = MapLayout({
    'r': _p('r', root, null, ['b', 'c']),
    'b': _p('b', const Rect.fromLTWH(200, 0, 80, 30), 'r'),
    'c': _p('c', const Rect.fromLTWH(200, 60, 80, 30), 'r'),
  }, 'r', const Rect.fromLTWH(0, 0, 280, 90));

  test('시작: 지금 자리, 새 노드는 부모 가운데·투명·작게, 사라질 노드는 그대로', () {
    final f = lerpLayout(after, _from(before), 0);
    expect(f.layout.nodes['b']!.rect, before.nodes['b']!.rect);
    expect(f.layout.nodes['c']!.rect.center, root.center);
    expect(f.fx['c']!.a, 0);
    expect(f.fx['c']!.s, lessThan(1));
    expect(f.layout.nodes['a']!.rect, before.nodes['a']!.rect);
    expect(f.fx['a']!.a, 1);
  });

  test('한 번에 생기고 사라지는 노드가 많으면(motionScaleMax 초과) 크기는 그대로, 흐려지기만', () {
    MapLayout fan(int n) => MapLayout({
          'r': _p('r', root, null, [for (var i = 0; i < n; i++) 'k$i']),
          for (var i = 0; i < n; i++) 'k$i': _p('k$i', Rect.fromLTWH(200, 40.0 * i, 80, 30), 'r'),
        }, 'r', Rect.fromLTWH(0, 0, 280, 40.0 * n));
    final only = MapLayout({'r': _p('r', root, null)}, 'r', root);
    for (final (n, scaled) in [(motionScaleMax, true), (motionScaleMax + 1, false)]) {
      final open = lerpLayout(fan(n), _from(only), 0.5), shut = lerpLayout(only, _from(fan(n)), 0.5);
      for (final f in [open, shut]) {
        expect(f.fx['k0']!.a, closeTo(0.5, 1e-9), reason: '$n');
        expect(f.fx['k0']!.s < 1, scaled, reason: '$n');
      }
    }
  });

  test('중간: 사이 자리, 사라지는 하위는 남은 조상(루트) 쪽으로', () {
    final f = lerpLayout(after, _from(before), 0.5);
    expect(f.layout.nodes['b']!.rect.top, 30);
    final a1 = f.layout.nodes['a1']!.rect.center, a10 = before.nodes['a1']!.rect.center;
    expect(a1, Offset.lerp(a10, root.center, 0.5));
    expect(f.fx['a1']!.a, closeTo(0.5, 1e-9));
  });

  test('끝: 새 배치 그대로, 사라진 노드는 다 흐려짐', () {
    final f = lerpLayout(after, _from(before), 1);
    for (final p in after.nodes.values) {
      expect(f.layout.nodes[p.id]!.rect, p.rect);
      expect(f.fx[p.id], (a: 1.0, s: 1.0));
    }
    expect(f.fx['a']!.a, 0);
    expect(f.fx['a1']!.a, 0);
  });

  test('임시 노드가 진짜 노드로 바뀌면 그 자리·모습에서 이어 간다(다시 자라 나오지 않는다)', () {
    const pid = '__pending';
    final withPending = MapLayout({
      'r': _p('r', root, null, [pid]),
      pid: _p(pid, const Rect.fromLTWH(200, 0, 60, 30), 'r'),
    }, 'r', root);
    final real = MapLayout({
      'r': _p('r', root, null, ['n']),
      'n': _p('n', const Rect.fromLTWH(200, 0, 90, 30), 'r'),
    }, 'r', root);
    final f = lerpLayout(real, _from(withPending), 0, pendingId: pid);
    expect(f.layout.nodes['n']!.rect.topLeft, withPending.nodes[pid]!.rect.topLeft);
    expect(f.fx['n']!.a, 1);
    expect(f.layout.nodes.containsKey(pid), isFalse);
  });

  test('선 모양: 옛 배치의 방향(왼쪽 가지)을 지금 자리에 싣는다 — 바뀐 선만 겹쳐 넘긴다', () {
    final l = MapLayout({
      'r': _p('r', root, null, ['a', 'b']),
      'a': Placed('a', const Rect.fromLTWH(-200, 0, 80, 30), true, 'r', const []),
      'b': _p('b', const Rect.fromLTWH(200, 0, 80, 30), 'r'),
    }, 'r', root);
    final r = MapLayout({
      'r': _p('r', root, null, ['a', 'b']),
      'a': _p('a', const Rect.fromLTWH(200, -40, 80, 30), 'r'),
      'b': _p('b', const Rect.fromLTWH(200, 40, 80, 30), 'r'),
    }, 'r', root);
    final f = lerpLayout(r, _from(l), 0.5, before: l);
    final prev = f.prev!;
    expect(prev.nodes['a']!.left, isTrue);
    expect(prev.nodes['a']!.rect, f.layout.nodes['a']!.rect); // 자리는 지금 장면
    expect(sameEdgeStyle(prev, prev.nodes['a']!, f.layout, f.layout.nodes['a']!), isFalse);
    expect(sameEdgeStyle(prev, prev.nodes['b']!, f.layout, f.layout.nodes['b']!), isTrue);
  });

  test('움직이는 중 다시 바뀌면 그때 모습(흐림 정도)에서 이어 간다', () {
    final mid = lerpLayout(after, _from(before), 0.5);
    final from = {for (final p in mid.layout.nodes.values) p.id: (p: p, a: mid.fx[p.id]!.a, s: mid.fx[p.id]!.s)};
    final again = lerpLayout(after, from, 0);
    expect(again.fx['c']!.a, closeTo(mid.fx['c']!.a, 1e-9));
    expect(again.fx['a1']!.a, closeTo(0.5, 1e-9));
  });
}
