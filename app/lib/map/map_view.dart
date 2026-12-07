// 맵 화면: 세션 트리(Tree@rev)를 투영해 배치(layout.dart)하고 그린다. 데이터는 바꾸지 않는다.
// 성능 규칙: 선택·범위 표시는 노드 층과 분리한 덮개 층, 노드마다 선택을 구독하지 않음, 화면 근처 노드만 위젯(컬링),
// 제목 크기 측정 캐시, 이동·확대는 변환 행렬만 바꾼다.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show SemanticsBinding;
import 'package:flutter/services.dart';
import 'package:mindmap_core/mindmap_core.dart' hide Clip, Path, Range;

import '../ui/fonts.dart';
import 'layout.dart';
import 'title_render.dart';

export 'layout.dart' show NavKey;

const pendingId = '__pending';

/// pending 노드: 맵 투영에만 넣는 빈 임시 노드(md는 안 바뀜). wrap: 부모 삽입(⌘Enter)이면 index부터 그만큼의 자식을 임시 노드 아래로
class Pending {
  final String parentId;
  final int index;
  final int wrap;
  const Pending({required this.parentId, required this.index, this.wrap = 0});
}

/// 색 토큰(라이트·다크). 앱은 시스템 테마를 따른다(Theme.brightness)
class MapColors {
  final Color bg, surface, surface2, line, controlLine, text, muted, faint, accent, accentWeak, branch, node, root, rootText, focus;
  const MapColors({
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.line,
    required this.controlLine,
    required this.text,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accentWeak,
    required this.branch,
    required this.node,
    required this.root,
    required this.rootText,
    required this.focus,
  });
  static const light = MapColors(
    bg: Color(0xfff6f5f2), surface: Color(0xffffffff), surface2: Color(0xfff0efeb), line: Color(0xffdedcd6),
    controlLine: Color(0xff898c93), text: Color(0xff1f2328), muted: Color(0xff5e636b), faint: Color(0xff62676f),
    accent: Color(0xff2458d6), accentWeak: Color(0xffe6edfc), branch: Color(0xff767b83), node: Color(0xffffffff),
    root: Color(0xff1f2328), rootText: Color(0xffffffff), focus: Color(0xff2458d6), //
  );
  static const dark = MapColors(
    bg: Color(0xff15171a), surface: Color(0xff1d2024), surface2: Color(0xff24282d), line: Color(0xff33383e),
    controlLine: Color(0xff6e747c), text: Color(0xffe7e9ec), muted: Color(0xffa8adb4), faint: Color(0xff9aa0a8),
    accent: Color(0xff7ea6ff), accentWeak: Color(0xff1f2d4d), branch: Color(0xff848a92), node: Color(0xff24282d),
    root: Color(0xffe7e9ec), rootText: Color(0xff15171a), focus: Color(0xff7ea6ff), //
  );
  static MapColors of(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? dark : light;
}

const _mono = 'Menlo';
const _monoFallback = ['SF Mono', 'Consolas', 'Courier New', 'monospace', ...monoKoFallback];
const lineHeight = 1.45;

/// 노드 종류(글자 크기·여백): 루트 17px 굵게, 주가지 15px, 그 밖 14px (mind-elixir 주가지 여백 8px 25px)
enum NodeKind { root, main, sub }

double fontSizeOf(NodeKind k) => switch (k) { NodeKind.root => 17, NodeKind.main => 15, NodeKind.sub => 14 };
FontWeight _weightOf(NodeKind k) => switch (k) { NodeKind.root => FontWeight.w700, NodeKind.main => FontWeight.w600, NodeKind.sub => FontWeight.w400 };
EdgeInsets _padOf(NodeKind k) => switch (k) {
  NodeKind.root => const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
  NodeKind.main => const EdgeInsets.symmetric(horizontal: 25, vertical: 8),
  NodeKind.sub => const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
};
double _radiusOf(NodeKind k) => k == NodeKind.root ? 10 : 7;
// CSS bolder: 400 → 700, 600·700 → 900
FontWeight _bolder(FontWeight w) => w.value >= 600 ? FontWeight.w900 : FontWeight.w700;

/// 화면에 그릴 노드 한 개(투영 결과)
class NodeView {
  final String id;
  final NodeKind kind;
  final bool pending;
  final List<TitleRun> runs;
  final bool? checked;
  final bool memo;
  final int fold; // 접혀서 숨은 노드 수(접히지 않았으면 0)
  final bool expander; // 확장 버튼(자식 있는 비루트 노드)
  final bool folded;
  late final Size natural; // 측정 크기(편집 입력란 예약 전)
  late final double textWidth;
  NodeView(this.id, this.kind, this.pending, this.runs, this.checked, this.memo, this.fold, this.expander, this.folded);

  /// 화면 읽기 문구(그린 글자 그대로 — 체크 접두 포함)
  late final String label = span().toPlainText();

  double get fontSize => fontSizeOf(kind);
  EdgeInsets get padding => _padOf(kind);
  double get maxText => 35 * fontSize - padding.horizontal - 2; // .me-tpc max-width 35em(border-box)

