// 터치 화면 배치: 휴대폰(짧은 변 < 600)은 아웃라인·메모 전체 화면 + 닫기(⌘\·적용 규칙), 태블릿은 오른쪽 패널.
// 좁은 폭·큰 글자에서도 힌트 바·도구줄이 넘치지 않는다. 메모리 파일만.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/app/dialogs.dart' show HelpDialog;
import 'package:woohey_mindmap/app/hints.dart';
import 'package:woohey_mindmap/map/map_view.dart';
import 'package:woohey_mindmap/note/note_panel.dart';
import 'package:woohey_mindmap/outline/outline_view.dart';

import 'app_harness.dart';
import 'touch_harness.dart';

final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  testWidgets('휴대폰: 아웃라인 전체 화면 → 「닫고 맵으로」 = ⌘\\(커서 노드 선택), 메모 전체 화면 → 적용하고 닫기', (t) async {
    final e = await openTouch(t, size: phone);
    final c = e.c;
    expect(find.byKey(const ValueKey('touch-bar')), findsOneWidget);
    await tapNode(t, e, '둘');
    await t.ensureVisible(find.byKey(const ValueKey('btn-outline'))); // 휴대폰 상단 바는 가로로 민다
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('btn-outline')));
    await t.pumpAndSettle();
    expect(c.outlineOpen, true);
    expect(t.getSize(find.byType(OutlinePanel)).width, phone.width); // 맵을 덮는다
    expect(t.getSize(find.byType(OutlinePanel)).height, t.getSize(find.byType(MapView)).height);
    expect(find.byKey(const ValueKey('touch-bar')), findsNothing);
    // 아웃라인 커서를 「넷」 줄로 옮기고 닫으면 맵에서 그 노드 선택
    c.outline.focus(c.s!.text.indexOf('넷'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('outline-close')));
    await t.pumpAndSettle();
    expect(c.outlineOpen, false);
    expect(c.s!.selectedNode.title, '넷');
    expect(find.byKey(const ValueKey('touch-bar')), findsOneWidget);
    // 메모
    await tapKey(t, 'touch-note');
    expect(c.note.open, true);
    expect(t.getSize(find.byType(NotePanelView)).width, phone.width);
    await t.enterText(find.descendant(of: find.byType(NotePanelView), matching: find.byType(TextField)), '메모 글');
    await t.tap(find.text('적용하고 닫기'));
    await t.pumpAndSettle();
    expect(c.note.open, false);
    expect(e.text, contains('- 넷\n\n  메모 글'));
    expect(find.byKey(const ValueKey('touch-bar')), findsOneWidget);
    await close(t, e);
  }, variant: ios);

  testWidgets('휴대폰: 전체 화면 아웃라인을 열면 포커스는 아웃라인, 가려진 맵은 키·포커스를 받지 않고 닫으면 맵으로', (t) async {
    final e = await openTouch(t, size: phone);
    final c = e.c;
    await tapNode(t, e, '둘');
    final outlineButton = find.byKey(const ValueKey('btn-outline'));
    await t.ensureVisible(outlineButton);
    await t.pumpAndSettle();
    await t.tap(outlineButton);
    await t.pumpAndSettle();
    expect(c.outlineOpen, isTrue);
    expect(c.outline.hasFocus, isTrue);
    expect(c.router.mapFocus.hasFocus, isFalse);
    // 아웃라인 Esc 등이 맵 포커스를 요청해도 가려진 맵은 받지 않는다 → 맵 Delete가 노드를 지울 수 없다
    c.focusMap();
    await t.pumpAndSettle();
    expect(c.router.mapFocus.hasFocus, isFalse);
    expect(c.edit.focusNode.hasFocus, isFalse);
    expect(e.text, touchFixture);
    // 닫으면 맵으로(선택 노드 armed) → 키가 다시 맵에
    await t.tap(find.byKey(const ValueKey('outline-close')));
    await t.pumpAndSettle();
    expect(c.outlineOpen, isFalse);
    expect(c.router.mapFocus.hasFocus, isTrue);
    await press(t, LogicalKeyboardKey.delete);
    expect(e.text, '# 메모\n\n- 하나\n- 넷\n');
    await close(t, e);
  }, variant: ios);

  // 회귀: 가려진 맵에 포커스만 시도하고 아무 일도 안 하던 Esc·F6
  testWidgets('휴대폰 전체 화면 아웃라인: 외장 키보드 Esc·F6 = 「닫고 맵으로」(커서 노드 선택), 힌트도 같은 문구', (t) async {
    final e = await openTouch(t, size: phone);
    final c = e.c;
    await tapNode(t, e, '둘');
    for (final (key, line) in [(LogicalKeyboardKey.escape, '넷'), (LogicalKeyboardKey.f6, '하나')]) {
      await openOutline(t);
      expect(c.outline.hasFocus, isTrue);
      expect(c.hint.items(apple: true), contains(('Esc', '닫고 맵으로')));
      expect(c.hint.items(apple: true), isNot(contains(('Esc', '맵으로'))));
      c.outline.focus(c.s!.text.indexOf(line));
      await t.pumpAndSettle();
      await press(t, key);
      expect(c.outlineOpen, isFalse);
      expect(c.router.mapFocus.hasFocus, isTrue);
      expect(c.s!.selectedNode.title, line);
      expect(find.byKey(const ValueKey('touch-bar')), findsOneWidget);
    }
    await press(t, LogicalKeyboardKey.delete); // 키가 다시 맵에
    expect(e.text, '# 메모\n\n- 둘\n  - 셋\n- 넷\n');
    await close(t, e);
  }, variant: ios);

  testWidgets('휴대폰: 맵에서 연 메모를 아웃라인을 켠 뒤 Esc로 닫으면 드러난 아웃라인에 포커스(맵은 가려져 있다)', (t) async {
    final e = await openTouch(t, size: phone);
    final c = e.c;
    await tapNode(t, e, '둘');
    await tapKey(t, 'touch-note');
    expect(c.note.hasFocus, isTrue);
    await openOutline(t);
    expect(c.note.hasFocus, isTrue);
    expect(c.outlineOpen, isTrue);
    expect(c.hint.items(apple: true), contains(('Esc', '적용하고 아웃라인으로')));
    await press(t, LogicalKeyboardKey.escape);
    expect(c.note.open, isFalse);
    expect(c.outlineOpen, isTrue);
    expect(c.outline.hasFocus, isTrue);
    await press(t, LogicalKeyboardKey.escape); // 그 아웃라인에서 Esc = 닫고 맵으로
    expect(c.outlineOpen, isFalse);
    expect(c.router.mapFocus.hasFocus, isTrue);
    await close(t, e);
  }, variant: ios);

  testWidgets('태블릿: 아웃라인 Esc는 맵으로(패널은 열린 채), 힌트 「맵으로」', (t) async {
    final e = await openTouch(t, size: tablet);
    final c = e.c;
    await openOutline(t);
    c.outline.focus(0);
    await t.pumpAndSettle();
    expect(c.hint.items(apple: true), contains(('Esc', '맵으로')));
    await press(t, LogicalKeyboardKey.escape);
    expect(c.outlineOpen, isTrue);
    expect(c.outline.hasFocus, isFalse);
    expect(c.router.mapFocus.hasFocus, isTrue);
    await close(t, e);
  }, variant: ios);

  testWidgets('태블릿: 오른쪽 패널(맵 옆), 도구줄 그대로, 닫기 버튼 없음', (t) async {
    final e = await openTouch(t, size: tablet);
    await t.tap(find.byKey(const ValueKey('btn-outline')));
    await t.pumpAndSettle();
    expect(e.c.outlineOpen, true);
    final w = t.getSize(find.byType(OutlinePanel)).width;
    expect(w < tablet.width / 2, true);
    expect(t.getTopLeft(find.byType(OutlinePanel)).dx > t.getTopLeft(find.byType(MapView)).dx, true);
    expect(find.byKey(const ValueKey('outline-close')), findsNothing);
    expect(find.byKey(const ValueKey('touch-bar')), findsOneWidget);
    await close(t, e);
  }, variant: ios);

  testWidgets('360px · 글자 크기 2배: 힌트 바·도구줄 넘침 없음, 「⌘/ 모든 단축키」 남음', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final e = await openTouch(t, size: const Size(360, 740), hint: true); // 휴대폰은 기본 끔 — 켠 사람 기준
    expect(t.takeException(), isNull);
    expect(find.byType(HintBar), findsOneWidget);
    expect(find.text(' 모든 단축키'), findsOneWidget);
    await tapNode(t, e, '둘');
    await tapKey(t, 'touch-edit');
    expect(t.takeException(), isNull);
    // 도구줄은 가로로 밀어 끝 버튼까지 닿는다
    await tapKey(t, 'touch-cancel');
    await t.dragUntilVisible(find.byKey(const ValueKey('touch-redo')), find.byKey(const ValueKey('touch-bar')), const Offset(-200, 0));
    expect(t.takeException(), isNull);
    await close(t, e);
  }, variant: ios);

  // 휴대폰(전체 화면 아웃라인)은 Esc·F6가 「닫고 맵으로」. 데스크톱은 기본 문구
  for (final (size, touch, what) in const [(Size(844, 390), true, '닫고 맵으로'), (Size(1400, 900), false, '맵으로 (패널은 열린 채)')]) {
    testWidgets('도움말 대화상자: ${size.width.toInt()}×${size.height.toInt()}${touch ? ' 터치' : ''} 화면의 아웃라인 Esc · F6 = $what', (t) async {
      final e = await openTouch(t, size: size, touch: touch);
      e.c.help();
      await t.pumpAndSettle();
      expect(find.descendant(of: find.byType(HelpDialog), matching: find.text(what)), findsOneWidget);
      await press(t, LogicalKeyboardKey.escape);
      await close(t, e);
    }, variant: TargetPlatformVariant.only(touch ? TargetPlatform.iOS : TargetPlatform.macOS));
  }

  // 회귀: 도움말을 연 채 태블릿 → 휴대폰으로 줄면 닫은 뒤 포커스가 가려진 맵에 남아 F6가 안 듣던 결함, 문구도 열 때 값으로 남던 것
  testWidgets('도움말을 연 채 1024×768 → 568×768: 문구가 휴대폰으로 바뀌고, 닫으면 아웃라인에 포커스·F6 = 닫고 맵으로', (t) async {
    final e = await openTouch(t);
    final c = e.c;
    await openOutline(t);
    c.focusMap();
    await t.pumpAndSettle();
    c.help();
    await t.pumpAndSettle();
    Finder text(String s) => find.descendant(of: find.byType(HelpDialog), matching: find.text(s));
    expect(text('맵으로 (패널은 열린 채)'), findsOneWidget);
    t.view.physicalSize = const Size(568, 768);
    await t.pumpAndSettle();
    expect(text('닫고 맵으로'), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(c.outline.hasFocus, isTrue);
    await press(t, LogicalKeyboardKey.f6);
    expect(c.outlineOpen, isFalse);
    expect(c.router.mapFocus.hasFocus, isTrue);
    await close(t, e);
  }, variant: ios);

  // 키 열(Wrap)이 폭 제한 없이 한 줄로 그려져 넘치던 결함: 좁은 화면·Ctrl 키 표에서도 넘침 없이 줄바꿈
  for (final (size, touch, platform) in const [
    (Size(390, 844), true, TargetPlatform.iOS),
    (Size(1400, 900), false, TargetPlatform.windows),
    (Size(1024, 768), true, TargetPlatform.android),
  ]) {
    testWidgets('도움말 대화상자 넘침 없음: ${size.width.toInt()}×${size.height.toInt()} ${platform.name}', (t) async {
      final e = await openTouch(t, size: size, touch: touch);
      e.c.help();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await press(t, LogicalKeyboardKey.escape);
      await close(t, e);
    }, variant: TargetPlatformVariant.only(platform));
  }

  // 터치 휴대폰은 힌트 바 기본 끔. 고른 값이 저장돼 있으면 그 값. 태블릿·데스크톱은 기본 켬
  testWidgets('힌트 바 기본값: 휴대폰 끔 → 도움말 설정으로 켜면 저장, 저장한 값을 따른다 · 태블릿 켬', (t) async {
    var e = await openTouch(t, size: phone);
    expect(find.byType(HintBar), findsNothing);
    e.c.setHintPref(true);
    await t.pumpAndSettle();
    expect(find.byType(HintBar), findsOneWidget);
    expect(e.platform.hint, isTrue);
    await close(t, e);
    e = await openTouch(t, size: phone, hint: true);
    expect(find.byType(HintBar), findsOneWidget);
    await close(t, e);
    e = await openTouch(t);
    expect(find.byType(HintBar), findsOneWidget);
    await close(t, e);
    e = await openTouch(t, size: const Size(1400, 900), touch: false); // 데스크톱
    expect(find.byType(HintBar), findsOneWidget);
    await close(t, e);
  }, variant: ios);

  // 휴대폰 상단 바 = 파일·이름·저장 상태·아웃라인·⋯. 레이아웃·맞춤·도움말은 ⋯ 메뉴, 줌 버튼·키 표기 없음
  testWidgets('휴대폰 상단 바: 아웃라인·⋯가 첫 화면 안, 레이아웃·맞춤·도움말은 ⋯ 메뉴', (t) async {
    final e = await openTouch(t, size: phone);
    for (final k in ['btn-layout', 'btn-zoom-in', 'btn-zoom-out', 'btn-fit', 'btn-help']) {
      expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
    }
    for (final k in ['btn-file', 'btn-outline', 'btn-more']) {
      expect(t.getRect(find.byKey(ValueKey(k))).right <= phone.width, isTrue, reason: k);
    }
    expect(find.descendant(of: find.byKey(const ValueKey('btn-outline')), matching: find.textContaining('⌘')), findsNothing);
    bool sheet() => find.byKey(const ValueKey('touch-more-layout')).evaluate().isNotEmpty;
    final before = e.c.layoutName;
    await tapKey(t, 'btn-more');
    expect(sheet(), isTrue);
    await tapKey(t, 'touch-more-layout');
    expect(sheet(), isFalse);
    expect(e.c.layoutName, isNot(before));
    await tapKey(t, 'btn-more');
    await tapKey(t, 'touch-more-fit');
    expect(sheet(), isFalse);
    await tapKey(t, 'btn-more');
    await tapKey(t, 'touch-more-help');
    expect(find.byType(HelpDialog), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    await tapKey(t, 'btn-more');
    await t.tapAt(const Offset(195, 200)); // 바깥 탭 = 닫기만
    await t.pumpAndSettle();
    expect(sheet(), isFalse);
    expect(e.c.layoutName, isNot(before));
    await close(t, e);
  }, variant: ios);

  // ⋯ 메뉴는 다른 대화상자처럼 모달 — 열린 동안 제목 편집·아웃라인 키가 닿지 않고 Esc로 닫힌다
  testWidgets('⋯ 메뉴는 모달: 제목 편집 중·아웃라인에서 열어도 Enter는 메뉴 항목, Esc는 닫기만, 원문 불변', (t) async {
    final e = await openTouch(t, size: phone);
    final c = e.c;
    final orig = e.text;
    bool sheet() => find.byKey(const ValueKey('touch-more-layout')).evaluate().isNotEmpty;
    await tapNode(t, e, '둘');
    await tapKey(t, 'touch-edit');
    expect(c.edit.editing, isTrue);
    await tapKey(t, 'btn-more');
    await press(t, LogicalKeyboardKey.escape);
    expect(sheet(), isFalse);
    expect(c.edit.editing, isTrue); // 편집은 그대로 이어진다
    final layout = c.layoutName;
    await tapKey(t, 'btn-more');
    await press(t, LogicalKeyboardKey.enter); // 첫 항목(레이아웃)
    expect(sheet(), isFalse);
    expect(c.layoutName, isNot(layout));
    expect(c.edit.editing, isTrue);
    expect(e.text, orig);
    await tapKey(t, 'touch-cancel');
    await openOutline(t);
    expect(c.outline.hasFocus, isTrue);
    await tapKey(t, 'btn-more');
    await press(t, LogicalKeyboardKey.escape);
    expect(sheet(), isFalse);
    expect(c.outline.hasFocus, isTrue);
    await tapKey(t, 'btn-more');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.text, orig);
    expect(c.outline.hasFocus, isTrue);
    await close(t, e);
  }, variant: ios);

  // 휴대폰 ⇧Tab → 상단 바 마지막 버튼(⋯), 화면 읽기로 누를 수 있다
  testWidgets('휴대폰 맵 ⇧Tab → ⋯(상단 바 마지막), Enter로 열고 Esc면 ⋯로 복귀 · 화면 읽기 탭 동작', (t) async {
    final sem = t.ensureSemantics();
    final e = await openTouch(t, size: phone);
    expect(t.getSemantics(find.byKey(const ValueKey('btn-more'))), isSemantics(label: '더 보기', isButton: true, hasTapAction: true));
    await tapNode(t, e, '둘');
    await press(t, LogicalKeyboardKey.tab, shift: true);
    expect(FocusManager.instance.primaryFocus, e.c.helpButton);
    await press(t, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('touch-more-layout')), findsOneWidget);
    expect(find.bySemanticsLabel('닫기'), findsOneWidget); // 바깥 영역은 메뉴 이름과 합쳐지지 않은 따로 「닫기」
    await press(t, LogicalKeyboardKey.escape);
    expect(FocusManager.instance.primaryFocus, e.c.helpButton);
    await close(t, e);
    sem.dispose();
  }, variant: ios);

  // 회귀: ⋯에서 연 도움말을 닫으면 ⋯를 열기 전 포커스로(⋯ 복귀가 반영되기 전에 도움말이 포커스를 기억하던 결함)
  testWidgets('⋯ → 도움말 → Esc: 키로 열면 ⋯로, 파일 버튼에서 손으로 열면 파일 버튼으로 돌아간다', (t) async {
    final e = await openTouch(t, size: phone);
    await tapNode(t, e, '둘');
    await press(t, LogicalKeyboardKey.tab, shift: true);
    await press(t, LogicalKeyboardKey.enter);
    await press(t, LogicalKeyboardKey.tab);
    await press(t, LogicalKeyboardKey.tab);
    await press(t, LogicalKeyboardKey.enter);
    expect(find.byType(HelpDialog), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    expect(FocusManager.instance.primaryFocus, e.c.helpButton);
    e.c.fileButton.requestFocus();
    await t.pumpAndSettle();
    await tapKey(t, 'btn-more');
    await tapKey(t, 'touch-more-help');
    expect(find.byType(HelpDialog), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    expect(FocusManager.instance.primaryFocus, e.c.fileButton);
    // 회귀: 고른 직후 프레임 사이에 누른 키가 뒤 화면(맵)에 닿지 않는다
    final orig = e.text;
    await tapNode(t, e, '둘');
    await tapKey(t, 'btn-more');
    await t.tap(find.byKey(const ValueKey('touch-more-help')));
    await t.sendKeyEvent(LogicalKeyboardKey.delete); // 프레임을 그리기 전
    await t.pumpAndSettle();
    expect(e.text, orig);
    expect(find.byType(HelpDialog), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    await close(t, e);
  }, variant: ios);

  // 회귀: ⋯ → 도움말로 넘어가는 첫 프레임 동안 제목 입력이 포커스를 되찾아 Enter·Esc를 받던 결함
  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.escape]) {
    testWidgets('제목 편집 중 ⋯ → 도움말: 도움말이 뜨기 전 ${key.keyLabel}도 초안을 확정·취소하지 않는다', (t) async {
      final e = await openTouch(t, size: phone);
      final c = e.c;
      final orig = e.text;
      await tapNode(t, e, '둘');
      await tapKey(t, 'touch-edit');
      await type(t, '둘 추가');
      await tapKey(t, 'btn-more');
      await t.tap(find.byKey(const ValueKey('touch-more-help')));
      await t.sendKeyEvent(key); // 프레임을 그리기 전
      await t.pumpAndSettle();
      expect(find.byType(HelpDialog), findsOneWidget);
      expect(e.text, orig);
      await press(t, LogicalKeyboardKey.escape);
      expect(c.edit.editing, isTrue);
      expect(c.edit.controller.text, '둘 추가');
      await close(t, e);
    }, variant: ios);
  }

  // 저장값 없이 휴대폰에서 연 도움말 — 크기가 바뀌면 설정 표시도 실제 힌트 바를 따른다
  testWidgets('저장값 없이 휴대폰에서 도움말을 연 채 태블릿 크기로: 힌트 설정 표시 = 실제 힌트 바', (t) async {
    final e = await openTouch(t, size: phone);
    e.c.help();
    await t.pumpAndSettle();
    Finder state(String s) => find.descendant(of: find.byKey(const ValueKey('help-hint')), matching: find.text(s));
    expect(state('꺼짐'), findsOneWidget);
    t.view.physicalSize = tablet;
    await t.pumpAndSettle();
    expect(find.byType(HintBar), findsOneWidget);
    expect(state('켜짐'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('help-hint')));
    await t.pumpAndSettle();
    await tapKey(t, 'help-hint'); // 끄면 저장
    expect(e.platform.hint, isFalse);
    expect(find.byType(HintBar), findsNothing);
    await press(t, LogicalKeyboardKey.escape);
    await close(t, e);
  }, variant: ios);

  testWidgets('휴대폰 상단 바: 320×568에서도 넘침 없이 아웃라인·⋯가 화면 안', (t) async {
    final e = await openTouch(t, size: const Size(320, 568));
    expect(t.takeException(), isNull);
    for (final k in ['btn-outline', 'btn-more']) {
      expect(t.getRect(find.byKey(ValueKey(k))).right <= 320, isTrue, reason: k);
    }
    await close(t, e);
  }, variant: ios);

  testWidgets('태블릿 상단 바는 그대로(⋯ 없음)', (t) async {
    final e = await openTouch(t);
    for (final k in ['btn-layout', 'btn-zoom-in', 'btn-fit', 'btn-help']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(find.byKey(const ValueKey('btn-more')), findsNothing);
    await close(t, e);
  }, variant: ios);
}
