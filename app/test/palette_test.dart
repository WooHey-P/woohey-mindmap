// 소개 페이지와 같은 남색 팔레트: 앱 바탕 글자·버튼·강조색 대비. 맵 색은 map_style_test(모든 테마 × 바탕)
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/app/theme.dart';

import 'deco_render_test.dart' show contrast;

void main() {
  test('라이트·다크: 글자 4.5:1, 주 버튼 글자, 강조색 링크·눌림 표시, 컨트롤 테두리 3:1', () {
    for (final c in [AppColors.light, AppColors.dark]) {
      final why = c == AppColors.dark ? 'dark' : 'light';
      for (final (fg, bg, min, what) in [
        (c.text, c.bg, 4.5, 'text/bg'),
        (c.muted, c.bg, 4.5, 'muted/bg'),
        (c.faint, c.bg, 4.5, 'faint/bg'),
        (c.faint, c.surface, 4.5, 'faint/surface'),
        (c.muted, c.surface2, 4.5, 'muted/surface2'),
        (c.accent, c.bg, 4.5, 'accent/bg'),
        (c.accent, c.accentWeak, 4.5, 'pressed flat button'),
        (c.accentText, c.accent, 4.5, 'accentText/accent'),
        (c.warn, c.bg, 4.5, 'warn/bg'),
        (c.danger, c.dangerWeak, 4.5, 'danger chip'),
        (c.danger, c.surface, 4.5, 'danger/surface'),
        (c.danger, c.bg, 4.5, 'danger/bg'),
        (c.warn, c.warnWeak, 4.5, 'warn card title'),
        (c.muted, c.warnWeak, 4.5, 'warn card text'),
        (c.warn, c.surface, 4.5, 'warn/surface'),
        (c.controlLine, c.surface, 3.0, 'control line'),
        (c.focus, c.bg, 3.0, 'focus ring'),
      ]) {
        expect(contrast(fg, bg), greaterThanOrEqualTo(min), reason: '$why $what ${contrast(fg, bg)}');
      }
    }
  });
}
