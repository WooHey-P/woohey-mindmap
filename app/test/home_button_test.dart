// 홈 버튼: 편집 화면 상태 × 화면 크기마다 상단 바에서 홈으로 갈 수 있고, 입력을 묻지 않고 버리지 않는다
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:woohey_mindmap/app/controller.dart';

import 'app_harness.dart';
import 'cloud_app_test.dart' show addChild, mac, newMap, savedToCloud, settle, tapText;
import 'cloud_fake.dart';

final home = find.byKey(const ValueKey('btn-home'));

void main() {
  const views = [(Size(320, 640), true), (Size(390, 844), true), (Size(820, 1180), true), (Size(380, 800), false), (Size(458, 850), false), (Size(700, 800), false), (Size(1400, 900), false)];
  for (final (size, touch) in views) {
    testWidgets('클라우드를 끈 빌드 · ${size.width.toInt()}px · ${touch ? '터치' : '마우스'}: 홈이 화면 안에 있고 넘침 없음, 취소하면 그대로', (t) async {
      final e = await pumpApp(t, whmind: true, size: size, touch: touch);
      await newMap(t, '계획');
      expect(t.takeException(), isNull);
      expect(home.hitTestable(), findsOneWidget);
      await t.tap(home);
      await settle(t);
      expect(find.text('저장하지 않은 변경이 있습니다'), findsOneWidget);
      await tapText(t, '취소');
      expect(e.c.screen, Screen.editor);
      expect(e.c.s!.text, contains('계획'));
      await t.tap(home);
      await settle(t);
      await tapText(t, '변경 버리기…');
      await tapText(t, '버리기');
      expect(e.c.screen, Screen.welcome);
      expect(find.byKey(const ValueKey('welcome-new')), findsOneWidget);
      expect(t.takeException(), isNull);
      await close(t, e);
    }, variant: mac);
  }

  testWidgets('저장된 클라우드 맵: 묻지 않고 바로 홈', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    await savedToCloud(t, e, cloud);
    await t.tap(home);
    await settle(t);
    expect(e.c.screen, Screen.welcome);
    await close(t, e);
  }, variant: mac);

  testWidgets('제목 입력 중에 홈: 입력한 글자까지 저장할지 묻는다', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    await savedToCloud(t, e, cloud);
    await addChild(t, '하나');
    await press(t, LogicalKeyboardKey.f2);
    await type(t, '입력 중');
    await t.tap(home);
    await settle(t);
    expect(find.text('저장하지 않은 변경이 있습니다'), findsOneWidget);
    await tapText(t, '저장');
    expect(e.c.screen, Screen.welcome);
    expect(cloud.maps.values.single.bytes, isNotEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('좁은 마우스 창: 저장 상태가 보이고, 확대·축소·맞춤·도움말은 ⋯에', (t) async {
    final e = await pumpApp(t, whmind: true, size: const Size(458, 850));
    await newMap(t, '계획');
    final status = t.getRect(find.byKey(const ValueKey('status')));
    expect(status.right, lessThanOrEqualTo(t.getRect(find.byKey(const ValueKey('btn-deco'))).left));
    final before = e.c.view.scale;
    for (final (item, moved) in [('zoom-in', greaterThan(before)), ('zoom-out', closeTo(before, 0.001))]) {
      await t.tap(find.byKey(const ValueKey('btn-more')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('touch-more-fit')), findsOneWidget);
      expect(find.byKey(const ValueKey('touch-more-help')), findsOneWidget);
      await t.tap(find.byKey(ValueKey('touch-more-$item')));
      await t.pumpAndSettle();
      expect(e.c.view.scale, moved);
    }
    await close(t, e);
  }, variant: mac);
}
