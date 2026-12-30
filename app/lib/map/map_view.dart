// 맵 화면: 세션 트리(Tree@rev)를 투영해 배치(layout.dart)하고 그린다. 데이터는 바꾸지 않는다.
// 스파이크 ② 규칙: 선택·범위 표시는 노드 층과 분리한 덮개 층, 노드마다 선택을 구독하지 않음, 화면 근처 노드만 위젯(컬링),
// 제목 크기 측정 캐시, 이동·확대는 변환 행렬만 바꾼다.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show ClipOp;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction, SemanticsBinding;
import 'package:flutter/services.dart';
import 'package:mindmap_core/mindmap_core.dart' hide Clip, Path, Range;
import 'package:mindmap_core/model.dart' as model show nodeOffset;

import '../doc/wh_session.dart';
import '../ui/fonts.dart';
import 'deco.dart';
import 'schedule.dart';
import 'edges.dart';
import 'layout.dart';
import 'map_style.dart';
import 'map_images.dart';
import 'motion.dart';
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
    this.isDark = false,
  });

  /// 밝기 계열(꾸밈 채우기·가지 색 두 벌 중 고르는 기준). 테마는 바탕 밝기에 맞춰 넘긴다
  final bool isDark;

  MapColors copyWith({Color? bg, Color? node, Color? root, Color? rootText, Color? branch, Color? line, Color? text}) => MapColors(
        bg: bg ?? this.bg,
        surface: surface,
        surface2: surface2,
        line: line ?? this.line,
        controlLine: controlLine,
        text: text ?? this.text,
        muted: muted,
        faint: faint,
        accent: accent,
        accentWeak: accentWeak,
        branch: branch ?? this.branch,
        node: node ?? this.node,
        root: root ?? this.root,
        rootText: rootText ?? this.rootText,
        focus: focus,
        isDark: isDark,
      );
  // 다크 = 소개 페이지 맵 보드와 같은 「밤」 테마 색(map_style.dart MapTheme.night), 라이트 = 같은 남색의 밝은 판
  static const light = MapColors(
    bg: Color(0xfff0f4fa), surface: Color(0xfffcfdff), surface2: Color(0xffe7ebf3), line: Color(0xffd2d8e2),
    controlLine: Color(0xff7d8699), text: Color(0xff0f1624), muted: Color(0xff3f4858), faint: Color(0xff525b6c),
    accent: Color(0xff2456d3), accentWeak: Color(0xffdae8ff), branch: Color(0xff707b90), node: Color(0xfffcfdff),
    root: Color(0xff101e3b), rootText: Color(0xfffcfdff), focus: Color(0xff2456d3), //
  );
  static const dark = MapColors(
    bg: Color(0xff0f1420), surface: Color(0xff0d131e), surface2: Color(0xff161d2b), line: Color(0xff2a3447),
    controlLine: Color(0xff626b7e), text: Color(0xffe7ecf5), muted: Color(0xffbec4d0), faint: Color(0xff9198a6),
    accent: Color(0xff6e9bfb), accentWeak: Color(0xff17274b), branch: Color(0xff7d8aa3), node: Color(0xff1a2232),
    root: Color(0xffdfe6f3), rootText: Color(0xff0f1420), focus: Color(0xff8db6ff), isDark: true, //
  );
  static MapColors of(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? dark : light;

  /// 테마 바꾸기 중간 색(밝기 계열은 절반에서 넘어간다)
  static MapColors lerp(MapColors a, MapColors b, double t) {
    Color c(Color x, Color y) => Color.lerp(x, y, t)!;
    return MapColors(
      bg: c(a.bg, b.bg), surface: c(a.surface, b.surface), surface2: c(a.surface2, b.surface2), line: c(a.line, b.line),
      controlLine: c(a.controlLine, b.controlLine), text: c(a.text, b.text), muted: c(a.muted, b.muted), faint: c(a.faint, b.faint),
      accent: c(a.accent, b.accent), accentWeak: c(a.accentWeak, b.accentWeak), branch: c(a.branch, b.branch), node: c(a.node, b.node),
      root: c(a.root, b.root), rootText: c(a.rootText, b.rootText), focus: c(a.focus, b.focus), isDark: t < 0.5 ? a.isDark : b.isDark, //
    );
  }

  List<Object> get _all => [bg, surface, surface2, line, controlLine, text, muted, faint, accent, accentWeak, branch, node, root, rootText, focus, isDark];

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! MapColors) return false;
    final a = _all, b = other._all;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_all);

  /// ==강조== 형광펜 바탕
  Color get mark => isDark ? const Color(0xff5c4a12) : const Color(0xfffff0a8);

  /// 꾸밈 채우기 (바탕, 글자). 글자 대비 4.5:1 이상(test/deco_render_test.dart)
  (Color, Color) deco(DecoColor d) => isDark ? _decoDark[d]! : _decoLight[d]!;

  /// 가지(연결선) 색 — 밝은 계열은 상자 채우기 색에 맞추고 바탕에 묻히는 색만 진하게
  Color branchOf(DecoColor d) => isDark ? _branchDark[d]! : _seen(deco(d).$1, _branchLight[d]!);

  /// 바탕에서 보일 때까지 [x]를 [to] 쪽으로. 밝은 바탕은 2:1까지만(3:1이면 파스텔 색이 모두 탁해진다), 어두운 바탕은 3:1
  Color _seen(Color x, Color to) {
    var line = x;
    for (var i = 1; i <= 10 && contrastOf(line, bg) < (isDark ? 3 : 2); i++) {
      line = Color.lerp(x, to, i / 10)!;
    }
    return line;
  }

  /// 가지 한 색의 선·채우기·채우기 위 글자. 직접 고른 색은 선을 바탕에서 보일 때까지 옮기고, 글자는 4.5:1이 되는 쪽으로
  ({Color line, Color fill, Color on}) paint(Hue h) {
    final d = h.deco;
    if (d != null) {
      final (fill, on) = deco(d);
      return (line: branchOf(d), fill: fill, on: on);
    }
    final x = h.custom!;
    return (line: _seen(x, isDark ? Colors.white : Colors.black), fill: x, on: _inkOn(x, const Color(0xff1f2328)));
  }
}

/// 가지 색: 꾸밈 색 이름(밝기마다 두 벌) 또는 직접 고른 색 — 둘 중 하나만
typedef Hue = ({DecoColor? deco, Color? custom});