  /// 제목 글자(체크 접두 포함). c가 없으면 측정용(색 없음)
  TextSpan span([MapColors? c]) {
    final root = kind == NodeKind.root;
    final base = TextStyle(
      fontFamily: uiFontFamily,
      fontFamilyFallback: uiFontFallback,
      fontSize: fontSize,
      fontWeight: _weightOf(kind),
      height: lineHeight,
      color: c == null ? null : root ? c.rootText : checked == true ? c.muted : c.text,
    );
    return TextSpan(style: base, children: [
      if (checked != null) TextSpan(text: checked! ? '[x] ' : '[ ] '),
      for (final r in runs)
        TextSpan(
          text: r.text,
          style: TextStyle(
            fontWeight: r.strong ? _bolder(base.fontWeight!) : null,
            fontStyle: r.em ? FontStyle.italic : null,
            fontFamily: r.code ? _mono : null,
            fontFamilyFallback: r.code ? _monoFallback : null,
            fontSize: r.code ? fontSize * 0.86 : null,
            backgroundColor: r.code && c != null ? c.surface2 : null,
            color: r.code && root && c != null ? c.text : r.href != null && !root && c != null ? c.accent : null,
            decoration: TextDecoration.combine([
              if (r.strike) TextDecoration.lineThrough,
              if (r.href != null) TextDecoration.underline,
            ]),
          ),
        ),
    ]);
  }
}

// 잴 때와 그릴 때 같은 기준: 그리기는 RichText(기본 글자 스타일을 물려받지 않는다). Text.rich는 Material 기본 스타일을 물려받아
// 웹에서 폭이 달라져 마지막 단어가 다음 줄로 밀렸다(웹 실기기 확인)
TextPainter _painter(InlineSpan s, double maxWidth) =>
    TextPainter(text: s, textDirection: TextDirection.ltr, textScaler: TextScaler.noScaling)..layout(maxWidth: maxWidth);

/// 포인터가 맞힌 것: 노드(nodeId), 그 안의 링크(link), 확장 버튼(expander — 노드가 아니다)
class MapPointer {
  final String? nodeId;
  final String? link;
  final String? expander;
  final int buttons;
  final Offset position;
  const MapPointer({this.nodeId, this.link, this.expander, required this.buttons, required this.position});
}

class _Notifier extends ChangeNotifier {
  void fire() => notifyListeners();
}

class _P {
  final String id;
  final MNode? n;
  final List<_P> kids;
  _P(this.id, this.n, this.kids);
}

/// 맵 컨트롤러: 투영·배치·선택 표시·화면 변환. 위젯(MapView)은 이것을 그린다
class MapController {
  late Session _s;
  Map<String, bool> _sides = {}; // 양쪽 방사형에서 주가지가 왼쪽인가(화면 전용, 파일에 안 씀)
  bool _side = false;
  MapLayout? _layout;
  Map<String, NodeView> _views = {};
  LNode? _tree;
  Map<String, bool> _sidesAll = {};
  final _sizeCache = <String, (Size, double)>{};
  ({String id, Size size})? _reserved;
  Pending? _lastPending; // 글꼴이 바뀌어 다시 투영할 때 쓴다

  /// 측정 캐시에 든 제목 수(회귀 확인용)
  int get measuredCount => _sizeCache.length;

  /// 글꼴이 새로 쓸 수 있게 됨(웹은 한글 대체 글꼴이 늦게 도착한다): 먼저 잰 폭을 버리고 다시 잰다.
  /// 웹 실기기 확인 — 캐시된 폭 때문에 「루트 제목」이 「루트 제」로 잘렸다
  void fontsChanged() {
    _sizeCache.clear();
    render(_lastPending);
  }

  /// 투영 횟수(중복 다시 그리기 회귀 확인용)
  int renders = 0;

  // 화면 변환: 화면 = 맵 × scale + pan
  double _scale = 1;
  Offset _pan = Offset.zero;
  Size _viewport = Size.zero;
  bool _needCenter = true;
  Rect _built = Rect.zero; // 노드 위젯을 만든 영역(맵 좌표)

  // 선택 표시
  String? _selId;
  bool _linked = false;
  Set<String> _rangeIds = const {};

  final _nodes = _Notifier(); // 노드 층(구조·컬링)
  final _marks = _Notifier(); // 선택 덮개 층
  final _view = _Notifier(); // 변환

  /// 배치·변환이 바뀌면(입력란·+ 버튼 위치 갱신용)
  Listenable get geometry => Listenable.merge([_nodes, _view]);

  /// 선택 표시가 바뀌면(sync마다)
  Listenable get marks => _marks;

  void init(Session s, [Pending? pending]) {
    _s = s;
    _project(pending);
    toCenter();
  }

  /// 새 세션(다른 문서)으로 갈아 끼운다: 전체 다시 그리기
  void reset(Session s) {
    _s = s;
    _sides = {};
    _sizeCache.clear();
    _project(null);
    toCenter();
  }

  Session get session => _s;
  bool get side => _side;
  double get scale => _scale;
  Offset get pan => _pan;
  MapLayout? get layout => _layout;

