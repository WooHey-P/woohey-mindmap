// 맵 움직임: 배치가 바뀌면 지금 보이는 자리에서 새 자리로 미끄러진다(소개 페이지 체험 맵과 같은 곡선).
// 순수 계산만 둔다(위젯 없이 테스트) — 시계·그리기는 map_view.dart MapController.
import 'dart:ui' show Offset, Rect, lerpDouble;

import 'package:flutter/animation.dart' show Curves;

import 'layout.dart';

/// 배치·화면 이동(소개 페이지 --dur-mid) — 편집은 연달아 하니 구경용 --dur-slow(520ms)보다 짧게
const motionMove = Duration(milliseconds: 320);

/// 색·모양 바꾸기(소개 페이지 --dur-mid)
const motionStyle = Duration(milliseconds: 320);

/// 소개 페이지 home.js ease(3차 ease-in-out)
const motionCurve = Curves.easeInOutCubic;

/// 꺼지면 모든 움직임을 즉시 끝낸다(테스트 공통 설정이 끈다 — 결과 자리를 바로 본다)
bool mapMotion = true;

/// 새로 생긴·사라지는 노드의 크기(자라 나오고 줄어들며 들어간다)
const _small = 0.6;

/// 한 번에 생기고 사라지는 노드가 이보다 많으면 크기는 그대로 두고 흐려지기만 한다.
/// 노드마다 크기를 바꿔 그리면 웹에서 노드 수만큼 느려진다(하위 100개 접기: 프레임 간격 평균 8ms → 33ms)
const motionScaleMax = 10;

/// 노드 한 개의 보이는 모습: 자리, 불투명도, 크기 배율(가운데 기준)
typedef Pose = ({Placed p, double a, double s});