/// 명암비(WCAG)
double contrastOf(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// 바탕 위 글자색: [want]가 4.5:1을 못 넘으면 흰색·검정 중 넘는 쪽(둘 중 하나는 늘 넘는다)
Color _inkOn(Color bg, Color want) => [want, Colors.white, Colors.black].firstWhere((c) => contrastOf(c, bg) >= 4.5);

/// 2단계 채우기: 가지 색을 맵 바탕에 섞는 비율
const _softFill = 0.35;

const _branchLight = {
  DecoColor.red: Color(0xffc8413b), DecoColor.orange: Color(0xffc56a12), DecoColor.yellow: Color(0xff9a7a00), DecoColor.green: Color(0xff2f8a4f), //
  DecoColor.teal: Color(0xff1f8578), DecoColor.blue: Color(0xff2f62cf), DecoColor.purple: Color(0xff7a4cc8), DecoColor.gray: Color(0xff6c7078),
};
const _branchDark = {
  DecoColor.red: Color(0xffff8a84), DecoColor.orange: Color(0xffffb06b), DecoColor.yellow: Color(0xffe8cc5a), DecoColor.green: Color(0xff7fd69a), //
  DecoColor.teal: Color(0xff6fd8ca), DecoColor.blue: Color(0xff8fb2ff), DecoColor.purple: Color(0xffc3a6ff), DecoColor.gray: Color(0xffa8adb4),
};

const _decoLight = {
  DecoColor.red: (Color(0xffe8655f), Color(0xff1f2328)),
  DecoColor.orange: (Color(0xfff0a265), Color(0xff1f2328)),
  DecoColor.yellow: (Color(0xfff5d76e), Color(0xff1f2328)),
  DecoColor.green: (Color(0xff9fd4ae), Color(0xff1f2328)),
  DecoColor.teal: (Color(0xff98ddd3), Color(0xff1f2328)),
  DecoColor.blue: (Color(0xff9dbcf2), Color(0xff1f2328)),
  DecoColor.purple: (Color(0xffc5aef0), Color(0xff1f2328)),
  DecoColor.gray: (Color(0xffd9d8d4), Color(0xff1f2328)),
};
const _decoDark = {
  DecoColor.red: (Color(0xff8a2f2b), Color(0xfff3f4f6)),
  DecoColor.orange: (Color(0xff8a4b1c), Color(0xfff3f4f6)),
  DecoColor.yellow: (Color(0xff6e5a12), Color(0xfff3f4f6)),
  DecoColor.green: (Color(0xff2d6040), Color(0xfff3f4f6)),
  DecoColor.teal: (Color(0xff1f5e57), Color(0xfff3f4f6)),
  DecoColor.blue: (Color(0xff2a4a80), Color(0xfff3f4f6)),
  DecoColor.purple: (Color(0xff533a80), Color(0xfff3f4f6)),
  DecoColor.gray: (Color(0xff44494f), Color(0xfff3f4f6)),
};

const lineHeight = 1.45;

/// 노드 종류(글자 크기·여백): 루트 17px 굵게, 주가지 15px, 그 밖 14px (app.css #me .me-tpc, mind-elixir 주가지 여백 8px 25px)
enum NodeKind { root, main, sub }

double fontSizeOf(NodeKind k) => switch (k) { NodeKind.root => 17, NodeKind.main => 15, NodeKind.sub => 14 };
FontWeight _weightOf(NodeKind k) => switch (k) { NodeKind.root => FontWeight.w700, NodeKind.main => FontWeight.w600, NodeKind.sub => FontWeight.w400 };
EdgeInsets _padOf(NodeKind k) => switch (k) {
  NodeKind.root => const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
  NodeKind.main => const EdgeInsets.symmetric(horizontal: 25, vertical: 8),
  NodeKind.sub => const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
};
/// 상자의 그 쪽 변 가운데
Offset _edge(Rect x, Dir d) => switch (d) { Dir.right => x.centerRight, Dir.left => x.centerLeft, Dir.down => x.bottomCenter, Dir.up => x.topCenter };

double _radiusOf(NodeKind k) => k == NodeKind.root ? 10 : 7; // 소개 페이지 .node(7)·.node--root(10)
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
  final Deco deco;
  NodeThumb? thumb; // 메모의 첫 로컬 그림 썸네일(투영 때 채운다)
  String? note; // 맵 설정 「메모 모두 보기」: 제목 아래에 보일 메모 글(투영 때 채운다)
  String? dates; // 일정 배지 글(.whmind 토픽 일정 — 투영 때 채운다)
  double noteWidth = 0;
  Hue? hue; // 유효 가지 색(지정 > 무지개 > 조상). 없으면 기본 선 색
  Hue? autoFill; // 레벨 채우기로 칠할 색(null = 칠하지 않음)
  bool soft = false; // 레벨 채우기를 연하게
  bool bare = false; // 메인 채우기 「없음」: 테마 색 대신 보통 상자
  double sizeDelta = 0; // 레벨 글자 크기(잴 때 앞서 채운다)
  late final Size natural; // 측정 크기(편집 입력란 예약 전)
  late final double textWidth;
  NodeView(this.id, this.kind, this.pending, this.runs, this.checked, this.memo, this.fold, this.expander, this.folded, [this.deco = Deco.none]);

  /// 화면 읽기 문구(그린 글자 — 체크 상자는 말로)
  late final String label = '${checked == null ? '' : checked! ? '완료한 할 일, ' : '할 일, '}${span().toPlainText().substring(checked == null ? 0 : 1)}${note == null ? '' : ', 메모 $note'}${dates == null ? '' : ', 일정 $dates'}';

  /// 메모 글(제목 아래, 최대 6줄). 색은 배지와 같은 전경 규칙(채우기·루트 위에서도 읽히게)
  TextSpan noteSpan([MapColors? c]) => TextSpan(
        text: note,
        style: TextStyle(fontFamily: mapFontFamily, fontFamilyFallback: mapFontFallback, fontSize: 12, height: lineHeight, fontWeight: FontWeight.w400, color: c == null ? null : badgeColor(c, c.muted)),
      );

  /// 체크 상자 크기(글자 앞 자리 — span의 첫 글자가 이만큼 비워 둔다)
  double get checkSize => (fontSize * 0.95).roundToDouble();

  double get fontSize => fontSizeOf(kind) + sizeDelta;

  /// 상자를 그리지 않는 모양(밑줄·없음)
  bool get boxless => deco.shape == DecoShape.plain || deco.shape == DecoShape.none;

  /// 메인의 테마 색 상자인가
  bool get rootBox => kind == NodeKind.root && !boxless && !bare;
  EdgeInsets get padding => deco.shape == DecoShape.pill ? _padOf(kind) + const EdgeInsets.symmetric(horizontal: 8) : _padOf(kind);
  double get radius => deco.shape == DecoShape.pill ? (thumb != null ? 18 : natural.height / 2) : _radiusOf(kind); // 그림이 있는 둥근 노드는 타원이 그림 밖으로 부풀지 않게. 알약은 높이 절반(999면 모양 바꾸기가 서서히 보이지 않는다)

  /// 진한 채우기인가(직접 준 채우기 또는 연하지 않은 레벨 채우기)
  bool get _strong => deco.fill != null || (autoFill != null && !soft);

  /// 상자 채우기 (바탕, 글자): 직접 준 채우기 > 레벨 채우기. 상자 없는 모양·새 노드 자리·칠하지 않음이면 null
  (Color, Color)? fillOf(MapColors c) {
    if (boxless || pending) return null;
    if (deco.fill != null) return c.deco(deco.fill!);
    if (autoFill == null) return null;
    final p = c.paint(autoFill!);
    if (!soft) return (p.fill, p.on);
    final bg = Color.alphaBlend(p.fill.withValues(alpha: _softFill), c.bg);
    return (bg, _inkOn(bg, c.text));
  }

  /// 배지(메모·접힘 수) 색: 채우기 위면 채우기 글자색, 루트 기본 바탕이면 루트 글자색, 그 밖(밑줄 모양 포함)은 일반 [plain]
  Color badgeColor(MapColors c, Color plain) {
    final f = fillOf(c);
    if (f != null) return _strong || contrastOf(plain, f.$1) < 4.5 ? f.$2 : plain; // 연한 채우기 위에서는 읽히는 한 원래 색
    return rootBox ? c.rootText : plain;
  }
  double get maxText => 35 * fontSize - padding.horizontal - 2; // .me-tpc max-width 35em(border-box)

  /// 제목 글자(체크 접두 포함). c가 없으면 측정용(색 없음)
  TextSpan span([MapColors? c]) {
    final root = kind == NodeKind.root;
    final line = deco.shape == DecoShape.plain && !pending; // 밑줄 모양: 상자가 아니라 제목 글자에 긋는다
    final base = TextStyle(
      fontFamily: mapFontFamily,
      fontFamilyFallback: mapFontFallback,
      fontSize: fontSize,
      fontWeight: _weightOf(kind),
      height: lineHeight,
      color: c == null ? null : badgeColor(c, checked == true ? c.muted : c.text),
    );
    return TextSpan(style: base, children: [
      // 체크 상자 자리: 공백 한 칸 + 글자 간격(상자는 그 위에 그린다 — 기호 글꼴에 기대지 않는다)
      if (checked != null) TextSpan(text: ' ', style: TextStyle(letterSpacing: checkSize + fontSize * 0.35 - fontSize * 0.25)),
      for (final r in runs)
        TextSpan(
          text: r.text,
          style: TextStyle(
            fontWeight: r.strong ? _bolder(base.fontWeight!) : null,
            fontStyle: r.em ? FontStyle.italic : null,
            fontFamily: r.code ? codeFamily : null,
            fontFamilyFallback: r.code ? codeFallback : null,
            fontSize: r.code ? fontSize * 0.86 : null,
            backgroundColor: c == null ? null : r.code ? c.surface2 : r.mark ? c.mark : null,
            color: c == null
                ? null
                : (r.code || r.mark) && (root || _strong)
                ? c.text // 코드·강조는 자기 바탕이 있다 — 채우기 글자색을 물려받으면 안 보일 수 있다
                : r.href != null && !root && deco.fill == null
                ? badgeColor(c, c.accent)
                : null,
            decoration: TextDecoration.combine([
              if (r.strike) TextDecoration.lineThrough,
              if (r.href != null || line) TextDecoration.underline,
            ]),
            decorationColor: c == null || !line ? null : deco.fill != null ? c.deco(deco.fill!).$1 : hue != null ? c.paint(hue!).line : c.branch,
            decorationThickness: line ? 2 : null,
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
/// 끌어 놓을 자리: parent의 index번째(하나 옮길 때 — 빼낸 뒤 기준), near = 가리킨 노드, child = 그 노드의 자식으로, before = 그 앞(아니면 뒤)
/// slot·link(근접 붙이기): 붙을 자리 막대와 부모 쪽 시작점(맵 좌표, 삽입 순서를 보이는 표시 — 놓은 뒤의 정확한 픽셀 자리는 아님)
typedef DropAt = ({String parent, int index, Rect mark, bool child, String near, bool before, Rect? slot, Offset? link, bool? left}); // left: 방사형 루트에 붙일 쪽(근접 — 놓을 때 좌우 기억에)

class MapPointer {
  final String? nodeId;
  final String? link;
  final String? expander;
  final String? check; // 그 노드의 체크 상자(누르면 할 일 완료·되돌리기)
  final int buttons;
  final Offset position;
  const MapPointer({this.nodeId, this.link, this.expander, this.check, required this.buttons, required this.position});
}

/// 화면 읽기 동작: 노드 메뉴 열기
const menuAction = CustomSemanticsAction(label: '메뉴 열기');

TextSpan floatSpan(String t, MapColors? c) =>
    TextSpan(text: t, style: TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 14, height: lineHeight, color: c?.text));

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
  late DocSession _s;
  Map<String, bool> _sides = {}; // 양쪽 방사형에서 주가지가 왼쪽인가(화면 전용, 파일에 안 씀)
  MapStructure _structure = MapStructure.right; // .md 화면 설정(.whmind는 파일의 layout.structure)
  Connector? _connector; // .md 화면 설정(null = 구조 기본)
  final Map<String, Object?> _mdLayout = {}; // .md 화면 맵 설정(저장 안 함 — 문서를 바꿔도 유지)
  MapStyle _style = const MapStyle();

  /// 맵 설정이 바뀌면 늘어난다(바탕·점 격자·편집 입력란·+ 버튼 색을 다시 그린다)
  final styleRev = ValueNotifier<int>(0);
  MapStyle get style => _style;

  /// 맵 색(설정의 테마·바탕 → 시스템 밝기 색에 적용). 맵 쪽 위젯은 모두 이것을 쓴다
  MapColors colorsFor(BuildContext context) => _style.apply(MapColors.of(context));

  /// .md 화면 맵 설정 바꾸기
  void setMdOption(String key, Object value, Pending? pending) {
    _mdLayout[key] = value;
    _project(pending);
  }

  /// 유효 가지 색(테스트·관계선 색 확인용)
  Map<String, Color> edgeColorsFor(MapColors c) => _edgeColors(c);
  MapLayout? _layout; // 새 배치(탐색·적중·편집은 이것)
  Map<String, NodeView> _views = {};

  // ---------- 움직임(motion.dart): 그리기는 보이는 배치(_shown), 나머지는 새 배치(_layout) ----------
  Ticker? _ticker; // MapView가 넣는다(없으면 즉시)
  Duration _clock = Duration.zero;
  bool reduceMotion = false; // 시스템 「동작 줄이기」(MapView가 넣는다)
  bool get _canMove => mapMotion && !reduceMotion && _ticker != null;
  MapLayout? _shown; // 움직이는 중 보이는 배치(사라지는 노드 포함). null = 새 배치 그대로
  Map<String, ({double a, double s})> _fx = const {}; // 노드별 불투명도·크기(새로 생김·사라짐)
  Map<String, Pose> _moveFrom = const {};
  Duration? _moveT0;
  MapLayout? _moveBefore; // 전환 전 배치(옛 선 모양)
  MapLayout? _prevEdges; // 지금 장면의 옛 선 모양(motion.dart lerpLayout prev)
  double _moveT = 1; // 곡선을 적용한 진행
  Connector? _kindNow, _moveKind; // 마지막에 그린 연결선 종류, 전환 전 종류
  Map<String, NodeView> _ghostViews = const {}; // 사라지는 노드의 마지막 모습
  ({double s0, Offset m0, double s1, Offset m1, Duration t0})? _cam; // 화면 이동: 화면 가운데에 놓인 맵 점과 배율을 보간

  /// 그리는 배치(움직이는 중이면 그 장면)
  MapLayout? get _drawn => _shown ?? _layout;

  /// 노드의 지금 불투명도·크기 배율(새로 생기는 중·사라지는 중이 아니면 1, 1) — 입력란이 노드와 같이 나타나게
  ({double a, double s}) motionOf(String id) => _fx[id] ?? (a: 1, s: 1);

  /// 움직이는 중인가(배치·화면) — 테스트·확인용
  bool get moving => _moveT0 != null || _cam != null;

  /// 배치 전환 중 옛 선 모양(없으면 null) — 테스트·확인용
  MapLayout? get oldEdges => _prevEdges;

  void _attachTicker(Ticker? t) {
    _ticker = t;
    if (t == null) _settle();
  }

  /// 모든 움직임을 끝 자리로
  void _settle() {
    _endMove();
    final cam = _cam;
    if (cam != null) _putCam(cam, 1);
    _cam = null;
  }

  void _run() {
    final t = _ticker;
    if (t == null || t.isActive) return;
    _clock = Duration.zero;
    t.start();
  }

  void _tick(Duration now) {
    _clock = now;
    double k(Duration t0) => ((now - t0).inMicroseconds / motionMove.inMicroseconds).clamp(0.0, 1.0);
    final mt = _moveT0;
    if (mt != null) {
      final x = k(mt);
      x >= 1 ? _endMove() : _frame(motionCurve.transform(x));
      _nodes.fire();
    }
    final cam = _cam;
    if (cam != null) {
      final x = k(cam.t0);
      _putCam(cam, motionCurve.transform(x));
      if (x >= 1) _cam = null;
    }
    if (!moving) _ticker?.stop();
  }

  void _frame(double t) {
    final r = lerpLayout(_layout!, _moveFrom, t, pendingId: pendingId, before: _moveBefore);
    _shown = r.layout;
    _prevEdges = r.prev;
    _moveT = t;
    _fx = r.fx;
  }

  void _endMove() {
    _moveT0 = null;
    _shown = null;
    _prevEdges = null;
    _moveBefore = null;
    _moveT = 1;
    _fx = const {};
    _moveFrom = const {};
    _ghostViews = const {};
  }

  /// 배치 전환 시작: 지금 보이는 모습에서 새 배치로
  void _beginMove(MapLayout before, Map<String, NodeView> oldViews, Connector? kind) {
    final fx = _fx;
    _ghostViews = {
      for (final id in before.nodes.keys)
        if (!_layout!.nodes.containsKey(id) && (oldViews[id] ?? _ghostViews[id]) != null) id: oldViews[id] ?? _ghostViews[id]!,
    };
    // 옛 선 모양이 아직 더 진하게 보이는 중이면(구조 바꾸기는 같은 프레임에 두 번 다시 배치한다) 그 모양을 이어 간다
    final old = _prevEdges != null && _moveT < 0.5 ? _prevEdges : null;
    _moveFrom = {
      for (final p in before.nodes.values)
        if (_layout!.nodes.containsKey(p.id) || _ghostViews.containsKey(p.id)) p.id: (p: old?.nodes[p.id] ?? p, a: fx[p.id]?.a ?? 1, s: fx[p.id]?.s ?? 1),
    };
    if (old == null) {
      _moveBefore = before;
      _moveKind = kind;
    }
    _moveT0 = _ticker!.isActive ? _clock : Duration.zero;
    _frame(0);
    _run();
  }
  // 떠 있는 토픽(루트의 자식이지만 자기 자리에 따로 배치): (하위 트리, 왼쪽 위 맵 좌표)
  List<(LNode, Offset)> _floatTrees = [];
  final _floatDrag = <String, Offset>{}; // 끄는 동안의 임시 자리(놓으면 세션 명령)
  Map<String, Offset> _offsets = const {}; // 자유 배치 자리(파일 — 자유 배치가 켜진 지원 구조일 때만 채운다)
  final _freeDrag = <String, Offset>{}; // 자유 끌기 중 임시 오프셋(놓으면 세션 명령, 취소면 버림)
  List<WhRelation> _rels = [];

  /// 끌기(노드 옮기기·떠 있는 토픽 자리) 취소 — Esc(MapView가 넣는다). 취소했으면 true
  bool Function()? cancelDrag;

  /// 자유 끌기 취소(MapView가 넣는다) — 자유 배치가 꺼지거나 문서가 바뀌면 부른다
  void Function()? cancelFree;

  /// 화면 읽기 탭으로 토픽 고르기(앱이 넣는다)
  void Function(String id)? semTap;

  /// 화면 읽기 「메뉴 열기」 동작(앱이 넣는다) — 떼어서 띄우기·맵에 붙이기 등 마우스 전용 동작의 대안
  void Function(String id)? semMenu;

  /// 맵 안 좌표 → 전역 좌표(MapView가 넣는다)
  Offset Function(Offset local)? toGlobal;

  /// 키보드·화면 읽기로 여는 노드 메뉴 자리(전역, 노드 왼쪽 아래). 맵에 없으면 null
  Offset? menuAnchor(String id) {
    final r = screenRectOf(id);
    if (r == null) return null;
    return toGlobal?.call(r.bottomLeft) ?? r.bottomLeft;
  }

  /// 떠 있는 토픽(루트의 자식 중 자기 자리에 놓인 것)인가
  bool isFloatRoot(String id) => _layout?.detached.contains(id) ?? false;

  /// 떠 있는 토픽의 지금 자리(맵 좌표, 노드 왼쪽 위)
  Offset? floatPosOf(String id) => isFloatRoot(id) ? _layout!.nodes[id]!.rect.topLeft : null;
  LNode? _tree;
  Map<String, bool> _sidesAll = {};
  final _sizeCache = <String, (Size, double, double)>{}; // 크기, 제목 폭, 메모 폭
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
  Size get viewport => _viewport;
  bool _needCenter = true;
  Rect _built = Rect.zero; // 노드 위젯을 만든 영역(맵 좌표)

  // 선택 표시
  String? _selId;
  bool _linked = false;
  Set<String> _rangeIds = const {};
  Set<String> _multi = const {}; // 상자 선택(여러 노드) — 범위처럼 표시
  bool _hideSel = false; // 맵 선택(배경을 눌러 토픽 선택을 푼 상태): 선택 표시를 숨긴다

  bool get selectionHidden => _hideSel;
  void hideSelection(bool v) {
    if (_hideSel == v) return;
    _hideSel = v;
    if (_ready) showSelection(false, linked: _linked);
  }

  /// 다른 기기가 고른 토픽(실시간, 설계 결정 4): (노드 id, 기기 이름, 색). 내 화면에서 접혀 숨었으면 보이는 가장 가까운 조상에 흐리게
  List<(String, String, Color)> _peers = const [];
  void setPeers(List<(String, String, Color)> peers) {
    _peers = peers;
    if (_ready) _marks.fire();
  }

  /// 보이는 자리(접혀 숨었으면 가장 가까운 보이는 조상)와 그것이 조상인지
  (Rect, bool)? peerRect(String id) {
    final s = _s;
    var hidden = false;
    for (MNode? n = s.nodeOf(id); n != null; n = n.parent, hidden = true) {
      final r = shownRectOf(s.idOf(n) ?? '');
      if (r != null) return (r, hidden);
    }
    return null;
  }

  /// 상자 선택 표시(맵에 있는 것만)
  void setMulti(Set<String> ids) {
    _multi = ids;
    if (_ready) showSelection(false, linked: _linked);
  }

  /// 화면 사각형이 r(화면 좌표)과 겹치는 노드(임시 노드 제외)
  Set<String> nodesIn(Rect r) => {
        for (final p in _layout?.nodes.values ?? const <Placed>[])
          if (p.id != pendingId && p.parent != null && screenRectOf(p.id)!.overlaps(r)) p.id, // 루트는 지우거나 옮길 수 없다
      };

  final _nodes = _Notifier(); // 노드 층(구조·컬링)
  final _marks = _Notifier(); // 선택 덮개 층
  final _view = _Notifier(); // 변환

  /// 배치·변환이 바뀌면(입력란·+ 버튼 위치 갱신용)
  Listenable get geometry => Listenable.merge([_nodes, _view]);

  /// 배율·이동이 바뀔 때(상단 바 배율 표시)
  Listenable get transform => _view;

  /// 선택 표시가 바뀌면(sync마다)
  Listenable get marks => _marks;

  void init(DocSession s, [Pending? pending]) {
    _s = s;
    _ready = true;
    _project(pending);
    toCenter();
  }

  /// 새 세션(다른 문서)으로 갈아 끼운다: 전체 다시 그리기
  /// 썸네일 캐시(앱이 로더와 함께 넣는다). 없으면 그림을 그리지 않는다
  MapImages? images;

  void reset(DocSession s) {
    _s = s;
    _ready = true;
    _freeDrag.clear(); // 다른 문서: 끄던 자유 끌기 버림
    cancelFree?.call();
    _sides = {};
    _sizeCache.clear();
    _layout = null; // 다른 문서: 움직이지 않고 바로
    _endMove();
    _cam = null;
    _project(null);
    toCenter();
  }

  DocSession get session => _s;
  /// 지금 배치: .whmind는 파일 값, .md는 화면 설정
  MapStructure get structure {
    if (!_ready) return _structure;
    final s = _s;
    return s is WhSession ? s.structure : _structure;
  }

  /// 연결선 모양: 고른 값, 없으면 구조 기본
  Connector get connector => pickedConnector ?? defaultConnector(structure);

  /// 사용자가 고른 연결선 모양(없으면 null — 구조마다 기본이 다르다)
  Connector? get pickedConnector {
    final s = _ready ? _s : null;
    return s is WhSession ? s.connector : _connector;
  }

  /// 자유 배치가 실제로 동작하는가: .whmind + 맵 설정 켬 + 지원 구조(렌더·끌기·겹침·메뉴·명령이 같은 조건)
  bool get freeActive {
    final s = _ready ? _s : null;
    return s is WhSession && _style.freeLayout && freeStructures.contains(structure);
  }

  /// 노드의 자유 배치 자리(파일 값 — 자유 배치가 꺼져 있어도). 없으면 null
  Offset? offsetOf(String id) {
    final s = _ready ? _s : null;
    if (s is! WhSession) return null;
    final n = s.t.nodeOf(id);
    final o = n == null ? null : model.nodeOffset(n);
    return o == null ? null : Offset(o.dx, o.dy);
  }

  bool get side => structure == MapStructure.radial || structure == MapStructure.left;
  bool get down => structure.vertical;
  bool get up => structure == MapStructure.up;
  bool _ready = false;
  double get scale => _scale;
  Offset get pan => _pan;
  MapLayout? get layout => _layout;

  // ---------- 투영 ----------
  void _project(Pending? pending) {
    _lastPending = pending;
    final s = _s;
    final st = MapStyle.parse(s is WhSession ? s.t.doc.layout : _mdLayout);
    if (st != _style) {
      _style = st;
      styleRev.value++;
    }
    mapMono = st.font == MapFont.mono;
    // 자유 배치 자리(접힌 하위 포함 문서 전체에서 — 보이는 것만 배치에 쓰인다)
    final offs = <String, Offset>{};
    if (freeActive && s is WhSession) {
      s.t.doc.root.walk((n) {
        final o = model.nodeOffset(n);
        if (o != null) offs[n.id] = Offset(o.dx, o.dy);
      });
    }
    _offsets = offs;
    if (!freeActive && _freeDrag.isNotEmpty) {
      _freeDrag.clear(); // 지원하지 않는 구조·설정 끔: 임시 끌기도 버리고 끄던 포인터도 놓는다
      cancelFree?.call();
    }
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

    images?.beginFrame();
    final root = conv(s.tree);
    if (structure == MapStructure.left) {
      _sidesAll = {for (final c in root.kids) c.id: true}; // 왼쪽 트리 = 주가지 모두 왼쪽(방사형 기억 _sides는 그대로)
    } else if (side && !_style.balance) {
      // 균형 끄기: 앞 절반(올림) 오른쪽, 나머지 왼쪽, 양쪽 위→아래. 좌우 기억(_sides)은 쓰지도 고치지도 않는다
      final mains = [for (final c in root.kids) if (!(s is WhSession && s.floatOf(c.id) != null)) c.id];
      final k = (mains.length / 2).ceil();
      _sidesAll = {for (var i = 0; i < mains.length; i++) mains[i]: i >= k};
    } else if (side) {
      final a = assignSides([for (final c in root.kids) if (!(s is WhSession && s.floatOf(c.id) != null)) c.id], _sides, transient: const {pendingId}); // 떠 있는 토픽은 좌우 균형에서 뺀다
      _sides = a.keep;
      _sidesAll = a.all;
    }
    final views = <String, NodeView>{};
    final ranges = <String, List<WhRange>>{};
    if (s is WhSession) {
      for (final g in s.ranges()) {
        (ranges[g.parent] ??= []).add(g);
      }
    }
    boundaryTitleSpace = boundaryTitleH;
    final floats = <(LNode, Offset)>[];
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
            depth > 0 && n.children.isNotEmpty, folded, _shaped(parseDeco(splitDeco(n).raw), depth));
        if (_style.showNotes && n.notes.isNotEmpty) v.note = noteLines(s.noteOf(n));
        if (s is WhSession) {
          final sc = s.scheduleOf(p.id);
          if (sc != null) v.dates = scheduleLabel(sc.start, sc.end);
        }
      }
      v.sizeDelta = _style.levels[levelOf(depth)].size.delta;
      final img = n == null || images == null ? null : firstLocalImage(n);
      if (img != null) v.thumb = images!.get(img);
      _measure(v, n);
      views[v.id] = v;
      // 루트 요약은 좌우로 갈라져 묶을 수 없다
      final sum = depth > 0 ? v.deco.summary : null;
      final bt = v.deco.boundary;
      // 떠 있는 토픽(루트의 자식): 루트 배치에서 빼고 자기 자리에(형제 번호도 빼고 센다)
      final kids = <LNode>[];
      final kidIds = <String>[];
      for (final c in p.kids) {
        final fp = depth == 0 && s is WhSession ? s.floatOf(c.id) : null;
        final ln = lnode(c, depth + 1);
        if (fp != null) {
          floats.add((ln, fp));
        } else {
          kids.add(ln);
          kidIds.add(c.id);
        }
      }
      // 형제 구간 장식(.whmind): 보이는 자식 번호로(접혀 자식이 없으면 그리지 않는다)
      final groups = <LGroup>[
        for (final g in ranges[p.id] ?? const <WhRange>[])
          if (kidIds.contains(g.from) && kidIds.contains(g.to) && !_spansFloat(p, g, kidIds))
            LGroup(g.id, kidIds.indexOf(g.from), kidIds.indexOf(g.to), summary: g.summary, size: g.summary ? _summarySize(g.label ?? '') : null, text: g.label),
      ];
      return LNode(v.id, v.natural, kids, bt != null, sum == null ? null : _summarySize(sum),
          bt == null || bt.isEmpty ? 0 : boundaryTitleH, groups)..hiddenKids = v.folded && kids.isEmpty;
    }

    _tree = lnode(root, 0);
    final oldViews = _views;
    _views = views;
    _rels = s is WhSession ? s.relations() : const [];
    _floatTrees = floats;
    _tint();
    if (_reserved != null && !views.containsKey(_reserved!.id)) _reserved = null;
    _relayout(oldViews);
  }

  /// 노드 모양이 기본(상자)이면 레벨 모양. 원본 꾸밈은 그대로 — 화면 투영에서만.
  /// 레벨이 「없음」이어도 채우기를 직접 준 토픽은 상자로(칠할 곳이 있어야 한다)
  Deco _shaped(Deco d, int depth) {
    final t = _style.levels[levelOf(depth)].shape;
    return d.shape != DecoShape.rect || t == DecoShape.rect || (t == DecoShape.none && d.fill != null) ? d : d.copyWith(shape: t);
  }

  /// 가지 색과 레벨 채우기를 노드마다 정한다. 가지 색: 노드 자신의 지정 > 무지개(보이는 주가지 순번 — 떠 있는 토픽·임시 노드 제외) > 조상에서 상속.
  /// 떠 있는 토픽은 루트의 명시 지정만 물려받고, 가지 색이 없으면 자동으로는 칠하지 않는다(「떠 있는 토픽 색」은 레벨 채우기보다 앞선다)
  void _tint() {
    final hues = _style.hues;
    void walk(LNode n, Hue? up, int depth, {Hue? auto, bool float = false}) {
      final v = _views[n.id]!;
      final b = v.deco.branch;
      final hue = v.hue = b != null ? (deco: b, custom: null) : auto ?? up;
      final lv = _style.levels[levelOf(depth)];
      v.autoFill = lv.color != null
          ? (deco: lv.color, custom: null)
          : switch (lv.fill) {
              LevelFill.auto => depth == 1 || depth == 2 ? hue ?? (float ? null : grayHue) : null,
              LevelFill.none => null,
              LevelFill.strong || LevelFill.soft => hue ?? grayHue,
            };
      v.soft = lv.color == null && (lv.fill == LevelFill.soft || (lv.fill == LevelFill.auto && depth == 2));
      v.bare = depth == 0 && lv.color == null && lv.fill == LevelFill.none;
      var i = 0;
      for (final k in n.children) {
        walk(k, hue, depth + 1, float: float, auto: depth == 0 && _style.rainbow && k.id != pendingId ? hues[i++ % hues.length] : null);
      }
    }

    walk(_tree!, null, 0);
    for (final (i, (t, _)) in _floatTrees.indexed) {
      walk(t, _views[_tree!.id]!.hue, 1, float: true);
      if (_style.floatColor) {
        _views[t.id]!
          ..autoFill = hues[i % hues.length]
          ..soft = false;
      }
    }
  }

  /// 형제 구간의 core 범위(from..to)에 떠 있는 토픽이 끼어 있나 — 화면 번호(떠 있는 토픽 뺌)로는 다른 묶음이 되므로 그리지 않는다
  bool _spansFloat(_P p, WhRange g, List<String> kidIds) {
    final all = [for (final c in p.kids) c.id];
    final i = all.indexOf(g.from), j = all.indexOf(g.to);
    return i >= 0 && j >= i && all.sublist(i, j + 1).any((id) => !kidIds.contains(id));
  }

  /// 다시 배치. [oldViews]가 있으면(문서가 바뀐 투영) 지금 보이는 모습에서 움직여 가고,
  /// 없으면(끌기·입력란 예약) 새 배치로 바로 — 움직이는 중이면 그 목적지만 바꾼다
  void _relayout([Map<String, NodeView>? oldViews]) {
    final before = _drawn;
    final kindBefore = _kindNow;
    _kindNow = connector;
    LNode withReserve(LNode n) {
      final r = _reserved;
      final size = r != null && r.id == n.id ? Size(math.max(n.size.width, r.size.width), math.max(n.size.height, r.size.height)) : n.size;
      return LNode(n.id, size, [for (final c in n.children) withReserve(c)], n.boundary, n.summary, n.boundaryTitle, n.groups)..hiddenKids = n.hiddenKids;
    }

    layoutSpacing = _style.spacing;
    layoutOffsets = !freeActive ? const {} : (_freeDrag.isEmpty ? _offsets : {..._offsets, ..._freeDrag}); // 매 배치마다 다시, 꺼져 있으면 빈 값
    final l = layoutMap(_reserved == null ? _tree! : withReserve(_tree!), side: side, down: down, up: up, sides: _sidesAll, structure: structure);
    _layout = _floatTrees.isEmpty ? l : _withFloats(l, withReserve);
    _built = Rect.zero;
    if (oldViews != null && before != null && _canMove) {
      _beginMove(before, oldViews, kindBefore);
    } else if (_moveT0 != null && _canMove) {
      _frame(motionCurve.transform(((_clock - _moveT0!).inMicroseconds / motionMove.inMicroseconds).clamp(0.0, 1.0)));
    } else {
      _endMove();
    }
    _nodes.fire();
  }

  /// 떠 있는 토픽 하위 트리를 각자 자리에 배치해 합친다(루트와 잇는 선 없음 — detached)
  MapLayout _withFloats(MapLayout l, LNode Function(LNode) prep) {
    final nodes = {...l.nodes};
    final decos = [...l.decos];
    var b = l.bounds;
    final detached = <String>{};
    final lhs = structure == MapStructure.left; // 왼쪽 트리면 떠 있는 토픽도 왼쪽으로 펼친다
    for (final (t, pos0) in _floatTrees) {
      final pos = _floatDrag[t.id] ?? pos0;
      // 트리 구조도면 떠 있는 하위도 트리 구조도, 타임라인·피시본이면 오른쪽 트리
      final fl = layoutMap(prep(t), side: lhs, down: down, up: up, sides: lhs ? {for (final c in t.children) c.id: true} : const {}, structure: structure == MapStructure.indent ? structure : null);
      final d = pos - fl.nodes[t.id]!.rect.topLeft;
      for (final p in fl.nodes.values) {
        nodes[p.id] = p.shifted(d, left: p.id == t.id ? lhs : p.left, parent: p.parent ?? l.rootId);
      }
      for (final x in fl.decos) {
        decos.add(DecoBox(x.id, x.summary, x.rect.shift(d), bracket: x.bracket?.shift(d), left: x.left, down: x.down, up: x.up, text: x.text, owners: x.owners));
      }
      b = b.expandToInclude(fl.bounds.shift(d));
      detached.add(t.id);
    }
    return MapLayout(nodes, l.rootId, b, decos, l.down, detached, l.up, l.spatial, l.cells);
  }

  /// 자유 끌기 미리보기(놓으면 세션 명령) · 취소면 to = null(ids의 미리보기를 버림)
  void _dragFree(Set<String> ids, Map<String, Offset>? to) {
    if (to == null) {
      if (!ids.any(_freeDrag.containsKey)) return;
      _freeDrag.removeWhere((k, _) => ids.contains(k));
    } else {
      _freeDrag.addAll(to);
    }
    _relayout();
  }

  /// 자유 배치로 함께 옮길 노드: 루트·떠 있는 토픽·임시 노드는 빼고, 조상이 함께 골라졌으면 뺀다(하위는 조상을 따라 움직인다)
  Set<String> freeMovable(Set<String> ids) {
    final m = _layout;
    if (m == null) return const {};
    bool under(String id) {
      for (var a = m.nodes[id]?.parent; a != null; a = m.nodes[a]?.parent) {
        if (ids.contains(a)) return true;
      }
      return false;
    }

    return {for (final id in ids) if (id != pendingId && m.nodes[id]?.parent != null && !isFloatRoot(id) && !under(id)) id};
  }

  /// 겹치지 않는 자리 찾기(맵 설정 「겹쳐 놓기 허용」 끔): 지금 배치(끄는 중 미리보기 포함)에서 옮길 노드들의 하위 사각형이 다른 노드·
  /// 조상이 아닌 장식과 겹치지 않을 때까지 모두 같은 만큼 세로로(±4씩 ±2000), 그다음 가로로 민다(함께 옮긴 모양 유지). 하위는 통째로 움직이므로 배치를 다시 하지 않고 평행이동으로 본다.
  /// 못 찾으면 null(옮기지 않는다 — 겹친 값을 조용히 저장하지 않게)
  Map<String, Offset>? resolveOverlap(Map<String, Offset> offs) {
    final m = _layout;
    if (m == null) return offs;
    final moving = <String>{};
    final mine = <(Rect, Offset)>[]; // 하위 사각형, 그 노드가 지금 보이는 자리에서 더 옮길 만큼
    void sub(String x, Offset base) {
      if (!moving.add(x)) return;
      mine.add((m.nodes[x]!.rect.inflate(2), base));
      for (final c in m.nodes[x]?.children ?? const <String>[]) {
        sub(c, base);
      }
    }

    for (final e in offs.entries) {
      // 지금 보이는 자리 = 미리보기 기준. 미리보기가 없으면 값과 지금 자리의 차이만큼 옮긴 것으로 본다
      if (m.nodes.containsKey(e.key)) sub(e.key, e.value - (_freeDrag[e.key] ?? _offsets[e.key] ?? Offset.zero));
    }
    if (moving.isEmpty) return offs;
    final ancestors = <String>{};
    for (final id in offs.keys) {
      for (String? a = m.nodes[id]?.parent; a != null; a = m.nodes[a]?.parent) {
        if (!moving.contains(a)) ancestors.add(a);
      }
    }
    final others = [
      for (final p in m.nodes.values)
        if (!moving.contains(p.id) && p.id != pendingId) p.rect,
      for (final d in m.decos)
        // 조상 경계·이 가지의 장식·이 가지를 묶은 형제 구간은 함께 따라오거나 다시 감싸므로 장애물이 아니다
        if (!moving.contains(d.id) && !ancestors.contains(d.id) && !d.owners.any((o) => moving.contains(o) || ancestors.contains(o))) ...[d.rect, ?d.bracket], // 요약 괄호 선도(브라우저 확인에서 발견) · 깊은 자손을 옮겨도(묶인 자식이 조상)
    ];
    bool clear(Offset d) => !mine.any((a) => others.any((b) => a.$1.shift(a.$2 + d).overlaps(b)));
    for (final axis in [Offset(0, 1), Offset(1, 0)]) {
      for (var k = 0; k <= 500; k++) {
        for (final sgn in k == 0 ? const [1.0] : const [1.0, -1.0]) {
          final d = axis * (4.0 * k * sgn);
          if (clear(d)) return {for (final e in offs.entries) e.key: e.value + d};
        }
      }
    }
    return null;
  }

  /// 떠 있는 토픽을 끄는 동안 화면에서만 옮긴다(놓으면 세션 명령) · 취소면 to = null
  void _dragFloat(String id, Offset? to) {
    if (to == null) {
      if (_floatDrag.remove(id) == null) return;
    } else {
      _floatDrag[id] = to;
    }
    _relayout();
  }

  /// 선 색(가지 색이 있는 노드만). 사라지는 노드의 선도 제 색으로 줄어들게 그리는 배치에서 뽑는다
  Map<String, Color> _edgeColors(MapColors c) {
    final lines = <Hue, Color>{};
    return {
      for (final id in _drawn?.nodes.keys ?? const <String>[])
        if ((_views[id] ?? _ghostViews[id])?.hue case final h?) id: lines[h] ??= c.paint(h).line,
    };
  }

  Size _summarySize(String text) {
    final key = 'summary|$mapMono|$text';
    final hit = _sizeCache[key];
    if (hit != null) return hit.$1;
    final tp = _painter(summarySpan(text, null), 300);
    final size = Size(tp.width.ceilToDouble() + summaryPad.horizontal + 2 * summaryBorder + 1, tp.height.ceilToDouble() + summaryPad.vertical + 2 * summaryBorder);
    tp.dispose();
    _sizeCache[key] = (size, 0, 0);
    return size;
  }

  // 제목·배지 크기(캐시). 같은 글자·종류·체크·메모·접힘 수면 같은 크기
  void _measure(NodeView v, MNode? n) {
    final th = v.thumb;
    final key = '${v.kind.index}|${v.fontSize}|${v.deco.shape.index}|$mapMono|${v.note}|${v.pending}|${n?.virtual}|${n?.title}|${v.checked}|${v.memo}|${v.fold}|${v.dates}|${th?.state.index}|${th?.size}'; // 모양: 둥근은 여백이 다르다
    final hit = _sizeCache[key];
    if (hit != null) {
      v.natural = hit.$1;
      v.textWidth = hit.$2;
      v.noteWidth = hit.$3;
      return;
    }
    final tp = _painter(v.span(), v.maxText);
    final tw = tp.width.ceilToDouble();
    var w = tw;
    var h = tp.height;
    if (v.memo) w += 6 + _painter(_memoSpan(null, v), double.infinity).width.ceilToDouble();
    if (v.fold > 0) w += 6 + 12 + 2 + _painter(_foldSpan(null, v), double.infinity).width.ceilToDouble();
    if (v.dates != null) w += 6 + 10 + _painter(_dateSpan(null, v), double.infinity).width.ceilToDouble(); // 왼쪽 띄움 + 칩 안쪽 여백(그리기와 같은 값)
    h = math.max(h, v.fontSize * lineHeight);
    var size = Size(w.ceilToDouble() + 1 + v.padding.horizontal + 2, h.ceilToDouble() + v.padding.vertical + 2); // +1: 글자 폭 반올림 여유
    if (v.pending) size = Size(math.max(80, size.width), size.height);
    // 메모 보기: 제목 아래 한 덩이(최대 6줄, 넘치면 … — 그리기와 같은 폭·줄 수)
    if (v.note != null) {
      final np = TextPainter(text: v.noteSpan(), textDirection: TextDirection.ltr, textScaler: TextScaler.noScaling, maxLines: noteMaxLines, ellipsis: '…')
        ..layout(maxWidth: v.maxText);
      v.noteWidth = np.width.ceilToDouble();
      size = Size(math.max(size.width, v.noteWidth + 1 + v.padding.horizontal + 2), size.height + noteGap + np.height.ceilToDouble());
      np.dispose();
    }
    // 썸네일: 제목 Row 아래 한 행(폭은 둘 중 큰 쪽)
    if (th != null) size = Size(math.max(size.width, th.size.width + v.padding.horizontal + 2), size.height + thumbGap + th.size.height);
    tp.dispose();
    if (_sizeCache.length > 20000) _sizeCache.clear();
    _sizeCache[key] = (size, tw, v.noteWidth); // 메모 폭도 같은 항목에(수명·상한을 함께)
    v.natural = size;
    v.textWidth = tw;
  }

  /// 트리·pending 변경을 반영
  void render(Pending? pending) {
    renders++;
    _project(pending);
  }

  /// 화면 설정 배치(.md). .whmind는 세션 명령으로 바꾼 뒤 [relayoutCentered]
  void setStructure(MapStructure st, Pending? pending) {
    _structure = st;
    relayoutCentered(pending);
  }

  void setConnector(Connector? c, Pending? pending) {
    _connector = c;
    _project(pending);
  }

  void relayoutCentered(Pending? pending) {
    _project(pending);
    toCenter(animate: true);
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

  /// 맵 좌표 사각형(새 배치 — 움직이는 중에도 도착할 자리)
  Rect? rectOf(String id) => _layout?.nodes[id]?.rect;

  /// 지금 보이는 맵 좌표 사각형(움직이는 중이면 그 장면 — 입력란·덮개가 노드를 따라가게)
  Rect? shownRectOf(String id) => _drawn?.nodes[id]?.rect;

  /// 화면 사각형 r이 다른 노드의 본문이나 확장 버튼을 덮는가 — + 버튼이 이웃을 가로채지 않게
  bool coversNode(Rect r, String self) {
    final m = _layout;
    if (m == null) return false;
    Rect scr(Rect x) => Rect.fromLTWH(x.left * _scale + _pan.dx, x.top * _scale + _pan.dy, x.width * _scale, x.height * _scale);
    for (final p in m.nodes.values) {
      if (p.id == self) continue;
      if (scr(p.rect).overlaps(r)) return true;
      final v = _views[p.id];
      if (v != null && v.expander && scr(_expanderRect(v, p)).overlaps(r)) return true;
    }
    return false;
  }

  /// 지금 보이는 화면(MapView 로컬) 좌표 사각형
  Rect? screenRectOf(String id) {
    final r = shownRectOf(id);
    return r == null ? null : Rect.fromLTWH(r.left * _scale + _pan.dx, r.top * _scale + _pan.dy, r.width * _scale, r.height * _scale);
  }

  /// 선택 노드가 왼쪽 가지에 있는가(⌥←→·+ 버튼 방향)
  bool isLeft(String id) => _layout?.nodes[id]?.left ?? false;

  // ---------- 선택 표시(노드 층과 분리된 덮개 층) ----------
  /// 선택 노드가 화면 배치에 있으면 true
  bool showSelection(bool scroll, {bool linked = false}) {
    final s = _s;
    _rangeIds = {for (final n in s.rangeNodes() ?? const <MNode>[]) s.idOf(n)!, ..._multi.where(has)};
    final ok = has(s.selection);
    _selId = ok && !_hideSel ? s.selection : null;
    if (_hideSel) _rangeIds = const {};
    _linked = linked;
    _marks.fire();
    if (ok && scroll) scrollIntoView(s.selection);
    return ok;
  }

  // ---------- 방향키 탐색: 화면 방향대로, 보이는 노드만 ----------
  String? nav(NavKey key) {
    final m = _layout;
    if (m == null) return null;
    final id = navigate(m, _s.selection, key, exclude: const {pendingId}); // 임시 노드는 후보에서
    return id == pendingId ? null : id;
  }

  // ---------- 확대·축소·맞춤·이동 ----------
  static const scaleMin = 0.2, scaleMax = 1.4;

  // 맵 상자(.me-nodes padding 50px 80px): 맞춤·이동 한계·층 크기
  Rect get _box => _grow(_layout?.bounds ?? Rect.zero, 80, 50);

  Offset get _center => _viewport.center(Offset.zero);

  bool _quiet = false; // 빌드 중(LayoutBuilder) 변환 갱신: 알림은 프레임 뒤에

  /// 사용자가 직접 옮김(끌기·휠·핀치): 진행 중인 화면 이동은 멈춘다
  void _setTransform(double scale, Offset pan) {
    _cam = null;
    _put(scale, pan);
  }

  void _put(double scale, Offset pan) {
    if (scale == _scale && pan == _pan) return;
    _scale = scale;
    _pan = pan;
    if (!_quiet) _view.fire();
  }

  /// 화면 이동 목적지(움직이는 중이면 그 끝, 아니면 지금)
  (double, Offset) get _camEnd {
    final cam = _cam;
    return cam == null ? (_scale, _pan) : (cam.s1, _center - cam.m1 * cam.s1);
  }

  /// 부드럽게 화면 이동: 화면 가운데의 맵 점과 배율을 함께 보간(확대 중심이 흔들리지 않게)
  void _glide(double scale, Offset pan) {
    if (!_canMove || _viewport.isEmpty) return _setTransform(scale, pan);
    final c = _center;
    _cam = (s0: _scale, m0: (c - _pan) / _scale, s1: scale, m1: (c - pan) / scale, t0: _ticker!.isActive ? _clock : Duration.zero);
    _run();
  }

  void _putCam(({double s0, Offset m0, double s1, Offset m1, Duration t0}) cam, double t) {
    final s = t >= 1 ? cam.s1 : cam.s0 + (cam.s1 - cam.s0) * t;
    final m = t >= 1 ? cam.m1 : Offset.lerp(cam.m0, cam.m1, t)!;
    _put(s, _center - m * s);
  }

  void _zoomAt(double next, Offset at) {
    final m = (at - _pan) / _scale;
    _setTransform(next, at - m * next);
  }

  /// ⌘= · ⌘-(±0.1). 범위 밖으로는 더 가지 않는다(mind-elixir scale). 연달아 누르면 이어서(진행 중 목적지 기준)
  void zoom(double delta) {
    final (s, p) = _camEnd;
    final e = ((s + delta) * 10).round() / 10;
    if ((e < scaleMin && e < s) || (e > scaleMax && e > s)) return;
    final m = (_center - p) / s;
    _glide(e, _center - m * e);
  }

  /// 전체 맞춤: 맵 전체가 보이게(1 이상으로 키우지 않음) + 가운데
  void fit() {
    if (_viewport.isEmpty || _layout == null) return;
    final b = _box;
    final n = 1 / math.max(1, math.max(b.height / _viewport.height, b.width / _viewport.width));
    _glide(n, _center - b.center * n);
  }

  /// 루트를 화면 가운데로(배율 유지). [animate] = 부드럽게(배치 바꾸기), 아니면 바로(문서 열기·창 크기)
  void toCenter({bool animate = false}) {
    if (_viewport.isEmpty) {
      _needCenter = true;
      return;
    }
    _needCenter = false;
    final r = rectOf(_layout?.rootId ?? '') ?? Rect.zero;
    final s = _camEnd.$1;
    animate ? _glide(s, _center - r.center * s) : _setTransform(s, _center - r.center * s);
  }

  /// 이동량을 맵 가장자리가 화면 가운데를 넘지 않게 자른다(배율 s, 이동 p 기준)
  Offset _clampMove(double dx, double dy, double s, Offset p) {
    final f = Rect.fromLTWH(_box.left * s + p.dx, _box.top * s + p.dy, _box.width * s, _box.height * s);
    final c = _center;
    if (dx > 0) dx = math.min(dx, math.max(0, c.dx - f.left));
    if (dx < 0) dx = math.max(dx, math.min(0, c.dx - f.right));
    if (dy > 0) dy = math.min(dy, math.max(0, c.dy - f.top));
    if (dy < 0) dy = math.max(dy, math.min(0, c.dy - f.bottom));
    return Offset(dx, dy);
  }

  /// 화면 이동(mind-elixir move): 맵 가장자리가 화면 가운데를 넘지 않게 자른다. 움직였으면 true
  bool move(double dx, double dy) {
    final d = _clampMove(dx, dy, _scale, _pan);
    if (d == Offset.zero) return false;
    _setTransform(_scale, _pan + d);
    return true;
  }

  /// 화면 밖(가장자리 50px 안쪽까지)이면 배율을 유지한 채 가운데로(mind-elixir scrollIntoView) — 부드럽게.
  /// 도착할 자리·화면으로 판단한다(움직이는 중에도 목적지가 흔들리지 않게)
  void scrollIntoView(String id) {
    final m = rectOf(id);
    if (m == null || _viewport.isEmpty) return;
    final (s, p) = _camEnd;
    final r = Rect.fromLTWH(m.left * s + p.dx, m.top * s + p.dy, m.width * s, m.height * s);
    final v = _viewport;
    if (r.top > v.height - 50 || r.bottom < 50 || r.left > v.width - 50 || r.right < 50) {
      final d = _clampMove(-(r.center.dx - v.width / 2), -(r.center.dy - v.height / 2), s, p);
      if (d != Offset.zero) _glide(s, p + d);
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
    switch (p.flow) {
      // 새 배치: 자식 쪽 가운데
      case Dir.right:
        return Rect.fromLTWH(r.right - 8, r.center.dy - 9, 18, 18);
      case Dir.left:
        return Rect.fromLTWH(r.left - 10, r.center.dy - 9, 18, 18);
      case Dir.down:
        return Rect.fromLTWH(r.left + 3, r.bottom - 3, 18, 18);
      case Dir.up:
        return Rect.fromLTWH(r.left + 3, r.top - 15, 18, 18);
      case null:
        break;
    }
    if (_layout?.up ?? false) return Rect.fromLTWH(r.center.dx - 9, r.top - 15, 18, 18); // 위로 조직도: 위 가운데
    if (_layout?.down ?? false) return Rect.fromLTWH(r.center.dx - 9, r.bottom - 3, 18, 18); // 조직도: 아래 가운데
    // 선이 옆 가운데에서 나가면(주가지, 곡선 아닌 선 모양) 버튼도 그 자리
    if (v.kind == NodeKind.main || connector != Connector.curve || [v.id, ...p.children].any((id) => _views[id]?.boxless ?? false)) {
      return Rect.fromLTWH(p.left ? r.left - 10 : r.right - 8, r.center.dy - 9, 18, 18);
    }
    // 곡선: 선이 노드 아래를 지나 나가므로 아래 끝 바깥쪽(.me-parent{padding: 6px 30px} 안에서 아래 끝 -9px, 바깥쪽 5px)
    return Rect.fromLTWH(p.left ? r.left - 25 : r.right + 7, r.bottom - 3, 18, 18);
  }

  /// 끌어 놓을 자리(화면 좌표 local): 노드의 앞쪽 30% = 앞 형제, 뒤쪽 30% = 뒤 형제, 가운데 = 마지막 자식(조직도는 좌우, 나머지는 위아래).
  /// 끄는 노드·그 하위·임시 노드 위는 null. index는 끄는 노드를 빼낸 뒤 기준(자식은 끝 — 접힌 노드도)
  DropAt? dropTarget(Offset local, Set<String> dragIds, {bool allowNear = false}) {
    final dragId = dragIds.first;
    final m = _layout, t = _tree;
    if (m == null || t == null) return null;
    final parentOf = <String, (String, int)>{};
    final kids = <String, List<String>>{};
    void walk(LNode n) {
      kids[n.id] = [for (final k in n.children) k.id];
      for (final (i, k) in n.children.indexed) {
        parentOf[k.id] = (n.id, i);
        walk(k);
      }
    }

    walk(t);
    for (final (ft, _) in _floatTrees) {
      walk(ft); // 떠 있는 토픽 자신은 부모 없음(가운데에만 놓인다 — 자식으로)
    }
    final banned = <String>{};
    void ban(String id) {
      banned.add(id);
      for (final k in kids[id] ?? const <String>[]) {
        ban(k);
      }
    }

    for (final id in dragIds) {
      ban(id);
    }
    final pt = toMap(local);
    final down = structure.vertical;
    for (final p in m.nodes.values.toList().reversed) { // 위에 그린 것부터
      if (banned.contains(p.id) || p.id == pendingId) continue;
      final r = p.rect.inflate(4);
      if (!r.contains(pt)) continue;
      final pp = parentOf[p.id];
      // 형제 축과 방향: 새 배치는 노드의 sibDir(다음 형제 쪽), 옛 배치는 조직도면 가로
      final sd = p.sibDir;
      final horiz = sd == null ? down : sd == Dir.right || sd == Dir.left;
      final rev = sd == Dir.left || sd == Dir.up; // 다음 형제가 왼쪽·위면 앞뒤가 반대
      final f = horiz ? (pt.dx - r.left) / r.width : (pt.dy - r.top) / r.height;
      if (pp == null || (f > 0.3 && f < 0.7)) return (parent: p.id, index: 1 << 30, mark: p.rect.inflate(3), child: true, near: p.id, before: false, slot: null, link: null, left: null);
      final before = rev ? f >= 0.7 : f <= 0.3;
      final low = f <= 0.3; // 표시선은 가리킨 쪽(왼쪽·위)
      final d = parentOf[dragId];
      var i = before ? pp.$2 : pp.$2 + 1;
      if (d != null && d.$1 == pp.$1 && d.$2 < i) i--; // 같은 부모 안에서 뒤로: 빼낸 뒤 기준
      // 토픽 안에서 고른 앞뒤도 근접 붙이기와 같은 막대(같은 자리는 늘 같은 모양·위치로)
      final slot = _sibSlot(m, p, pp.$1, horiz ? (low ? Dir.left : Dir.right) : (low ? Dir.up : Dir.down), banned);
      final par = m.nodes[pp.$1];
      return (parent: pp.$1, index: i, mark: slot, child: false, near: p.id, before: before, slot: slot, link: par == null ? null : _edge(par.rect, _towards(par.rect, slot)), left: null);
    }
    // 끄는 노드·하위·임시 노드 본문 위면 근접 탐색도 하지 않는다(자기 하위 위에서 이웃으로 새지 않게)
    for (final p in m.nodes.values) {
      if ((banned.contains(p.id) || p.id == pendingId) && p.rect.inflate(4).contains(pt)) return null;
    }
    if (!allowNear) return null;
    // 실제로 옮겨지는 묶음 수(조상과 함께 가는 자손은 빼고) — 균형 끄기 방사형 루트에서 앞 절반에 다 들어갈 자리
    bool under(String id) {
      for (var p = parentOf[id]?.$1; p != null; p = parentOf[p]?.$1) {
        if (dragIds.contains(p)) return true;
      }
      return false;
    }

    return _nearTarget(m, pt, banned, parentOf, dragIds.where((id) => !under(id)).length);
  }

  /// 근접 붙이기: 화면 60px 안에서 가장 가까운 토픽 N(같은 거리면 위에 그린 것).
  /// N의 형제 축 너머면 N 앞·뒤 형제, N의 자식 쪽 너머면 N의 마지막 자식(자식 줄 근처면 가장 가까운 것이 그 자식이라 자연히 자식들 사이),
  /// 부모 쪽이면 없음. 루트·떠 있는 루트는 자식만. 방향은 노드 자신의 방향 정보(sibDir·flow — 새 배치) 또는 옛 배치 규칙
  DropAt? _nearTarget(MapLayout m, Offset pt, Set<String> banned, Map<String, (String, int)> parentOf, int moved) {
    final reach = 60 / _scale;
    Placed? n;
    var best = double.infinity;
    for (final p in m.nodes.values.toList().reversed) {
      if (banned.contains(p.id) || p.id == pendingId) continue;
      final r = p.rect;
      final dx = math.max(0.0, math.max(r.left - pt.dx, pt.dx - r.right)), dy = math.max(0.0, math.max(r.top - pt.dy, pt.dy - r.bottom));
      final d = math.sqrt(dx * dx + dy * dy);
      if (d <= reach && d < best) {
        best = d;
        n = p;
      }
    }
    if (n == null) return null;
    final r = n.rect;
    final pp = parentOf[n.id];
    // 자식 쪽
    final Dir kidDir = n.flow ??
        (m.down
            ? (m.up ? Dir.up : Dir.down)
            : pp == null && !m.detached.contains(n.id) && n.parent == null
                ? (structure == MapStructure.left || (structure == MapStructure.radial && pt.dx < r.center.dx) ? Dir.left : Dir.right)
                : (n.left ? Dir.left : Dir.right));
    // 다음 형제 쪽(노드 자신의 — 부모의 것이 아니다)
    final Dir sib = n.sibDir ?? (m.down ? Dir.right : Dir.down);
    double beyond(Dir d) => switch (d) {
          Dir.right => pt.dx - r.right,
          Dir.left => r.left - pt.dx,
          Dir.down => pt.dy - r.bottom,
          Dir.up => r.top - pt.dy,
        };
    Dir opposite(Dir d) => switch (d) { Dir.right => Dir.left, Dir.left => Dir.right, Dir.down => Dir.up, Dir.up => Dir.down };
    final dChild = beyond(kidDir);
    final dNext = beyond(sib), dPrev = beyond(opposite(sib));
    final dSib = math.max(dNext, dPrev);
    const edge = _edge;
    if (dChild > 0 && (pp == null || dChild > dSib)) { // 같으면 형제(같은 축 배치에서 마지막 잎 바로 아래 = 형제)
      // N의 자식: 자식 쪽으로 한 칸 떨어진 자리에 막대, N에서 잇는 선
      final c = edge(r, kidDir) + switch (kidDir) { Dir.right => const Offset(36, 0), Dir.left => const Offset(-36, 0), Dir.down => const Offset(0, 28), Dir.up => const Offset(0, -28) };
      final slot = Rect.fromCenter(center: c, width: 56, height: 8);
      final link = edge(r, kidDir);
      DropAt child() => (parent: n!.id, index: 1 << 30, mark: slot, child: true, near: n.id, before: false, slot: slot, link: link, left: null);
      if (pp != null || structure != MapStructure.radial || m.detached.contains(n.id) || n.parent != null) return child();
      // 방사형 루트: 쪽을 실어 나른다
      final left = kidDir == Dir.left;
      final mains = [for (final k in n.children) if (!banned.contains(k) && k != pendingId && !m.detached.contains(k)) k];
      DropAt at(String near, bool before) => (parent: n!.id, index: 1 << 30, mark: slot, child: false, near: near, before: before, slot: slot, link: link, left: left);
      if (mains.isEmpty) return (parent: n.id, index: 1 << 30, mark: slot, child: true, near: n.id, before: false, slot: slot, link: link, left: left);
      if (!_style.balance) {
        // 균형 끄기 = 앞 절반(올림) 오른쪽: 오른쪽은 넣은 뒤 앞 절반의 끝에 묶음째, 왼쪽은 맨 끝
        // shortcut: 묶음이 남은 주가지보다 많으면 앞 절반을 넘친 것은 왼쪽 — 반분 규칙상 피할 수 없다
        if (left) return at(mains.last, false);
        final j = math.max(0, ((mains.length + moved) / 2).ceil() - moved);
        return at(mains[j], true);
      }
      final same = [for (final k in mains) if (m.nodes[k]?.left == left) k];
      if (same.isNotEmpty) return at(same.last, false);
      return at(mains.last, false); // 그 쪽이 비었으면 끝에 넣고 쪽은 기억으로
    }
    if (pp == null || dSib <= 0) return null; // 부모 쪽이거나 형제가 없는 루트
    final next = dNext >= dPrev; // 포인터가 다음 형제 쪽
    final slot = _sibSlot(m, n, pp.$1, next ? sib : opposite(sib), banned);
    final par = m.nodes[pp.$1];
    return (parent: pp.$1, index: next ? pp.$2 + 1 : pp.$2, mark: slot, child: false, near: n.id, before: !next, slot: slot, link: par == null ? null : edge(par.rect, _towards(par.rect, slot)), left: null);
  }

  /// 형제 자리 막대(맵 좌표): [side] 쪽 이웃 형제가 있으면 둘 사이 가운데 — 「A 뒤」와 「B 앞」은 같은 자리라 같은 곳에 그린다.
  /// 끝이면 토픽에서 한 칸. 이웃이 반대편 가지·딴 줄(자유 배치)이면 끝처럼
  Rect _sibSlot(MapLayout m, Placed n, String parent, Dir side, Set<String> banned) {
    final r = n.rect;
    final across = side == Dir.left || side == Dir.right;
    // 같은 쪽 형제만: 방사형에서 좌우를 기억하면 자식 목록에 반대편 가지가 끼어 있어도 화면 이웃을 찾는다
    final sibs = [for (final k in m.nodes[parent]?.children ?? const <String>[]) if (!banned.contains(k) && k != pendingId && !m.detached.contains(k) && m.nodes[k]?.left == n.left) k];
    final i = sibs.indexOf(n.id);
    Placed? nb;
    for (final j in [i - 1, i + 1]) {
      final q = i < 0 || j < 0 || j >= sibs.length ? null : m.nodes[sibs[j]];
      if (q == null) continue;
      final o = q.rect;
      final beyond = switch (side) { Dir.right => o.left >= r.right - 1, Dir.left => o.right <= r.left + 1, Dir.down => o.top >= r.bottom - 1, Dir.up => o.bottom <= r.top + 1 };
      final lined = across ? o.top < r.bottom && o.bottom > r.top : o.left < r.right && o.right > r.left;
      if (beyond && lined) nb = q;
    }
    final o = nb?.rect;
    final c = o == null
        ? _edge(r, side) + switch (side) { Dir.right => const Offset(8, 0), Dir.left => const Offset(-8, 0), Dir.down => const Offset(0, 6), Dir.up => const Offset(0, -6) }
        : across
        ? Offset((math.max(r.left, o.left) + math.min(r.right, o.right)) / 2, (r.center.dy + o.center.dy) / 2)
        : Offset((r.center.dx + o.center.dx) / 2, (math.max(r.top, o.top) + math.min(r.bottom, o.bottom)) / 2);
    return across ? Rect.fromCenter(center: c, width: 8, height: math.max(20, o == null ? r.height : math.min(r.height, o.height))) : Rect.fromCenter(center: c, width: 56, height: 8);
  }

  Dir _towards(Rect from, Rect to) {
    final d = to.center - from.center;
    return d.dx.abs() >= d.dy.abs() ? (d.dx >= 0 ? Dir.right : Dir.left) : (d.dy >= 0 ? Dir.down : Dir.up);
  }

  /// 화면(위젯) 좌표 → 맵 좌표(루트 가운데가 원점)
  Offset toMap(Offset local) => (local - _pan) / _scale;

  /// 화면(위젯) 좌표 아래 관계선 id — 이름 자리 둘레나 선에서 화면 8px 안(위에 그린 것부터). 접혀 숨은 끝의 선은 없음.
  /// labelOnly = 토픽 위: 토픽 위에 그려지는 이름 상자만(이름 없는 선·선 몸통은 토픽에 양보)
  /// bodyOnly = 끌기 시작: 양 끝(토픽과 이은 부분) 화면 18px 안은 빼고 몸통만
  String? relationAt(Offset local, {bool labelOnly = false, bool bodyOnly = false}) {
    final m = _layout;
    if (m == null) return null;
    final pt = toMap(local), tol = 8 / _scale; // 점선이 가늘어 화면 8px까지
    for (final r in _relsShown.reversed) {
      final a = m.nodes[r.from]?.rect, b = m.nodes[r.to]?.rect;
      if (a == null || b == null) continue;
      final g = relationGeom(a, b, r.bend);
      if (bodyOnly && ((pt - g.p0).distance < 18 / _scale || (pt - g.p3).distance < 18 / _scale)) continue;
      if ((!labelOnly || (r.label ?? '').isNotEmpty) && (g.label - pt).distance <= 14 / _scale) return r.id;
      if (labelOnly) continue;
      for (final metric in g.path.computeMetrics()) {
        for (var d = 0.0; d <= metric.length; d += 3) {
          if ((metric.getTangentForOffset(d)!.position - pt).distance <= tol) return r.id;
        }
      }
    }
    return null;
  }

  /// 관계선 이름 자리(화면 좌표). 그 선이 지금 보이지 않으면 null
  Offset? relationLabelAt(String id) {
    final m = _layout;
    final r = _relsShown.where((x) => x.id == id).firstOrNull;
    final a = r == null ? null : m?.nodes[r.from]?.rect, b = r == null ? null : m?.nodes[r.to]?.rect;
    if (a == null || b == null) return null;
    return relationGeom(a, b, r!.bend).label * _scale + _pan;
  }

  Rect _toScreen(Rect r) => Rect.fromLTWH(r.left * _scale + _pan.dx, r.top * _scale + _pan.dy, r.width * _scale, r.height * _scale);

  /// 화면 좌표 아래 요약 글자 상자의 id(토픽 요약 = 토픽 id, 형제 구간 요약 = 구간 id)
  String? summaryAt(Offset local) => _layout?.decos.where((d) => d.summary && _toScreen(d.rect).contains(local)).lastOrNull?.id;

  /// 요약 입력란 자리(화면 좌표, 맵 안으로 당김): 요약 상자가 있으면 그 가운데, 없으면 요약이 놓일 쪽의 묶음 옆.
  /// [tops] = 묶는 토픽들. 하나면 그 자식 전체(자식이 안 보이면 자신), [range]면 고른 형제들과 하위
  Rect? summaryFieldRect(String? decoId, List<String> tops, bool range, Size size) {
    final m = _layout;
    final first = m?.nodes[tops.first];
    if (m == null || first == null || _viewport.isEmpty) return null;
    Rect? base;
    void add(String id) {
      final p = m.nodes[id];
      if (p == null) return;
      base = base?.expandToInclude(p.rect) ?? p.rect;
      p.children.forEach(add);
    }

    (range ? tops : first.children).forEach(add);
    final b = _toScreen(base ?? first.rect);
    final box = switch (m.decos.where((d) => d.summary && d.id == decoId).firstOrNull) { final d? => _toScreen(d.rect), null => null };
    const gap = 24.0;
    final w = size.width, h = size.height;
    // 상자가 있으면 그 안쪽 끝에 맞춘다
    final at = switch ((m.up, m.down, first.left)) {
      (true, _, _) => Offset((box ?? b).center.dx - w / 2, box?.top ?? b.top - gap - h),
      (_, true, _) => Offset((box ?? b).center.dx - w / 2, box?.top ?? b.bottom + gap),
      (_, _, true) => Offset((box?.right ?? b.left - gap) - w, (box ?? b).center.dy - h / 2),
      _ => Offset(box?.left ?? b.right + gap, (box ?? b).center.dy - h / 2),
    };
    final r = intoView(at & size);
    final own = b.expandToInclude(_toScreen(first.rect));
    if (!r.overlaps(own.deflate(4))) return r;
    return intoView(Offset(r.left, own.bottom + 8) & size); // 좁은 화면: 묶은 토픽을 덮으면 그 아래로
  }

  /// 화면 좌표 칸을 맵 안으로 당긴다
  Rect intoView(Rect r) {
    const pad = 8.0;
    double into(double x, double len, double max) => x.clamp(pad, math.max(pad, max - len - pad));
    return Offset(into(r.left, r.width, _viewport.width), into(r.top, r.height, _viewport.height)) & r.size;
  }

  /// 관계선의 지금 옮긴 거리(끄는 중이면 그 값)
  Offset relationBendOf(String id) => _relsShown.where((x) => x.id == id).firstOrNull?.bend ?? Offset.zero;

  // 고른 관계선(굵은 실선 + 가운데 손잡이)
  String? _relSelId;
  void setRelationSelected(String? id) {
    if (_relSelId == id) return;
    _relSelId = id;
    _nodes.fire();
  }

  // 끄는 중인 관계선 몸통(그리기만 — 놓으면 명령으로 저장)
  final _relLive = <String, Offset>{};
  List<WhRelation> get _relsShown => _relLive.isEmpty ? _rels : [for (final r in _rels) _relLive.containsKey(r.id) ? WhRelation(r.id, r.from, r.to, r.label, _relLive[r.id]!) : r];

  void _dragRel(String id, Offset? bend) {
    if (bend == null) {
      if (_relLive.remove(id) == null) return;
    } else {
      _relLive[id] = bend;
    }
    _nodes.fire();
  }

  MapPointer hitTest(Offset local, int buttons) {
    final m = _layout;
    if (m == null) return MapPointer(buttons: buttons, position: local);
    final pt = (local - _pan) / _scale;
    // 위에 그린 것부터(떠 있는 토픽은 나중에 그려 위에 있다)
    // 노드마다 확장 버튼과 본문을 함께 본다(뒤 노드의 버튼이 위 노드 본문을 가로채지 않게)
    for (final p in m.nodes.values.toList().reversed) {
      final v = _views[p.id];
      if (v != null && v.expander && _expanderRect(v, p).contains(pt)) {
        return MapPointer(expander: p.id, buttons: buttons, position: local);
      }
      if (!p.rect.contains(pt)) continue;
      if (p.id == pendingId) break; // 임시 노드는 노드로 치지 않는다
      return MapPointer(nodeId: p.id, link: _linkAt(p, pt), check: _checkAt(p, pt), buttons: buttons, position: local);
    }
    return MapPointer(buttons: buttons, position: local);
  }

  /// 체크 상자(조금 넉넉히)를 맞혔으면 그 노드 id
  String? _checkAt(Placed p, Offset pt) {
    final v = _views[p.id];
    if (v == null || v.checked == null) return null;
    final o = p.rect.topLeft + Offset(v.padding.left + 1, v.padding.top + 1);
    final box = Rect.fromLTWH(o.dx, o.dy + (v.fontSize * lineHeight - v.checkSize) / 2, v.checkSize, v.checkSize).inflate(4);
    return box.contains(pt) ? p.id : null;
  }

  String? _linkAt(Placed p, Offset pt) {
    final v = _views[p.id];
    if (v == null || !v.runs.any((r) => r.href != null)) return null;
    final off = pt - p.rect.topLeft - Offset(v.padding.left + 1, v.padding.top + 1);
    final tp = _painter(v.span(), v.maxText);
    var start = v.checked == null ? 0 : 1;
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
  final void Function(MapPointer p, Offset global)? onContext; // 마우스 오른쪽 버튼(메뉴)
  final bool Function(String id)? dragAllowed; // 노드 끌어 옮기기를 시작해도 되는가
  final void Function(String id, DropAt at)? onDropNode;
  final void Function(Map<String, Offset> offsets)? onFreeMove; // 자유 배치 끌기를 놓음(노드별 새 오프셋 — 여러 노드를 함께 끌면 전부)
  final Set<String> Function(String id)? dragGroup; // 같이 옮길 노드(상자 선택 안이면 그 전부)
  final void Function(String id, Offset at)? onDetach; // 토픽을 빈 곳에 놓음 = 떼어서 그 자리(맵 좌표, 왼쪽 위)에 띄우기

  /// 마우스 왼쪽으로 빈 곳을 끌면 상자 선택(받을 수 없으면 화면 이동). ids = 상자와 겹친 노드, add = ⇧(기존 선택에 더함), done = 놓음
  final bool Function()? marqueeAllowed;
  final void Function(Set<String> ids, {required bool add, required bool done})? onMarquee;

  /// 떠 있는 토픽을 끌어 옮긴 뒤 새 위치(맵 좌표, 왼쪽 위)
  final void Function(String id, Offset at)? onFloatMoved;

  /// 관계선 몸통을 끌어 놓음(옮긴 거리, 맵 좌표) · 지금 끌 수 있는가
  final void Function(String id, Offset bend)? onRelationBend;
  final bool Function()? relationAllowed;

  /// 떠 있는 토픽 누르기·끌기를 지금 받을 수 있나(조합·편집·대화상자 중이면 시작부터 거부)
  final bool Function()? floatAllowed;
  const MapView(
      {super.key, required this.controller, this.onPointerDown, this.onPointerUp, this.onClick, this.onDoubleClick, this.onLongPress, this.onContext, this.dragAllowed, this.onDropNode, this.dragGroup, this.onDetach, this.marqueeAllowed, this.onMarquee, this.onFloatMoved, this.floatAllowed, this.onFreeMove, this.onRelationBend, this.relationAllowed});

  @override
  State<MapView> createState() => _MapViewState();
}

class _MapViewState extends State<MapView> with SingleTickerProviderStateMixin {
  late final _ticker = createTicker((t) => c._tick(t));
  String? _float; // 끄는 중인 떠 있는 토픽(그 자리 옮기기 — 부모 바꾸기 아님)
  int? _floatPointer; // 그 끌기를 쥔 포인터(다른 손가락은 무시)
  Offset? _floatFrom; // 끌기 전 자리

  // 자유 끌기: 누른 순간 정한다(⌥를 누르고 있으면 지금 끌기 — 중간에 ⌥를 떼거나 눌러도 바뀌지 않는다)
  String? _freeNode;
  int? _freePointer;
  Map<String, Offset> _freeFrom = const {}; // 함께 옮기는 노드 → 끌기 전 오프셋
  (DocSession, int)? _freeRev; // 시작 때 문서·rev — 놓을 때 바뀌었으면(실행 취소·문서 전환) 버린다

  void _cancelFree() {
    final id = _freeNode;
    final ids = _freeFrom.keys.toSet();
    _freeNode = null;
    _freePointer = null;
    _freeRev = null;
    _freeFrom = const {};
    if (id != null) c._dragFree(ids, null);
  }

  // 관계선 몸통 끌기
  String? _rel;
  int? _relPointer;
  Offset _relFrom = Offset.zero;
  (DocSession, int)? _relRev;

  // 끌기를 시작한 문서 그대로인가. 다른 기기의 접기만으로는 버리지 않는다(끄는 것이 접혀 숨었으면 버린다)
  static int _editRev(DocSession s) => s is WhSession ? s.editRev : s.rev;
  bool _sameDoc((DocSession, int)? at) => at != null && identical(at.$1, c._s) && _editRev(at.$1) == at.$2;
  bool _freeSame() => _sameDoc(_freeRev) && _freeFrom.keys.every(c.has);
  bool _relSame(String id) => _sameDoc(_relRev) && c.relationLabelAt(id) != null;

  void _cancelRel() {
    final id = _rel;
    _rel = null;
    _relPointer = null;
    _relRev = null;
    if (id != null) c._dragRel(id, null);
  }

  void _cancelFloat() {
    final id = _float;
    _float = null;
    _floatPointer = null;
    _floatFrom = null;
    _drag.value = null;
    if (id != null) c._dragFloat(id, null); // 제자리로
  }
  MapController get c => widget.controller;
  int? _panPointer;
  Offset? _downAt;
  MapPointer? _down;
  bool _moved = false;
  bool _relOver = false; // 이번 누름이 토픽 위를 지나는 고른 관계선 몸통
  ({String? id, String? exp, Duration t, Offset at})? _lastClick; // 확장 버튼 클릭과 빈 곳 클릭은 짝이 아니다
  final _touches = <int, Offset>{};
  double _pzScale = 1;
  // 노드 끌어 옮기기: 누른 노드(후보)와 그 포인터, 끄는 중이면 놓을 자리 표시
  String? _dragNode;
  Set<String> _dragIds = const {};
  Set<String> _dragIdsAtDrop = const {};
  bool _dragNear = false; // 이 끌기가 근접 붙이기를 쓰는가(시작 때 정함)
  Offset? _dragAt; // 마지막 끄는 자리(확대·이동이 바뀌면 다시 판정)
  Offset _grab = Offset.zero; // 끌기 시작 때 누른 점 ↔ 노드 왼쪽 위(화면) — 떼어 띄울 자리
  int? _dragPointer;
  final _drag = ValueNotifier<({Offset at, String title, DropAt? target})?>(null);
  // 마우스 오른쪽: 끌면 화면 이동, 움직이지 않고 떼면 메뉴(왼쪽 끌기는 상자 선택, 이동은 오른쪽)
  ({int pointer, Offset at, MapPointer p, Offset global})? _ctx;
  bool _ctxMoved = false;
  // 상자 선택
  int? _mqPointer;
  Offset? _mqStart;
  bool _mqAdd = false;
  final _mq = ValueNotifier<Rect?>(null);

  /// 빈 곳인가(노드·확장 버튼이 없다) — 자기 하위 위에 놓은 것은 떼어 띄우기가 아니다
  bool _emptyAt(Offset local) {
    final h = c.hitTest(local, 0);
    return h.nodeId == null && h.expander == null;
  }

  void _endDrag() {
    _dragNode = null;
    _dragIds = const {};
    _dragPointer = null;
    _drag.value = null;
  }
  Timer? _press;
  bool _longFired = false;

  int? _swallowUp; // Esc로 끌기를 취소한 그 포인터의 뗌은 무시

  bool _cancelDrag() {
    final dragging = (_dragNode != null && _drag.value != null) || (_float != null && _moved) || (_freeNode != null && _moved) || (_rel != null && _moved);
    if (!dragging) return false;
    _swallowUp = _dragPointer ?? _floatPointer ?? _freePointer ?? _relPointer;
    _cancelRel();
    _lastClick = null; // 취소 전 클릭과 다음 클릭이 더블클릭으로 짝지어지지 않게
    _endDrag();
    _cancelFloat();
    _cancelFree();
    _down = null;
    _panPointer = null;
    return true;
  }

  @override
  void initState() {
    super.initState();
    c.cancelDrag = _cancelDrag;
    c.cancelFree = () {
      _freeNode = null;
      _freePointer = null;
      _freeRev = null;
    };
    c.toGlobal = (o) {
      final b = context.findRenderObject();
      return b is RenderBox && b.hasSize ? b.localToGlobal(o) : o;
    };
    c._view.addListener(_maybeRecull);
    c._view.addListener(_redrop);
    c._attachTicker(_ticker);
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  /// 끄는 중 확대·화면 이동이 바뀌면 놓을 자리를 지금 화면 기준으로 다시
  void _redrop() {
    final d = _drag.value, at = _dragAt;
    if (_dragNode == null || d == null || at == null) return;
    final t = c.dropTarget(at, _dragIds, allowNear: _dragNear);
    _drag.value = (at: d.at, title: _dragTitle(t, at), target: t); // 꼬리(떠 있는 토픽으로)도 함께
  }

  /// 끄는 동안 따라다니는 이름. 빈 곳이면 놓았을 때 떼어서 띄운다(하나만 — 여러 개는 놓을 자리가 있어야)
  String _dragTitle(DropAt? t, Offset at) {
    final title = _dragIds.length > 1 ? '노드 ${_dragIds.length}개' : c._views[_dragNode]?.label ?? '';
    final tail = t == null && _dragIds.length == 1 && widget.onDetach != null && _emptyAt(at) ? ' — 떠 있는 토픽으로' : '';
    return '$title$tail';
  }

  void _fontsChanged() => c.fontsChanged();

  @override
  void didUpdateWidget(MapView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller._view.removeListener(_maybeRecull);
      old.controller._view.removeListener(_redrop);
      _ticker.stop();
      old.controller._attachTicker(null);
      c._view.addListener(_maybeRecull);
      c._view.addListener(_redrop);
      c._attachTicker(_ticker);
    }
  }

  @override
  void dispose() {
    _press?.cancel();
    _cancelFree();
    _drag.dispose();
    _mq.dispose();
    c._view.removeListener(_maybeRecull);
    c._view.removeListener(_redrop);
    _ticker.dispose();
    c._attachTicker(null);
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
        _lastClick = null;
        _endDrag(); // 두 손가락: 끌던 노드는 놓지 않는다
        _cancelFloat(); // 두 손가락(확대) — 끌던 토픽은 제자리로
        _cancelFree();
        _cancelRel();
        _panPointer = null;
        _press?.cancel();
        return;
      }
    }
    var p = c.hitTest(e.localPosition, e.buttons);
    // 고른 관계선의 몸통이 토픽 위를 지나면 그 자리 누름은 관계선 몫(끌면 모양 옮기기 — 토픽 끌기 대신). 뗄 때도 같은 빈 곳으로 본다
    _relOver = p.nodeId != null && c._relSelId != null && (e.buttons & kSecondaryMouseButton) == 0 && c.relationAt(e.localPosition, bodyOnly: true) == c._relSelId;
    if (_relOver) p = MapPointer(buttons: e.buttons, position: p.position);
    if (e.kind == PointerDeviceKind.mouse && (e.buttons & kSecondaryMouseButton) != 0 && widget.onContext != null) {
      _lastClick = null;
      _ctx = (pointer: e.pointer, at: e.localPosition, p: p, global: e.position); // 메뉴는 떼는 순간(끌었으면 화면 이동 — 떠 있는 토픽 위도 같다)
      _ctxMoved = false;
      return;
    }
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
    _endDrag();
    _float = null;
    final fid = p.nodeId;
    final group = fid == null ? const <String>{} : (widget.dragGroup?.call(fid) ?? {fid});
    if (primary && fid != null && p.check == null && c.isFloatRoot(fid) && group.length <= 1) { // 여러 노드를 함께 고른 끌기는 함께 옮기기
      // 떠 있는 토픽: 끌면 그 자리를 옮긴다(누르기만 하면 보통 토픽처럼 고르기). 받을 수 없는 상태면 시작하지 않는다
      if (widget.floatAllowed?.call() ?? true) {
        _float = fid;
        _floatPointer = e.pointer;
        _floatFrom = c.floatPosOf(fid);
      }
    } else if (primary &&
        p.nodeId != null &&
        p.nodeId != pendingId &&
        p.check == null &&
        c.freeActive &&
        !HardwareKeyboard.instance.isAltPressed &&
        !group.any(c.isFloatRoot) &&
        group.every((id) => widget.dragAllowed?.call(id) ?? false)) {
      // 자유 배치: 끌면 자리 옮기기(⌥를 누르고 끌면 부모 바꾸기). 여러 노드를 골랐으면 함께 같은 만큼(떠 있는 토픽이 섞이면 함께 옮기기 끌기로).
      // 루트·떠 있는 토픽은 dragAllowed·위 분기가 거른다
      _freeNode = p.nodeId;
      _freePointer = e.pointer;
      _freeFrom = {for (final id in c.freeMovable(group)) id: c.offsetOf(id) ?? Offset.zero};
      _freeRev = (c._s, _editRev(c._s));
    } else if (primary && p.nodeId != null && p.check == null && (widget.dragAllowed?.call(p.nodeId!) ?? false)) {
      _dragNode = p.nodeId;
      _dragIds = widget.dragGroup?.call(p.nodeId!) ?? {p.nodeId!};
      // 근접 붙이기는 누른 순간 정한다: 자유 배치 중이면 ⌥를 눌렀을 때만, 떠 있는 토픽이 섞인 끌기는 안 함
      _dragNear = (!c.freeActive || HardwareKeyboard.instance.isAltPressed) && !_dragIds.any(c.isFloatRoot);
      _grab = e.localPosition - (c.screenRectOf(p.nodeId!)?.topLeft ?? e.localPosition);
      _dragPointer = e.pointer;
    }
    // 관계선 몸통(양 끝 빼고): 끌면 곡선 모양 옮기기 — 상자 선택·화면 이동 대신(누르기만 하면 보통 클릭·더블클릭)
    _rel = null;
    if (allow && primary && p.nodeId == null && p.expander == null && widget.onRelationBend != null && (widget.relationAllowed?.call() ?? false)) {
      final rid = c.relationAt(e.localPosition, bodyOnly: true);
      if (rid != null) {
        _rel = rid;
        _relPointer = e.pointer;
        _relFrom = c.relationBendOf(rid);
        _relRev = (c._s, _editRev(c._s));
        _panPointer = null;
        return;
      }
    }
    // 빈 곳: 마우스 왼쪽은 상자 선택(받을 수 있으면), 터치는 화면 이동
    final marquee = allow && p.nodeId == null && p.expander == null && e.kind == PointerDeviceKind.mouse && primary && (widget.marqueeAllowed?.call() ?? false);
    if (marquee) {
      _mqPointer = e.pointer;
      _mqStart = e.localPosition;
      _mqAdd = HardwareKeyboard.instance.isShiftPressed;
    }
    _panPointer = allow && p.nodeId == null && primary && !marquee ? e.pointer : null;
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
    final fl = _float;
    if (fl != null && e.pointer == _floatPointer) {
      if (_moved && _floatFrom != null && _downAt != null) {
        c._dragFloat(fl, _floatFrom! + (e.localPosition - _downAt!) / c._scale);
        // 다른 토픽 위면 거기에 붙인다(놓을 자리 표시) — 빈 곳이면 자리만 옮김
        final t = c.dropTarget(e.localPosition, {fl});
        _drag.value = t == null ? null : (at: e.localPosition, title: '', target: t);
      }
      return;
    }
    final rl = _rel;
    if (rl != null && e.pointer == _relPointer) {
      if (!_relSame(rl)) {
        _cancelRel(); // 끄는 사이 문서가 바뀌었다(실행 취소·전환)
        return;
      }
      if (_moved && _downAt != null) c._dragRel(rl, _relFrom + (e.localPosition - _downAt!) / c._scale);
      return;
    }
    final fr = _freeNode;
    if (fr != null && e.pointer == _freePointer) {
      if (!c.freeActive || !_freeSame()) {
        _cancelFree(); // 끄는 사이 설정·구조·문서가 바뀌었다
        return;
      }
      final d = _downAt == null ? null : (e.localPosition - _downAt!) / c._scale;
      if (_moved && d != null) c._dragFree(_freeFrom.keys.toSet(), {for (final f in _freeFrom.entries) f.key: f.value + d});
      return;
    }
    final ctx = _ctx;
    if (ctx != null && e.pointer == ctx.pointer) {
      if ((e.localPosition - ctx.at).distance > 4) _ctxMoved = true;
      if (_ctxMoved) c.move(e.delta.dx, e.delta.dy);
      return;
    }
    final mq = _mqStart;
    if (mq != null && e.pointer == _mqPointer) {
      if ((e.localPosition - mq).distance > 4 || _mq.value != null) {
        final r = Rect.fromPoints(mq, e.localPosition);
        _mq.value = r;
        widget.onMarquee?.call(c.nodesIn(r), add: _mqAdd, done: false);
      }
      return;
    }
    final dn = _dragNode;
    if (dn != null && e.pointer == _dragPointer && _downAt != null && (e.localPosition - _downAt!).distance > 6) {
      _press?.cancel();
      final t = c.dropTarget(e.localPosition, _dragIds, allowNear: _dragNear);
      _dragAt = e.localPosition;
      _drag.value = (at: e.localPosition, title: _dragTitle(t, e.localPosition), target: t);
      return;
    }
    if (_panPointer == e.pointer) c.move(e.delta.dx, e.delta.dy);
  }

  void _onUp(PointerUpEvent e) {
    _touches.remove(e.pointer);
    _press?.cancel();
    if (e.pointer == _swallowUp) {
      _swallowUp = null;
      return; // Esc로 취소한 끌기
    }
    final ctx = _ctx;
    if (ctx != null && e.pointer == ctx.pointer) {
      _ctx = null;
      if (!_ctxMoved) widget.onContext?.call(ctx.p, ctx.global);
      return;
    }
    if (_mqStart != null && e.pointer == _mqPointer) {
      final r = _mq.value;
      _mqStart = null;
      _mqPointer = null;
      _mq.value = null;
      if (r != null) {
        _down = null;
        _panPointer = null;
        _lastClick = null;
        widget.onMarquee?.call(c.nodesIn(r), add: _mqAdd, done: true);
        return;
      }
    }
    final rl = _rel;
    if (rl != null && e.pointer == _relPointer) {
      final to = c._relLive[rl], same = _relSame(rl);
      _rel = null;
      _relPointer = null;
      _relRev = null;
      if (_moved && to != null) {
        _down = null;
        _panPointer = null;
        _lastClick = null;
        if (same) widget.onRelationBend?.call(rl, to); // 저장(명령) 뒤 다시 그리면 같은 모양
        c._dragRel(rl, null);
        return;
      }
      c._dragRel(rl, null); // 움직이지 않음: 보통 클릭(더블클릭 = 이름 고치기)으로
    }
    final fr = _freeNode;
    if (fr != null && e.pointer == _freePointer) {
      final to = {for (final id in _freeFrom.keys) id: ?c._freeDrag[id]};
      if (!_moved || to.isEmpty) {
        _cancelFree(); // 움직이지 않음: 누르기(클릭은 아래 onClick이 처리)
      } else {
        _down = null;
        _panPointer = null;
        _lastClick = null;
        final same = _freeSame();
        _freeNode = null;
        _freePointer = null;
        _freeRev = null;
        _freeFrom = const {};
        if (same) {
          widget.onFreeMove?.call(to); // 세션 명령 뒤 다시 그린다(미리보기는 그때 버림)
        }
        c._freeDrag.removeWhere((k, _) => to.containsKey(k));
        c._relayout();
        return;
      }
    }
    final dragging = _drag.value, dn = _dragNode;
    if (dn != null && e.pointer == _dragPointer) {
      _dragIdsAtDrop = _dragIds;
      _endDrag();
      if (dragging != null) {
        _down = null;
        _lastClick = null;
        final t = c.dropTarget(e.localPosition, _dragIdsAtDrop, allowNear: _dragNear); // 놓는 순간 지금 화면 기준으로 다시
        if (t == null && _dragIdsAtDrop.length == 1 && _emptyAt(e.localPosition)) {
          widget.onDetach?.call(dn, c.toMap(e.localPosition - _grab)); // 빈 곳에 놓기 = 떼어서 띄우기
          return;
        }
        if (t != null) {
          // 방사형: 주가지 옆(앞뒤)에 놓으면 그 주가지와 같은 쪽으로 — 표시한 자리와 실제 자리가 같게
          final side = c.structure != MapStructure.radial || !c._style.balance ? null : t.left ?? (t.child ? null : c._layout?.nodes[t.near]?.left); // 실제 배치의 쪽(범위·요약 보정 뒤). 방사형 기억만(왼쪽 트리 끌기가 오염시키지 않게)
          if (side != null) c._sides = {...c._sides, for (final id in _dragIdsAtDrop) id: side};
          widget.onDropNode?.call(dn, t);
        }
        return;
      }
    }
    final fl = _float;
    if (fl != null && e.pointer == _floatPointer) {
      _float = null;
      _floatPointer = null;
      _floatFrom = null;
      final to = c._floatDrag[fl];
      final attachTo = _drag.value?.target;
      _drag.value = null;
      if (_moved && to != null) {
        _down = null;
        _panPointer = null;
        _lastClick = null;
        c._floatDrag.remove(fl);
        if (attachTo != null) {
          final side = c.structure != MapStructure.radial || !c._style.balance ? null : attachTo.left ?? (attachTo.child ? null : c._layout?.nodes[attachTo.near]?.left); // 방사형: 표시한 주가지 쪽으로
          if (side != null) c._sides = {...c._sides, fl: side};
          widget.onDropNode?.call(fl, attachTo); // 그 토픽에 붙이기
          if (c._floatDrag.isEmpty) c._relayout();
          return;
        }
        widget.onFloatMoved?.call(fl, to);
        if (c._floatDrag.isEmpty) c._relayout(); // 명령이 거부돼도 제자리 그림으로
        return;
      }
      // 움직이지 않았으면 보통 클릭(고르기·더블클릭 편집)
    }
    final p = _down;
    _down = null;
    _panPointer = null;
    if (p == null) return;
    var up = c.hitTest(e.localPosition, p.buttons);
    if (_relOver) up = MapPointer(buttons: up.buttons, position: up.position);
    widget.onPointerUp?.call(up);
    if (_moved || _longFired) {
      _lastClick = null; // 끌기·길게 누르기 뒤 클릭은 더블클릭 짝이 아니다
      return;
    }
    final same = up.nodeId == p.nodeId && up.expander == p.expander;
    if (!same) {
      _lastClick = null;
      return;
    }
    widget.onClick?.call(up);
    if (up.check != null) {
      _lastClick = null; // 체크 상자를 연달아 눌러도 제목 편집(더블클릭)이 아니다
      return;
    }
    final last = _lastClick;
    // 같은 노드(빈 곳이면 가까운 자리)를 짧은 간격에 두 번
    if (last != null && (last.id == up.nodeId || _relOver) && last.exp == up.expander && e.timeStamp - last.t < kDoubleTapTimeout && (e.localPosition - last.at).distance < kDoubleTapSlop) {
      _lastClick = null;
      widget.onDoubleClick?.call(up);
    } else {
      _lastClick = (id: up.nodeId, exp: up.expander, t: e.timeStamp, at: e.localPosition);
    }
  }

  void _onCancel(PointerCancelEvent e) {
    _lastClick = null;
    if (e.pointer == _ctx?.pointer) _ctx = null;
    if (e.pointer == _mqPointer) {
      _mqStart = null;
      _mqPointer = null;
      if (_mq.value != null) widget.onMarquee?.call(const {}, add: true, done: true); // 취소: 시작 전 선택으로(더하기 0개)
      _mq.value = null;
    }
    if (e.pointer == _dragPointer) _endDrag();
    if (e.pointer == _floatPointer) _cancelFloat();
    if (e.pointer == _relPointer) _cancelRel();
    if (e.pointer == _freePointer) _cancelFree();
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
  Widget build(BuildContext context) => ValueListenableBuilder<int>(valueListenable: c.styleRev, builder: (context, _, _) => _build(context));

  Widget _build(BuildContext context) {
    c.reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // 테마·바탕을 바꾸면 색이 서서히(소개 페이지 --dur-mid)
    return TweenAnimationBuilder<MapColors>(
      tween: _ColorsTween(end: c.colorsFor(context)),
      duration: mapMotion && !c.reduceMotion ? motionStyle : Duration.zero,
      curve: Curves.easeOut,
      builder: (context, colors, _) => _layers(context, colors),
    );
  }

  Widget _layers(BuildContext context, MapColors colors) {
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
            ColoredBox(color: colors.bg), // 맵 바탕(설정의 테마·바탕 — 앱 바깥 바탕과 다를 수 있다)
            if (c._style.dots) RepaintBoundary(child: CustomPaint(painter: _DotsPainter(colors.line))),
            // 화면 읽기는 _SemLayer 한 곳에서만(노드·덮개 층이 같은 제목을 두 번 내지 않게)
            _Transformed(c: c, child: RepaintBoundary(child: ExcludeSemantics(child: _NodeLayer(c: c, colors: colors)))),
            _Transformed(c: c, child: ExcludeSemantics(child: _MarkLayer(c: c, colors: colors))),
            _Transformed(c: c, child: _SemLayer(c: c)),
            // 상자 선택 사각형
            IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: _mq,
                builder: (context, r, _) => r == null
                    ? const SizedBox.shrink()
                    : Stack(children: [
                        Positioned.fromRect(
                          rect: r,
                          child: DecoratedBox(
                            key: const ValueKey('marquee'),
                            decoration: BoxDecoration(color: colors.accent.withValues(alpha: 0.12), border: Border.all(color: colors.accent)),
                          ),
                        ),
                      ]),
              ),
            ),
            // 끌어 옮기기: 놓을 자리(가운데 = 자식 상자, 앞뒤 = 선)와 끄는 노드 이름표
            IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: _drag,
                builder: (context, d, _) => d == null
                    ? const SizedBox.shrink()
                    : Stack(children: [
                        Positioned.fill(child: CustomPaint(painter: _DropPainter(d.target?.mark, d.target?.child ?? false, c._scale, c._pan, colors, d.target?.slot, d.target?.link))),
                        if (d.title.isNotEmpty)
                        Positioned(
                          left: d.at.dx + 14,
                          top: d.at.dy + 10,
                          child: Container(
                            key: const ValueKey('drag-ghost'),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: colors.surface, border: Border.all(color: d.target == null ? colors.line : colors.accent), borderRadius: BorderRadius.circular(6)),
                            child: RichText(text: floatSpan(d.title, colors), maxLines: 1, textScaler: TextScaler.noScaling),
                          ),
                        ),
                      ]),
              ),
            ),
          ]),
        ),
      );
    });
  }
}

