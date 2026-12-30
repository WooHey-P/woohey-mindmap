// 연결선·괄호 경로(순수 계산). 화면(map_view _EdgePainter·_DecoPainter)과 「맵」 패널 구조 썸네일이 같은 함수를 쓴다.
// 가로 곡선·세로 꺾은 선은 옮기기 전 _EdgePainter 경로를 글자 그대로 옮긴 것(test/edges_test.dart가 옛 경로와 비교).
import 'dart:math' as math;
import 'dart:ui' show Offset, Path, Rect;

import 'layout.dart';

/// 괄호의 뾰족한 쪽
enum Tip { left, right, up, down }

/// 중괄호 경로. 좌우로 뾰족하면 세로 괄호 } {, 위아래로 뾰족하면 가로 괄호.
/// at: 뾰족한 끝의 자리(긴 축 좌표, 없으면 가운데 — 양 끝에서 14 안쪽으로 맞춘다)
Path bracketPath(Rect b, Tip tip, [double? at]) {
  switch (tip) {
    case Tip.left || Tip.right:
      final l = tip == Tip.left;
      final o = l ? b.right : b.left, e = l ? b.left : b.right, mid = (o + e) / 2;
      final c = at == null || b.height < 28 ? b.center.dy : at.clamp(b.top + 14, b.bottom - 14);
      return Path()
        ..moveTo(o, b.top)
        ..quadraticBezierTo(mid, b.top, mid, b.top + 8)
        ..lineTo(mid, c - 6)
        ..quadraticBezierTo(mid, c, e, c)
        ..quadraticBezierTo(mid, c, mid, c + 6)
        ..lineTo(mid, b.bottom - 8)
        ..quadraticBezierTo(mid, b.bottom, o, b.bottom);
    case Tip.up || Tip.down:
      final u = tip == Tip.up;
      final o = u ? b.bottom : b.top, e = u ? b.top : b.bottom, mid = (o + e) / 2;
      final c = at == null || b.width < 28 ? b.center.dx : at.clamp(b.left + 14, b.right - 14);
      return Path()
        ..moveTo(b.left, o)
        ..quadraticBezierTo(b.left, mid, b.left + 8, mid)
        ..lineTo(c - 6, mid)
        ..quadraticBezierTo(c, mid, c, e)
        ..quadraticBezierTo(c, mid, c + 6, mid)
        ..lineTo(b.right - 8, mid)
        ..quadraticBezierTo(b.right, mid, b.right, o);
  }
}