  // ---------- 투영 ----------
  void _project(Pending? pending) {
    _lastPending = pending;
    final s = _s;
    _P conv(MNode n) {
      final id = s.idOf(n)!;
      final folded = s.folded.contains(id) && pending?.parentId != id;
      final kids = folded ? <_P>[] : [for (final c in n.children) conv(c)];
      if (pending != null && pending.parentId == id) {
        final end = math.min(kids.length, pending.index + pending.wrap);
        final wrapped = kids.sublist(pending.index, end);
        kids.replaceRange(pending.index, end, [_P(pendingId, null, wrapped)]);
      }
      return _P(id, n, kids);
    }

    final root = conv(s.tree);
    if (_side) {
      final a = assignSides([for (final c in root.kids) c.id], _sides, transient: const {pendingId});
      _sides = a.keep;
      _sidesAll = a.all;
    }
    final views = <String, NodeView>{};
    LNode lnode(_P p, int depth) {
      final kind = depth == 0 ? NodeKind.root : depth == 1 ? NodeKind.main : NodeKind.sub;
      final n = p.n;
      final NodeView v;
      if (n == null) {
        v = NodeView(pendingId, kind, true, [TitleRun(' ')], null, false, 0, false, false);
      } else {
        final folded = s.folded.contains(p.id);
        final runs = titleRuns(n);
        if (n.checked == null && runs.every((r) => r.text.isEmpty)) runs.add(TitleRun(' '));
        v = NodeView(p.id, kind, false, runs, n.checked, n.notes.isNotEmpty, folded ? count(n) - 1 : 0,
            depth > 0 && n.children.isNotEmpty, folded);
      }
      _measure(v, n);
      views[v.id] = v;
      return LNode(v.id, v.natural, [for (final c in p.kids) lnode(c, depth + 1)]);
    }

    _tree = lnode(root, 0);
    _views = views;
    if (_reserved != null && !views.containsKey(_reserved!.id)) _reserved = null;
    _relayout();
  }

  void _relayout() {
    LNode withReserve(LNode n) {
      final r = _reserved;
      final size = r != null && r.id == n.id ? Size(math.max(n.size.width, r.size.width), math.max(n.size.height, r.size.height)) : n.size;
      return LNode(n.id, size, [for (final c in n.children) withReserve(c)]);
    }

    _layout = layoutMap(_reserved == null ? _tree! : withReserve(_tree!), side: _side, sides: _sidesAll);
    _built = Rect.zero;
    _nodes.fire();
  }

  // 제목·배지 크기(캐시). 같은 글자·종류·체크·메모·접힘 수면 같은 크기
  void _measure(NodeView v, MNode? n) {
    final key = '${v.kind.index}|${v.pending}|${n?.virtual}|${n?.title}|${v.checked}|${v.memo}|${v.fold}';
    final hit = _sizeCache[key];
    if (hit != null) {
      v.natural = hit.$1;
      v.textWidth = hit.$2;
      return;
    }
    final tp = _painter(v.span(), v.maxText);
    final tw = tp.width.ceilToDouble();
    var w = tw;
    var h = tp.height;
    if (v.memo) w += 6 + _painter(_memoSpan(null, v), double.infinity).width.ceilToDouble();
    if (v.fold > 0) w += 6 + 12 + 2 + _painter(_foldSpan(null, v), double.infinity).width.ceilToDouble();
    h = math.max(h, v.fontSize * lineHeight);
    var size = Size(w.ceilToDouble() + 1 + v.padding.horizontal + 2, h.ceilToDouble() + v.padding.vertical + 2); // +1: 글자 폭 반올림 여유
    if (v.pending) size = Size(math.max(80, size.width), size.height);
    tp.dispose();
    if (_sizeCache.length > 20000) _sizeCache.clear();
    _sizeCache[key] = (size, tw);
    v.natural = size;
    v.textWidth = tw;
  }

  /// 트리·pending 변경을 반영
  void render(Pending? pending) {
    renders++;
    _project(pending);
  }

  /// 오른쪽 트리 ↔ 양쪽 방사형. 화면 설정이라 파일·이력과 무관
  void toggleLayout(Pending? pending) {
    _side = !_side;
    _project(pending);
    toCenter();
  }

  /// 편집 입력란이 노드보다 크면 그 크기를 맵에 예약한다(옆·자식 노드를 가리지 않게). null이면 푼다
  void reserve(String? id, [Size? size]) {
    final next = id == null || size == null ? null : (id: id, size: size);
    if (next?.id == _reserved?.id && next?.size == _reserved?.size) return;
    _reserved = next;
    if (_tree != null) _relayout();
  }

  // ---------- 조회 ----------
  NodeView? viewOf(String id) => _views[id];

  /// 노드가 화면 배치에 있는가
  bool has(String id) => _layout?.nodes.containsKey(id) ?? false;

  /// 맵 좌표 사각형
  Rect? rectOf(String id) => _layout?.nodes[id]?.rect;

  /// 화면(MapView 로컬) 좌표 사각형
  Rect? screenRectOf(String id) {
    final r = rectOf(id);
    return r == null ? null : Rect.fromLTWH(r.left * _scale + _pan.dx, r.top * _scale + _pan.dy, r.width * _scale, r.height * _scale);
  }

  /// 선택 노드가 왼쪽 가지에 있는가(⌥←→·+ 버튼 방향)
  bool isLeft(String id) => _layout?.nodes[id]?.left ?? false;

  // ---------- 선택 표시(노드 층과 분리된 덮개 층) ----------
  /// 선택 노드가 화면 배치에 있으면 true
  bool showSelection(bool scroll, {bool linked = false}) {
    final s = _s;
    _rangeIds = {for (final n in s.rangeNodes() ?? const <MNode>[]) s.idOf(n)!};
    final ok = has(s.selection);
    _selId = ok ? s.selection : null;
    _linked = linked;
    _marks.fire();
    if (ok && scroll) scrollIntoView(s.selection);
    return ok;
  }