class _ColorsTween extends Tween<MapColors> {
  _ColorsTween({super.end});
  @override
  MapColors lerp(double t) => MapColors.lerp(begin!, end!, t);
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
      final m = c._drawn;
      if (m == null) return const SizedBox.shrink();
      final v = c._visible();
      c._built = _grow(v, v.width, v.height);
      final edgeColors = c._edgeColors(colors);
      final shape = mapMotion && !c.reduceMotion ? motionStyle : Duration.zero;
      final kids = <Widget>[
        if (m.cells.isNotEmpty) IgnorePointer(child: CustomPaint(size: c._box.size, painter: _CellPainter(m, c._box, colors))), // 칸 — 맨 아래, 입력은 통과(노드가 아니다)
        if (m.decos.isNotEmpty) CustomPaint(size: c._box.size, painter: _DecoPainter(m, c._box, colors, c._views)),
        CustomPaint(size: c._box.size, painter: _EdgePainter(m, c._box, colors.branch, edgeColors, c.connector, c._style.lineWidth.factor, prev: c._prevEdges, prevKind: c._moveKind, t: c._moveT, fx: c._fx,
            clipRoot: c._views[m.rootId]?.boxless ?? false, textOnly: {for (final v in c._views.values) if (v.boxless) v.id})),
      ];
      for (final d in m.decos) {
        final text = d.summary ? (d.text ?? c._views[d.id]?.deco.summary) : null;
        if (text == null || !c._built.overlaps(d.rect.inflate(30))) continue;
        kids.add(Positioned.fromRect(rect: layerRect(c, d.rect), child: IgnorePointer(child: SummaryBox(text: text, colors: colors))));
      }
      // 흐려지는 노드는 같은 불투명도끼리 한 층에 모은다 — 노드마다 Opacity 층을 만들면 웹에서 노드 수만큼 느려진다
      final faded = <int, List<Widget>>{};
      for (final p in m.nodes.values) {
        final ghost = !c._views.containsKey(p.id);
        final view = c._views[p.id] ?? c._ghostViews[p.id];
        if (view == null || !(c._built.overlaps(p.rect.inflate(30)))) continue;
        final fx = c._fx[p.id];
        final a = (fx?.a ?? 1).clamp(0.0, 1.0);
        if (a <= 0) continue;
        final into = a >= 1 ? kids : (faded[(a * 255).round()] ??= []);
        // 새로 생기면 부모에서 자라 나오고, 사라지면 줄어들며 흐려진다(크기는 적게 움직일 때만 — motion.dart motionScaleMax)
        Widget moved(Widget w) => fx == null || fx.s == 1 ? w : Transform.scale(scale: fx.s, child: w);
        into.add(Positioned.fromRect(key: ValueKey(p.id), rect: layerRect(c, p.rect), child: moved(NodeBox(view: view, colors: colors, motion: shape))));
        if (view.expander && !ghost) {
          into.add(Positioned.fromRect(key: ValueKey('x-${p.id}'), rect: layerRect(c, c._expanderRect(view, p)), child: moved(_Expander(folded: view.folded, colors: colors))));
        }
      }
      for (final MapEntry(key: a, value: group) in faded.entries) {
        kids.add(Positioned.fill(child: Opacity(opacity: a / 255, child: Stack(clipBehavior: Clip.none, children: group))));
      }
      // 관계선은 노드 위(이름이 노드에 가리지 않게) — 누르기는 통과
      if (c._rels.isNotEmpty) {
        kids.add(IgnorePointer(child: CustomPaint(size: c._box.size, painter: _RelPainter(m, c._box, c._relsShown, colors, c._style.relationColor ? edgeColors : const {}, c._relSelId))));
      }
      return Stack(clipBehavior: Clip.none, children: kids);
    },
  );
}

