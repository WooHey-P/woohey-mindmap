import 'dart:math';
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

  test('왼쪽 트리 = 오른쪽 트리의 좌우 거울(주가지 모두 왼쪽), 위로 조직도 = 아래로 조직도의 위아래 거울', () {
    final r = layoutMap(tree, side: false), l = layoutMap(tree, side: true, sides: {'a': true, 'b': true, 'c': true});
    for (final p in r.nodes.values) {
      final q = l.nodes[p.id]!;
      expect(q.rect, Rect.fromLTRB(-p.rect.right, p.rect.top, -p.rect.left, p.rect.bottom), reason: p.id);
      expect(q.left, p.parent != null);
    }
    final d = layoutMap(tree, side: false, down: true), u = layoutMap(tree, side: false, down: true, up: true);
    expect(u.down && u.up && !d.up, true);
    for (final p in d.nodes.values) {
      expect(u.nodes[p.id]!.rect, Rect.fromLTRB(p.rect.left, -p.rect.bottom, p.rect.right, -p.rect.top), reason: p.id);
    }
    expect(u.bounds, Rect.fromLTRB(d.bounds.left, -d.bounds.bottom, d.bounds.right, -d.bounds.top));
  });

  test('위로 조직도: 요약 괄호·글자는 위로, 방향키 ↑ 자식(루트는 첫 자식)·↓ 부모·←→ 형제', () {
    final t2 = LNode('r', const Size(80, 24), [LNode('a', const Size(80, 24), [n('a1'), n('a2')], false, const Size(40, 20)), n('b')]);
    final u = layoutMap(t2, side: false, down: true, up: true);
    final s = u.decos.single;
    final a1 = u.nodes['a1']!.rect;
    expect(s.up && s.down, true);
    expect(s.bracket!.bottom <= a1.top, true);
    expect(s.rect.bottom <= s.bracket!.top, true);
    expect(navigate(u, 'r', NavKey.up), 'a');
    expect(navigate(u, 'r', NavKey.down), null);
    expect(navigate(u, 'a', NavKey.up), 'a1');
    expect(navigate(u, 'a1', NavKey.down), 'a');
    expect(navigate(u, 'a', NavKey.right), 'b');
    expect(navigate(u, 'b', NavKey.left), 'a');
  });

  test('구조 순환(⇧⌘L) 5종 한 바퀴, 파일 이름은 그대로', () {
    var s = MapStructure.right;
    final seen = <MapStructure>[];
    for (var i = 0; i < 5; i++) {
      seen.add(s);
      s = s.next;
    }
    expect(s, MapStructure.right);
    expect(seen, [MapStructure.right, MapStructure.left, MapStructure.radial, MapStructure.down, MapStructure.up]);
    expect([for (final v in ['right', 'radial', 'down', 'left', 'up', 'x']) MapStructure.byName(v)?.name], ['right', 'radial', 'down', 'left', 'up', null]);
  });

  // ---------- 새 배치 ----------
  // 비대칭(한쪽만 깊고 긴 제목) — 같은 쪽 이웃 겹침을 드러내는 견본
  LNode w(String id, double width, [List<LNode> c = const []]) => LNode(id, Size(width, 24), c);
  final deep = LNode('r', const Size(90, 36), [
    w('a', 80, [w('a1', 260, [w('a11', 200, [w('a111', 220)])]), w('a2', 80)]),
    w('b', 60, [w('b1', 80)]),
    w('c', 60, [w('c1', 300), w('c2', 80), w('c3', 80)]),
    w('d', 60),
    w('e', 200, [w('e1', 80, [w('e11', 80)])]),
  ]);
  void noOverlap(MapLayout m) {
    final rs = m.nodes.values.toList();
    for (var i = 0; i < rs.length; i++) {
      for (var j = i + 1; j < rs.length; j++) {
        expect(rs[i].rect.overlaps(rs[j].rect), false, reason: '${rs[i].id} ${rs[j].id}');
      }
    }
  }

  for (final st in [MapStructure.indent, MapStructure.timeline, MapStructure.fishbone]) {
    test('${st.label}: 노드끼리 겹치지 않음, 모두 left=false, 공간 탐색 표시, 기본 선 = 꺾은 선', () {
      final m = layoutMap(deep, side: false, structure: st);
      expect(m.spatial, true);
      expect(m.nodes.length, 16);
      expect(m.nodes.values.every((p) => !p.left), true);
      noOverlap(m);
      expect(defaultConnector(st), Connector.elbow);
      expect(st.next, MapStructure.right); // ⇧⌘L은 오른쪽 트리로
    });
  }

  test('트리 구조도: 자식은 부모 아래로 들여 쓰고 형제는 위→아래', () {
    final m = layoutMap(deep, side: false, structure: MapStructure.indent);
    final r = m.nodes['r']!.rect, a = m.nodes['a']!.rect, a1 = m.nodes['a1']!.rect, b = m.nodes['b']!.rect;
    expect(a.left, r.left + indentStep);
    expect(a.top > r.bottom && a1.top > a.bottom && b.top > m.nodes['a111']!.rect.bottom, true);
    expect([m.nodes['a']!.flow, m.nodes['a']!.sibDir, m.nodes['a']!.indent], [Dir.down, Dir.down, true]);
  });

  test('타임라인: 주가지는 축 위·아래 번갈아 왼→오, 위쪽 하위는 위로, 축 토막은 앞 지점에서 이어짐', () {
    final m = layoutMap(deep, side: false, structure: MapStructure.timeline);
    final a = m.nodes['a']!, b = m.nodes['b']!, c = m.nodes['c']!;
    expect(a.rect.bottom <= 0 && b.rect.top >= 0 && c.rect.bottom <= 0, true);
    expect(a.rect.center.dx < b.rect.center.dx && b.rect.center.dx < c.rect.center.dx, true);
    expect(m.nodes['a1']!.rect.bottom <= a.rect.top, true); // 위쪽 하위는 위
    expect(a.route!.first, Offset(m.nodes['r']!.rect.right, 0));
    expect(b.route!.first.dx, a.rect.center.dx);
    expect([a.sibDir, a.flow, b.flow], [Dir.right, Dir.up, Dir.down]);
    expect(m.nodes['a1']!.sibDir, Dir.up);
  });

  test('피시본: 머리 오른쪽, 주가지는 오른→왼 위·아래 번갈아 60° 뼈 끝, 자식 선은 뼈 위 부착점에서 왼쪽 가로', () {
    final m = layoutMap(deep, side: false, structure: MapStructure.fishbone);
    final r = m.nodes['r']!.rect, a = m.nodes['a']!, b = m.nodes['b']!, c = m.nodes['c']!;
    expect(a.rect.right < r.left && b.route![1].dx < a.route![1].dx && c.route![1].dx < b.route![1].dx, true); // 등뼈 지점이 오른→왼
    expect(b.route!.first, a.route![1]); // 등뼈 토막은 앞 지점에서
    expect(a.rect.bottom <= 0 && b.rect.top >= 0, true);
    final base = a.route![1], tip = a.route![2];
    expect(base.dy, 0);
    expect(((base.dx - tip.dx) / (base.dy - tip.dy).abs()), closeTo(1 / tan(boneAngle), 1e-9));
    final c1 = m.nodes['c1']!;
    final attach = c1.route!.first, end = c1.route!.last;
    expect(end, Offset(c1.rect.right, c1.rect.center.dy));
    expect(attach.dy, end.dy);
    // 부착점은 c의 뼈 위
    final cb = c.route![1], ct = c.route![2];
    expect((attach.dx - cb.dx) / (attach.dy - cb.dy).abs() * -1, closeTo(1 / tan(boneAngle), 1e-9));
    expect(ct.dy.sign, attach.dy.sign);
    expect([a.sibDir, c1.sibDir], [Dir.left, Dir.down]);
  });

  test('공간 탐색: 같은 줄 먼저, 현재·제외 노드는 후보 아님', () {
    final m = layoutMap(deep, side: false, structure: MapStructure.timeline);
    expect(navigate(m, 'r', NavKey.right), isNotNull);
    final a1 = navigate(m, 'a', NavKey.up);
    expect(a1, 'a1');
    expect(navigate(m, 'a', NavKey.up, exclude: {'a1'}), isNot('a1'));
    expect(navigate(m, 'a', NavKey.down), isNot('a'));
  });

  test('피시본 첫 묶음은 큰 루트와 겹치지 않음(간격 배율 1·0.6)', () {
    for (final sp in [1.0, 0.6]) {
      layoutSpacing = sp;
      final m = layoutMap(LNode('r', const Size(90, 100), [w('a', 200), w('b', 200, [w('b1', 80)])]), side: false, structure: MapStructure.fishbone);
      noOverlap(m);
    }
    layoutSpacing = 1;
  });

  test('공간 탐색은 0보다 큰 방향 거리면 후보', () {
    final m = MapLayout({
      'c': Placed('c', const Rect.fromLTWH(0, 0, 10, 10), false, null, const ['x']),
      'x': Placed('x', const Rect.fromLTWH(0.25, 200, 10, 10), false, 'c', const []),
    }, 'c', const Rect.fromLTWH(0, 0, 20, 220), const [], false, const {}, false, true);
    expect(navigate(m, 'c', NavKey.right), 'x');
  });

  // ---------- 칸 배치 ----------
  Rect? cellOf(MapLayout m, Rect r) => m.cells.map((c) => c.$1).where((c) => c.inflate(0.01).contains(r.topLeft) && c.inflate(0.01).contains(r.bottomRight)).firstOrNull;
  for (final st in [MapStructure.treeTable, MapStructure.matrix, MapStructure.grid]) {
    test('${st.label}: 노드 불겹침, 모든 노드가 칸 안, 칸끼리 안 겹침, 루트 flow 아래, 선 없음(route []), 간격 배율 1·0.6', () {
      for (final sp in [1.0, 0.6]) {
        layoutSpacing = sp;
        final m = layoutMap(deep, side: false, structure: st);
        expect(m.spatial && m.cells.isNotEmpty, true);
        noOverlap(m);
        for (final p in m.nodes.values) {
          expect(cellOf(m, p.rect), isNotNull, reason: '$sp ${p.id} 칸 밖');
        }
        final cs = m.cells.map((c) => c.$1).toList();
        for (var i = 0; i < cs.length; i++) {
          for (var j = i + 1; j < cs.length; j++) {
            expect(cs[i].deflate(0.5).overlaps(cs[j].deflate(0.5)), false, reason: '칸 $i $j');
          }
          expect(m.bounds.inflate(0.01).contains(cs[i].bottomRight), true);
        }
        expect(m.nodes['r']!.flow, Dir.down);
        expect(m.nodes['a']!.route, isEmpty);
        expect(st.next, MapStructure.right);
      }
      layoutSpacing = 1;
      // 주가지 0개 = 머리 칸만, 넓은 루트는 머리 칸 안
      final empty = layoutMap(LNode('r', const Size(90, 36)), side: false, structure: st);
      expect(empty.cells.length, 1);
      final wide = layoutMap(LNode('r', const Size(900, 36), [w('a', 40), w('b', 40)]), side: false, structure: st);
      expect(cellOf(wide, wide.nodes['r']!.rect), isNotNull);
      noOverlap(wide);
    });
  }

  test('행렬: 주가지 = 행 머리(흐름 오른쪽·다음 형제 아래), j번째 자식 = j번째 열 칸(다음 형제 오른쪽), 같은 열은 같은 x', () {
    final m = layoutMap(deep, side: false, structure: MapStructure.matrix);
    final a = m.nodes['a']!, c = m.nodes['c']!;
    expect([a.flow, a.sibDir, m.nodes['a1']!.sibDir, m.nodes['a1']!.flow], [Dir.right, Dir.down, Dir.right, Dir.down]);
    expect(m.nodes['a1']!.rect.left, m.nodes['c1']!.rect.left);
    expect(m.nodes['a2']!.rect.left, m.nodes['c2']!.rect.left);
    expect(a.rect.left, c.rect.left);
    expect(m.nodes['a1']!.rect.left > a.rect.right, true);
  });

  test('격자: ⌈√n⌉열, 카드 폭 같음, 주가지 다음 형제 = 오른쪽', () {
    final m = layoutMap(deep, side: false, structure: MapStructure.grid);
    final cards = m.cells.where((c) => !c.$2).map((c) => c.$1).toList();
    expect(cards.length, 5);
    expect(cards.map((c) => c.width).toSet().length, 1);
    expect(cards.map((c) => c.left).toSet().length, 3); // √5 → 3열
    expect(m.nodes['a']!.sibDir, Dir.right);
  });

  test('행렬·트리 테이블: 주가지 범위 상자(제목 포함)가 범위 밖 노드를 덮지 않음', () {
    final r = LNode('r', const Size(90, 36), [w('a', 60, [w('a1', 80)]), w('b', 60, [w('b1', 80)]), w('c', 60, [w('c1', 80)])], false, null, 0,
        [const LGroup('b_1', 1, 1, text: '범위 제목')]);
    for (final st in [MapStructure.matrix, MapStructure.treeTable]) {
      final m = layoutMap(r, side: false, structure: st);
      final box = m.decos.singleWhere((d) => d.id == 'b_1').rect;
      for (final id in ['a', 'a1', 'c', 'c1', 'r']) {
        expect(box.overlaps(m.nodes[id]!.rect), false, reason: '${st.name} $id');
      }
    }
  });

  test('행렬: 주가지 경계(제목 포함)가 다른 행 노드를 덮지 않음', () {
    final r = LNode('r', const Size(90, 36), [w('a', 60, [w('a1', 80)]), LNode('b', const Size(60, 24), [w('b1', 80)], true, null, 25), w('c', 60, [w('c1', 80)])]);
    final m = layoutMap(r, side: false, structure: MapStructure.matrix);
    final box = m.decos.singleWhere((d) => d.id == 'b').rect;
    for (final id in ['a', 'a1', 'c', 'c1', 'r']) {
      expect(box.overlaps(m.nodes[id]!.rect), false, reason: id);
    }
  });

  test('트리 테이블 머리 칸 폭 = 열 폭 합 + 범위 가로 여백(제목 높이는 넣지 않음)', () {
    final r = LNode('r', const Size(40, 36), [w('a', 60), w('b', 60), w('c', 60)], false, null, 0, [const LGroup('b_1', 1, 1, text: '제목')]);
    final m = layoutMap(r, side: false, structure: MapStructure.treeTable);
    final head = m.cells.first.$1, cols = m.cells.skip(1).map((c) => c.$1).toList();
    expect(head.right, closeTo(cols.last.right, 1e-9));
  });
}