  // ---------- 방향키 탐색: 화면 방향대로, 보이는 노드만 ----------
  String? nav(NavKey key) {
    final m = _layout;
    if (m == null) return null;
    final id = navigate(m, _s.selection, key);
    return id == pendingId ? null : id;
  }

  // ---------- 확대·축소·맞춤·이동 ----------
  static const scaleMin = 0.2, scaleMax = 1.4;

  // 맵 상자(.me-nodes padding 50px 80px): 맞춤·이동 한계·층 크기
  Rect get _box => _grow(_layout?.bounds ?? Rect.zero, 80, 50);

  Offset get _center => _viewport.center(Offset.zero);

  bool _quiet = false; // 빌드 중(LayoutBuilder) 변환 갱신: 알림은 프레임 뒤에

  void _setTransform(double scale, Offset pan) {
    if (scale == _scale && pan == _pan) return;
    _scale = scale;
    _pan = pan;
    if (!_quiet) _view.fire();
  }

  void _zoomAt(double next, Offset at) {
    final m = (at - _pan) / _scale;
    _setTransform(next, at - m * next);
  }

  /// ⌘= · ⌘-(±0.1). 범위 밖으로는 더 가지 않는다(mind-elixir scale)
  void zoom(double delta) {
    final e = ((_scale + delta) * 10).round() / 10;
    if ((e < scaleMin && e < _scale) || (e > scaleMax && e > _scale)) return;
    _zoomAt(e, _center);
  }

  /// 전체 맞춤: 맵 전체가 보이게(1 이상으로 키우지 않음) + 가운데
  void fit() {
    if (_viewport.isEmpty || _layout == null) return;
    final b = _box;
    final n = 1 / math.max(1, math.max(b.height / _viewport.height, b.width / _viewport.width));
    _setTransform(n, _center - b.center * n);
  }

  /// 루트를 화면 가운데로(배율 유지)
  void toCenter() {
    if (_viewport.isEmpty) {
      _needCenter = true;
      return;
    }
    _needCenter = false;
    final r = rectOf(_layout?.rootId ?? '') ?? Rect.zero;
    _setTransform(_scale, _center - r.center * _scale);
  }

  /// 화면 이동(mind-elixir move): 맵 가장자리가 화면 가운데를 넘지 않게 자른다. 움직였으면 true
  bool move(double dx, double dy) {
    final f = Rect.fromLTWH(_box.left * _scale + _pan.dx, _box.top * _scale + _pan.dy, _box.width * _scale, _box.height * _scale);
    final c = _center;
    if (dx > 0) dx = math.min(dx, math.max(0, c.dx - f.left));
    if (dx < 0) dx = math.max(dx, math.min(0, c.dx - f.right));
    if (dy > 0) dy = math.min(dy, math.max(0, c.dy - f.top));
    if (dy < 0) dy = math.max(dy, math.min(0, c.dy - f.bottom));
    if (dx == 0 && dy == 0) return false;
    _setTransform(_scale, _pan + Offset(dx, dy));
    return true;
  }

  /// 화면 밖(가장자리 50px 안쪽까지)이면 배율을 유지한 채 가운데로(mind-elixir scrollIntoView). 애니메이션은 없다
  void scrollIntoView(String id) {
    final r = screenRectOf(id);
    if (r == null || _viewport.isEmpty) return;
    final v = _viewport;
    if (r.top > v.height - 50 || r.bottom < 50 || r.left > v.width - 50 || r.right < 50) {
      move(-(r.center.dx - v.width / 2), -(r.center.dy - v.height / 2));
    }
  }

  void _setViewport(Size size) {
    if (size == _viewport) return;
    final old = _viewport;
    _viewport = size;
    _quiet = true;
    if (_needCenter && _layout != null) {
      toCenter();
    } else if (!old.isEmpty) {
      _pan += (size.center(Offset.zero) - old.center(Offset.zero)); // 창 크기가 바뀌면 가운데 기준 유지
    }
    _quiet = false;
    // 같은 프레임에 먼저 지은 형제(입력란·+ 버튼)가 새 변환으로 다시 놓이게
    SchedulerBinding.instance.addPostFrameCallback((_) => _view.fire());
  }

  /// 노드 위젯을 만들 영역: 화면 + 사방 한 화면(이동만으로는 다시 만들지 않게)
  Rect _visible() => Rect.fromLTWH(-_pan.dx / _scale, -_pan.dy / _scale, _viewport.width / _scale, _viewport.height / _scale);

  bool _needRecull() {
    final v = _visible();
    return !(_built.contains(v.topLeft) && _built.contains(v.bottomRight));
  }

  // ---------- 포인터 적중(위젯마다 Listener를 달지 않고 배치로 계산) ----------
  Rect _expanderRect(NodeView v, Placed p) {
    final r = p.rect;
    if (v.kind == NodeKind.main) {
      return Rect.fromLTWH(p.left ? r.left - 10 : r.right - 8, r.center.dy - 9, 18, 18);
    }
    // .me-parent{padding: 6px 30px} 안에서 아래 끝 -9px, 바깥쪽 5px
    return Rect.fromLTWH(p.left ? r.left - 25 : r.right + 7, r.bottom - 3, 18, 18);
  }