/// 배치 전환 한 장면. [from] = 전환을 시작할 때 보이던 모습(사라지는 노드 포함), [to] = 새 배치, [t] = 곡선을 적용한 진행(0..1).
/// 새 노드는 부모 가운데에서 자라 나오고(임시 노드가 진짜 노드로 바뀌면 그 자리에서 이어서),
/// 사라지는 노드는 [to]에 남은 가장 가까운 조상 가운데로 줄어들며 들어간다(조상이 없으면 제자리에서 흐려진다).
/// 돌려주는 배치의 nodes에는 사라지는 노드도 들어 있다(선이 함께 줄어든다) — 탐색·적중은 [to]로 한다.
/// [before](전환 전 배치)를 주면 prev = 같은 자리에 옛 선 모양(왼쪽 가지·세로·꺾은 점 등)을 실은 배치 — 선 모양이 바뀌는 선은 둘을 겹쳐 흐리게 넘긴다
({MapLayout layout, MapLayout? prev, Map<String, ({double a, double s})> fx}) lerpLayout(MapLayout to, Map<String, Pose> from, double t, {String? pendingId, MapLayout? before}) {
  final nodes = <String, Placed>{};
  final fx = <String, ({double a, double s})>{};
  // 임시 노드(입력 중 자리)가 사라지고 같은 부모에 새 노드가 생겼으면 그 노드는 임시 노드 자리에서 이어 간다
  final pend = pendingId == null || to.nodes.containsKey(pendingId) ? null : from[pendingId];
  String? handoff;
  if (pend != null) {
    for (final p in to.nodes.values) {
      if (!from.containsKey(p.id) && p.parent == pend.p.parent) {
        handoff = p.id;
        break;
      }
    }
  }
  final gone = [for (final g in from.values) if (!to.nodes.containsKey(g.p.id) && g.p.id != pendingId && g.p.id != handoff) g];
  final born = to.nodes.keys.where((id) => !from.containsKey(id) && id != handoff).length;
  final small = born + gone.length > motionScaleMax ? 1.0 : _small;
  final starts = <String, Pose>{};
  Pose start(Placed p) {
    final known = starts[p.id] ?? from[p.id];
    if (known != null) return known;
    if (p.id == handoff) {
      // 글이 붙는 쪽 끝을 맞춘다(왼쪽 가지는 오른쪽 끝) — 크기가 달라도 글자가 제자리에서 이어지게
      final q = pend!.p.rect;
      final r = p.left ? Rect.fromLTWH(q.right - p.rect.width, q.top, p.rect.width, p.rect.height) : Rect.fromLTWH(q.left, q.top, p.rect.width, p.rect.height);
      return starts[p.id] = (p: Placed(p.id, r, p.left, p.parent, p.children), a: pend.a, s: pend.s);
    }
    final pp = p.parent == null ? null : to.nodes[p.parent];
    final c = pp == null ? p.rect.center : start(pp).p.rect.center; // 부모가 지금 있던 가운데
    return starts[p.id] = (p: Placed(p.id, Rect.fromCenter(center: c, width: p.rect.width, height: p.rect.height), p.left, p.parent, p.children), a: 0, s: small);
  }

  // 가운데는 미끄러지고, 커지는 쪽은 처음부터 새 크기(글자·접힘 표시가 새 크기로 놓여 상자를 넘치지 않게), 작아지는 쪽만 서서히
  Rect rectAt(Rect a, Rect b) => Rect.fromCenter(
        center: Offset.lerp(a.center, b.center, t)!,
        width: b.width >= a.width ? b.width : lerpDouble(a.width, b.width, t)!,
        height: b.height >= a.height ? b.height : lerpDouble(a.height, b.height, t)!,
      );
  for (final p in to.nodes.values) {
    final a = start(p);
    final r = rectAt(a.p.rect, p.rect);
    final pp = p.parent == null ? null : to.nodes[p.parent];
    final dp = pp == null ? Offset.zero : start(pp).p.rect.center - pp.rect.center, dn = a.p.rect.center - p.rect.center;
    nodes[p.id] = _at(p, r, _route(a.p.route, p.route, dp, dn, t));
    fx[p.id] = (a: lerpDouble(a.a, 1, t)!, s: lerpDouble(a.s, 1, t)!);
  }
  // 사라지는 노드: [to]에 남은 가장 가까운 조상 쪽으로
  Offset? sink(Pose g) {
    for (var id = g.p.parent; id != null; id = from[id]?.p.parent) {
      final keep = to.nodes[id];
      if (keep != null) return keep.rect.center;
      if (!from.containsKey(id)) break;
    }
    return null;
  }

  final detached = {...to.detached};
  for (final g in gone) {
    final r0 = g.p.rect;
    final c = Offset.lerp(r0.center, sink(g) ?? r0.center, t)!;
    nodes[g.p.id] = _at(g.p, r0.shift(c - r0.center), null, children: const []);
    fx[g.p.id] = (a: lerpDouble(g.a, 0, t)!, s: lerpDouble(g.s, small, t)!);
  }
  // 사라지는 노드의 선은 지금 부모 자리로 다시 잇는다(꺾은 점도 부모·자신이 옮긴 만큼)
  for (final g in gone) {
    final route = g.p.route;
    if (route == null) continue;
    final pp = g.p.parent == null ? null : nodes[g.p.parent];
    final p0 = g.p.parent == null ? null : from[g.p.parent]?.p.rect.center;
    final dp = pp == null || p0 == null ? Offset.zero : pp.rect.center - p0;
    final dn = nodes[g.p.id]!.rect.center - g.p.rect.center;
    nodes[g.p.id] = _at(nodes[g.p.id]!, nodes[g.p.id]!.rect, _shiftRoute(route, dp, dn), children: const []);
  }
  for (final g in gone) {
    if (g.p.parent != null && !nodes.containsKey(g.p.parent)) detached.add(g.p.id); // 부모도 없으면 선 없이
  }
  // 옛 선 모양: 지금 자리 + 전환 전 방향 정보·부모(꺾은 점은 부모·자신이 옮긴 만큼)
  MapLayout? prev;
  if (before != null) {
    final pn = <String, Placed>{};
    for (final f in from.values) {
      final now = nodes[f.p.id];
      if (now == null) continue;
      final o = f.p, route = o.route;
      final par = o.parent == null ? null : nodes[o.parent];
      final p0 = o.parent == null ? null : from[o.parent]?.p.rect.center;
      final dp = par == null || p0 == null ? Offset.zero : par.rect.center - p0;
      pn[o.id] = Placed(o.id, now.rect, o.left, o.parent, o.children,
          flow: o.flow, sibDir: o.sibDir, route: route == null ? null : _shiftRoute(route, dp, now.rect.center - o.rect.center), indent: o.indent, free: o.free);
    }
    prev = MapLayout(pn, before.rootId, before.bounds, const [], before.down, before.detached, before.up, before.spatial);
  }
  return (
    layout: MapLayout(nodes, to.rootId, to.bounds, _decos(to.decos, from, to, t), to.down, detached, to.up, to.spatial, to.cells),
    prev: prev,
    fx: fx,
  );
}