enum Mark { none, sel, range, linked }

/// 노드 상자(app.css #me .me-tpc). mark면 선택·범위·연동 표시(덮개 층에서만 쓴다)
class NodeBox extends StatelessWidget {
  final NodeView view;
  final MapColors colors;
  final Mark mark;
  final Duration motion; // 모양·색이 바뀌면 이만큼 서서히(노드 층만)
  const NodeBox({super.key, required this.view, required this.colors, this.mark = Mark.none, this.motion = Duration.zero});

  @override
  Widget build(BuildContext context) {
    final v = view;
    final c = colors;
    final root = v.kind == NodeKind.root;
    final marked = mark != Mark.none;
    final tinted = v.autoFill != null;
    final fill = v.fillOf(c)?.$1;
    final boxless = v.boxless && !v.pending;
    // 채우기는 선택·범위 표시 중에도 유지(표시는 바깥 링·아래 줄이 맡는다)
    final bg = boxless ? Colors.transparent : fill ?? (v.rootBox ? c.root : marked ? c.accentWeak : c.node);
    // 주가지 테두리는 mind-elixir가 가지 색을 인라인으로 준다(선택 클래스보다 우선)
    final border = v.pending
        ? c.accent
        : v.kind == NodeKind.main
        ? (tinted && fill != null ? fill : c.branch)
        : root
        ? (mark == Mark.sel ? c.accent : v.bare ? c.branch : c.root)
        : (marked ? c.accent : c.line);
    final radius = BorderRadius.circular(v.radius);
    final inset = switch (mark) {
      Mark.range => (c.accent, 2.0),
      Mark.linked => v.rootBox ? (c.accentWeak, 3.0) : (c.accent, 2.0),
      Mark.sel || Mark.none => null,
    };
    Widget content = Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: v.textWidth,
        child: Stack(children: [
          RichText(text: v.span(c), textScaler: TextScaler.noScaling),
          if (v.checked != null)
            Positioned(
              left: 0,
              top: (v.fontSize * lineHeight - v.checkSize) / 2,
              child: CheckBoxMark(checked: v.checked!, size: v.checkSize, color: v.badgeColor(c, c.muted), fill: c.accent, onFill: c.bg),
            ),
        ]),
      ),
      if (v.memo) _badge(_memoSpan(c, v), v),
      if (v.dates != null)
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: SizedBox(
            height: v.fontSize * lineHeight,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(color: v.badgeColor(c, c.muted).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(4)),
                child: RichText(text: _dateSpan(c, v), textScaler: TextScaler.noScaling),
              ),
            ),
          ),
        ),
      if (v.fold > 0)
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: SizedBox(
            height: v.fontSize * lineHeight,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(border: Border.all(color: v.badgeColor(c, c.controlLine)), borderRadius: BorderRadius.circular(99)),
                child: RichText(text: _foldSpan(c, v), textScaler: TextScaler.noScaling),
              ),
            ),
          ),
        ),
    ]);
    final th = v.thumb;
    if (th != null || v.note != null) {
      content = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        content,
        if (v.note != null) ...[
          const SizedBox(height: noteGap),
          SizedBox(width: v.noteWidth, child: RichText(text: v.noteSpan(c), textScaler: TextScaler.noScaling, maxLines: noteMaxLines, overflow: TextOverflow.ellipsis)),
        ],
        if (th != null) ...[
          const SizedBox(height: thumbGap),
          ThumbBox(thumb: th, colors: c),
        ],
      ]);
    }
    Widget box = AnimatedContainer(
      key: ValueKey(v.badgeColor(c, c.text).computeLuminance() > 0.5), // 글자 밝기가 뒤집히면 바탕도 바로 — 서서히 바꾸면 흰 바탕에 흰 글자가 잠깐 놓인다
      duration: motion,
      curve: Curves.easeOut,
      padding: v.padding,
      alignment: Alignment.topLeft,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: radius,
        border: v.pending
            ? null
            : Border.all(color: boxless ? Colors.transparent : fill != null && !marked && v.kind != NodeKind.main ? fill : border),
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
                borderRadius: BorderRadius.circular(v.radius + 4.5),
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
  style: TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 12, fontWeight: FontWeight.w400, color: c == null ? null : v.badgeColor(c, c.faint)),
);
TextSpan _dateSpan(MapColors? c, NodeView v) => TextSpan(
  text: v.dates,
  style: TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 11, fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()], color: c == null ? null : v.badgeColor(c, c.muted)),
);
TextSpan _foldSpan(MapColors? c, NodeView v) => TextSpan(
  text: '+${v.fold}',
  style: TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 11, fontWeight: FontWeight.w600, color: c == null ? null : v.badgeColor(c, c.muted)),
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
          final r = c.shownRectOf(id);
          final v = c._views[id];
          if (r == null || v == null) return;
          kids.add(Positioned.fromRect(rect: layerRect(c, r), child: NodeBox(key: ValueKey('mark-$id'), view: v, colors: colors, mark: mark)));
        }

        for (final id in c._rangeIds) {
          if (id != c._selId) put(id, Mark.range);
        }
        for (final (id, label, color) in c._peers) {
          final at = c.peerRect(id);
          if (at == null) continue;
          final (r, hidden) = at;
          final box = layerRect(c, r).inflate(5);
          kids.add(Positioned.fromRect(
            key: ValueKey('peer-$id-$label'),
            rect: box,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: hidden ? color.withValues(alpha: 0.45) : color, width: hidden ? 1.5 : 2.5),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ));
          kids.add(Positioned(
            key: ValueKey('peer-label-$id-$label'),
            left: box.left,
            top: box.top - 18,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
                child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
              ),
            ),
          ));
        }
        final sel = c._selId;
        if (sel != null) put(sel, c._linked ? Mark.linked : Mark.sel);
        return Stack(clipBehavior: Clip.none, children: kids);
      },
    ),
  );
}

