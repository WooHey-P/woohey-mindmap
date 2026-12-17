// 터치 도구줄: 각 버튼은 같은 키와 같은 원문·같은 실행 취소 1회.
// 같은 앱에서 도구줄로 한 번, (태블릿 하드웨어 키보드처럼) 키로 한 번 해서 결과를 비교한다. 메모리 파일만.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/app/host_platform.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/platform.dart';
import 'package:woohey_mindmap/map/edit_session.dart';
import 'package:woohey_mindmap/map/layout.dart' show MapStructure;

import 'app_harness.dart';
import 'touch_harness.dart';

final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
final android = TargetPlatformVariant.only(TargetPlatform.android);

/// 도구줄 동작과 키 동작을 같은 노드에서 각각 하고(사이에 실행 취소 1회로 원문 복귀) 결과 원문을 돌려준다
Future<(String, String)> both(WidgetTester t, AppEnv e, String node, Future<void> Function() touch, Future<void> Function() keys) async {
  final orig = e.text;
  await tapNode(t, e, node);
  await touch();
  final a = e.text;
  expect(a, isNot(orig));
  await tapKey(t, 'touch-undo'); // 실행 취소 1회 = 명령 1회
  expect(e.text, orig);
  await tapKey(t, 'touch-redo');
  expect(e.text, a);
  await tapKey(t, 'touch-undo');
  await tapNode(t, e, node);
  await keys();
  final b = e.text;
  await press(t, LogicalKeyboardKey.keyZ, meta: true);
  expect(e.text, orig);
  return (a, b);
}