  MapPointer hitTest(Offset local, int buttons) {
    final m = _layout;
    if (m == null) return MapPointer(buttons: buttons, position: local);
    final pt = (local - _pan) / _scale;
    for (final p in m.nodes.values) {
      final v = _views[p.id];
      if (v != null && v.expander && _expanderRect(v, p).contains(pt)) {
        return MapPointer(expander: p.id, buttons: buttons, position: local);
      }
    }
    for (final p in m.nodes.values) {
      if (!p.rect.contains(pt)) continue;
      if (p.id == pendingId) break; // 임시 노드는 노드로 치지 않는다
      return MapPointer(nodeId: p.id, link: _linkAt(p, pt), buttons: buttons, position: local);
    }
    return MapPointer(buttons: buttons, position: local);
  }

  String? _linkAt(Placed p, Offset pt) {
    final v = _views[p.id];
    if (v == null || !v.runs.any((r) => r.href != null)) return null;
    final off = pt - p.rect.topLeft - Offset(v.padding.left + 1, v.padding.top + 1);
    final tp = _painter(v.span(), v.maxText);
    var start = v.checked == null ? 0 : 4;
    String? hit;
    for (final r in v.runs) {
      final end = start + r.text.length;
      if (r.href != null && end > start) {
        final boxes = tp.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: end));
        if (boxes.any((b) => b.toRect().contains(off))) hit = r.href;
      }
      start = end;
    }
    tp.dispose();
    return hit;
  }
}

/// 맵 위젯. 포인터 판단은 라우터(onPointerDown 등)가 한다 — 빈 곳 드래그만 여기서 화면 이동
class MapView extends StatefulWidget {
  final MapController controller;

  /// 포인터 누름. false를 돌려주면 빈 곳이어도 화면 이동을 시작하지 않는다(조합 중 등)
  final bool Function(MapPointer p)? onPointerDown;
  final void Function(MapPointer p)? onPointerUp;

  /// 움직이지 않고 뗀 클릭(확장 버튼·링크)
  final void Function(MapPointer p)? onClick;
  final void Function(MapPointer p)? onDoubleClick;

  /// 터치로 노드를 움직이지 않고 길게 누름(그 뒤 떼는 것은 클릭이 아니다)
  final void Function(MapPointer p)? onLongPress;

  const MapView({super.key, required this.controller, this.onPointerDown, this.onPointerUp, this.onClick, this.onDoubleClick, this.onLongPress});

  @override
  State<MapView> createState() => _MapViewState();
}

class _MapViewState extends State<MapView> {
  MapController get c => widget.controller;
  int? _panPointer;
  Offset? _downAt;
  MapPointer? _down;
  bool _moved = false;
  ({String? id, Duration t})? _lastClick;
  final _touches = <int, Offset>{};
  double _pzScale = 1;
  Timer? _press;
  bool _longFired = false;

  @override
  void initState() {
    super.initState();
    c._view.addListener(_maybeRecull);
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() => c.fontsChanged();

  @override
  void didUpdateWidget(MapView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller._view.removeListener(_maybeRecull);
      c._view.addListener(_maybeRecull);
    }
  }

  @override
  void dispose() {
    _press?.cancel();
    c._view.removeListener(_maybeRecull);
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    super.dispose();
  }

  void _maybeRecull() {
    if (c._layout != null && c._needRecull()) c._nodes.fire();
  }

