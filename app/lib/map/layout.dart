// 맵 배치(오른쪽 트리 · 양쪽 방사형 · 아래로 조직도)와 방향키 탐색. 화면 전용(파일에 안 씀).
// 크기는 호출자가 잰다(글자 측정은 Flutter 쪽). 순수 Dart라 위젯 없이 테스트한다.
import 'dart:math';
import 'dart:ui' show Offset, Rect, Size;

/// 배치: 오른쪽 트리(논리도) · 양쪽 방사형(마인드맵) · 아래로 조직도 · 왼쪽 트리 · 위로 조직도. 이름이 파일 값(layout.structure) — 뒤에 붙이기만
enum MapStructure {
  right('오른쪽 트리'),
  radial('양쪽 방사형'),
  down('아래로 조직도'),
  left('왼쪽 트리'),
  up('위로 조직도'),
  indent('트리 구조도'),
  timeline('타임라인'),
  fishbone('피시본'),
  treeTable('트리 테이블'),
  matrix('행렬'),
  grid('격자');

  final String label;
  const MapStructure(this.label);
  bool get vertical => this == down || this == up;

  /// 새 배치: 노드마다 방향 정보, 공간 탐색
  bool get spatial => this == indent || this == timeline || this == fishbone || cellular;

  /// 칸 배치
  bool get cellular => this == treeTable || this == matrix || this == grid;

  /// ⇧⌘L 순환 = 나무형 5종(새 배치에서는 오른쪽 트리로 — 계획 사소 13)
  MapStructure get next => cycle.contains(this) ? cycle[(cycle.indexOf(this) + 1) % cycle.length] : right;
  static const cycle = [right, left, radial, down, up];
  static const gallery = [right, left, radial, down, up, indent, timeline, fishbone, treeTable, matrix, grid];
  static MapStructure? byName(Object? n) => values.where((v) => v.name == n).firstOrNull;
}

/// 연결선 모양(layout.connector). 없으면 구조 기본(가로 = 가지, 세로 = 꺾은 선)
enum Connector {
  branch('가지'), // 루트 → 주제는 곡선, 그 아래는 모서리가 둥근 꺾은 선
  curve('곡선'),
  elbow('꺾은 선'),
  straight('직선'),
  brace('중괄호');

  final String label;
  const Connector(this.label);
  static Connector? byName(Object? n) => values.where((v) => v.name == n).firstOrNull;
}

Connector defaultConnector(MapStructure s) => s.vertical || s.spatial ? Connector.elbow : Connector.branch;

/// 방향(새 배치): 자식 쪽·다음 형제 쪽
enum Dir { right, left, down, up }

/// 형제 구간 장식: 자식 from..to(보이는 자식 번호)를 범위 상자 또는 요약 괄호로
class LGroup {
  final String id; // 장식 id(b_·s_)
  final int from, to;
  final bool summary; // false = 범위 상자
  final Size? size; // 요약 글자 상자 크기
  final String? text; // 요약 글자 / 범위 제목
  const LGroup(this.id, this.from, this.to, {this.summary = false, this.size, this.text});
}

class LNode {
  final String id;
  final Size size;
  final List<LNode> children; // 접힌 노드는 호출자가 비워서 넘긴다(보이는 노드만)
  final bool boundary; // 꾸밈 경계: 이 노드 + 하위 전체를 상자로
  final Size? summary; // 꾸밈 요약 글자 상자 크기(호출자가 잰다). 자식 전체를 괄호로 묶고 바깥쪽에 둔다
  final double boundaryTitle; // 경계 제목 높이(없으면 0) — 상자 위쪽에 그만큼 자리를 더 둔다
  final List<LGroup> groups; // 자식 일부 구간 장식
  bool hiddenKids = false; // 접혀서 자식을 숨김(확장 버튼이 있다) — 새 배치는 그 아래에 버튼 자리를 비운다
  LNode(this.id, this.size, [this.children = const [], this.boundary = false, this.summary, this.boundaryTitle = 0, this.groups = const []]);
}

/// 꾸밈 장식 위치. 세션 노드가 아니다(탐색·히트·의미 트리에 넣지 않는다)
class DecoBox {
  final String id; // 꾸밈이 달린 노드
  final bool summary; // false = 경계 상자
  final Rect rect; // 경계 상자 / 요약 글자 상자
  final Rect? bracket; // 요약 괄호
  final bool left;
  final bool down; // 조직도: 괄호가 아래로(가로)
  final bool up; // 위로 조직도: 괄호가 위로
  final String? text; // 구간 장식의 글자(노드 꾸밈이 아니므로 직접 싣는다)
  final Set<String> owners; // 형제 구간 장식이 묶은 자식 id(노드 장식은 비어 있고 id가 그 노드) — 자유 배치 겹침 판정에서 따라오는 장식 거르기
  DecoBox(this.id, this.summary, this.rect, {this.bracket, this.left = false, this.down = false, this.up = false, this.text, this.owners = const {}});
}

const boundaryPad = 10.0; // 경계 상자 안쪽 여백
const bracketW = 12.0; // 요약 괄호 폭
const summaryGap = 8.0; // 묶음 ↔ 괄호 ↔ 글자
double boundaryTitleSpace = 25; // 구간 범위 제목 자리(앱이 글꼴에 맞춰 넣는다 — map_view boundaryTitleH)