/// 화면 읽기 층(treeitem 역할): 노드마다 제목 하나. 선택 노드만 단계(depth+1, 값)·선택·펼침(자식 있을 때),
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
              onTap: c.semTap == null ? null : () => c.semTap!(p.id), // 화면 읽기: 두 번 탭 = 그 토픽 고르기(떠 있는 토픽 포함)
              customSemanticsActions: c.semMenu == null ? null : {menuAction: () => c.semMenu!(p.id)}, // 화면 읽기 동작 「메뉴 열기」(떼기·붙이기 등)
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
  final MapColors colors;
  const _Expander({required this.folded, required this.colors});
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
      child: CustomPaint(painter: _ExpanderPainter(widget.folded, widget.colors.node, widget.colors.text)),
    ),
  );
}

class _ExpanderPainter extends CustomPainter {
  final bool plus;
  final Color fill, ink;
  _ExpanderPainter(this.plus, this.fill, this.ink);
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 1;
    canvas.drawCircle(c, r, Paint()..color = fill);
    canvas.drawCircle(c, r, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = ink);
    final p = Paint()..strokeWidth = 1.2..color = ink;
    canvas.drawLine(c - Offset(r * 0.5, 0), c + Offset(r * 0.5, 0), p);
    if (plus) canvas.drawLine(c - Offset(0, r * 0.5), c + Offset(0, r * 0.5), p);
  }

  @override
  bool shouldRepaint(_ExpanderPainter old) => old.plus != plus || old.fill != fill || old.ink != ink;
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

