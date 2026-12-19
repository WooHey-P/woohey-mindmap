// 앱 바탕(라이트·다크) 색 토큰. 맵·아웃라인 토큰(MapColors·MdPalette)과 같은 값에 상단 바·대화상자용(warn·danger·ok)을 더한다.
// 앱은 시스템 라이트·다크를 따른다(MaterialApp themeMode: system → Theme.brightness).
import 'package:material_ui/material_ui.dart';

import '../ui/fonts.dart';

class AppColors {
  final Color bg, surface, surface2, line, controlLine, text, muted, faint, accent, accentWeak, accentText;
  final Color warn, warnWeak, danger, dangerWeak, ok, focus;
  const AppColors({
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
    required this.accentText,
    required this.warn,
    required this.warnWeak,
    required this.danger,
    required this.dangerWeak,
    required this.ok,
    required this.focus,
  });

  // 소개 페이지(site/home.css)와 같은 체계: 남색 밤 바탕 + 남색 강조색 하나. 다크 = home.css 토큰 그대로(OKLCH → sRGB),
  // 라이트 = 같은 색상(264°)으로 밝힌 판. 대비는 test/palette_test.dart
  static const light = AppColors(
    bg: Color(0xfff2f5fb), surface: Color(0xfffcfdff), surface2: Color(0xffe7ebf3), line: Color(0xffd2d8e2), //
    controlLine: Color(0xff7d8699), text: Color(0xff0f1624), muted: Color(0xff3f4858), faint: Color(0xff525b6c),
    accent: Color(0xff2456d3), accentWeak: Color(0xffdae8ff), accentText: Color(0xfffcfdff),
    warn: Color(0xff9d5300), warnWeak: Color(0xfffcefdc), danger: Color(0xffb42318), dangerWeak: Color(0xfffde8e6),
    ok: Color(0xff1d7a43), focus: Color(0xff2456d3),
  );
  static const dark = AppColors(
    bg: Color(0xff060a13), surface: Color(0xff0d131e), surface2: Color(0xff161d2b), line: Color(0xff262e3d), //
    controlLine: Color(0xff626b7e), text: Color(0xfff0f2f6), muted: Color(0xffbec4d0), faint: Color(0xff9198a6),
    accent: Color(0xff6e9bfb), accentWeak: Color(0xff17274b), accentText: Color(0xff060a13),
    warn: Color(0xfff3ae58), warnWeak: Color(0xff33260f), danger: Color(0xffff8a7a), dangerWeak: Color(0xff3d1f1b),
    ok: Color(0xff6fd49a), focus: Color(0xff8db6ff),
  );

  static AppColors of(BuildContext context) => switch (Theme.of(context).brightness) {
        Brightness.light => light,
        Brightness.dark => dark,
      };
}

const monoFamily = 'Menlo';
const monoFallback = ['SF Mono', 'Consolas', 'Roboto Mono', 'monospace', ...monoKoFallback];

ThemeData appTheme(Brightness b) {
  final c = b == Brightness.dark ? AppColors.dark : AppColors.light;
  return ThemeData(
    brightness: b,
    fontFamily: uiFontFamily,
    fontFamilyFallback: uiFontFallback,
    scaffoldBackgroundColor: c.bg,
    colorScheme: ColorScheme.fromSeed(seedColor: c.accent, brightness: b, surface: c.surface, primary: c.accent, error: c.danger),
    // textTheme을 직접 주면 ThemeData.fontFamily가 적용되지 않는다 → 여기에도 동봉 글꼴(웹)
    textTheme: Typography.material2021().black.apply(bodyColor: c.text, displayColor: c.text, fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback),
    textSelectionTheme: TextSelectionThemeData(cursorColor: c.text, selectionColor: c.accentWeak),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 600)),
  );
}

/// 터치 휴대폰(짧은 변 600 미만): 아웃라인·메모가 맵을 덮는 전체 화면. 태블릿은 데스크톱처럼 오른쪽 패널.
/// MediaQuery에 의존하므로 화면 크기가 바뀌면 부르는 위젯이 다시 그려진다
bool phoneLayout(BuildContext context, {required bool touch}) => touch && MediaQuery.sizeOf(context).shortestSide < 600;