class Placed {
  final String id;
  final Rect rect;
  final bool left; // 루트 왼쪽 가지
  final String? parent;
  final List<String> children;
  // 새 배치만 채운다. null이면 옛 배치 규칙(m.down·left)
  final Dir? flow; // 내 자식 쪽 — 확장 버튼·+ 자식 버튼
  final Dir? sibDir; // 나의 다음 형제가 있는 쪽 — 끌어 놓기 앞뒤·+ 형제 버튼
  final List<Offset>? route; // 부모 → 나 선(배치가 계산한 꺾은 점, 직선으로 잇는다)
  final bool indent; // 트리 구조도 선(부모 왼쪽 아래에서 내 왼쪽 가운데로)
  final bool free; // 자유 배치로 부모와 따로 옮겨짐 — 부모 → 나 선은 마주 보는 변끼리
  Placed(this.id, this.rect, this.left, this.parent, this.children, {this.flow, this.sibDir, this.route, this.indent = false, this.free = false});

  /// 옮긴 사본(떠 있는 토픽 하위 합치기·자유 배치)
  Placed shifted(Offset d, {bool? left, String? parent, bool? free}) => Placed(id, rect.shift(d), left ?? this.left, parent ?? this.parent, children,
      flow: flow, sibDir: sibDir, route: route?.map((p) => p + d).toList(), indent: indent, free: free ?? this.free);
}

class MapLayout {
  final Map<String, Placed> nodes;
  final String rootId;
  final Rect bounds; // 노드 + 장식
  final List<DecoBox> decos;
  final bool down; // 세로 조직도(아래·위 — 연결선·확장 버튼·방향키가 세로)
  final Set<String> detached; // 떠 있는 토픽(부모와 잇는 선 없이 자기 자리)
  final bool up; // 위로 조직도(자식이 위)
  final bool spatial; // 새 배치: 공간 탐색, 중괄호 대신 꺾은 선
  final List<(Rect, bool)> cells; // 칸 배치: (칸, 머리 칸인가)
  MapLayout(this.nodes, this.rootId, this.bounds, [this.decos = const [], this.down = false, this.detached = const {}, this.up = false, this.spatial = false, this.cells = const []]);
}

/// 간격 배율(맵 설정 「촘촘하게」 — 앱이 배치 직전에 넣는다, boundaryTitleSpace와 같은 방식).
/// shortcut: 전역 상태 — 구조 썸네일도 마지막 맵 배율로 그린다(같은 화면이라 괜찮다). 맵을 여럿 동시에 그리게 되면 LNode·layoutMap 인자로
double layoutSpacing = 1;

/// 자유 배치 오프셋(노드 id → 자동 자리에서 하위째 옮긴 거리 — 앱이 배치 직전에 넣는다, 지원 구조·.whmind·자유 배치 켬일 때만).
/// shortcut: 전역 상태(layoutSpacing과 같다) — 썸네일은 호출 때 빈 값으로 바꿔 그린다
Map<String, Offset> layoutOffsets = const {};
double get gapX => 30.0 * layoutSpacing; // 노드 ↔ 자식
double get mainGapX => 60.0 * layoutSpacing; // 루트 ↔ 주가지
double get gapY => 8.0 * layoutSpacing; // 형제 사이
double get mainGapY => 20.0 * layoutSpacing; // 주가지 사이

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

// 형제 구간 범위 상자가 이웃 가지와 겹치지 않게 구간 앞뒤로 두는 자리(오른쪽 트리·방사형 — 조직도는 겹침 회피 없음)
double _groupBefore(LNode n, int i) =>
    n.groups.where((g) => !g.summary && g.from == i).fold(0.0, (a, g) => a + boundaryPad + ((g.text ?? '').isEmpty ? 0 : boundaryTitleSpace));
double _groupAfter(LNode n, int i) => n.groups.where((g) => !g.summary && g.to == i).fold(0.0, (a, g) => a + boundaryPad);
double _groupSpace(LNode n) {
  var s = 0.0;
  for (var i = 0; i < n.children.length; i++) {
    s += _groupBefore(n, i) + _groupAfter(n, i);
  }
  return s;
}

double get downGapX => 16.0 * layoutSpacing; // 조직도: 형제 사이
double get downGapY => 40.0 * layoutSpacing; // 조직도: 부모 ↔ 자식