/// 배경 점(22px 격자, 반지름 1px). 화면 이동과 무관하게 고정(app.css #me .map-container)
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
  final Map<String, Color> colors; // 자식 노드 id → 그 노드로 가는 선의 가지 색(없으면 기본)
  final Connector kind;
  final double width; // 맵 설정 선 굵기 배율
  // 배치 전환 중: 옛 선 모양(같은 자리)과 그 연결선 종류, 진행 — 모양이 바뀌는 선은 옛 것을 흐리고 새 것을 진하게
  final MapLayout? prev;
  final Connector? prevKind;
  final double t;
  // 생기고 사라지는 노드의 불투명도·크기: 선도 노드와 같이 흐려지고, 줄어든 노드 크기에 붙는다
  final Map<String, ({double a, double s})> fx;
  final bool clipRoot; // 루트에 상자가 없다
  final Set<String> textOnly; // 상자가 없는 토픽(밑줄·없음)
  _EdgePainter(this.m, this.box, this.color, this.colors, this.kind, this.width, {this.prev, this.prevKind, this.t = 1, this.fx = const {}, this.clipRoot = false, this.textOnly = const {}});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(-box.left, -box.top);
    if (clipRoot) canvas.clipRect(m.nodes[m.rootId]!.rect, clipOp: ui.ClipOp.difference); // 루트 곡선은 루트 안에서 시작한다 — 가려 줄 상자가 없으면 글자를 지난다
    Paint pen(String childId, bool main, Connector kind, [double a = 1]) {
      final col = colors[childId] ?? color;
      return Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (main && kind != Connector.branch ? 3 : 2) * width // 가지는 메인에서 나가는 선도 같은 굵기
        ..color = a >= 1 ? col : col.withValues(alpha: col.a * a.clamp(0.0, 1.0));
    }

    final old = prev;
    final oldKind = prevKind ?? kind;
    final x = ((t - 0.25) * 2).clamp(0.0, 1.0); // 두 모양이 겹쳐 보이는 때는 가운데 절반만
    // 노드 그림(Transform.scale)과 같은 크기의 상자
    Placed seen(Placed p) {
      final s = fx[p.id]?.s ?? 1;
      if (s == 1) return p;
      final r = p.rect;
      return Placed(p.id, Rect.fromCenter(center: r.center, width: r.width * s, height: r.height * s), p.left, p.parent, p.children,
          flow: p.flow, sibDir: p.sibDir, route: p.route, indent: p.indent, free: p.free);
    }

    if (kind == Connector.brace && !m.spatial) {
      for (final (path, first) in bracePaths(m)) {
        canvas.drawPath(path, pen(first, m.nodes[m.nodes[first]!.parent]!.parent == null, kind));
      }
      return;
    }
    for (final c in m.nodes.values) {
      final pp = c.parent == null ? null : m.nodes[c.parent];
      final o = old?.nodes[c.id];
      final op = o?.parent == null ? null : old!.nodes[o!.parent];
      // 선 모양이 바뀌면(왼쪽 가지 → 오른쪽, 가로 → 세로, 부모 바꿈 등) 옛 모양을 흐리고 새 모양을 진하게. 새로 생긴 선은 그대로 뻗는다
      final fade = old != null && o != null && (oldKind != kind || oldKind == Connector.brace || !sameEdgeStyle(old, o, m, c));
      if (fade && op != null && !old.detached.contains(o.id)) {
        canvas.drawPath(edgePath(old, op, o, oldKind == Connector.brace ? Connector.elbow : oldKind, box.height), pen(c.id, op.parent == null, oldKind, 1 - x));
      }
      if (pp == null || m.detached.contains(c.id)) continue; // 떠 있는 토픽은 부모(루트)와 잇지 않는다
      final a = (fade ? x : 1.0) * (fx[c.id]?.a ?? 1);
      if (a <= 0) continue;
      canvas.drawPath(edgePath(m, seen(pp), seen(c), kind, box.height, textOnly: textOnly.contains(pp.id) || textOnly.contains(c.id)), pen(c.id, pp.parent == null, kind, a));
    }
  }

  @override
  bool shouldRepaint(_EdgePainter old) => old.m != m || old.prev != prev || old.t != t || old.fx != fx || old.color != color || old.box != box || !_sameColors(old.colors, colors) || old.kind != kind || old.width != width || old.clipRoot != clipRoot || !setEquals(old.textOnly, textOnly);
}