/// 선 모양이 같은가(같은 부모·방향 정보·배치 종류) — 다르면 옛 모양과 새 모양을 겹쳐 흐리게 넘긴다
bool sameEdgeStyle(MapLayout a, Placed x, MapLayout b, Placed y) =>
    x.parent == y.parent &&
    x.left == y.left &&
    x.flow == y.flow &&
    x.indent == y.indent &&
    x.free == y.free &&
    (x.route == null) == (y.route == null) &&
    (x.route?.length ?? 0) == (y.route?.length ?? 0) &&
    a.down == b.down &&
    a.up == b.up &&
    a.spatial == b.spatial;

Placed _at(Placed p, Rect r, List<Offset>? route, {List<String>? children}) =>
    Placed(p.id, r, p.left, p.parent, children ?? p.children, flow: p.flow, sibDir: p.sibDir, route: route, indent: p.indent, free: p.free);

/// 꺾은 점: 앞 점은 부모가, 끝 점은 내가 옮긴 만큼(사이는 고르게 나눠)
List<Offset> _shiftRoute(List<Offset> r, Offset dp, Offset dn) => [
      for (var i = 0; i < r.length; i++) r[i] + Offset.lerp(dp, dn, r.length == 1 ? 1 : i / (r.length - 1))!,
    ];

/// 선의 꺾은 점 보간: 점 수가 같으면 점끼리, 아니면 새 선을 시작 자리만큼 옮겨 놓고 거기서
List<Offset>? _route(List<Offset>? a, List<Offset>? b, Offset dp, Offset dn, double t) {
  if (b == null || b.isEmpty || t >= 1) return b;
  final a0 = a != null && a.length == b.length ? a : _shiftRoute(b, dp, dn);
  return [for (var i = 0; i < b.length; i++) Offset.lerp(a0[i], b[i], t)!];
}

/// 장식(경계 상자·요약 괄호): 같은 노드·종류끼리 보간, 새 장식은 바로 새 자리
List<DecoBox> _decos(List<DecoBox> next, Map<String, Pose> from, MapLayout to, double t) {
  if (t >= 1) return next;
  return [
    for (final d in next)
      () {
        // 장식은 묶은 노드를 따라간다: 그 노드가 옮긴 만큼 시작 자리를 되돌려 놓는다
        final owner = d.owners.isNotEmpty ? d.owners.first : d.id;
        final a = from[owner]?.p.rect.center, b = to.nodes[owner]?.rect.center;
        final back = a == null || b == null ? Offset.zero : (a - b) * (1 - t);
        return DecoBox(d.id, d.summary, d.rect.shift(back), bracket: d.bracket?.shift(back), left: d.left, down: d.down, up: d.up, text: d.text, owners: d.owners);
      }(),
  ];
}