/// side: 양쪽 방사형(왼쪽 여부는 sides 표, 없으면 오른쪽 — 왼쪽 트리는 전부 true). down: 세로 조직도, up이면 자식이 위
MapLayout layoutMap(LNode root, {required bool side, bool down = false, bool up = false, Map<String, bool> sides = const {}, MapStructure? structure}) {
  switch (structure) {
    case MapStructure.indent:
      final nodes = <String, Placed>{};
      _indentTree(root, Offset.zero, null, nodes, Dir.down);
      return _decorate(root, nodes, spatial: true);
    case MapStructure.timeline:
      return _layoutTimeline(root);
    case MapStructure.fishbone:
      return _layoutFishbone(root);
    case MapStructure.treeTable:
      return _layoutTable(root);
    case MapStructure.matrix:
      return _layoutMatrix(root);
    case MapStructure.grid:
      return _layoutGrid(root);
    case MapStructure.right || MapStructure.radial || MapStructure.down || MapStructure.left || MapStructure.up || null:
      break;
  }
  if (down) return _layoutDown(root, up);
  final nodes = <String, Placed>{};
  final heights = <String, double>{};
  double h(LNode n, double gap) {
    final kids = n.children;
    var sum = 0.0;
    for (final c in kids) {
      sum += h(c, gapY);
    }
    if (kids.length > 1) sum += gap * (kids.length - 1);
    sum += _groupSpace(n); // 형제 구간 범위 상자 자리(위: 여백+제목, 아래: 여백)
    var hh = max(n.size.height, sum);
    if (n.summary != null) hh = max(hh, n.summary!.height);
    if (n.boundary) hh += 2 * boundaryPad + n.boundaryTitle;
    return heights[n.id] = hh;
  }

  void place(LNode n, double x, double centerY, bool left, String? parent) {
    if (n.boundary) centerY += n.boundaryTitle / 2; // 경계 제목 자리만큼 내용을 아래로
    final rect = left
        ? Rect.fromLTWH(x - n.size.width, centerY - n.size.height / 2, n.size.width, n.size.height)
        : Rect.fromLTWH(x, centerY - n.size.height / 2, n.size.width, n.size.height);
    nodes[n.id] = Placed(n.id, rect, left, parent, [for (final c in n.children) c.id]);
    final total = n.children.fold<double>(0, (a, c) => a + heights[c.id]!) + gapY * max(0, n.children.length - 1) + _groupSpace(n);
    var y = centerY - total / 2;
    final cx = left ? rect.left - gapX : rect.right + gapX;
    for (var i = 0; i < n.children.length; i++) {
      final c = n.children[i];
      y += _groupBefore(n, i);
      final ch = heights[c.id]!;
      place(c, cx, y + ch / 2, left, n.id);
      y += ch + gapY + _groupAfter(n, i);
    }
  }

  final rootRect = Rect.fromCenter(center: Offset.zero, width: root.size.width, height: root.size.height);
  // 주가지 형제 구간은 한쪽에 모은다(구간 첫 가지의 쪽) — 양쪽에 걸치면 상자 하나가 구간 밖 가지를 덮는다
  // 겹치는 구간들은 먼저 하나로 합친 뒤(생성 순서와 무관) 합친 구간 전체를 그 첫 가지 쪽으로
  if (side && root.groups.isNotEmpty) {
    sides = {...sides};
    final spans = [
      for (final g in root.groups)
        if (g.from >= 0 && g.to < root.children.length && g.from <= g.to) (g.from, g.to),
    ]..sort((x, y) => x.$1.compareTo(y.$1));
    final merged = <(int, int)>[];
    for (final sp in spans) {
      if (merged.isNotEmpty && sp.$1 <= merged.last.$2) {
        merged.last = (merged.last.$1, max(merged.last.$2, sp.$2));
      } else {
        merged.add(sp);
      }
    }
    for (final (a, b) in merged) {
      final s0 = sides[root.children[a].id] == true;
      for (var i = a; i <= b; i++) {
        sides[root.children[i].id] = s0;
      }
    }
  }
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
    // 주가지 형제 구간 범위도 자리를 비운다(원래 자식 번호 기준)
    double before(LNode c) => _groupBefore(root, root.children.indexOf(c));
    double after(LNode c) => _groupAfter(root, root.children.indexOf(c));
    final total = kids.fold<double>(0, (a, c) => a + heights[c.id]! + before(c) + after(c)) + mainGapY * max(0, kids.length - 1);
    var y = -total / 2;
    final x = left ? rootRect.left - mainGapX : rootRect.right + mainGapX;
    for (final c in kids) {
      y += before(c);
      final ch = heights[c.id]!;
      place(c, x, y + ch / 2, left, root.id);
      y += ch + mainGapY + after(c);
    }
  }
  return _decorate(root, nodes);
}

/// 아래로 조직도: 루트가 위, 자식은 한 줄 아래에 가운데 맞춰 가로로. up이면 노드를 위아래로 뒤집은 뒤 장식(요약은 위로)
MapLayout _layoutDown(LNode root, bool up) {
  final nodes = <String, Placed>{};
  final widths = <String, double>{};
  double w(LNode n) {
    var sum = 0.0;
    for (final c in n.children) {
      sum += w(c);
    }
    if (n.children.length > 1) sum += downGapX * (n.children.length - 1);
    var ww = max(n.size.width, sum);
    if (n.summary != null) ww = max(ww, n.summary!.width);
    if (n.boundary) ww += 2 * boundaryPad;
    return widths[n.id] = ww;
  }

  void place(LNode n, double cx, double top, String? parent) {
    if (n.boundary) top += boundaryPad + n.boundaryTitle;
    final rect = Rect.fromLTWH(cx - n.size.width / 2, top, n.size.width, n.size.height);
    nodes[n.id] = Placed(n.id, rect, false, parent, [for (final c in n.children) c.id]);
    final total = n.children.fold<double>(0, (a, c) => a + widths[c.id]!) + downGapX * max(0, n.children.length - 1);
    var x = cx - total / 2;
    for (final c in n.children) {
      final cw = widths[c.id]!;
      place(c, x + cw / 2, rect.bottom + downGapY, n.id);
      x += cw + downGapX;
    }
  }

  w(root);
  place(root, 0, -root.size.height / 2, null);
  if (up) {
    for (final p in nodes.values.toList()) {
      nodes[p.id] = Placed(p.id, Rect.fromLTRB(p.rect.left, -p.rect.bottom, p.rect.right, -p.rect.top), false, p.parent, p.children);
    }
  }
  return _decorate(root, nodes, down: true, up: up);
}

