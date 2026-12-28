// 길게 누르기 메뉴: 부모 삽입(⌘Enter, 범위째)·접기(⌥.)·복사·잘라내기·붙여넣기(⌘C·⌘X·⌘V)·범위 선택(⇧클릭).
// 같은 앱에서 키 경로와 결과를 비교한다. 메모리 파일·메모리 클립보드만.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' show RangeSel;
import 'package:woohey_mindmap/map/edit_session.dart';
import 'package:woohey_mindmap/map/map_view.dart';

import 'app_harness.dart';
import 'touch_harness.dart';

const linkFixture = '# 메모\n\n- [홈](https://example.com/) 과 [메일](mailto:me@example.com)\n- [하나](https://one.example/)\n- [나쁜](javascript:alert(1))\n- 없음\n';

final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
final android = TargetPlatformVariant.only(TargetPlatform.android);

/// 메뉴 바깥(화면 위 구석) — 가운데는 긴 메뉴가 덮는다
Future<void> tapOutsideMenu(WidgetTester t) async {
  await t.tapAt(const Offset(4, 4));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('길게 누르기 → 메뉴, 바깥 탭으로 닫힘. 부모 삽입 = ⌘Enter', (t) async {
    final e = await openTouch(t);
    final orig = e.text;
    await longPressNode(t, e, '둘');
    expect(e.c.touchMenuOpen, true);
    expect(e.c.s!.selectedNode.title, '둘');
    await tapOutsideMenu(t);
    expect(e.c.touchMenuOpen, false);
    expect(e.c.edit.editing, false); // 길게 누르기를 뗀 것은 두 번 탭(편집)이 아니다
    await longPressNode(t, e, '둘');
    await tapKey(t, 'touch-menu-parent');
    expect(e.c.edit.mode, EditMode.pending);
    await type(t, '묶음');
    await tapKey(t, 'touch-commit');
    final a = e.text;
    expect(a, '# 메모\n\n- 하나\n- 묶음\n  - 둘\n    - 셋\n- 넷\n');
    await tapKey(t, 'touch-undo');
    expect(e.text, orig);
    await tapNode(t, e, '둘');
    await press(t, LogicalKeyboardKey.enter, meta: true);
    await type(t, '묶음');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.text, a);
    // 루트: 키와 같은 거부 알림
    await longPressNode(t, e, '메모');
    await tapKey(t, 'touch-menu-parent');
    expect(e.c.toastMsg, cmd.MSG.rootParent);
    expect(e.c.edit.editing, false);
    await close(t, e);
  }, variant: ios);

  testWidgets('메뉴가 열린 동안 하드웨어 키는 맵에 가지 않는다(Delete·글자·Tab), 닫으면 다시', (t) async {
    final e = await openTouch(t);
    await longPressNode(t, e, '둘');
    expect(e.c.touchMenuOpen, isTrue);
    await press(t, LogicalKeyboardKey.delete);
    await press(t, LogicalKeyboardKey.tab);
    await press(t, LogicalKeyboardKey.space);
    expect(e.text, touchFixture);
    expect(e.c.edit.editing, isFalse);
    expect(e.c.touchMenuOpen, isTrue);
    await tapOutsideMenu(t);
    await press(t, LogicalKeyboardKey.delete);
    expect(e.text, '# 메모\n\n- 하나\n- 넷\n');
    await close(t, e);
  }, variant: ios);

  testWidgets('접기·펼치기 = ⌥.(자식 없는 노드는 그대로)', (t) async {
    final e = await openTouch(t);
    final id = idOf(e, '둘');
    await longPressNode(t, e, '둘');
    expect(find.text('접기'), findsOneWidget);
    await tapKey(t, 'touch-menu-fold');
    expect(e.c.s!.folded.contains(id), true);
    await longPressNode(t, e, '둘');
    expect(find.text('펼치기'), findsOneWidget);
    await tapKey(t, 'touch-menu-fold');
    expect(e.c.s!.folded.contains(id), false);
    await longPressNode(t, e, '넷');
    await tapKey(t, 'touch-menu-fold');
    expect(e.c.s!.folded, isEmpty);
    await close(t, e);
  }, variant: android);

  testWidgets('복사·잘라내기·붙여넣기 = ⌘C·⌘X·⌘V(같은 클립보드 글·실행 취소 1회)', (t) async {
    final e = await openTouch(t);
    final clip = e.c.router.clipboard as MemClipboard;
    final orig = e.text;
    await longPressNode(t, e, '둘');
    await tapKey(t, 'touch-menu-copy');
    final copied = clip.text;
    expect(copied, cmd.copy(e.c.s!, idOf(e, '둘')));
    clip.text = null;
    await tapNode(t, e, '둘');
    await press(t, LogicalKeyboardKey.keyC, meta: true);
    expect(clip.text, copied);
    expect(e.text, orig);
    // 잘라내기
    await longPressNode(t, e, '둘');
    await tapKey(t, 'touch-menu-cut');
    final cut = e.text;
    expect(cut, '# 메모\n\n- 하나\n- 넷\n');
    expect(clip.text, copied);
    await tapKey(t, 'touch-undo');
    expect(e.text, orig);
    await tapNode(t, e, '둘');
    await press(t, LogicalKeyboardKey.keyX, meta: true);
    expect(e.text, cut);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(e.text, orig);
    // 붙여넣기(선택 노드의 자식으로) — 같은 글, 같은 결과
    clip.text = '- 붙임\n';
    await longPressNode(t, e, '하나');
    await tapKey(t, 'touch-menu-paste');
    final pasted = e.text;
    expect(pasted, isNot(orig));
    expect(pasted, contains('붙임'));
    await tapKey(t, 'touch-undo');
    expect(e.text, orig);
    await tapNode(t, e, '하나');
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    expect(e.text, pasted);
    // 붙일 수 없는 글: 같은 거부 알림
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    clip.text = '';
    await longPressNode(t, e, '하나');
    await tapKey(t, 'touch-menu-paste');
    expect(e.c.toastMsg, cmd.MSG.pasteEmpty);
    expect(e.text, orig);
    await close(t, e);
  }, variant: ios);

  testWidgets('범위 선택 모드: 탭 = ⇧클릭, 범위째 부모 삽입·삭제·옮기기, 「범위 끝」', (t) async {
    final e = await openTouch(t);
    final orig = e.text;
    await longPressNode(t, e, '하나');
    await tapKey(t, 'touch-menu-range');
    expect(e.c.router.rangeMode, true);
    expect(find.byKey(const ValueKey('touch-range-end')), findsOneWidget);
    await tapNode(t, e, '넷');
    expect(e.c.s!.range, RangeSel(anchor: idOf(e, '하나'), focus: idOf(e, '넷')));
    expect(e.c.s!.rangeNodes()!.length, 3);
    // 범위 끝을 길게 누르면 범위 그대로 메뉴 → 부모 삽입(범위째)
    await longPressNode(t, e, '넷');
    expect(e.c.s!.rangeNodes()!.length, 3);
    await tapKey(t, 'touch-menu-parent');
    await type(t, '묶음');
    await tapKey(t, 'touch-commit');
    final a = e.text;
    expect(a, '# 메모\n\n- 묶음\n  - 하나\n  - 둘\n    - 셋\n  - 넷\n');
    // 범위를 끝내고 기본 도구줄의 실행 취소로 되돌린다
    await tapKey(t, 'touch-range-end');
    expect(e.c.router.rangeMode, false);
    await tapKey(t, 'touch-undo');
    expect(e.text, orig);
    // 같은 범위를 키(⇧↓ 두 번 + ⌘Enter)로
    await tapNode(t, e, '하나');
    expect(e.c.s!.range, isNull); // 모드가 꺼지면 탭은 단일 선택
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    await press(t, LogicalKeyboardKey.enter, meta: true);
    await type(t, '묶음');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.text, a);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    // 범위 모드에서 다른 부모의 노드를 탭하면 단일 선택(⇧클릭과 같다), 범위째 삭제 = Delete
    await longPressNode(t, e, '하나');
    await tapKey(t, 'touch-menu-range');
    await tapNode(t, e, '셋');
    expect(e.c.s!.range, isNull);
    expect(e.c.s!.selectedNode.title, '셋');
    await tapNode(t, e, '셋'); // 같은 노드 = 한 노드 범위(단일 선택)
    await tapNode(t, e, '하나');
    expect(e.c.s!.range, isNull);
    await tapNode(t, e, '하나');
    await tapNode(t, e, '둘');
    expect(e.c.s!.rangeNodes()!.length, 2);
    await tapKey(t, 'touch-down');
    expect(e.text, '# 메모\n\n- 넷\n- 하나\n- 둘\n  - 셋\n');
    await tapKey(t, 'touch-delete');
    expect(e.text, '# 메모\n\n- 넷\n');
    await close(t, e);
  }, variant: ios);

  // 범위 모드 도구줄은 범위 동작 + 실행 취소. 복사·잘라내기는 ⇧↓ + ⌘C·⌘X와 같은 결과
  // 삭제·잘라내기를 하면 범위 모드가 끝난다(연달아 누른 [삭제]가 다음 노드를 지우지 않게)
  testWidgets('범위 모드 도구줄 = 범위 끝·↑↓←→·복사·잘라내기·삭제·실행 취소, 잘라내기·삭제 뒤 원래 도구줄', (t) async {
    final e = await openTouch(t);
    final clip = e.c.router.clipboard as MemClipboard;
    List<String> barKeys() => find
        .descendant(of: find.byKey(const ValueKey('touch-bar')), matching: find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('touch-')))
        .evaluate()
        .map((x) => (x.widget.key! as ValueKey<String>).value)
        .toList();
    await longPressNode(t, e, '하나');
    await tapKey(t, 'touch-menu-range');
    expect(barKeys(), ['touch-range-end', 'touch-up', 'touch-down', 'touch-left', 'touch-right', 'touch-copy', 'touch-cut', 'touch-delete', 'touch-undo']);
    await tapNode(t, e, '둘');
    // 범위 모드 안에서 옮기고 바로 실행 취소(모드 유지)
    final orig = e.text;
    await tapKey(t, 'touch-down');
    expect(e.text, isNot(orig));
    await tapKey(t, 'touch-undo');
    expect(e.text, orig);
    expect(e.c.router.rangeMode, isTrue);
    await tapKey(t, 'touch-copy');
    final copied = clip.text;
    await tapKey(t, 'touch-cut');
    final cut = e.text;
    expect(cut, '# 메모\n\n- 넷\n');
    expect(e.c.router.rangeMode, isFalse); // 잘라내면 범위 모드 끝
    expect(barKeys(), contains('touch-child'));
    expect(barKeys(), isNot(contains('touch-range-end')));
    await tapKey(t, 'touch-undo');
    // 같은 범위를 키로
    clip.text = null;
    await tapNode(t, e, '하나');
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    await press(t, LogicalKeyboardKey.keyC, meta: true);
    expect(clip.text, copied);
    await press(t, LogicalKeyboardKey.keyX, meta: true);
    expect(e.text, cut);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    // 범위 삭제도 범위 모드를 끝낸다 — 다시 누른 [삭제]는 원래 도구줄의 삭제(선택 노드)지 범위가 아니다
    await longPressNode(t, e, '하나');
    await tapKey(t, 'touch-menu-range');
    await tapNode(t, e, '둘');
    await tapKey(t, 'touch-delete');
    expect(e.text, cut);
    expect(e.c.router.rangeMode, isFalse);
    expect(barKeys(), isNot(contains('touch-range-end')));
    await tapKey(t, 'touch-undo');
    expect(e.text, orig);
    await close(t, e);
  }, variant: ios);

  // 범위 모드는 실제로 지워졌을 때만, 그 범위 모드가 시작한 잘라내기일 때만 끝난다
  testWidgets('범위 모드에서 루트 삭제·잘라내기는 거부되고 모드 유지 · 미뤄진 이전 잘라내기 응답이 새 범위 모드를 끄지 않는다', (t) async {
    final e = await openTouch(t);
    final clip = e.c.router.clipboard as MemClipboard;
    final orig = e.text;
    await longPressNode(t, e, '메모');
    await tapKey(t, 'touch-menu-range');
    await tapKey(t, 'touch-delete');
    expect(e.text, orig);
    expect(e.c.router.rangeMode, isTrue);
    await tapKey(t, 'touch-cut');
    expect(e.text, orig);
    expect(e.c.router.rangeMode, isTrue);
    await tapKey(t, 'touch-range-end');
    // 일반 모드 잘라내기의 클립보드 응답이 늦는 사이 같은 노드에서 범위 모드를 켠다
    await tapNode(t, e, '넷');
    clip.hold = Completer<void>();
    await longPressNode(t, e, '넷');
    await tapKey(t, 'touch-menu-cut');
    await longPressNode(t, e, '넷');
    await tapKey(t, 'touch-menu-range');
    expect(e.c.router.rangeMode, isTrue);
    clip.hold!.complete();
    await t.pumpAndSettle();
    expect(e.text, '# 메모\n\n- 하나\n- 둘\n  - 셋\n'); // 잘라내기 자체는 그대로(선택이 같으면 실행)
    expect(e.c.router.rangeMode, isTrue);
    await close(t, e);
  }, variant: ios);

  testWidgets('길게 누르기 메뉴가 닫히면 화면 입력과 하드웨어 확정 키가 다시 동작한다', (t) async {
    final e = await openTouch(t);
    await longPressNode(t, e, '둘');
    expect(e.c.touchMenuOpen, isTrue);
    final handled = await t.sendKeyDownEvent(LogicalKeyboardKey.keyA);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    expect(handled, isTrue);
    expect(e.c.edit.editing, isFalse);
    await tapOutsideMenu(t);
    await type(t, '새 제목');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.text, touchFixture.replaceFirst('- 둘', '- 새 제목'));
    await close(t, e);
  }, variant: ios);

  testWidgets('링크 열기: 링크 없는 노드는 항목 없음, 하나면 바로, 여럿이면 고르기(글·주소), http·https·mailto만', (t) async {
    final e = await openTouch(t, text: linkFixture);
    final opened = e.platform.opened;
    await longPressNode(t, e, '없음');
    expect(find.byKey(const ValueKey('touch-menu-link')), findsNothing);
    await tapOutsideMenu(t);
    // 링크 하나: 바로 연다
    await longPressNode(t, e, '[하나](https://one.example/)');
    expect(find.text('링크 열기'), findsOneWidget);
    await tapKey(t, 'touch-menu-link');
    expect(opened, ['https://one.example/']);
    expect(e.c.touchMenuOpen, isFalse);
    // 여럿: 고르기 → 바깥 탭이면 아무것도 안 연다
    const two = '[홈](https://example.com/) 과 [메일](mailto:me@example.com)';
    await longPressNode(t, e, two);
    await tapKey(t, 'touch-menu-link');
    expect(e.c.touchMenuOpen, isTrue);
    expect(find.text('홈'), findsOneWidget);
    expect(find.text('https://example.com/'), findsOneWidget);
    expect(find.text('메일'), findsOneWidget);
    expect(find.text('mailto:me@example.com'), findsOneWidget);
    expect(find.byKey(const ValueKey('touch-menu-copy')), findsNothing); // 고르기 목록만
    await tapOutsideMenu(t);
    expect(e.c.touchMenuOpen, isFalse);
    expect(opened, hasLength(1));
    await longPressNode(t, e, two);
    expect(find.byKey(const ValueKey('touch-menu-copy')), findsOneWidget); // 다시 열면 원래 메뉴
    await tapKey(t, 'touch-menu-link');
    await tapKey(t, 'touch-link-1');
    expect(opened, ['https://one.example/', 'mailto:me@example.com']);
    expect(e.c.touchMenuOpen, isFalse);
    // 열 수 없는 주소: ⌘클릭과 같은 알림, 열지 않는다
    await longPressNode(t, e, '[나쁜](javascript:alert(1))');
    await tapKey(t, 'touch-menu-link');
    expect(e.c.toastMsg, '이 링크는 열 수 없습니다. http·https·mailto 주소만 엽니다.');
    expect(opened, hasLength(2));
    expect(e.text, linkFixture);
    await close(t, e);
  }, variant: android);

  // 회귀: 680×390 가로 화면에서 링크 9개면 목록이 화면 위로 넘쳐 첫 항목을 누를 수 없었다
  for (final size in const [Size(680, 390), Size(360, 640)]) {
    testWidgets('링크 고르기 목록: 링크 9개도 작은 화면(${size.width.toInt()}×${size.height.toInt()}) 안에서 밀어 모두 누를 수 있다', (t) async {
      final nine = [for (var i = 0; i < 9; i++) '[$i](https://l$i.example/)'].join(' ');
      final e = await openTouch(t, size: size, text: '# 메모\n\n- $nine\n');
      final opened = e.platform.opened;
      final screen = Offset.zero & size;
      for (var i = 0; i < 9; i++) {
        // 긴 노드는 좁은 화면에서 가운데가 화면 밖이라 왼쪽 끝을 누른다
        final r = e.c.view.screenRectOf(idOf(e, nine))!;
        await t.longPressAt(t.getTopLeft(find.byType(MapView)) + Offset(r.left + 10, r.center.dy));
        await t.pumpAndSettle();
        await tapKey(t, 'touch-menu-link');
        final item = find.byKey(ValueKey('touch-link-$i'));
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        expect(screen.contains(t.getRect(item).topLeft) && screen.contains(t.getRect(item).bottomRight - const Offset(1, 1)), isTrue, reason: '항목 $i가 화면 안');
        await t.tap(item);
        await t.pumpAndSettle();
        expect(opened, [for (var j = 0; j <= i; j++) 'https://l$j.example/'], reason: '항목 $i');
        expect(e.c.touchMenuOpen, isFalse);
      }
      await close(t, e);
    }, variant: android);
  }
}
