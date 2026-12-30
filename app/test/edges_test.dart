// 선 경로 이전 회귀: 옮기기 전 _EdgePainter·_DecoPainter 경로 계산을 그대로 복사한 기준 함수와 새 edges.dart 경로를 PathMetrics로 비교한다
// (connector 키가 없는 파일은 지금과 같은 선)
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/map/edges.dart';
import 'package:woohey_mindmap/map/layout.dart';

// ---- 옮기기 전 코드(map_view.dart _EdgePainter.paint 한 노드분, 9a29323) ----
Path oldEdge(MapLayout m, Placed pp, Placed c, double containerH) {
  final p = pp.rect, r = c.rect;
  final lhs = c.left;
  final path = Path();
  if (m.down) {
    final mid = p.bottom + 40.0 / 2; // 옮기기 전 상수 그대로
    path
      ..moveTo(p.center.dx, p.bottom)
      ..lineTo(p.center.dx, mid)
      ..lineTo(r.center.dx, mid)
      ..lineTo(r.center.dx, r.top);
    return path;
  }
  if (pp.parent == null) {
    var d = p.left + p.width / 2;
    final f = p.top + p.height / 2;
    final x = lhs ? r.left + r.width : r.left;
    final my = r.top + r.height / 2;
    final h = (1 - (my - f).abs() / containerH) * .25 * (p.width / 2);
    d = lhs ? d - p.width / 10 - h : d + p.width / 10 + h;
    path
      ..moveTo(d, f)
      ..quadraticBezierTo(d, my, x, my);
  } else {
    const u = 30.0; // 옮기기 전 상수 그대로
    final isFirst = m.nodes[pp.parent]?.parent == null;
    final d = isFirst ? p.top + p.height / 2 : p.top + p.height;
    final y = r.top + r.height;
    final k = math.min((d - y).abs() / 300 * u, u);
    if (lhs) {
      final g = p.left;
      path
        ..moveTo(g + u, d)
        ..cubicTo(g - k, d, g + k, y, g - u, y)
        ..lineTo(r.left + u, y);
    } else {
      final g = p.left + p.width;
      path
        ..moveTo(g - u, d)
        ..cubicTo(g + k, d, g - k, y, g + u, y)
        ..lineTo(r.left + r.width - u, y);
    }
  }
  return path;
}

// ---- 옮기기 전 괄호(map_view.dart _DecoPainter) ----
Path oldBracket(Rect b, {required bool down, required bool left}) {
  if (down) {
    final o = b.top, e = b.bottom, mid = (o + e) / 2;
    return Path()
      ..moveTo(b.left, o)
      ..quadraticBezierTo(b.left, mid, b.left + 8, mid)
      ..lineTo(b.center.dx - 6, mid)
      ..quadraticBezierTo(b.center.dx, mid, b.center.dx, e)
      ..quadraticBezierTo(b.center.dx, mid, b.center.dx + 6, mid)
      ..lineTo(b.right - 8, mid)
      ..quadraticBezierTo(b.right, mid, b.right, o);
  }
  final o = left ? b.right : b.left, e = left ? b.left : b.right, mid = (o + e) / 2;
  return Path()
    ..moveTo(o, b.top)
    ..quadraticBezierTo(mid, b.top, mid, b.top + 8)
    ..lineTo(mid, b.center.dy - 6)
    ..quadraticBezierTo(mid, b.center.dy, e, b.center.dy)
    ..quadraticBezierTo(mid, b.center.dy, mid, b.center.dy + 6)
    ..lineTo(mid, b.bottom - 8)
    ..quadraticBezierTo(mid, b.bottom, o, b.bottom);
}

void expectSamePath(Path a, Path b, String why) {
  final ma = a.computeMetrics().toList(), mb = b.computeMetrics().toList();
  expect(ma.length, mb.length, reason: '$why 윤곽 수');
  for (var i = 0; i < ma.length; i++) {
    expect(ma[i].length, closeTo(mb[i].length, 1e-6), reason: '$why 길이');
    for (var k = 0; k <= 40; k++) {
      final ta = ma[i].getTangentForOffset(ma[i].length * k / 40)!, tb = mb[i].getTangentForOffset(mb[i].length * k / 40)!;
      expect((ta.position - tb.position).distance, lessThan(1e-6), reason: '$why 위치 $k');
      expect((ta.vector - tb.vector).distance, lessThan(1e-6), reason: '$why 접선 $k');
    }
  }
}

LNode n(String id, double h, [List<LNode> c = const [], bool boundary = false, Size? summary]) => LNode(id, Size(60 + h, h), c, boundary, summary);