/// 장식: 아래에서 위로 하위 영역을 모아 요약 괄호·글자, 경계 상자를 둔다.
/// shortcut: 장식끼리·이웃 가지와의 겹침 회피는 없다 — 거슬리면 배치 단계에서 여백 계산
MapLayout _decorate(LNode root, Map<String, Placed> nodes, {bool down = false, bool up = false, bool spatial = false, List<(Rect, bool)> cells = const []}) {
  // 자유 배치: 루트부터 내려가며 (조상 오프셋 합 + 자기 오프셋)만큼 옮긴다 — 장식·bounds는 옮긴 뒤 계산. 루트 오프셋은 쓰지 않는다
  if (layoutOffsets.isNotEmpty) {
    void go(String id, Offset acc) {
      final p = nodes[id];
      if (p == null) return;
      final own = p.parent == null ? Offset.zero : (layoutOffsets[id] ?? Offset.zero);
      final o = acc + own;
      if (o != Offset.zero || own != Offset.zero) nodes[id] = p.shifted(o, free: own != Offset.zero); // 조상과 상쇄돼도 자기 오프셋이 있으면 free
      for (final c in p.children) {
        go(c, o);
      }
    }

    go(root.id, Offset.zero);
  }
  // 세로 요약 괄호·글자: 아래로(조직도) 또는 위로(위로 조직도)
  (Rect, Rect) vertical(Rect base, Size sz) {
    if (up) {
      final br = Rect.fromLTWH(base.left, base.top - summaryGap - bracketW, base.width, bracketW);
      return (br, Rect.fromLTWH(base.center.dx - sz.width / 2, br.top - summaryGap - sz.height, sz.width, sz.height));
    }
    final br = Rect.fromLTWH(base.left, base.bottom + summaryGap, base.width, bracketW);
    return (br, Rect.fromLTWH(base.center.dx - sz.width / 2, br.bottom + summaryGap, sz.width, sz.height));
  }

  final decos = <DecoBox>[];
  Rect post(LNode n) {
    final self = nodes[n.id]!;
    Rect? kids;
    final areas = <Rect>[];
    for (final c in n.children) {
      final r = post(c);
      areas.add(r);
      kids = kids == null ? r : kids.expandToInclude(r);
    }
    var area = kids == null ? self.rect : self.rect.expandToInclude(kids);
    // 형제 구간: 그 자식들 영역을 묶어 범위 상자·요약 괄호(겹침 회피 없음 — 위 shortcut과 같다)
    for (final g in n.groups) {
      if (g.from < 0 || g.to >= areas.length || g.from > g.to) continue;
      var base = areas[g.from];
      for (var i = g.from + 1; i <= g.to; i++) {
        base = base.expandToInclude(areas[i]);
      }
      final l = nodes[n.children[g.from].id]!.left;
      if (!g.summary) {
        final t = (g.text ?? '').isEmpty ? 0.0 : boundaryTitleSpace;
        final r = Rect.fromLTRB(base.left - boundaryPad, base.top - boundaryPad - t, base.right + boundaryPad, base.bottom + boundaryPad);
        decos.add(DecoBox(g.id, false, r, left: l, text: g.text, owners: {for (var i = g.from; i <= g.to; i++) n.children[i].id}));
        area = area.expandToInclude(r);
        continue;
      }
      final sz = g.size ?? Size.zero;
      final Rect br, lr;
      if (down) {
        (br, lr) = vertical(base, sz);
      } else {
        br = l ? Rect.fromLTWH(base.left - summaryGap - bracketW, base.top, bracketW, base.height) : Rect.fromLTWH(base.right + summaryGap, base.top, bracketW, base.height);
        lr = l
            ? Rect.fromLTWH(br.left - summaryGap - sz.width, base.center.dy - sz.height / 2, sz.width, sz.height)
            : Rect.fromLTWH(br.right + summaryGap, base.center.dy - sz.height / 2, sz.width, sz.height);
      }
      decos.add(DecoBox(g.id, true, lr, bracket: br, left: l, down: down, up: up, text: g.text, owners: {for (var i = g.from; i <= g.to; i++) n.children[i].id}));
      area = area.expandToInclude(lr);
    }
    final sz = n.summary;
    if (sz != null && down) {
      final (br, lr) = vertical(kids ?? self.rect, sz);
      decos.add(DecoBox(n.id, true, lr, bracket: br, down: true, up: up));
      area = area.expandToInclude(lr);
    } else if (sz != null) {
      final base = kids ?? self.rect; // 접혀서 자식이 없으면 그 노드 옆
      final l = self.left;
      final br = l
          ? Rect.fromLTWH(base.left - summaryGap - bracketW, base.top, bracketW, base.height)
          : Rect.fromLTWH(base.right + summaryGap, base.top, bracketW, base.height);
      final lr = l
          ? Rect.fromLTWH(br.left - summaryGap - sz.width, base.center.dy - sz.height / 2, sz.width, sz.height)
          : Rect.fromLTWH(br.right + summaryGap, base.center.dy - sz.height / 2, sz.width, sz.height);
      decos.add(DecoBox(n.id, true, lr, bracket: br, left: l));
      area = area.expandToInclude(lr);
    }
    if (n.boundary) {
      area = area.inflate(boundaryPad);
      area = Rect.fromLTRB(area.left, area.top - n.boundaryTitle, area.right, area.bottom);
      decos.add(DecoBox(n.id, false, area, left: self.left));
    }
    return area;
  }

  var b = post(root);
  for (final p in nodes.values) {
    b = b.expandToInclude(p.rect);
  }
  for (final (c, _) in cells) {
    b = b.expandToInclude(c);
  }
  return MapLayout(nodes, root.id, b, decos, down, const {}, up, spatial, cells);
}

