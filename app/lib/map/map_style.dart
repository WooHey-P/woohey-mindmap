// 「맵」 설정: 파일 layout 맵의 값 → 화면 스타일.
// 고른 값은 늘 이름·불리언으로 저장하고, 없음·모르는 값은 기본으로 본다(옛 앱은 모르는 키를 보존한다).
import 'dart:ui' show Color;

import 'layout.dart' show MapStructure;
import 'deco.dart' show DecoColor;
import 'map_view.dart' show Hue, MapColors, rainbowColors;

/// 색 테마. auto = 시스템 라이트·다크(지금 색), 나머지는 시스템 밝기와 무관
enum MapTheme {
  auto('자동'),
  paper('종이'),
  night('밤'),
  ocean('바다'),
  forest('숲'),
  sunset('노을');

  final String label;
  const MapTheme(this.label);

  MapColors colors(MapColors system) => switch (this) {
        MapTheme.auto => system,
        MapTheme.paper => MapColors.light.copyWith(
            bg: const Color(0xfffbf8f1), node: const Color(0xffffffff), root: const Color(0xff3b3a36), rootText: const Color(0xffffffff), branch: const Color(0xff857b6b), line: const Color(0xffe2ddd2)),
        MapTheme.night => MapColors.dark.copyWith(
            bg: const Color(0xff0f1420), node: const Color(0xff1a2232), root: const Color(0xffdfe6f3), rootText: const Color(0xff0f1420), branch: const Color(0xff7d8aa3), line: const Color(0xff2a3447), text: const Color(0xffe7ecf5)),
        MapTheme.ocean => MapColors.light.copyWith(
            bg: const Color(0xffedf4fb), node: const Color(0xffffffff), root: const Color(0xff1d4e89), rootText: const Color(0xffffffff), branch: const Color(0xff4a78a6), line: const Color(0xffcfdeee)),
        MapTheme.forest => MapColors.light.copyWith(
            bg: const Color(0xffeff5ed), node: const Color(0xffffffff), root: const Color(0xff2f5d3a), rootText: const Color(0xffffffff), branch: const Color(0xff55805a), line: const Color(0xffd3e2d0)),
        MapTheme.sunset => MapColors.dark.copyWith(
            bg: const Color(0xff22161a), node: const Color(0xff33232a), root: const Color(0xffffd8b0), rootText: const Color(0xff22161a), branch: const Color(0xffc98a6c), line: const Color(0xff47323a), text: const Color(0xfff6e9e4)),
      };
}

/// 바탕만 바꾸기(theme = 테마 바탕). 밝기가 테마와 반대면 그 밝기의 기본 색 계열로 바꿔 글자 대비를 지킨다
enum MapBg {
  theme('테마', null, false),
  white('흰색', Color(0xffffffff), false),
  cream('크림', Color(0xfffaf6ec), false),
  gray('회색', Color(0xffe9eaec), false),
  navy('남색', Color(0xff141c2e), true),
  black('검정', Color(0xff0b0b0c), true);

  final String label;
  final Color? color;
  final bool dark;
  const MapBg(this.label, this.color, this.dark);
}

enum MapFont {
  sans('기본'),
  mono('고정폭');

  final String label;
  const MapFont(this.label);
}

enum LineWidth {
  thin('얇게', 0.6),
  normal('보통', 1),
  thick('굵게', 1.6);

  final String label;
  final double factor;
  const LineWidth(this.label, this.factor);
}

/// 토픽 채우기: 1단계는 가지 색으로 진하게, 2단계는 같은 색으로 연하게
enum TopicFill {
  none('없음'),
  main('1단계'),
  two('1·2단계');

  final String label;
  const TopicFill(this.label);
}

/// 준비된 가지 색 묶음. 파일의 palette 값은 이 이름이거나 직접 고른 색 「#rrggbb,#rrggbb」(최대 [paletteMax]개)
enum MapPalette {
  basic('기본', ''),
  pastel('파스텔', '#f7b2ad,#f9cfa2,#f5e6a3,#bfe3c0,#b0dfe5,#b9c9f5,#dcc3f0'),
  vivid('또렷', '#d13438,#c2500a,#8f6b00,#1f7a4d,#0b7285,#3556c9,#7d3cb5'),
  calm('차분', '#9c5652,#94683f,#7d7340,#557a59,#4c7778,#566c96,#795f8f');

  final String label, colors;
  const MapPalette(this.label, this.colors);
}

const paletteMax = 7;
final _hex = RegExp(r'^#[0-9a-fA-F]{6}$');

/// 「#rrggbb」 → 색. 형식이 틀리면 null
Color? parseHex(String s) => _hex.hasMatch(s) ? Color(0xff000000 | int.parse(s.substring(1), radix: 16)) : null;
String hexOf(Color c) => '#${(c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

/// 파일 값 → 쓸 수 있는 값(틀린 색은 버리고, 남은 것이 없으면 기본)
String _palette(Object? v) {
  if (v is! String) return MapPalette.basic.name;
  if (MapPalette.values.any((p) => p.name == v)) return v;
  final ok = v.split(',').where(_hex.hasMatch).take(paletteMax);
  return ok.isEmpty ? MapPalette.basic.name : ok.join(',').toLowerCase();
}