bool _sameColors(Map<String, Color> a, Map<String, Color> b) => a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

/// 무지개 가지 색 순서(회색 제외)
const rainbowColors = [DecoColor.red, DecoColor.orange, DecoColor.yellow, DecoColor.green, DecoColor.teal, DecoColor.blue, DecoColor.purple];

const thumbGap = 6.0;
const noteGap = 4.0;
const noteMaxLines = 6;

/// 맵 설정 「메모 모두 보기」의 글: 빈 줄을 빼고 줄마다 그림 = 「🖼 이름」, 링크 = 글자(아웃라인 notePreview는 첫 줄만). 빈 메모 = null
String? noteLines(String note) {
  final lines = [
    for (final raw in note.split('\n'))
      if (raw.trim().isNotEmpty)
        raw
            .trim()
            .replaceAllMapped(RegExp(r'!\[([^\]]*)\]\((?:[^()]|\([^()]*\))*\)'), (m) => '🖼 ${m[1]!.isEmpty ? '그림' : m[1]}') // 주소 안 괄호 한 겹까지
            .replaceAllMapped(RegExp(r'\[([^\]]+)\]\((?:[^()]|\([^()]*\))*\)'), (m) => m[1]!),
  ];
  return lines.isEmpty ? null : lines.join('\n');
}