// ---------- 새 배치 ----------
const indentStep = 24.0; // 트리 구조도 들여쓰기 — 간격 배율을 곱하지 않는다(확장 버튼 자리 3..21을 자식 본문이 덮지 않게)
double get axisGap => 26.0 * layoutSpacing; // 타임라인 축 ↔ 주가지
double get boneStub => 16.0 * layoutSpacing; // 피시본 뼈 ↔ 자식
const boneAngle = pi / 3; // 피시본 뼈: 등뼈(가로)에서 60°

/// 트리 구조도: n을 왼쪽 위 at에 두고 자식은 아래로 한 줄씩 들여 쓴다. dir = up이면 위로(부모가 아래). 반환 = 하위 전체 외곽
Rect _indentTree(LNode n, Offset at, String? parent, Map<String, Placed> nodes, Dir dir, {List<Offset>? route, bool indent = false, Dir? sib}) {
  final up = dir == Dir.up;
  final pad = n.boundary ? boundaryPad : 0.0;
  // 아래로 놓고(위쪽은 그 자리에서 위아래 뒤집기) 외곽을 잰다
  final local = <String, Placed>{};
  double place(LNode x, double left, double top, String? par, bool first) {
    final tp = x.boundary ? boundaryPad + x.boundaryTitle : 0.0;
    final rect = Rect.fromLTWH(left, top + tp, x.size.width, x.size.height);
    local[x.id] = Placed(x.id, rect, false, par, [for (final c in x.children) c.id], flow: dir, sibDir: dir, indent: !first);
    var y = rect.bottom + gapY;
    for (final c in x.children) {
      y = place(c, left + indentStep, y, x.id, false) + gapY;
    }
    // 접힌 노드는 아래 확장 버튼(노드 끝 + 15)까지 비운다 — 다음 형제가 덮지 않게
    final bottom = max(x.hiddenKids ? rect.bottom + 16 : rect.bottom, y - gapY) + (x.boundary ? boundaryPad : 0);
    return max(bottom, top + tp + max(x.size.height, x.summary?.height ?? 0));
  }

  final bottom = place(n, 0, 0, parent, true);
  var box = Rect.fromLTRB(0, 0, 0, bottom);
  for (final p in local.values) {
    box = box.expandToInclude(p.rect);
  }
  box = box.inflate(pad);
  for (final p in local.values) {
    var r = p.rect;
    if (up) r = Rect.fromLTRB(r.left, -r.bottom, r.right, -r.top);
    r = r.shift(at - (up ? Offset(box.left, -box.bottom) : box.topLeft)); // 뒤집은 외곽의 왼쪽 위 = at
    nodes[p.id] = Placed(p.id, r, false, p.parent, p.children,
        flow: dir, sibDir: p.id == n.id ? (sib ?? dir) : dir, route: p.id == n.id ? route : null, indent: p.id == n.id ? indent : true);
  }
  return Rect.fromLTWH(at.dx, at.dy, box.width, box.height);
}

/// 타임라인: 루트 왼쪽, 가로 축 위에 주가지를 순서대로(짝수 번째 위, 홀수 아래), 하위는 트리 구조도
MapLayout _layoutTimeline(LNode root) {
  final nodes = <String, Placed>{};
  final rr = Rect.fromCenter(center: Offset.zero, width: root.size.width, height: root.size.height);
  nodes[root.id] = Placed(root.id, rr, false, null, [for (final c in root.children) c.id], flow: Dir.right);
  var prevX = rr.right; // 앞 지점(축 토막 시작)
  var nextX = rr.right + mainGapX; // 다음 주가지가 놓일 수 있는 가장 왼쪽
  final sideRight = {true: double.negativeInfinity, false: double.negativeInfinity};
  for (var i = 0; i < root.children.length; i++) {
    final c = root.children[i];
    final upper = i.isEven;
    // 하위 외곽을 먼저(원점에 놓아 본다)
    final probe = <String, Placed>{};
    final box = _indentTree(c, Offset.zero, root.id, probe, upper ? Dir.up : Dir.down);
    final x = max(nextX, sideRight[upper]! + gapX);
    final y = upper ? -axisGap - box.height : axisGap;
    final main = probe[c.id]!.rect.shift(Offset(x, y) - box.topLeft);
    final cx = main.center.dx;
    final route = [Offset(prevX, 0), Offset(cx, 0), Offset(cx, upper ? main.bottom : main.top)];
    _indentTree(c, Offset(x, y), root.id, nodes, upper ? Dir.up : Dir.down, route: route, sib: Dir.right);
    prevX = cx;
    nextX = main.right + gapX;
    sideRight[upper] = x + box.width;
  }
  return _decorate(root, nodes, spatial: true);
}