  void _onDown(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.touch) {
      _touches[e.pointer] = e.localPosition;
      if (_touches.length > 1) {
        _panPointer = null;
        _press?.cancel();
        return;
      }
    }
    final p = c.hitTest(e.localPosition, e.buttons);
    final allow = widget.onPointerDown?.call(p) ?? true;
    _press?.cancel();
    _longFired = false;
    final long = widget.onLongPress;
    if (long != null && e.kind == PointerDeviceKind.touch && p.nodeId != null) {
      _press = Timer(kLongPressTimeout, () {
        _longFired = true;
        long(p);
      });
    }
    _down = p;
    _downAt = e.localPosition;
    _moved = false;
    final primary = e.kind == PointerDeviceKind.touch || (e.buttons & kPrimaryMouseButton) != 0;
    _panPointer = allow && p.nodeId == null && primary ? e.pointer : null;
  }

  void _onMove(PointerMoveEvent e) {
    if (_downAt != null && (e.localPosition - _downAt!).distance > 4) {
      _moved = true;
      _press?.cancel();
    }
    if (e.kind == PointerDeviceKind.touch && _touches.containsKey(e.pointer)) {
      final before = Map.of(_touches);
      _touches[e.pointer] = e.localPosition;
      if (_touches.length == 2) {
        final a0 = before.values.first, b0 = before.values.last;
        final a1 = _touches.values.first, b1 = _touches.values.last;
        final d0 = (a0 - b0).distance;
        if (d0 > 0) _zoomBy((a1 - b1).distance / d0, (a1 + b1) / 2);
        final mid0 = (a0 + b0) / 2, mid1 = (a1 + b1) / 2;
        c.move(mid1.dx - mid0.dx, mid1.dy - mid0.dy);
        return;
      }
    }
    if (_panPointer == e.pointer) c.move(e.delta.dx, e.delta.dy);
  }

  void _onUp(PointerUpEvent e) {
    _touches.remove(e.pointer);
    _press?.cancel();
    final p = _down;
    _down = null;
    _panPointer = null;
    if (p == null) return;
    final up = c.hitTest(e.localPosition, p.buttons);
    widget.onPointerUp?.call(up);
    if (_moved || _longFired) return;
    final same = up.nodeId == p.nodeId && up.expander == p.expander;
    if (!same) return;
    widget.onClick?.call(up);
    final last = _lastClick;
    if (last != null && last.id == up.nodeId && e.timeStamp - last.t < kDoubleTapTimeout) {
      _lastClick = null;
      widget.onDoubleClick?.call(up);
    } else {
      _lastClick = (id: up.nodeId, t: e.timeStamp);
    }
  }

  void _onCancel(PointerCancelEvent e) {
    _touches.remove(e.pointer);
    _press?.cancel();
    _down = null;
    _panPointer = null;
  }

  void _zoomBy(double factor, Offset at) {
    final next = (c._scale * factor).clamp(MapController.scaleMin, MapController.scaleMax);
    c._zoomAt(next, at);
  }

  bool get _modPressed {
    final k = HardwareKeyboard.instance;
    return k.isMetaPressed || k.isControlPressed;
  }

  void _onSignal(PointerSignalEvent e) {
    if (e is PointerScrollEvent) {
      GestureBinding.instance.pointerSignalResolver.register(e, (ev) {
        final s = ev as PointerScrollEvent;
        if (_modPressed) return _zoomBy(math.pow(2, -s.scrollDelta.dy / 300).toDouble(), s.localPosition); // ⌘+휠
        if (HardwareKeyboard.instance.isShiftPressed) {
          c.move(-s.scrollDelta.dy, 0);
        } else {
          c.move(-s.scrollDelta.dx, -s.scrollDelta.dy);
        }
      });
    } else if (e is PointerScaleEvent) {
      _zoomBy(e.scale, e.localPosition); // 웹 핀치(ctrl+휠)
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = MapColors.of(context);
    return LayoutBuilder(builder: (context, box) {
      c._setViewport(box.biggest);
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: _onUp,
        onPointerCancel: _onCancel,
        onPointerSignal: _onSignal,
        onPointerPanZoomStart: (_) => _pzScale = 1,
        onPointerPanZoomUpdate: (e) {
          c.move(e.localPanDelta.dx, e.localPanDelta.dy); // 트랙패드 두 손가락 이동
          if (e.scale != _pzScale) _zoomBy(e.scale / _pzScale, e.localPosition); // 트랙패드 핀치
          _pzScale = e.scale;
        },
        child: ClipRect(
          child: Stack(fit: StackFit.expand, children: [
            RepaintBoundary(child: CustomPaint(painter: _DotsPainter(colors.line))),
            // 화면 읽기는 _SemLayer 한 곳에서만(노드·덮개 층이 같은 제목을 두 번 내지 않게)
            _Transformed(c: c, child: RepaintBoundary(child: ExcludeSemantics(child: _NodeLayer(c: c, colors: colors)))),
            _Transformed(c: c, child: ExcludeSemantics(child: _MarkLayer(c: c, colors: colors))),
            _Transformed(c: c, child: _SemLayer(c: c)),
          ]),
        ),
      );
    });
  }
}

/// 맵 좌표 층을 화면 변환으로 놓는다(층 원점 = 맵 상자 왼쪽 위). 이동·확대는 이 행렬만 바뀐다
class _Transformed extends StatelessWidget {
  final MapController c;
  final Widget child;
  const _Transformed({required this.c, required this.child});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c.geometry,
    child: child,
    builder: (context, child) {
      final b = c._box;
      return Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: 0,
          top: 0,
          child: Transform(
            transform: Matrix4.identity()
              ..translateByDouble(c._pan.dx, c._pan.dy, 0, 1)
              ..scaleByDouble(c._scale, c._scale, 1, 1)
              ..translateByDouble(b.left, b.top, 0, 1),
            child: SizedBox(width: b.width, height: b.height, child: child),
          ),
        ),
      ]);
    },
  );
}

/// 맵 좌표 층 안에 맵 좌표 사각형으로 놓는다(입력란·덮개 층이 같이 쓴다)
Rect layerRect(MapController c, Rect r) => r.translate(-c._box.left, -c._box.top);

/// 맵 좌표 층(입력란 등 바깥 위젯용): MapView와 같은 변환으로 child를 맵 좌표에 놓는다. child는 Stack 안의 Positioned들
class MapLayer extends StatelessWidget {
  final MapController controller;
  final List<Widget> Function(BuildContext context, Rect Function(Rect mapRect) place) builder;
  const MapLayer({super.key, required this.controller, required this.builder});

  @override
  Widget build(BuildContext context) => _Transformed(
    c: controller,
    child: ListenableBuilder(
      listenable: controller.geometry,
      builder: (context, _) => Stack(clipBehavior: Clip.none, children: builder(context, (r) => layerRect(controller, r))),
    ),
  );
}

