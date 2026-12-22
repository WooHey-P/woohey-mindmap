import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:woohey_mindmap/app/dialogs.dart';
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

  testWidgets('로그인 대화상자: 좁은 화면·글자 2배에서도 버튼 문구가 넘치지 않는다', (t) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(2)),
        child: Scaffold(body: SignInDialog(providers: const [(id: 'apple', name: 'Apple'), (id: 'google', name: 'Google'), (id: 'kakao', name: '카카오')], note: '로그인이 취소됐거나 실패했습니다. 다시 시도하세요.')),
      ),
    ));
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('signin-kakao')), findsOneWidget); // 로고 없는 방식도 글자 버튼으로
  });
}