/// 피시본: 루트(머리) 오른쪽, 등뼈는 왼쪽으로. 주가지를 오른→왼 순서로 위·아래 번갈아 60° 뼈 끝에, 자식은 뼈를 따라 쌓고 왼쪽으로
MapLayout _layoutFishbone(LNode root) {
  final nodes = <String, Placed>{};
  final rr = Rect.fromCenter(center: Offset.zero, width: root.size.width, height: root.size.height);
  nodes[root.id] = Placed(root.id, rr, false, null, [for (final c in root.children) c.id], flow: Dir.left);
  final slope = 1 / tan(boneAngle); // 세로 1당 가로
  var prevBase = rr.left;
  var base = rr.left - mainGapX;
  final sideLeft = {true: rr.left, false: rr.left}; // 첫 묶음도 루트 외곽을 피한다(큰 루트)
  for (var i = 0; i < root.children.length; i++) {
    final m = root.children[i];
    final upper = i.isEven;
    final sgn = upper ? -1.0 : 1.0;
    // 자식 하위들을 먼저 재서 뼈 길이를 정한다
    final kids = <(LNode, Rect, Map<String, Placed>)>[];
    var stack = 0.0;
    for (final c in m.children) {
      final probe = <String, Placed>{};
      final b = _indentTree(c, Offset.zero, m.id, probe, Dir.down);
      kids.add((c, b, probe));
      stack += b.height + gapY;
    }
    // 뼈 양 끝 여백: 등뼈 쪽 간격, 주가지 쪽은 확장 버튼(노드 끝 ±18) 자리를 비운다
    final pad = max(gapY, 20.0);
    final v = max(stack - gapY, mainGapY) + 2 * pad; // 뼈 세로 길이
    // 이 묶음의 기준(등뼈 지점 = 0) 상대 외곽: 뼈 끝의 주가지 노드 + 자식 하위
    final tip = Offset(-v * slope, sgn * v);
    final mainRect = Rect.fromLTWH(tip.dx - m.size.width / 2, upper ? tip.dy - m.size.height : tip.dy, m.size.width, m.size.height);
    var group = mainRect.expandToInclude(Rect.fromPoints(Offset.zero, tip));
    final placedKids = <(LNode, Rect, Map<String, Placed>, double, double)>[]; // 자식, 외곽, 견본, 부착 x, 부착 y(상대)
    var y = upper ? -v + pad : pad; // 위→아래로 쌓는다
    for (final (c, b, probe) in kids) {
      final node = probe[c.id]!.rect;
      final cy = y + node.height / 2 + (node.top - b.top); // 자식 노드 가운데 높이
      final ax = -(cy.abs()) * slope; // 뼈 위 부착점
      final left = ax - boneStub - b.width;
      placedKids.add((c, b, probe, ax, cy));
      group = group.expandToInclude(Rect.fromLTWH(left, y, b.width, b.height));
      y += b.height + gapY;
    }
    // 등뼈 지점: 앞 지점에서 최소 간격, 같은 쪽 앞 묶음과 겹치지 않게
    final b0 = min(base, sideLeft[upper]! - gapX - group.right);
    final d = Offset(b0, 0);
    nodes[m.id] = Placed(m.id, mainRect.shift(d), false, root.id, [for (final c in m.children) c.id],
        flow: upper ? Dir.down : Dir.up, sibDir: Dir.left, route: [Offset(prevBase, 0), d, tip + d]);
    for (final (c, b, probe, ax, cy) in placedKids) {
      final node = probe[c.id]!.rect;
      final at = Offset(ax - boneStub - b.width, cy - node.height / 2 - (node.top - b.top)) + d;
      final attach = Offset(ax, cy) + d;
      final childRect = node.shift(at - b.topLeft);
      _indentTree(c, at, m.id, nodes, Dir.down, route: [attach, Offset(childRect.right, attach.dy)], sib: Dir.down);
    }
    sideLeft[upper] = b0 + group.left;
    prevBase = b0;
    base = b0 - mainGapY * 2;
  }
  return _decorate(root, nodes, spatial: true);
}

enum NavKey { up, down, left, right }