/// 가지 색 순서
List<Hue> paletteHues(String palette) {
  if (palette == MapPalette.basic.name) return [for (final d in rainbowColors) (deco: d, custom: null)];
  final colors = MapPalette.values.where((p) => p.name == palette).firstOrNull?.colors ?? palette;
  return [for (final h in colors.split(',')) (deco: null, custom: parseHex(h))];
}

/// 가지 색이 없는 토픽을 채울 때
const Hue grayHue = (deco: DecoColor.gray, custom: null);

/// 켜고 끄는 설정(키, 이름, 기본)
const mapToggles = [
  ('dots', '점 격자', true),
  ('rainbow', '무지개 가지', true),
  ('balance', '방사형 좌우 균형', true),
  ('compact', '촘촘하게', false),
  ('showNotes', '메모 모두 보기', false),
  ('floatColor', '떠 있는 토픽 색', false),
  ('relationColor', '관계선 = 시작 토픽 색', false),
  ('freeLayout', '자유 배치', false),
  ('overlap', '겹쳐 놓기 허용', false),
];

/// 자유 배치를 쓰는 구조(나무형 5종 + 트리 구조도)
const freeStructures = {MapStructure.right, MapStructure.left, MapStructure.radial, MapStructure.down, MapStructure.up, MapStructure.indent};

T _byName<T extends Enum>(List<T> values, Object? n, T fallback) => values.where((v) => v.name == n).firstOrNull ?? fallback;

class MapStyle {
  final MapTheme theme;
  final MapBg background;
  final MapFont font;
  final LineWidth lineWidth;
  final TopicFill topicFill;
  final String palette; // 유효 값(_palette를 거친 이름 또는 색 목록)
  final bool dots, rainbow, balance, compact, showNotes, floatColor, relationColor, freeLayout, overlap;
  const MapStyle({
    this.theme = MapTheme.auto,
    this.background = MapBg.theme,
    this.font = MapFont.sans,
    this.lineWidth = LineWidth.normal,
    this.topicFill = TopicFill.two,
    this.palette = 'basic',
    this.dots = true,
    this.rainbow = true,
    this.balance = true,
    this.compact = false,
    this.showNotes = false,
    this.floatColor = false,
    this.relationColor = false,
    this.freeLayout = false,
    this.overlap = false,
  });

  static MapStyle parse(Map<String, Object?> l) {
    bool flag(String k, bool d) => l[k] is bool ? l[k] as bool : d;
    return MapStyle(
      theme: _byName(MapTheme.values, l['theme'], MapTheme.auto),
      background: _byName(MapBg.values, l['background'], MapBg.theme),
      font: _byName(MapFont.values, l['font'], MapFont.sans),
      lineWidth: _byName(LineWidth.values, l['lineWidth'], LineWidth.normal),
      topicFill: _byName(TopicFill.values, l['topicFill'], TopicFill.two),
      palette: _palette(l['palette']),
      dots: flag('dots', true),
      rainbow: flag('rainbow', true),
      balance: flag('balance', true),
      compact: flag('compact', false),
      showNotes: flag('showNotes', false),
      floatColor: flag('floatColor', false),
      relationColor: flag('relationColor', false),
      freeLayout: flag('freeLayout', false),
      overlap: flag('overlap', false),
    );
  }

  /// 유효 값(저장 꼴 — enum 이름 또는 불리언). 맵 설정 키가 아니면 null
  Object? valueOf(String key) => switch (key) {
        'theme' => theme.name,
        'background' => background.name,
        'font' => font.name,
        'lineWidth' => lineWidth.name,
        'topicFill' => topicFill.name,
        'palette' => palette,
        _ => mapToggles.any((t) => t.$1 == key) ? flag(key) : null,
      };

  bool flag(String key) => switch (key) {
        'dots' => dots,
        'rainbow' => rainbow,
        'balance' => balance,
        'compact' => compact,
        'showNotes' => showNotes,
        'floatColor' => floatColor,
        'relationColor' => relationColor,
        'freeLayout' => freeLayout,
        'overlap' => overlap,
        _ => false,
      };

  /// 가지 색 순서(무지개 가지)
  List<Hue> get hues => paletteHues(palette);

  /// 간격 배율(촘촘하게)
  double get spacing => compact ? 0.6 : 1;

  /// 맵 색: 테마 → 바탕
  MapColors apply(MapColors system) {
    final c = theme.colors(system);
    final b = background.color;
    if (b == null) return c;
    final base = background.dark == c.isDark ? c : (background.dark ? MapColors.dark : MapColors.light);
    return base.copyWith(bg: b);
  }

  @override
  bool operator ==(Object other) =>
      other is MapStyle &&
      other.theme == theme &&
      other.background == background &&
      other.font == font &&
      other.lineWidth == lineWidth &&
      other.topicFill == topicFill &&
      other.palette == palette &&
      other.dots == dots &&
      other.rainbow == rainbow &&
      other.balance == balance &&
      other.compact == compact &&
      other.showNotes == showNotes &&
      other.floatColor == floatColor &&
      other.relationColor == relationColor &&
      other.freeLayout == freeLayout &&
      other.overlap == overlap;

  @override
  int get hashCode => Object.hash(theme, background, font, lineWidth, topicFill, palette, dots, rainbow, balance, compact, showNotes, floatColor, relationColor, freeLayout, overlap);
}
