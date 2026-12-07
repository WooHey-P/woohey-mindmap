// 첫 화면 「손상됐을 수 있는 파일의 원본 사본」: 목록 · 키보드(Tab·↑↓·Enter) · 원본 사본 다른 이름으로 저장 ·
// 버리기…. 메모리 파일·저장소(FakeAccess·FakeStore)만 — 실제 사용자 파일 없음.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/store.dart' show unnamedGuardName;

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

String? get focused => FocusManager.instance.primaryFocus?.debugLabel;

void main() {
  final raw = [0xef, 0xbb, 0xbf, ...utf('# 원래\r\n- 가\n'), 0xff];

  FakeStore twoGuards() => FakeStore()
    ..addGuard('old', 'old.md', '/Users/me/old.md', DateTime(2026, 12, 1, 9, 5).millisecondsSinceEpoch, utf('# 예전\n'))
    ..addGuard('new', 'a.md', 'content://p/document/a.md', DateTime(2026, 12, 3, 15, 4).millisecondsSinceEpoch, raw);

  testWidgets('목록: 최근 보관부터, 이름·경로(Android URI는 숨김)·시각, Tab으로 들어가 ↑↓는 같은 열, 버리기…는 취소가 시작 포커스', (t) async {
    final e = await pumpApp(t, st: twoGuards());
    expect(e.c.screen, Screen.welcome);
    expect(find.text('손상됐을 수 있는 파일의 원본 사본'), findsOneWidget);
    expect(find.text('저장하다 실패한 파일의 저장 전 내용입니다. 앱이 자동으로 지우지 않습니다.'), findsOneWidget);
    expect(find.text('a.md'), findsOneWidget);
    expect(find.text('old.md'), findsOneWidget);
    expect(find.text('/Users/me/old.md'), findsOneWidget);
    expect(find.textContaining('content://'), findsNothing);
    expect(find.text('12. 3. 오후 03:04 보관'), findsOneWidget);
    expect(find.text('원본 사본 다른 이름으로 저장'), findsNWidgets(2));
    expect(find.text('버리기…'), findsNWidgets(2));
    // 최근 보관(new)이 위
    expect(t.getTopLeft(find.text('a.md')).dy, lessThan(t.getTopLeft(find.text('old.md')).dy));

    await press(t, LogicalKeyboardKey.tab); // 파일 열기
    await press(t, LogicalKeyboardKey.tab); // 첫 행 [원본 사본 다른 이름으로 저장]
    expect(focused, 'guard-save-new');
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(focused, 'guard-save-old');
    await press(t, LogicalKeyboardKey.arrowDown); // 끝에서 처음으로
    expect(focused, 'guard-save-new');
    await press(t, LogicalKeyboardKey.tab);
    expect(focused, 'guard-discard-new');
    await press(t, LogicalKeyboardKey.arrowUp);
    expect(focused, 'guard-discard-old');

    // 버리기… → 취소(시작 포커스)에서 Enter = 그대로
    await press(t, LogicalKeyboardKey.enter);
    expect(find.text('원본 사본을 버릴까요?'), findsOneWidget);
    expect(find.text('「old.md」의 저장 전 내용 사본입니다. 버리면 되돌릴 수 없습니다. 파일은 바뀌지 않습니다.'), findsOneWidget);
    await press(t, LogicalKeyboardKey.enter);
    expect(find.text('원본 사본을 버릴까요?'), findsNothing);
    expect(e.st.guards.keys, containsAll(['old', 'new']));
    expect(focused, 'guard-discard-old');

    // 다시 → 「원본 사본 버리기」로 옮겨 Enter = 지움, 행이 사라지고 포커스는 새 맵
    await press(t, LogicalKeyboardKey.enter);
    await press(t, LogicalKeyboardKey.tab);
    await press(t, LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(e.st.guards.keys, ['new']);
    expect(find.text('old.md'), findsNothing);
    expect(find.text('a.md'), findsOneWidget);
    expect(focusIn(const ValueKey('welcome-new')), true);
    await close(t, e);
  }, variant: mac);

  testWidgets('원본 사본 다른 이름으로 저장: 폴더 → 이름(기본 「<이름> (원본 사본).md」) → 보관한 바이트 그대로, 사본은 남는다', (t) async {
    final e = await pumpApp(t, st: twoGuards());
    await press(t, LogicalKeyboardKey.tab);
    await press(t, LogicalKeyboardKey.tab);
    expect(focused, 'guard-save-new');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.fa.dirPicks, 1);
    expect(find.text('저장할 파일 이름'), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const ValueKey('dlg-name'))).controller!.text, 'a (원본 사본).md');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(e.fa.get('a (원본 사본).md'), raw);
    expect(find.text('「a (원본 사본).md」에 원본 사본을 저장했습니다.'), findsOneWidget);
    expect(e.st.guards.keys, containsAll(['old', 'new']));
    expect(find.text('손상됐을 수 있는 파일의 원본 사본'), findsOneWidget);
    expect(e.c.screen, Screen.welcome);
    await close(t, e);
  }, variant: mac);

  testWidgets('휴대폰 폭(320)에서도 넘치지 않는다(버튼은 줄을 바꾼다)', (t) async {
    final e = await pumpApp(t, st: twoGuards());
    t.view.physicalSize = const Size(320, 800);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('원본 사본 다른 이름으로 저장'), findsNWidgets(2));
    await close(t, e);
  }, variant: mac);

  testWidgets('이름 없는 사본: 경로 없이 이름·보관 시각, 같은 버튼 — 보관한 바이트 그대로 저장, 확인 뒤 버리기', (t) async {
    final e = await pumpApp(t, st: FakeStore()..addGuard('u', unnamedGuardName, '', DateTime(2026, 12, 2, 10, 7).millisecondsSinceEpoch, raw));
    final row = find.byKey(const ValueKey('guard-u'));
    expect(find.descendant(of: row, matching: find.text('이름 없는 사본')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('12. 2. 오전 10:07 보관')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.byType(Text)), findsNWidgets(4)); // 이름·시각·버튼 둘(경로 줄 없음)
    await t.tap(find.text('원본 사본 다른 이름으로 저장'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byKey(const ValueKey('dlg-name'))).controller!.text, '이름 없는 사본 (원본 사본).md');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(e.fa.get('이름 없는 사본 (원본 사본).md'), raw);
    expect(e.st.guards.keys, ['u']);
    await t.tap(find.text('버리기…'));
    await t.pumpAndSettle();
    expect(find.text('「이름 없는 사본」의 저장 전 내용 사본입니다. 버리면 되돌릴 수 없습니다. 파일은 바뀌지 않습니다.'), findsOneWidget);
    await t.tap(find.text('원본 사본 버리기'));
    await t.pumpAndSettle();
    expect(e.st.guards, isEmpty);
    expect(find.text('손상됐을 수 있는 파일의 원본 사본'), findsNothing);
    await close(t, e);
  }, variant: mac);

  testWidgets('사본이 없으면(웹 등) 구역이 없다', (t) async {
    final e = await pumpApp(t);
    expect(find.text('손상됐을 수 있는 파일의 원본 사본'), findsNothing);
    await close(t, e);
  }, variant: mac);
}
