// 맵 배치(오른쪽 트리 ↔ 양쪽 방사형)와 방향키 탐색. 화면 전용(파일에 안 씀).
// 크기는 호출자가 잰다(글자 측정은 Flutter 쪽). 순수 Dart라 위젯 없이 테스트한다.
import 'dart:math';
import 'dart:ui' show Offset, Rect, Size;

class LNode {
  final String id;
  final Size size;
  final List<LNode> children; // 접힌 노드는 호출자가 비워서 넘긴다(보이는 노드만)
  LNode(this.id, this.size, [this.children = const []]);
}

class Placed {
  final String id;
  final Rect rect;
  final bool left; // 루트 왼쪽 가지
  final String? parent;
  final List<String> children;
  Placed(this.id, this.rect, this.left, this.parent, this.children);
}

class MapLayout {
  final Map<String, Placed> nodes;
  final String rootId;
  final Rect bounds;
  MapLayout(this.nodes, this.rootId, this.bounds);
}

const gapX = 30.0; // 노드 ↔ 자식
const mainGapX = 60.0; // 루트 ↔ 주가지
const gapY = 8.0; // 형제 사이
const mainGapY = 20.0; // 주가지 사이

/// 양쪽 방사형의 주가지 쪽 배정(true = 왼쪽): 같은 id는 이전 쪽을 승계, 새 주가지는 개수가 적은 쪽(같으면 왼쪽).
/// all: 이번 배치에 쓸 표, keep: 다음 배치로 넘길 표(transient — pending 임시 노드 — 는 빼고)
({Map<String, bool> all, Map<String, bool> keep}) assignSides(List<String> mainIds, Map<String, bool> prev, {Set<String> transient = const {}}) {
  var l = 0, r = 0;
  for (final id in mainIds) {
    final d = prev[id];
    if (d == true) l++;
    if (d == false) r++;
  }
  final all = <String, bool>{};
  final keep = <String, bool>{};
  for (final id in mainIds) {
    var d = prev[id];
    if (d == null) {
      d = l <= r;
      d ? l++ : r++;
    }
    all[id] = d;
    if (!transient.contains(id)) keep[id] = d;
  }
  return (all: all, keep: keep);
}

/// side: 양쪽 방사형(왼쪽 여부는 sides 표, 없으면 오른쪽)
MapLayout layoutMap(LNode root, {required bool side, Map<String, bool> sides = const {}}) {
  final nodes = <String, Placed>{};
  final heights = <String, double>{};
  double h(LNode n, double gap) {
    final kids = n.children;
    var sum = 0.0;
    for (final c in kids) {
      sum += h(c, gapY);
    }
    if (kids.length > 1) sum += gap * (kids.length - 1);
    return heights[n.id] = max(n.size.height, sum);
  }

  void place(LNode n, double x, double centerY, bool left, String? parent) {
    final rect = left
        ? Rect.fromLTWH(x - n.size.width, centerY - n.size.height / 2, n.size.width, n.size.height)
        : Rect.fromLTWH(x, centerY - n.size.height / 2, n.size.width, n.size.height);
    nodes[n.id] = Placed(n.id, rect, left, parent, [for (final c in n.children) c.id]);
    final total = n.children.fold<double>(0, (a, c) => a + heights[c.id]!) + gapY * max(0, n.children.length - 1);
    var y = centerY - total / 2;
    final cx = left ? rect.left - gapX : rect.right + gapX;
    for (final c in n.children) {
      final ch = heights[c.id]!;
      place(c, cx, y + ch / 2, left, n.id);
      y += ch + gapY;
    }
  }

  final rootRect = Rect.fromCenter(center: Offset.zero, width: root.size.width, height: root.size.height);
  final groups = <bool, List<LNode>>{false: [], true: []};
  for (final c in root.children) {
    groups[side && sides[c.id] == true]!.add(c);
  }
  nodes[root.id] = Placed(root.id, rootRect, false, null, [for (final c in root.children) c.id]);
  for (final left in [false, true]) {
    final kids = groups[left]!;
    for (final c in kids) {
      h(c, gapY);
    }
    final total = kids.fold<double>(0, (a, c) => a + heights[c.id]!) + mainGapY * max(0, kids.length - 1);
    var y = -total / 2;
    final x = left ? rootRect.left - mainGapX : rootRect.right + mainGapX;
    for (final c in kids) {
      final ch = heights[c.id]!;
      place(c, x, y + ch / 2, left, root.id);
      y += ch + mainGapY;
    }
  }
  var b = rootRect;
  for (final p in nodes.values) {
    b = b.expandToInclude(p.rect);
  }
  return MapLayout(nodes, root.id, b);
}

enum NavKey { up, down, left, right }

/// 방향키 탐색(화면 방향대로, 보이는 노드만) — mind-elixir keypress 규칙과 같다
String? navigate(MapLayout m, String current, NavKey key) {
  final cur = m.nodes[current];
  if (cur == null) return null;
  final isRoot = cur.parent == null;
  // 같은 쪽 형제(주가지는 같은 쪽 주가지만)
  List<String> sibs(Placed p) {
    final parent = m.nodes[p.parent]!;
    return parent.parent == null ? [for (final id in parent.children) if (m.nodes[id]!.left == p.left) id] : parent.children;
  }

  if (key == NavKey.up || key == NavKey.down) {
    if (isRoot) return null;
    final next = key == NavKey.down;
    var node = cur;
    while (true) {
      final s = sibs(node);
      final i = s.indexOf(node.id);
      final j = next ? i + 1 : i - 1;
      if (j >= 0 && j < s.length) {
        if (node.id == cur.id) return s[j];
        // 형제 끝에서 올라왔으면 이웃 가지의 가장 가까운 자식(없으면 그 가지)
        final branch = m.nodes[s[j]]!;
        if (branch.children.isEmpty) return branch.id;
        return next ? branch.children.first : branch.children.last;
      }
      final parent = m.nodes[node.parent]!;
      if (parent.parent == null) return null; // 주가지 끝: 더 올라가지 않는다
      node = parent;
    }
  }
  final toLeft = key == NavKey.left;
  if (isRoot) {
    final list = [for (final id in cur.children) if (m.nodes[id]!.left == toLeft) id];
    return list.isEmpty ? null : list[(list.length / 2).ceil() - 1];
  }
  if (cur.left == toLeft) return cur.children.isEmpty ? null : cur.children.first; // 바깥쪽 = 첫 자식
  return cur.parent; // 안쪽 = 부모(주가지면 루트)
}