class _NodeLayer extends StatelessWidget {
  final MapController c;
  final MapColors colors;
  const _NodeLayer({required this.c, required this.colors});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c._nodes,
    builder: (context, _) {
      final m = c._layout;
      if (m == null) return const SizedBox.shrink();
      final v = c._visible();
      c._built = _grow(v, v.width, v.height);
      final kids = <Widget>[CustomPaint(size: c._box.size, painter: _EdgePainter(m, c._box, colors.branch))];
      for (final p in m.nodes.values) {
        final view = c._views[p.id];
        if (view == null || !(c._built.overlaps(p.rect.inflate(30)))) continue;
        final r = layerRect(c, p.rect);
        kids.add(Positioned.fromRect(rect: r, child: NodeBox(view: view, colors: colors)));
        if (view.expander) {
          kids.add(Positioned.fromRect(rect: layerRect(c, c._expanderRect(view, p)), child: _Expander(folded: view.folded)));
        }
      }
      return Stack(clipBehavior: Clip.none, children: kids);
    },
  );
}

enum Mark { none, sel, range, linked }

/// 노드 상자. mark면 선택·범위·연동 표시(덮개 층에서만 쓴다)
class NodeBox extends StatelessWidget {
  final NodeView view;
  final MapColors colors;
  final Mark mark;
  const NodeBox({super.key, required this.view, required this.colors, this.mark = Mark.none});

  @override
  Widget build(BuildContext context) {
    final v = view;
    final c = colors;
    final root = v.kind == NodeKind.root;
    final marked = mark != Mark.none;
    final bg = root ? c.root : (marked ? c.accentWeak : c.node);
    // 주가지 테두리는 mind-elixir가 가지 색을 인라인으로 준다(선택 클래스보다 우선)
    final border = v.pending
        ? c.accent
        : v.kind == NodeKind.main
        ? c.branch
        : root
        ? (mark == Mark.sel ? c.accent : c.root)
        : (marked ? c.accent : c.line);
    final radius = BorderRadius.circular(_radiusOf(v.kind));
    final inset = switch (mark) {
      Mark.range => (c.accent, 2.0),
      Mark.linked => root ? (c.accentWeak, 3.0) : (c.accent, 2.0),
      Mark.sel || Mark.none => null,
    };
    Widget content = Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: v.textWidth, child: RichText(text: v.span(c), textScaler: TextScaler.noScaling)),
      if (v.memo) _badge(_memoSpan(c, v), v),
      if (v.fold > 0)
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: SizedBox(
            height: v.fontSize * lineHeight,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(border: Border.all(color: root ? c.rootText : c.controlLine), borderRadius: BorderRadius.circular(99)),
                child: RichText(text: _foldSpan(c, v), textScaler: TextScaler.noScaling),
              ),
            ),
          ),
        ),
    ]);
    Widget box = Container(
      padding: v.padding,
      alignment: Alignment.topLeft,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        border: v.pending ? null : Border.all(color: border),
      ),
      foregroundDecoration: inset == null
          ? null
          : BoxDecoration(
              borderRadius: radius,
              border: Border(bottom: BorderSide(color: inset.$1, width: inset.$2 + 1)),
            ),
      child: content,
    );
    if (v.pending) box = CustomPaint(foregroundPainter: DashedBorderPainter(border, _radiusOf(v.kind)), child: box);
    if (mark == Mark.sel) {
      // 선택 = 바깥 링(2.5px, 2px 띄움) + 배경
      box = Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(child: box),
        Positioned(
          left: -4.5,
          top: -4.5,
          right: -4.5,
          bottom: -4.5,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: c.focus, width: 2.5),
                borderRadius: BorderRadius.circular(_radiusOf(v.kind) + 4.5),
              ),
            ),
          ),
        ),
      ]);
    }
    return box;
  }

  Widget _badge(TextSpan s, NodeView v) => Padding(
    padding: const EdgeInsets.only(left: 6),
    child: SizedBox(height: v.fontSize * lineHeight, child: Center(child: RichText(text: s, textScaler: TextScaler.noScaling))),
  );
}

TextSpan _memoSpan(MapColors? c, NodeView v) => TextSpan(
  text: '≡',
  style: TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 12, fontWeight: FontWeight.w400, color: c == null ? null : v.kind == NodeKind.root ? c.rootText : c.faint),
);
TextSpan _foldSpan(MapColors? c, NodeView v) => TextSpan(
  text: '+${v.fold}',
  style: TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 11, fontWeight: FontWeight.w600, color: c == null ? null : v.kind == NodeKind.root ? c.rootText : c.muted),
);

/// 선택·범위·연동 표시: 해당 노드만 표시 모양으로 다시 그린다(노드 층은 그대로)
class _MarkLayer extends StatelessWidget {
  final MapController c;
  final MapColors colors;
  const _MarkLayer({required this.c, required this.colors});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ListenableBuilder(
      listenable: Listenable.merge([c._marks, c._nodes]),
      builder: (context, _) {
        final kids = <Widget>[];
        void put(String id, Mark mark) {
          final r = c.rectOf(id);
          final v = c._views[id];
          if (r == null || v == null) return;
          kids.add(Positioned.fromRect(rect: layerRect(c, r), child: NodeBox(key: ValueKey('mark-$id'), view: v, colors: colors, mark: mark)));
        }

        for (final id in c._rangeIds) {
          if (id != c._selId) put(id, Mark.range);
        }
        final sel = c._selId;
        if (sel != null) put(sel, c._linked ? Mark.linked : Mark.sel);
        return Stack(clipBehavior: Clip.none, children: kids);
      },
    ),
  );
}