/// 방향키 탐색(화면 방향대로, 보이는 노드만) — mind-elixir keypress 규칙과 같다
String? navigate(MapLayout m, String current, NavKey key, {Set<String> exclude = const {}}) {
  if (m.spatial) return _spatialNav(m, current, key, exclude);
  // 조직도: ↓ 자식 · ↑ 부모 · ←→ 형제 = 오른쪽 트리의 → · ← · ↑↓ (위로 조직도는 ↑ 자식 · ↓ 부모)
  if (m.down) {
    // 조직도 루트에서 자식 쪽 = 첫 자식(오른쪽 트리 루트의 「가운데 자식」 규칙을 쓰지 않는다)
    final c = m.nodes[current];
    final toChild = m.up ? NavKey.up : NavKey.down;
    if (key == toChild && c != null && c.parent == null) return c.children.isEmpty ? null : c.children.first;
    key = switch (key) {
      NavKey.up => m.up ? NavKey.right : NavKey.left,
      NavKey.down => m.up ? NavKey.left : NavKey.right,
      NavKey.left => NavKey.up,
      NavKey.right => NavKey.down,
    };
  }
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
      if (i < 0) return null; // 떠 있는 토픽(루트 배치 밖): 형제 사이 이동 없음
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


// ---------- 칸 배치 ----------
double get cellPad => 10.0 * layoutSpacing; // 칸 안쪽 여백(한쪽)

/// 루트를 칸 r 가운데에(흐름 = 아래)
Placed _rootIn(LNode root, Rect r) =>
    Placed(root.id, Rect.fromCenter(center: r.center, width: root.size.width, height: root.size.height), false, null, [for (final c in root.children) c.id], flow: Dir.down);

/// 하위 하나를 원점에 놓아 외곽을 잰다
Rect _probe(LNode n) => _indentTree(n, Offset.zero, null, <String, Placed>{}, Dir.down);

/// 트리 테이블: 맨 위 머리 칸(루트), 그 아래 주가지마다 세로 열(왼→오). 열 높이는 모두 같게
MapLayout _layoutTable(LNode root) {
  final p = cellPad;
  final nodes = <String, Placed>{};
  final boxes = [for (final c in root.children) _probe(c)];
  final headW = root.size.width + 2 * p, headH = root.size.height + 2 * p;
  var widths = [for (final b in boxes) b.width + 2 * p];
  final sum = widths.fold(0.0, (a, w) => a + w);
  if (widths.isNotEmpty && sum < headW) widths = [for (final w in widths) w + (headW - sum) / widths.length]; // 루트가 넓으면 남는 폭을 열에 고루
  // 주가지 형제 구간 범위 상자 자리: 열 사이 가로 여백(경계 여백만 — 제목은 열 위 colTop에만)
  double hBefore(int i) => _groupBefore(root, i) > 0 ? boundaryPad : 0;
  double hAfter(int i) => _groupAfter(root, i) > 0 ? boundaryPad : 0;
  final gaps = _groupSpace(root);
  final hgaps = [for (var i = 0; i < root.children.length; i++) hBefore(i) + hAfter(i)].fold(0.0, (a, g) => a + g);
  final totalW = widths.isEmpty ? headW : max(headW, widths.fold(0.0, (a, w) => a + w) + hgaps);
  final head = Rect.fromLTWH(-totalW / 2, -headH / 2, totalW, headH);
  nodes[root.id] = _rootIn(root, head);
  final cells = <(Rect, bool)>[(head, true)];
  final colH = boxes.fold(0.0, (a, b) => max(a, b.height)) + 2 * p;
  var x = head.left;
  final colTop = head.bottom + (gaps > 0 ? boundaryPad + boundaryTitleSpace : 0);
  for (var i = 0; i < root.children.length; i++) {
    x += hBefore(i);
    final col = Rect.fromLTWH(x, colTop, widths[i], colH);
    cells.add((col, false));
    _indentTree(root.children[i], col.topLeft + Offset(p, p), root.id, nodes, Dir.down, route: const [], sib: Dir.right);
    x += widths[i] + hAfter(i);
  }
  return _decorate(root, nodes, spatial: true, cells: cells);
}

/// 행렬: 왼쪽 위 모서리 칸(루트), 주가지마다 행(머리 칸 = 주가지), 행 안 j번째 칸 = 그 주가지의 j번째 자식 하위
MapLayout _layoutMatrix(LNode root) {
  final p = cellPad;
  final nodes = <String, Placed>{};
  final mains = root.children;
  final headW = [root.size.width, for (final m in mains) m.size.width].reduce(max) + 2 * p;
  final cornerH = root.size.height + 2 * p;
  final cols = mains.fold(0, (a, m) => max(a, m.children.length));
  final boxes = [for (final m in mains) [for (final c in m.children) _probe(c)]];
  final colW = [for (var j = 0; j < cols; j++) boxes.fold(0.0, (a, r) => j < r.length ? max(a, r[j].width) : a) + 2 * p];
  final rowH = [
    for (var i = 0; i < mains.length; i++) boxes[i].fold(mains[i].size.height, (a, b) => max(a, b.height)) + 2 * p,
  ];
  final totalW = headW + colW.fold(0.0, (a, w) => a + w);
  double bBefore(LNode m) => m.boundary ? boundaryPad + m.boundaryTitle : 0; // 주가지 경계(행 전체를 감싼다) 자리
  double bAfter(LNode m) => m.boundary ? boundaryPad : 0;
  final totalH = cornerH + rowH.fold(0.0, (a, h) => a + h) + _groupSpace(root) + mains.fold(0.0, (a, m) => a + bBefore(m) + bAfter(m));
  final origin = Offset(-totalW / 2, -totalH / 2);
  final corner = Rect.fromLTWH(origin.dx, origin.dy, headW, cornerH);
  nodes[root.id] = _rootIn(root, corner);
  final cells = <(Rect, bool)>[(corner, true)];
  var y = corner.bottom;
  for (var i = 0; i < mains.length; i++) {
    final m = mains[i];
    y += _groupBefore(root, i) + bBefore(m); // 주가지 형제 구간 범위·경계 상자 자리(행 사이 — 위: 여백+제목)
    final head = Rect.fromLTWH(origin.dx, y, headW, rowH[i]);
    cells.add((head, true));
    nodes[m.id] = Placed(m.id, Rect.fromLTWH(head.left + p, head.top + p, m.size.width, m.size.height), false, root.id, [for (final c in m.children) c.id],
        flow: Dir.right, sibDir: Dir.down, route: const []);
    var x = head.right;
    for (var j = 0; j < cols; j++) {
      final cell = Rect.fromLTWH(x, y, colW[j], rowH[i]);
      cells.add((cell, false));
      if (j < m.children.length) _indentTree(m.children[j], cell.topLeft + Offset(p, p), m.id, nodes, Dir.down, route: const [], sib: Dir.right);
      x += colW[j];
    }
    y += rowH[i] + _groupAfter(root, i) + bAfter(m);
  }
  return _decorate(root, nodes, spatial: true, cells: cells);
}

/// 격자: 맨 위 머리 칸(루트), 그 아래 주가지 카드를 ⌈√n⌉열로(왼→오, 위→아래). 카드 폭은 모두 같게
MapLayout _layoutGrid(LNode root) {
  final p = cellPad;
  final nodes = <String, Placed>{};
  final mains = root.children;
  final n = mains.length;
  final cols = n == 0 ? 1 : sqrt(n).ceil();
  final boxes = [for (final c in mains) _probe(c)];
  final headW0 = root.size.width + 2 * p, headH = root.size.height + 2 * p;
  final cardW = n == 0 ? headW0 : max(boxes.fold(0.0, (a, b) => max(a, b.width)) + 2 * p, headW0 / cols);
  final totalW = n == 0 ? headW0 : cardW * cols;
  final rows = (n / cols).ceil();
  final rowH = [for (var r = 0; r < rows; r++) [for (var i = r * cols; i < min(n, (r + 1) * cols); i++) boxes[i].height].reduce(max) + 2 * p];
  final totalH = headH + rowH.fold(0.0, (a, h) => a + h);
  final head = Rect.fromLTWH(-totalW / 2, -totalH / 2, totalW, headH);
  nodes[root.id] = _rootIn(root, head);
  final cells = <(Rect, bool)>[(head, true)];
  var y = head.bottom;
  for (var r = 0; r < rows; r++) {
    for (var i = r * cols; i < min(n, (r + 1) * cols); i++) {
      final card = Rect.fromLTWH(head.left + (i - r * cols) * cardW, y, cardW, rowH[r]);
      cells.add((card, false));
      _indentTree(mains[i], card.topLeft + Offset(p, p), root.id, nodes, Dir.down, route: const [], sib: Dir.right);
    }
    y += rowH[r];
  }
  return _decorate(root, nodes, spatial: true, cells: cells);
}

/// 공간 탐색(새 배치): 누른 쪽에 중심이 있는 노드 중 같은 줄·열(옆으로 겹침)을 먼저, 그중 가까운 것.
/// 없으면 방향 거리 + 2 × 옆 거리. 동점은 옆 거리, 그다음 배치 순서. 현재·제외(임시 노드)·중심이 같은 노드는 후보 아님
String? _spatialNav(MapLayout m, String current, NavKey key, Set<String> exclude) {
  final cur = m.nodes[current];
  if (cur == null) return null;
  final c = cur.rect.center;
  final horiz = key == NavKey.left || key == NavKey.right;
  final sign = key == NavKey.right || key == NavKey.down ? 1.0 : -1.0;
  String? best;
  var bestKey = (2, double.infinity, double.infinity);
  for (final p in m.nodes.values) {
    if (p.id == current || exclude.contains(p.id)) continue;
    final o = p.rect.center - c;
    final along = (horiz ? o.dx : o.dy) * sign, side = (horiz ? o.dy : o.dx).abs();
    if (along <= 0) continue; // 중심이 같거나 반대쪽
    final overlap = horiz ? (p.rect.top < cur.rect.bottom && p.rect.bottom > cur.rect.top) : (p.rect.left < cur.rect.right && p.rect.right > cur.rect.left);
    final k = overlap ? (0, along, side) : (1, along + 2 * side, side);
    final better = k.$1 < bestKey.$1 || (k.$1 == bestKey.$1 && (k.$2 < bestKey.$2 || (k.$2 == bestKey.$2 && k.$3 < bestKey.$3)));
    if (better) {
      best = p.id;
      bestKey = k;
    }
  }
  return best;
}
