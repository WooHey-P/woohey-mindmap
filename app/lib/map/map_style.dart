// 「맵」 설정: 파일 layout 맵의 값 → 화면 스타일.
// 고른 값은 늘 이름·불리언으로 저장하고, 없음·모르는 값은 기본으로 본다(옛 앱은 모르는 키를 보존한다).
import 'dart:ui' show Color;

import 'layout.dart' show MapStructure;
import 'map_view.dart' show MapColors;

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

/// 켜고 끄는 설정(키, 이름, 기본)
const mapToggles = [
  ('dots', '점 격자', true),
  ('rainbow', '무지개 가지', false),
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
  final bool dots, rainbow, balance, compact, showNotes, floatColor, relationColor, freeLayout, overlap;
  const MapStyle({
    this.theme = MapTheme.auto,
    this.background = MapBg.theme,
    this.font = MapFont.sans,
    this.lineWidth = LineWidth.normal,
    this.dots = true,
    this.rainbow = false,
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
      dots: flag('dots', true),
      rainbow: flag('rainbow', false),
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
  int get hashCode => Object.hash(theme, background, font, lineWidth, dots, rainbow, balance, compact, showNotes, floatColor, relationColor, freeLayout, overlap);
}