void main() {
  // 깊이 3, 높이가 다른 노드, 경계·요약 장식
  final tree = n('r', 36, [
    n('a', 28, [n('a1', 22, [n('a11', 40), n('a12', 18)]), n('a2', 30)], true),
    n('b', 34, [n('b1', 22)], false, const Size(40, 20)),
    n('c', 26),
    n('d', 28, [n('d1', 20), n('d2', 26), n('d3', 22)]),
  ]);
  final layouts = {
    '오른쪽': layoutMap(tree, side: false),
    '방사형': layoutMap(tree, side: true, sides: assignSides(['a', 'b', 'c', 'd'], {}).all),
    '조직도': layoutMap(tree, side: false, down: true),
  };

  for (final MapEntry(key: name, value: m) in layouts.entries) {
    test('$name: 곡선(가로)·꺾은 선(세로)은 옮기기 전과 같은 선', () {
      for (final h in [m.bounds.height, 900.0]) {
        for (final c in m.nodes.values) {
          final pp = c.parent == null ? null : m.nodes[c.parent];
          if (pp == null) continue;
          expectSamePath(edgePath(m, pp, c, m.down ? Connector.elbow : Connector.curve, h), oldEdge(m, pp, c, h), '$name ${c.id} h=$h');
        }
      }
    });
  }

  test('가지(가로 기본): 루트 → 주제는 곡선 그대로, 그 아래는 부모 옆 → 형제가 같이 쓰는 줄기 → 자식 옆', () {
    expect(defaultConnector(MapStructure.right), Connector.branch);
    expect(defaultConnector(MapStructure.radial), Connector.branch);
    expect(defaultConnector(MapStructure.down), Connector.elbow);
    final seen = <bool>{}; // 위아래로 갈라지는 부모를 실제로 봤는가
    for (final m in [layouts['오른쪽']!, layouts['방사형']!]) {
      final trunks = <String, Set<double>>{};
      for (final c in m.nodes.values) {
        final pp = c.parent == null ? null : m.nodes[c.parent];
        if (pp == null) continue;
        final path = edgePath(m, pp, c, Connector.branch, 900);
        if (pp.parent == null) {
          expectSamePath(path, edgePath(m, pp, c, Connector.curve, 900), c.id);
          continue;
        }
        final p = pp.rect, r = c.rect;
        final mx = ((c.left ? p.left : p.right) + (c.left ? r.right : r.left)) / 2;
        final b = path.getBounds();
        expect(b.left, closeTo(c.left ? r.right : p.right, 1e-6), reason: c.id);
        expect(b.right, closeTo(c.left ? p.left : r.left, 1e-6), reason: c.id);
        (trunks[pp.id] ??= {}).add(mx);
        // 자식 쪽은 늘 둥글고, 부모 쪽은 줄기가 위아래로 갈라지면 반듯하게(ㅓ) 한쪽으로만 가면 둥글게
        final dy = r.center.dy - p.center.dy;
        if (dy.abs() > 4) {
          final pts = [for (final mtr in path.computeMetrics()) for (var d = 0.0; d <= mtr.length; d += 0.25) mtr.getTangentForOffset(d)!.position];
          final tee = pp.children.any((k) => (m.nodes[k]!.rect.center.dy - p.center.dy) * dy <= 0);
          seen.add(tee);
          expect(pts.any((q) => (q - Offset(mx, p.center.dy)).distance < 1), tee, reason: '${c.id} 부모 쪽');
          expect(pts.every((q) => (q - Offset(mx, r.center.dy)).distance > 1), true, reason: '${c.id} 자식 쪽');
        }
      }
      for (final MapEntry(key: id, value: xs) in trunks.entries) {
        if (m.nodes[id]!.children.every((k) => m.nodes[k]!.left == m.nodes[m.nodes[id]!.children.first]!.left)) {
          expect(xs.length, 1, reason: '$id 줄기 하나');
        }
      }
    }
    expect(seen, contains(true));
  });

  test('괄호 경로는 옮기기 전과 같다(오른쪽·왼쪽·아래로)', () {
    const b = Rect.fromLTWH(10, 20, 12, 80), w = Rect.fromLTWH(10, 20, 90, 12);
    expectSamePath(bracketPath(b, Tip.right), oldBracket(b, down: false, left: false), '오른쪽');
    expectSamePath(bracketPath(b, Tip.left), oldBracket(b, down: false, left: true), '왼쪽');
    expectSamePath(bracketPath(w, Tip.down), oldBracket(w, down: true, left: false), '아래');
  });

  test('브레이스: 부모 × 쪽마다 괄호 하나(방사형 루트는 좌우 따로), 자식 하나면 직선, 떠 있는 토픽은 없음', () {
    final m = layouts['방사형']!;
    final braces = bracePaths(m);
    final firsts = braces.map((e) => e.$2).toList();
    // 루트: 왼쪽(a, c)·오른쪽(b, d) 각각 / a·a1·b·d 아래
    expect(firsts.where((id) => m.nodes[id]!.parent == 'r').length, 2);
    expect(braces.length, 6);
    // 자식 하나(b → b1)는 직선 한 줄
    final b1 = braces.firstWhere((e) => e.$2 == 'b1').$1.computeMetrics().toList();
    expect(b1.length, 1);
    // 짧은 묶음(16 이상 28 미만 — 하위 형제 간격 gapY 8): 오류 없이 뾰족한 끝은 가운데, 부모 끝에서 곧게
    final tiny = layoutMap(LNode('r', const Size(40, 10), [LNode('a', const Size(40, 10), [LNode('x', const Size(10, 8)), LNode('y', const Size(10, 8))])]), side: false);
    final x = tiny.nodes['x']!.rect, y = tiny.nodes['y']!.rect;
    expect(y.bottom - x.top, inInclusiveRange(16, 27.9), reason: '테스트 전제: 짧은 묶음');
    final tp = bracePaths(tiny).firstWhere((e) => e.$2 == 'x').$1;
    final ms = tp.computeMetrics().toList();
    expect(ms.length, 2);
    final end = ms.last.getTangentForOffset(ms.last.length)!.position;
    expect(end.dy, closeTo((x.top + y.bottom) / 2, 1e-6));
    final detached = MapLayout(m.nodes, m.rootId, m.bounds, m.decos, m.down, {'d'});
    expect(bracePaths(detached).any((e) => e.$2 == 'd'), false); // 루트 오른쪽은 b만
  });

  test('브레이스 세로: 괄호와 선은 부모·자식 사이 틈 안(아래로·위로), 자식 없는 부모는 없음, 떠 있는 토픽 자신은 없고 그 하위는 있음', () {
    final t2 = LNode('r', const Size(90, 36), [
      LNode('a', const Size(70, 28)),
      LNode('b', const Size(70, 28)),
      LNode('f', const Size(70, 28), [LNode('f1', const Size(50, 22)), LNode('f2', const Size(50, 22))]),
    ]);
    for (final up in [false, true]) {
      final m = layoutMap(t2, side: false, down: true, up: up);
      final box = bracePaths(m).firstWhere((e) => e.$2 == 'a').$1.getBounds();
      final r = m.nodes['r']!.rect, a = m.nodes['a']!.rect;
      if (up) {
        expect(box.top >= a.bottom - 1e-6 && box.bottom <= r.top + 1e-6, true, reason: '위로 $box');
      } else {
        expect(box.top >= r.bottom - 1e-6 && box.bottom <= a.top + 1e-6, true, reason: '아래로 $box');
      }
    }
    expect(bracePaths(layoutMap(LNode('r', const Size(90, 36)), side: false)), isEmpty);
    final m = layoutMap(t2, side: false);
    final detached = MapLayout(m.nodes, m.rootId, m.bounds, m.decos, m.down, {'f'});
    expect(bracePaths(detached).any((e) => e.$2 == 'f1'), true);
    expect(bracePaths(detached).any((e) => e.$2 == 'f'), false);
  });

  test('route가 빈 목록이면 선 없음(선 모양 4종 모두, 트리 구조도 선보다 우선), 꺾은 점이면 그 점들', () {
    final pp = Placed('p', const Rect.fromLTWH(0, 0, 40, 20), false, null, const ['c'], flow: Dir.down);
    final none = Placed('c', const Rect.fromLTWH(30, 40, 40, 20), false, 'p', const [], route: const [], indent: true);
    final poly = Placed('c', const Rect.fromLTWH(30, 40, 40, 20), false, 'p', const [], route: const [Offset(0, 0), Offset(10, 0), Offset(10, 50)]);
    final m = MapLayout({'p': pp, 'c': none}, 'p', const Rect.fromLTWH(0, 0, 80, 80), const [], false, const {}, false, true);
    for (final k in Connector.values) {
      expect(edgePath(m, pp, none, k, 100).computeMetrics().isEmpty, true, reason: k.name);
      expect(edgePath(m, pp, poly, k, 100).computeMetrics().single.length, closeTo(60, 1e-9), reason: k.name);
    }
  });

  test('글자만 있는 토픽: 곡선이 글자 밑으로 들어가지 않고 두 상자 사이에만 있다', () {
    LNode n(String id, [List<LNode> kids = const []]) => LNode(id, const Size(60, 24), kids);
    for (final side in [false, true]) {
      final m = layoutMap(n('r', [n('a', [n('a1', [n('x'), n('y')]), n('a2')]), n('b', [n('b1')])]), side: side);
      for (final c in m.nodes.values.where((c) => m.nodes[c.parent]?.parent != null)) {
        final pp = m.nodes[c.parent]!, b = edgePath(m, pp, c, Connector.curve, 900, textOnly: true).getBounds();
        expect([b.left, b.right], c.left ? [c.rect.right, pp.rect.left] : [pp.rect.right, c.rect.left], reason: c.id);
      }
    }
  });
}