void main() {
  testWidgets('구조 버튼(↑↓←→·삭제) = ⌥방향키·Delete', (t) async {
    final e = await openTouch(t);
    for (final (node, btn, key) in [
      ('둘', 'touch-up', LogicalKeyboardKey.arrowUp),
      ('둘', 'touch-down', LogicalKeyboardKey.arrowDown),
      ('셋', 'touch-left', LogicalKeyboardKey.arrowLeft), // 꺼내기
      ('둘', 'touch-right', LogicalKeyboardKey.arrowRight), // 위 형제 안으로
    ]) {
      final (a, b) = await both(t, e, node, () => tapKey(t, btn), () => press(t, key, alt: true));
      expect(a, b, reason: btn);
    }
    // 양쪽 방사형 왼쪽 가지: 화면 방향 기준(⌥←가 들여쓰기) — 키와 같다
    e.c.setLayout(MapStructure.radial);
    await t.pumpAndSettle();
    final left = ['둘', '넷'].firstWhere((n) => e.c.view.isLeft(idOf(e, n)));
    final (a0, b0) = await both(t, e, left, () => tapKey(t, 'touch-left'), () => press(t, LogicalKeyboardKey.arrowLeft, alt: true));
    expect(a0, b0);
    e.c.setLayout(MapStructure.down);
    await t.pumpAndSettle();
    final (a, b) = await both(t, e, '둘', () => tapKey(t, 'touch-delete'), () => press(t, LogicalKeyboardKey.delete));
    expect(a, b);
    expect(a, '# 메모\n\n- 하나\n- 넷\n');
    await close(t, e);
  }, variant: ios);

  testWidgets('추가·편집 버튼(+자식·+형제·편집) + 도구줄 확정 = Tab·Enter·Space + Enter', (t) async {
    final e = await openTouch(t);
    final (c1, k1) = await both(t, e, '둘', () async {
      await tapKey(t, 'touch-child');
      expect(e.c.edit.mode, EditMode.pending);
      await type(t, '새');
      await tapKey(t, 'touch-commit');
    }, () async {
      await press(t, LogicalKeyboardKey.tab);
      await type(t, '새');
      await press(t, LogicalKeyboardKey.enter);
    });
    expect(c1, k1);
    expect(c1, contains('  - 셋\n  - 새\n'));
    final (c2, k2) = await both(t, e, '하나', () async {
      await tapKey(t, 'touch-sibling');
      await type(t, '형');
      await tapKey(t, 'touch-commit');
    }, () async {
      await press(t, LogicalKeyboardKey.enter);
      await type(t, '형');
      await press(t, LogicalKeyboardKey.enter);
    });
    expect(c2, k2);
    expect(c2, contains('- 하나\n- 형\n'));
    final (c3, k3) = await both(t, e, '넷', () async {
      await tapKey(t, 'touch-edit');
      expect(e.c.edit.mode, EditMode.append);
      expect(e.c.edit.controller.text, '넷'); // 기존 제목 끝 커서
      await type(t, '넷!');
      await tapKey(t, 'touch-commit');
    }, () async {
      await press(t, LogicalKeyboardKey.space);
      await type(t, '넷!');
      await press(t, LogicalKeyboardKey.enter);
    });
    expect(c3, k3);
    expect(c3, endsWith('- 넷!\n'));
    // 확정 후 자식(Tab): 제목 고침 + 자식 추가 = 명령 2회(실행 취소 2회)
    final orig = e.text;
    await tapNode(t, e, '넷');
    await tapKey(t, 'touch-edit');
    await type(t, '넷?');
    await tapKey(t, 'touch-commit-child');
    expect(e.c.edit.mode, EditMode.pending);
    await type(t, '아래');
    await tapKey(t, 'touch-commit');
    final c4 = e.text;
    expect(c4, endsWith('- 넷?\n  - 아래\n'));
    await tapKey(t, 'touch-undo');
    await tapKey(t, 'touch-undo');
    expect(e.text, orig);
    await tapNode(t, e, '넷');
    await press(t, LogicalKeyboardKey.space);
    await type(t, '넷?');
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '아래');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.text, c4);
    await close(t, e);
  }, variant: ios);

  testWidgets('취소 버튼 = Esc(원문 그대로), 메모 버튼 = ⌥Enter', (t) async {
    final e = await openTouch(t);
    final orig = e.text;
    await tapNode(t, e, '둘');
    await tapKey(t, 'touch-edit');
    await type(t, '바꿈');
    await tapKey(t, 'touch-cancel');
    expect(e.c.edit.editing, false);
    expect(e.text, orig);
    await tapKey(t, 'touch-note');
    expect(e.c.note.open, true);
    expect(e.c.note.targetId, idOf(e, '둘'));
    await close(t, e);
  }, variant: android);

  testWidgets('루트 삭제·가상 루트 편집: 키와 같은 알림', (t) async {
    final e = await openTouch(t);
    await tapNode(t, e, '메모');
    await tapKey(t, 'touch-delete');
    expect(e.c.toastMsg, cmd.MSG.rootDelete);
    await close(t, e);
    final v = await openTouch(t, text: '- 가\n- 나\n'); // 가상 루트(파일명)
    await tapKey(t, 'touch-edit');
    expect(v.c.toastMsg, cmd.MSG.virtualRoot);
    expect(v.c.edit.editing, false);
    await close(t, v);
  }, variant: ios);

  testWidgets('화면 키보드: 선택(armed)은 키보드 없음, 편집은 리턴 = 완료로 확정(줄바꿈 없음), 줄바꿈은 도구줄', (t) async {
    final e = await openTouch(t);
    await tapNode(t, e, '둘');
    expect(e.c.edit.focusNode.hasFocus, true); // 하드웨어 키보드 글자는 그대로 받는다
    expect(inputType(t), 'TextInputType.none');
    expect(inputAction(t), 'TextInputAction.done');
    await tapKey(t, 'touch-edit');
    expect(inputType(t), 'TextInputType.multiline'); // 다시 연결해 화면 키보드
    // 편집 중 도구줄 = 편집 동작만
    expect(find.byKey(const ValueKey('touch-commit')), findsOneWidget);
    expect(find.byKey(const ValueKey('touch-delete')), findsNothing);
    await type(t, '둘둘');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(e.c.edit.editing, false);
    expect(e.c.s!.selectedNode.title, '둘둘');
    expect(e.text, '# 메모\n\n- 하나\n- 둘둘\n  - 셋\n- 넷\n');
    expect(inputType(t), 'TextInputType.none'); // 확정하면 키보드를 내린다
    // [줄바꿈]: 제목 안 줄바꿈(⇧Enter) → 확정하면 리스트 이어지는 줄
    await tapKey(t, 'touch-edit');
    await tapKey(t, 'touch-newline');
    expect(e.c.edit.controller.text, '둘둘\n');
    expect(e.c.edit.editing, true);
    await type(t, '둘둘\n이어');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(e.c.s!.selectedNode.title, '둘둘\n이어');
    expect(e.text, contains('- 둘둘\\\n  이어\n'));
    // 하드웨어 ⇧Enter가 완료로 와도(iPad) 확정하지 않고 줄바꿈
    await tapKey(t, 'touch-edit');
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    expect(e.c.edit.editing, true);
    expect(e.c.edit.controller.text, '둘둘\n이어\n');
    await tapKey(t, 'touch-cancel');
    // 하드웨어 글자로 시작한 편집은 화면 키보드를 띄우지 않는다(입력 연결 유지 — 한글 조합이 끊기지 않게)
    await type(t, '가');
    expect(e.c.edit.mode, EditMode.replace);
    await t.pumpAndSettle();
    expect(inputType(t), 'TextInputType.none');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.c.s!.selectedNode.title, '가');
    await close(t, e);
  }, variant: ios);

  testWidgets('외장 Shift를 누른 채 도구줄 [확정]도 확정(⇧Enter 줄바꿈 특례는 입력기 완료 동작만)', (t) async {
    final e = await openTouch(t);
    await tapNode(t, e, '둘');
    await tapKey(t, 'touch-edit');
    await type(t, '둘가');
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tapKey(t, 'touch-commit');
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(e.c.edit.editing, isFalse);
    expect(e.text, touchFixture.replaceFirst('- 둘', '- 둘가'));
    await close(t, e);
  }, variant: ios);

  testWidgets('조합 중 도구줄 [취소] 뒤 조합 상태가 풀린다: 맵 탭·도구줄·⌘O가 다시 동작', (t) async {
    final e = await openTouch(t);
    await tapNode(t, e, '둘');
    await tapKey(t, 'touch-edit');
    t.testTextInput.updateEditingValue(
      const TextEditingValue(text: '둘가', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 1, end: 2)),
    );
    await t.pumpAndSettle();
    expect(e.c.edit.composing, isTrue);
    await tapKey(t, 'touch-cancel');
    expect(e.text, touchFixture);
    expect(e.c.edit.editing, isFalse);
    expect(e.c.edit.composing, isFalse);
    await tapNode(t, e, '넷');
    expect(e.c.s!.selectedNode.title, '넷');
    await tapKey(t, 'touch-child');
    expect(e.c.edit.mode, EditMode.pending);
    await tapKey(t, 'touch-cancel');
    e.fa.set('other.md', utf('# 새 맵\n'));
    e.fa.queue.add('other.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await t.pumpAndSettle();
    expect(e.c.fileName, 'other.md');
    await close(t, e);
  }, variant: ios);

  testWidgets('조합 중 터치 확정은 제목에 글자 한 번, 실행 취소 한 단위', (t) async {
    final e = await openTouch(t);
    await tapNode(t, e, '둘');
    await tapKey(t, 'touch-edit');
    t.testTextInput.updateEditingValue(
      const TextEditingValue(text: '둘가', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 1, end: 2)),
    );
    await t.pumpAndSettle();
    expect(e.c.edit.composing, isTrue);
    await tapKey(t, 'touch-commit');
    expect(e.c.edit.mode, EditMode.armed);
    expect(e.c.edit.composing, isFalse);
    expect(e.text, touchFixture.replaceFirst('- 둘', '- 둘가'));
    await tapKey(t, 'touch-undo');
    expect(e.text, touchFixture);
    await close(t, e);
  }, variant: ios);

  testWidgets('데스크톱(맥): 도구줄 없음, 입력란은 리턴 = 줄바꿈 동작 그대로', (t) async {
    final e = await openTouch(t, touch: false, size: const Size(1400, 900));
    expect(find.byKey(const ValueKey('touch-bar')), findsNothing);
    await tapNode(t, e, '둘');
    expect(inputType(t), 'TextInputType.multiline');
    expect(inputAction(t), 'TextInputAction.newline');
    await t.longPressAt(nodeAt(t, e, '둘')); // 마우스가 아니라 손가락이어도 데스크톱은 메뉴 없음
    await t.pumpAndSettle();
    expect(e.c.touchMenuOpen, false);
    await close(t, e);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('터치 판정 = iOS·Android 앱(웹·데스크톱 아님)', (t) async {
    final c = AppController(files: FileServices(access: FakeAccess(), store: FakeStore(), instance: FakeInstance()), platform: MemoryHostPlatform());
    expect(c.touch, defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);
    c.dispose();
  }, variant: TargetPlatformVariant.all());
}