/// 부모 → 자식 선 하나. containerH: 루트 곡선의 휨 계산(화면 = 그리는 상자 높이, 썸네일 = 배치 높이).
/// textOnly: 부모나 자식이 상자 없는 토픽(밑줄·없음) — 곡선이 글자 밑을 지나지 않게 옆 가운데끼리 잇는다.
/// 브레이스는 부모마다 bracePaths로 그리고, 여기서는 직선(괄호를 못 그리는 짧은 묶음)
Path edgePath(MapLayout m, Placed pp, Placed c, Connector kind, double containerH, {bool textOnly = false}) {
  final p = pp.rect, r = c.rect;
  // 가지: 루트에서 나가는 선은 곡선, 그 아래는 꺾은 선(가로 나무형만 모서리를 둥글게 — 아래 switch)
  if (kind == Connector.branch && (c.route != null || c.free || c.indent || m.down)) {
    return edgePath(m, pp, c, pp.parent == null ? Connector.curve : Connector.elbow, containerH);
  }
  final path = Path();
  // 새 배치: 배치가 계산한 꺾은 점(축·등뼈·뼈·뼈 → 자식 — 늘 직선)
  final route = c.route;
  if (route != null) {
    if (route.isEmpty) return path; // 칸 배치: 선 없음(트리 구조도 선보다 우선)
    path.moveTo(route.first.dx, route.first.dy);
    for (final q in route.skip(1)) {
      path.lineTo(q.dx, q.dy);
    }
    return path;
  }
  // 자유 배치로 따로 옮긴 노드: 마주 보는 변 가운데끼리 곡선(어느 쪽으로 옮겨도 노드를 관통하지 않게)
  if (c.free) {
    final d = r.center - p.center;
    final horiz = d.dx.abs() >= d.dy.abs();
    final s = horiz ? Offset(d.dx >= 0 ? p.right : p.left, p.center.dy) : Offset(p.center.dx, d.dy >= 0 ? p.bottom : p.top);
    final e = horiz ? Offset(d.dx >= 0 ? r.left : r.right, r.center.dy) : Offset(r.center.dx, d.dy >= 0 ? r.top : r.bottom);
    path.moveTo(s.dx, s.dy);
    switch (kind) {
      case Connector.straight:
        path.lineTo(e.dx, e.dy);
      case Connector.elbow || Connector.brace:
        final m = (horiz ? (s.dx + e.dx) : (s.dy + e.dy)) / 2;
        if (horiz) {
          path
            ..lineTo(m, s.dy)
            ..lineTo(m, e.dy)
            ..lineTo(e.dx, e.dy);
        } else {
          path
            ..lineTo(s.dx, m)
            ..lineTo(e.dx, m)
            ..lineTo(e.dx, e.dy);
        }
      case Connector.curve || Connector.branch:
        final m = (horiz ? (s.dx + e.dx) : (s.dy + e.dy)) / 2;
        if (horiz) {
          path.cubicTo(m, s.dy, m, e.dy, e.dx, e.dy);
        } else {
          path.cubicTo(s.dx, m, e.dx, m, e.dx, e.dy);
        }
    }
    return path;
  }
  // 트리 구조도 선: 부모 왼쪽 아래(위쪽 하위는 왼쪽 위)에서 내 왼쪽 가운데로. 중괄호는 꺾은 선으로
  if (c.indent) {
    final s = Offset(p.left + indentStep / 2, pp.flow == Dir.up ? p.top : p.bottom), e = Offset(r.left, r.center.dy);
    path.moveTo(s.dx, s.dy);
    switch (kind) {
      case Connector.elbow || Connector.brace:
        path
          ..lineTo(s.dx, e.dy)
          ..lineTo(e.dx, e.dy);
      case Connector.curve || Connector.branch:
        path.quadraticBezierTo(s.dx, e.dy, e.dx, e.dy);
      case Connector.straight:
        path.lineTo(e.dx, e.dy);
    }
    return path;
  }
  if (m.down) {
    final up = m.up;
    final py = up ? p.top : p.bottom, cy = up ? r.bottom : r.top;
    switch (kind) {
      case Connector.elbow:
        // 조직도: 부모 아래 가운데 → 한 단계 반쯤 내려와 꺾어 → 자식 위 가운데(위로 조직도는 위아래 반대)
        final mid = up ? p.top - downGapY / 2 : p.bottom + downGapY / 2;
        path
          ..moveTo(p.center.dx, py)
          ..lineTo(p.center.dx, mid)
          ..lineTo(r.center.dx, mid)
          ..lineTo(r.center.dx, cy);
      case Connector.curve || Connector.branch:
        final my = (py + cy) / 2;
        path
          ..moveTo(p.center.dx, py)
          ..cubicTo(p.center.dx, my, r.center.dx, my, r.center.dx, cy);
      case Connector.straight || Connector.brace:
        path
          ..moveTo(p.center.dx, py)
          ..lineTo(r.center.dx, cy);
    }
    return path;
  }
  final lhs = c.left;
  switch (kind) {
    case Connector.branch:
      if (pp.parent == null) return edgePath(m, pp, c, Connector.curve, containerH);
      // 부모 옆 → 형제가 함께 쓰는 세로 줄기 → 자식 옆. 자식 쪽만 둥글고 부모 쪽은 줄기에 반듯하게 붙는다(ㅓ)
      final px = lhs ? p.left : p.right, cx = lhs ? r.right : r.left;
      final mx = (px + cx) / 2, py = p.center.dy, cy = r.center.dy;
      final sx = lhs ? -1.0 : 1.0, sy = cy >= py ? 1.0 : -1.0;
      // 줄기가 한쪽으로만 가면(반대쪽·같은 높이 자식 없음) ㅓ가 아니라 ㄱ이므로 부모 쪽도 둥글게. 접는 중에는 자식 목록이 비어 있다
      final tee = pp.children.isEmpty || [pp.children.first, pp.children.last].any((id) => ((m.nodes[id]?.rect.center.dy ?? cy) - py) * sy <= 0);
      final k = math.min(8.0, math.min((mx - px).abs(), (cy - py).abs() / (tee ? 1 : 2)));
      path.moveTo(px, py);
      if (tee) {
        path.lineTo(mx, py);
      } else {
        path
          ..lineTo(mx - sx * k, py)
          ..quadraticBezierTo(mx, py, mx, py + sy * k);
      }
      path
        ..lineTo(mx, cy - sy * k)
        ..quadraticBezierTo(mx, cy, mx + sx * k, cy)
        ..lineTo(cx, cy);
    case Connector.curve:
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
      } else if (textOnly) {
        final x = lhs ? p.left : p.right, e = lhs ? r.right : r.left, mx = (x + e) / 2;
        path
          ..moveTo(x, p.center.dy)
          ..cubicTo(mx, p.center.dy, mx, r.center.dy, e, r.center.dy);
      } else {
        final u = gapX;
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
    case Connector.elbow:
      final px = lhs ? p.left : p.right, cx = lhs ? r.right : r.left;
      final mx = (px + cx) / 2;
      path
        ..moveTo(px, p.center.dy)
        ..lineTo(mx, p.center.dy)
        ..lineTo(mx, r.center.dy)
        ..lineTo(cx, r.center.dy);
    case Connector.straight || Connector.brace:
      path
        ..moveTo(lhs ? p.left : p.right, p.center.dy)
        ..lineTo(lhs ? r.right : r.left, r.center.dy);
  }
  return path;
}