/// 화면 읽기 층: 노드마다 제목 하나. 선택 노드만 단계(depth+1, 값)·선택·펼침(자식 있을 때),
/// 범위 노드는 선택됨. 덮개 층처럼 선택이 바뀌면 이 층만 다시 짓고(노드 층은 선택을 구독하지 않는다), 화면 읽기가 꺼져 있으면 비운다
class _SemLayer extends StatefulWidget {
  final MapController c;
  const _SemLayer({required this.c});
  @override
  State<_SemLayer> createState() => _SemLayerState();
}

class _SemLayerState extends State<_SemLayer> {
  @override
  void initState() {
    super.initState();
    SemanticsBinding.instance.addSemanticsEnabledListener(_changed);
  }

  @override
  void dispose() {
    SemanticsBinding.instance.removeSemanticsEnabledListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    if (!SemanticsBinding.instance.semanticsEnabled) return const SizedBox.shrink();
    final c = widget.c;
    return ListenableBuilder(
      listenable: Listenable.merge([c._marks, c._nodes]),
      builder: (context, _) {
        final m = c._layout;
        if (m == null) return const SizedBox.shrink();
        final v = c._visible();
        final area = _grow(v, v.width, v.height); // 노드 층과 같은 컬링
        final s = c._s;
        final kids = <Widget>[];
        for (final p in m.nodes.values) {
          final view = c._views[p.id];
          final sel = p.id == c._selId, range = c._rangeIds.contains(p.id);
          if (view == null || view.pending || !(sel || range || area.overlaps(p.rect.inflate(30)))) continue;
          final n = sel ? s.nodeOf(p.id) : null;
          var level = 1;
          for (var q = n?.parent; q != null; q = q.parent) {
            level++;
          }
          kids.add(Positioned.fromRect(
            key: ValueKey(p.id), // 자리 순서가 아니라 노드를 따라가게(의미 노드 id 유지)
            rect: layerRect(c, p.rect),
            child: Semantics(
              container: true,
              label: view.label,
              value: n != null ? '$level단계' : null,
              selected: sel || range ? true : null,
              expanded: n != null && n.children.isNotEmpty ? !s.folded.contains(p.id) : null,
            ),
          ));
        }
        return Stack(clipBehavior: Clip.none, children: kids);
      },
    );
  }
}

/// 확장 버튼(mind-elixir .me-epd): 접혔으면 +(늘 보임), 펼쳤으면 −(그 위에 마우스가 있을 때만)
class _Expander extends StatefulWidget {
  final bool folded;
  const _Expander({required this.folded});
  @override
  State<_Expander> createState() => _ExpanderState();
}

class _ExpanderState extends State<_Expander> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: Opacity(
      opacity: widget.folded || _hover ? 0.8 : 0,
      child: CustomPaint(painter: _ExpanderPainter(widget.folded)),
    ),
  );
}

class _ExpanderPainter extends CustomPainter {
  final bool plus;
  _ExpanderPainter(this.plus);
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 1;
    canvas.drawCircle(c, r, Paint()..color = const Color(0xffffffff));
    canvas.drawCircle(c, r, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0xff000000));
    final p = Paint()..strokeWidth = 1.2..color = const Color(0xff000000);
    canvas.drawLine(c - Offset(r * 0.5, 0), c + Offset(r * 0.5, 0), p);
    if (plus) canvas.drawLine(c - Offset(0, r * 0.5), c + Offset(0, r * 0.5), p);
  }

  @override
  bool shouldRepaint(_ExpanderPainter old) => old.plus != plus;
}

class DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;
  DashedBorderPainter(this.color, this.radius);
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(0.5), Radius.circular(radius)));
    final paint = Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = color;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 6) {
        canvas.drawPath(m.extractPath(d, math.min(d + 3, m.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorderPainter old) => old.color != color || old.radius != radius;
}

/// 배경 점(22px 격자, 반지름 1px). 화면 이동과 무관하게 고정
class _DotsPainter extends CustomPainter {
  final Color color;
  _DotsPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (var y = 11.0; y < size.height; y += 22) {
      for (var x = 11.0; x < size.width; x += 22) {
        canvas.drawCircle(Offset(x, y), 1, p);
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.color != color;
}

/// 연결선(mind-elixir generateMainBranch·generateSubBranch 공식 그대로, 선 굵기 3·2)
class _EdgePainter extends CustomPainter {
  final MapLayout m;
  final Rect box;
  final Color color;
  _EdgePainter(this.m, this.box, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(-box.left, -box.top);
    final main = Paint()..style = PaintingStyle.stroke..strokeWidth = 3..color = color;
    final sub = Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = color;
    final containerH = box.height;
    for (final c in m.nodes.values) {
      final pp = c.parent == null ? null : m.nodes[c.parent];
      if (pp == null) continue;
      final p = pp.rect, r = c.rect;
      final lhs = c.left;
      final path = Path();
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
        canvas.drawPath(path, main);
      } else {
        const u = gapX;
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
        canvas.drawPath(path, sub);
      }
    }
  }

  @override
  bool shouldRepaint(_EdgePainter old) => old.m != m || old.color != color || old.box != box;
}

Rect _grow(Rect r, double dx, double dy) => Rect.fromLTRB(r.left - dx, r.top - dy, r.right + dx, r.bottom + dy);
