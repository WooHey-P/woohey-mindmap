// 맵 설정: 파싱 기본값·대비(모든 테마 × 바탕)
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/map/map_style.dart';
import 'package:woohey_mindmap/map/map_view.dart' show MapColors;

import 'deco_render_test.dart' show contrast;

void main() {
  test('없음·모르는 값 = 기본, 고른 값은 이름·불리언', () {
    expect(MapStyle.parse(const {}), const MapStyle());
    expect(MapStyle.parse(const {'theme': 'x', 'dots': 'yes', 'lineWidth': 3}), const MapStyle());
    final s = MapStyle.parse(const {'theme': 'ocean', 'background': 'navy', 'font': 'mono', 'lineWidth': 'thick', 'dots': false, 'rainbow': true, 'balance': false, 'compact': true});
    expect([s.theme, s.background, s.font, s.lineWidth, s.dots, s.rainbow, s.balance, s.compact], [MapTheme.ocean, MapBg.navy, MapFont.mono, LineWidth.thick, false, true, false, true]);
    expect(s.spacing, 0.6);
  });

  test('모든 테마 × 바탕 × 시스템 밝기: 글자 4.5:1(노드·루트), 선 3:1(바탕)', () {
    for (final sys in [MapColors.light, MapColors.dark]) {
      for (final t in MapTheme.values) {
        for (final b in MapBg.values) {
          final c = MapStyle(theme: t, background: b).apply(sys);
          final why = '${sys.isDark} $t $b';
          expect(contrast(c.text, c.node), greaterThanOrEqualTo(4.5), reason: '$why text/node');
          expect(contrast(c.rootText, c.root), greaterThanOrEqualTo(4.5), reason: '$why root');
          expect(contrast(c.branch, c.bg), greaterThanOrEqualTo(3), reason: '$why branch/bg');
          expect(contrast(c.text, c.bg), greaterThanOrEqualTo(4.5), reason: '$why text/bg');
        }
      }
    }
    expect(MapStyle.parse(const {}).apply(MapColors.dark), same(MapColors.dark)); // 자동 = 지금 색 그대로
  });
}