/// 브레이스 선: 부모 × 배치 쪽(방사형 루트는 좌우 따로)마다 괄호 하나 + 부모 끝에서 뾰족한 끝까지 짧은 직선.
/// 자식 하나이거나 묶음이 16 미만이면 자식마다 직선. 떠 있는 토픽·자식 없는 부모는 없음. (경로, 색을 따를 첫 자식 id)
List<(Path, String)> bracePaths(MapLayout m) {
  final out = <(Path, String)>[];
  for (final pp in m.nodes.values) {
    final groups = <bool, List<Placed>>{};
    for (final id in pp.children) {
      final c = m.nodes[id];
      if (c == null || m.detached.contains(id)) continue;
      if (c.free) {
        out.add((edgePath(m, pp, c, Connector.elbow, 0), id)); // 자유 배치로 따로 옮긴 자식은 괄호 묶음에서 빼고 마주 보는 변끼리
        continue;
      }
      (groups[m.down ? false : c.left] ??= []).add(c);
    }
    for (final MapEntry(key: lhs, value: kids) in groups.entries) {
      final p = pp.rect;
      final path = Path();
      if (m.down) {
        final up = m.up;
        final left = kids.map((c) => c.rect.left).reduce(math.min), right = kids.map((c) => c.rect.right).reduce(math.max);
        final near = up ? kids.map((c) => c.rect.bottom).reduce(math.max) : kids.map((c) => c.rect.top).reduce(math.min);
        final py = up ? p.top : p.bottom;
        if (kids.length == 1 || right - left < 16) {
          for (final c in kids) {
            path.addPath(edgePath(m, pp, c, Connector.straight, 0), Offset.zero);
          }
        } else {
          final by = (py + near) / 2;
          final b = Rect.fromLTRB(left, by - bracketW / 2, right, by + bracketW / 2);
          final tip = right - left < 28 ? (left + right) / 2 : p.center.dx.clamp(left + 14, right - 14); // 뾰족한 끝은 부모 앞(곧은 선)
          path
            ..addPath(bracketPath(b, up ? Tip.down : Tip.up, tip), Offset.zero)
            ..moveTo(p.center.dx, py)
            ..lineTo(tip, up ? b.bottom : b.top);
        }
      } else {
        final top = kids.map((c) => c.rect.top).reduce(math.min), bottom = kids.map((c) => c.rect.bottom).reduce(math.max);
        final near = lhs ? kids.map((c) => c.rect.right).reduce(math.max) : kids.map((c) => c.rect.left).reduce(math.min);
        final px = lhs ? p.left : p.right;
        if (kids.length == 1 || bottom - top < 16) {
          for (final c in kids) {
            path.addPath(edgePath(m, pp, c, Connector.straight, 0), Offset.zero);
          }
        } else {
          final bx = (px + near) / 2;
          final b = Rect.fromLTRB(bx - bracketW / 2, top, bx + bracketW / 2, bottom);
          final tip = bottom - top < 28 ? (top + bottom) / 2 : p.center.dy.clamp(top + 14, bottom - 14); // 뾰족한 끝은 부모 옆(곧은 선)
          path
            ..addPath(bracketPath(b, lhs ? Tip.right : Tip.left, tip), Offset.zero)
            ..moveTo(px, p.center.dy)
            ..lineTo(lhs ? b.right : b.left, tip);
        }
      }
      out.add((path, kids.first.id));
    }
  }
  return out;
}