/// 노드 썸네일(읽는 중·없음·권한 필요는 자리표시 글자)
class ThumbBox extends StatelessWidget {
  final NodeThumb thumb;
  final MapColors colors;
  const ThumbBox({super.key, required this.thumb, required this.colors});

  @override
  Widget build(BuildContext context) {
    final t = thumb;
    final img = t.image;
    if (t.state == ThumbState.ready && img != null) {
      return ClipRRect(borderRadius: BorderRadius.circular(4), child: RawImage(image: img, width: t.size.width, height: t.size.height, fit: BoxFit.contain));
    }
    final label = switch (t.state) {
      ThumbState.loading => '그림 읽는 중…',
      ThumbState.missing => '그림 없음',
      ThumbState.permission => '그림 폴더 연결 필요',
      ThumbState.error || ThumbState.ready => '그림을 읽을 수 없음',
    };
    return Container(
      width: t.size.width,
      height: t.size.height,
      alignment: Alignment.center,
      decoration: BoxDecoration(border: Border.all(color: colors.line), borderRadius: BorderRadius.circular(4)),
      child: Text(label, style: TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 12, color: colors.muted)),
    );
  }
}

const summaryPad = EdgeInsets.symmetric(horizontal: 10, vertical: 4);
const summaryBorder = 1.5;
// 경계 제목은 한 줄(넘치면 …)로 상자 안 위쪽 4px에 그린다 → 자리는 글자 한 줄 + 여백
final boundaryTitleH = (14 * lineHeight).ceilToDouble() + 4;

/// 관계선 이름: UI 글꼴(맵 설정 글꼴은 노드·메모·요약·경계 제목만 — 계획 권장 9)
TextSpan relationSpan(String text, MapColors? c) => TextSpan(
      text: text,
      style: TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 14, height: lineHeight, color: c?.text),
    );

TextSpan summarySpan(String text, MapColors? c) => TextSpan(
      text: text,
      style: TextStyle(fontFamily: mapFontFamily, fontFamilyFallback: mapFontFallback, fontSize: 14, height: lineHeight, color: c?.text),
    );

/// 요약 글자 상자(세션 노드가 아니다 — 선택·편집 대상 아님)
class SummaryBox extends StatelessWidget {
  final String text;
  final MapColors colors;
  const SummaryBox({super.key, required this.text, required this.colors});

  @override
  Widget build(BuildContext context) => Container(
        padding: summaryPad,
        decoration: BoxDecoration(color: colors.surface, border: Border.all(color: colors.text, width: summaryBorder), borderRadius: BorderRadius.circular(8)),
        child: RichText(text: summarySpan(text, colors), textScaler: TextScaler.noScaling),
      );
}

/// 꾸밈 장식: 경계 상자(점선, 옅은 바탕, 위 제목)와 요약 괄호. 연결선보다 아래 층
/// 칸 그리기(화면·썸네일 공용): 머리 칸은 surface2 바탕, 테두리는 선 색 1px(선 굵기 설정 무관)
void paintCells(Canvas canvas, List<(Rect, bool)> cells, MapColors c, [double stroke = 1]) {
  final edge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = stroke
    ..color = c.line;
  for (final (r, head) in cells) {
    if (head) canvas.drawRect(r, Paint()..color = c.surface2);
    canvas.drawRect(r, edge);
  }
}

class _CellPainter extends CustomPainter {
  final MapLayout m;
  final Rect box;
  final MapColors c;
  _CellPainter(this.m, this.box, this.c);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(-box.left, -box.top);
    paintCells(canvas, m.cells, c);
  }

  @override
  bool shouldRepaint(_CellPainter old) => old.m != m || old.box != box || old.c != c;
}

class _DecoPainter extends CustomPainter {
  final MapLayout m;
  final Rect box;
  final MapColors c;
  final Map<String, NodeView> views;
  _DecoPainter(this.m, this.box, this.c, this.views);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(-box.left, -box.top);
    // 큰 상자부터(바깥 경계가 안쪽을 덮지 않게)
    final bs = m.decos.where((d) => !d.summary).toList()..sort((a, b) => (b.rect.width * b.rect.height).compareTo(a.rect.width * a.rect.height));
    for (final d in bs) {
      final rr = RRect.fromRectAndRadius(d.rect, const Radius.circular(10));
      canvas.drawRRect(rr, Paint()..color = c.text.withValues(alpha: c.isDark ? 0.06 : 0.04));
      _dash(canvas, Path()..addRRect(rr), Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = c.controlLine);
      final title = d.text ?? views[d.id]?.deco.boundary;
      if (title != null && title.isNotEmpty) {
        // 한 줄(넘치면 …): 배치가 잡은 제목 자리 높이와 같게
        final tp = TextPainter(text: summarySpan(title, c), textDirection: TextDirection.ltr, textScaler: TextScaler.noScaling, maxLines: 1, ellipsis: '…')
          ..layout(maxWidth: math.max(0, d.rect.width - 20));
        tp.paint(canvas, Offset(d.rect.left + 10, d.rect.top + 4));
        tp.dispose();
      }
    }
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = c.text;
    for (final d in m.decos) {
      final b = d.bracket;
      if (b == null) continue;
      // 조직도는 가로 괄호(아래로·위로 뾰족), 나머지는 } 모양(왼쪽 가지는 반대)
      canvas.drawPath(bracketPath(b, d.down ? (d.up ? Tip.up : Tip.down) : (d.left ? Tip.left : Tip.right)), p);
    }
  }

  void _dash(Canvas canvas, Path path, Paint paint) {
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 9) {
        canvas.drawPath(metric.extractPath(d, math.min(d + 5, metric.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DecoPainter old) => old.m != m || old.box != box || old.c != c || old.views != views;
}

/// 관계선: 두 노드 가장자리를 잇는 점선 곡선 + 끝 화살표 + 가운데 이름
/// 관계선 모양(맵 좌표): 두 상자 사이 휜 곡선, 화살표 방향 점(c2), 이름 자리(곡선 가운데). 그리기·더블클릭 판정이 같은 값을 쓴다
/// [moved] = 사용자가 끌어 옮긴 곡선 가운데(기본 자리에서의 거리) — 두 조절점을 moved / 0.75씩 옮기면 가운데가 정확히 moved만큼 간다.
/// 양 끝은 옮긴 쪽(조절점)을 향해 상자 테두리에서 나간다
({Path path, Offset p0, Offset p3, Offset c2, Offset label}) relationGeom(Rect a, Rect b, [Offset moved = Offset.zero]) {
  final q0 = _RelPainter._edge(a, b.center), q3 = _RelPainter._edge(b, a.center);
  final mid = (q0 + q3) / 2;
  final n = Offset(-(q3 - q0).dy, (q3 - q0).dx);
  final bend = n / math.max(1, n.distance) * math.min(60, (q3 - q0).distance / 4);
  final shift = moved / 0.75;
  final k1 = q0 + (mid - q0) / 2 + bend + shift, k2 = q3 + (mid - q3) / 2 + bend + shift;
  final p0 = moved == Offset.zero ? q0 : _RelPainter._edge(a, k1), p3 = moved == Offset.zero ? q3 : _RelPainter._edge(b, k2);
  final c1 = k1, c2 = k2;
  final path = Path()
    ..moveTo(p0.dx, p0.dy)
    ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p3.dx, p3.dy);
  return (path: path, p0: p0, p3: p3, c2: c2, label: (p0 + p3) / 8 + (c1 + c2) * 3 / 8); // 3차 곡선 t=0.5
}

class _RelPainter extends CustomPainter {
  final MapLayout m;
  final Rect box;
  final List<WhRelation> rels;
  final MapColors c;
  final Map<String, Color> tint; // 맵 설정 「관계선 = 시작 토픽 색」: 시작 노드 유효 가지 색(없으면 강조색)
  final String? selected;
  _RelPainter(this.m, this.box, this.rels, this.c, this.tint, [this.selected]);

  // 사각형 가운데에서 to 쪽으로 나가는 선이 테두리와 만나는 점
  static Offset _edge(Rect r, Offset to) {
    final d = to - r.center;
    if (d == Offset.zero) return r.center;
    final sx = d.dx == 0 ? double.infinity : (r.width / 2) / d.dx.abs();
    final sy = d.dy == 0 ? double.infinity : (r.height / 2) / d.dy.abs();
    return r.center + d * math.min(sx, sy);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(-box.left, -box.top);
    final line = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5;
    for (final r in rels) {
      final col = tint[r.from] ?? c.accent;
      line.color = col;
      final a = m.nodes[r.from]?.rect, b = m.nodes[r.to]?.rect;
      if (a == null || b == null) continue; // 접혀 숨은 끝은 그리지 않는다
      final g = relationGeom(a, b, r.bend);
      final path = g.path, p3 = g.p3, c2 = g.c2;
      final sel = r.id == selected;
      if (sel) {
        // 고름: 옅은 띠 + 실선(토픽 선택 링처럼 눈에 띄게)
        canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = 8..strokeCap = StrokeCap.round..color = col.withValues(alpha: 0.22));
        canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = col);
      } else {
        for (final metric in path.computeMetrics()) {
          for (var d = 0.0; d < metric.length; d += 10) {
            canvas.drawPath(metric.extractPath(d, math.min(d + 6, metric.length)), line);
          }
        }
      }
      // 화살표: 끝 방향(c2 → p3)
      final dir = p3 - c2;
      final u = dir / math.max(1, dir.distance);
      final side = Offset(-u.dy, u.dx);
      canvas.drawPath(
          Path()
            ..moveTo(p3.dx, p3.dy)
            ..lineTo(p3.dx - u.dx * 9 + side.dx * 5, p3.dy - u.dy * 9 + side.dy * 5)
            ..lineTo(p3.dx - u.dx * 9 - side.dx * 5, p3.dy - u.dy * 9 - side.dy * 5)
            ..close(),
          Paint()..color = col);
      final label = r.label;
      if (label != null && label.isNotEmpty) {
        final at = g.label;
        final tp = TextPainter(text: relationSpan(label, c), textDirection: TextDirection.ltr, textScaler: TextScaler.noScaling, maxLines: 1, ellipsis: '…')
          ..layout(maxWidth: 200);
        final rr = Rect.fromCenter(center: at, width: tp.width + 10, height: tp.height + 4);
        canvas.drawRRect(RRect.fromRectAndRadius(rr, const Radius.circular(4)), Paint()..color = c.bg);
        tp.paint(canvas, rr.topLeft + const Offset(5, 2));
        tp.dispose();
        if (sel) canvas.drawRRect(RRect.fromRectAndRadius(rr.inflate(1.5), const Radius.circular(5)), Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = col);
      } else if (sel) {
        // 이름 없는 고른 선: 가운데 손잡이(끌어 모양 옮기기)
        canvas.drawCircle(g.label, 5, Paint()..color = c.bg);
        canvas.drawCircle(g.label, 5, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = col);
      }
    }
  }

  @override
  bool shouldRepaint(_RelPainter old) => old.m != m || old.box != box || old.rels != rels || old.c != c || old.selected != selected || !_sameColors(old.tint, tint);
}

Rect _grow(Rect r, double dx, double dy) => Rect.fromLTRB(r.left - dx, r.top - dy, r.right + dx, r.bottom + dy);

/// 할 일 체크 상자(맵·아웃라인 공용): 빈 상자 / 채운 상자 + ✓
class CheckBoxMark extends StatelessWidget {
  final bool checked;
  final double size;
  final Color color, fill, onFill;
  const CheckBoxMark({super.key, required this.checked, required this.size, required this.color, required this.fill, required this.onFill});

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _CheckPainter(checked, color, fill, onFill));
}

class _CheckPainter extends CustomPainter {
  final bool checked;
  final Color color, fill, onFill;
  _CheckPainter(this.checked, this.color, this.fill, this.onFill);

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.width * 0.22)).deflate(0.75);
    if (!checked) {
      canvas.drawRRect(r, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = color);
      return;
    }
    canvas.drawRRect(r, Paint()..color = fill);
    final w = size.width;
    final path = Path()
      ..moveTo(w * 0.24, w * 0.52)
      ..lineTo(w * 0.43, w * 0.70)
      ..lineTo(w * 0.77, w * 0.32);
    canvas.drawPath(path, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.13
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = onFill);
  }

  @override
  bool shouldRepaint(_CheckPainter o) => o.checked != checked || o.color != color || o.fill != fill || o.onFill != onFill;
}

/// 끌어 놓을 자리 표시(화면 좌표로 바꿔 그린다)
class _DropPainter extends CustomPainter {
  final Rect? mark; // 맵 좌표
  final bool child;
  final double scale;
  final Offset pan;
  final MapColors colors;
  final Rect? slot; // 근접 붙이기: 붙을 자리 막대(맵 좌표)
  final Offset? link; // 부모 쪽 시작점(맵 좌표)
  _DropPainter(this.mark, this.child, this.scale, this.pan, this.colors, [this.slot, this.link]);

  @override
  void paint(Canvas canvas, Size size) {
    Offset s(Offset p) => p * scale + pan;
    final sl = slot;
    if (sl != null) {
      // XMind식: 부모에서 막대까지 선 + 강조색 막대(화면 굵기 2)
      final r = Rect.fromPoints(s(sl.topLeft), s(sl.bottomRight));
      final l = link;
      if (l != null) {
        final a = s(l), b = r.center;
        canvas.drawLine(a, b, Paint()
          ..strokeWidth = 2
          ..color = colors.accent);
      }
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)), Paint()..color = colors.accent);
      return;
    }
    final m = mark;
    if (m == null) return;
    final r = Rect.fromLTWH(m.left * scale + pan.dx, m.top * scale + pan.dy, m.width * scale, m.height * scale);
    if (child) {
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(8)), Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = colors.accent);
    } else {
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(2)), Paint()..color = colors.accent);
    }
  }

  @override
  bool shouldRepaint(_DropPainter o) => o.mark != mark || o.child != child || o.scale != scale || o.pan != pan || o.slot != slot || o.link != link || o.colors != colors;
}
