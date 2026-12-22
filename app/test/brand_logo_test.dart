import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:woohey_mindmap/app/dialogs.dart';
import 'package:woohey_mindmap/app/theme.dart';
import 'package:woohey_mindmap/app/widgets.dart' show AppButton;
import 'package:woohey_mindmap/cloud/cloud_api.dart';
import 'package:woohey_mindmap/ui/brand_logo.dart';

void main() {
  test('svgPath: 상대·절대·S 반사·H·V·Z — Google G 조각은 48×48 안을 채운다', () {
    final sq = svgPath('M1 1h2v2H1z').getBounds();
    expect([sq.left, sq.top, sq.right, sq.bottom], [1, 1, 3, 3]);
    final s = svgPath('M0 0c0 10 10 10 10 0s10-10 10 0').getBounds();
    expect(s.left, 0);
    expect(s.right, 20);
    expect(s.bottom, 10); // 조절점 포함 경계: 첫 곡선 (0,10)(10,10)
    expect(s.top, -10); // S가 반사한 조절점 (10,-10)
    final g = svgPath('M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z').getBounds();
    expect(g.left, closeTo(2.56, 0.05));
    expect(g.bottom, closeTo(48, 0.01));
    expect(g.right, closeTo(39.89, 0.01));
  });

  const providers = [(id: 'apple', name: 'Apple'), (id: 'google', name: 'Google'), (id: 'kakao', name: '카카오')];
  Future<void> show(WidgetTester t, Size size, {double scale = 1, Brightness b = Brightness.light, ({String title, String body})? failure}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: appTheme(b),
      home: MediaQuery(data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)), child: Scaffold(body: SignInDialog(providers: providers, failure: failure))),
    ));
  }

  testWidgets('로그인 대화상자: 처음·실패 여섯 가지 × 라이트·다크 × 폭·글자 크기 — 넘치지 않고 방식 버튼·닫기·계정 안내가 다 있다', (t) async {
    final titles = <String>{};
    for (final name in ['first', null, expiredError, rateError, signInFailedError, popupBlockedError, networkError]) {
      final failure = name == 'first' ? null : signInFailure(name);
      if (failure != null) titles.add(failure.title);
      for (final b in Brightness.values) {
        for (final (size, scale) in const [(Size(320, 568), 1.0), (Size(320, 640), 2.0), (Size(640, 320), 1.0), (Size(1400, 900), 1.0), (Size(1400, 900), 2.0)]) {
          await show(t, size, scale: scale, b: b, failure: failure);
          final why = '$name $b $size $scale';
          expect(t.takeException(), isNull, reason: why);
          for (final p in providers) {
            final button = find.byKey(ValueKey('signin-${p.id}'));
            expect(button, findsOneWidget, reason: why); // 로고 없는 방식도 글자 버튼으로
            final text = find.descendant(of: button, matching: find.byType(RichText));
            expect(t.renderObject<RenderParagraph>(text).didExceedMaxLines, false, reason: why); // 문구가 잘리지 않고
            expect(find.descendant(of: button, matching: find.byType(FittedBox)), findsNothing, reason: why); // 큰 글자를 되돌려 줄이지 않고
            expect(t.getRect(button).height, greaterThanOrEqualTo(t.getRect(text).height), reason: why); // 버튼이 글자를 담는다
          }
          expect(find.byKey(const ValueKey('dlg-cancel')), findsOneWidget, reason: why);
          expect(find.textContaining('방식이 다르면 다른 계정입니다', findRichText: true), findsOneWidget, reason: why);
          expect(find.byKey(const ValueKey('signin-note')), failure == null ? findsNothing : findsOneWidget, reason: why);
          if (find.byKey(const ValueKey('signin-art')).evaluate().isNotEmpty) {
            expect(t.getRect(find.byKey(const ValueKey('signin-art'))).overlaps(t.getRect(find.byKey(const ValueKey('dlg-cancel')))), false, reason: why);
          }
          expect(find.byKey(const ValueKey('signin-art')), size.height >= 540 && scale == 1 ? findsOneWidget : findsNothing, reason: why);
        }
      }
    }
    expect(titles, hasLength(6)); // 실패마다 다른 안내
  });

  testWidgets('로그인 대화상자: 이름(닫기·방식), 시작 포커스는 첫 방식', (t) async {
    final sem = t.ensureSemantics();
    await show(t, const Size(400, 800));
    await t.pump();
    expect(find.bySemanticsLabel('닫기'), findsOneWidget);
    expect(find.bySemanticsLabel('Apple로 계속하기'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<AppButton>()!.key, const ValueKey('signin-apple'));
    sem.dispose();
  });
}
