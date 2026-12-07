// 한글 조합(제목 입력·부모 삽입의 IME). 조합은 TextEditingValue.composing으로 흉내 낸다
// (테스트에는 OS 입력기가 없다 — 실제 macOS·웹 입력기 순서는 실기기 확인 필요). 웹 붙여넣기 경로도 여기서.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/input/ime_hold.dart';
import 'package:woohey_mindmap/map/edit_session.dart';
import 'package:woohey_mindmap/map/map_view.dart';

import 'map_keys_test.dart' show pumpMap, press, type, select, sample, clickAt, nodeCenter;

/// 조합 중 값(마지막 [from, 끝) 구간이 미확정)
Future<void> compose(WidgetTester t, String text, int from) async {
  t.testTextInput.updateEditingValue(TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
    composing: TextRange(start: from, end: text.length),
  ));
  await t.pump();
}

/// 조합 확정(미확정 구간 없음)
Future<void> commit(WidgetTester t, String text) => type(t, text);

/// 웹 엔진의 조합 중 키 순서. 브라우저 keydown(isComposing·keyCode 229)은 엔진보다 먼저 듣는 index.html 스크립트가
/// 잡아 둔다(ImeHold.composingKeyDown이 그 기록을 흉내 낸다).
/// - 기본(Tab): 엔진은 Flutter KeyData down만 보내고(큐에 남음) 레거시 raw는 버린다 → compositionend → 다음 raw 메시지(반복 keydown
///   또는 keyup)가 큐의 down과 함께 내보낸다(HardwareKeyboard가 다 처리한 뒤 포커스에 모두). 포커스는 조합이 끝난 down을 받는다.
/// - late(Enter·Esc): compositionend가 먼저 오고, 그 뒤 isComposing인 keydown을 엔진이 바로 앱에 보낸다.
/// repeats = keyup 전에 같은 키를 누른 채 생기는 반복 keydown 수
Future<void> webComposingKey(WidgetTester t, LogicalKeyboardKey key, Future<void> Function() endComposition, {int repeats = 0, bool late = false}) async {
  final physical = {
    LogicalKeyboardKey.tab: PhysicalKeyboardKey.tab,
    LogicalKeyboardKey.enter: PhysicalKeyboardKey.enter,
    LogicalKeyboardKey.escape: PhysicalKeyboardKey.escape,
  }[key]!;
  if (late) {
    await endComposition();
    ImeHold.composingKeyDown(physical);
    await t.sendKeyDownEvent(key);
  } else {
    // ignore: deprecated_member_use
    ServicesBinding.instance.keyEventManager.handleKeyData(ui.KeyData(
      type: ui.KeyEventType.down,
      physical: physical.usbHidUsage,
      logical: key.keyId,
      timeStamp: Duration.zero,
      character: null,
      synthesized: false,
    ));
    ImeHold.composingKeyDown(physical);
    await endComposition();
  }
  for (var i = 0; i < repeats; i++) {
    await t.sendKeyRepeatEvent(key);
  }
  await t.sendKeyUpEvent(key);
  await t.pump();
}

void main() {
  testWidgets('armed: 선택 상태에서 바로 한글 — 조합 시작 = 새로 쓰기, 조합 확정 Enter는 명령 아님, 다음 Enter 1회', (t) async {
    final h = await pumpMap(t);
    final n = h.nodeCount;
    await select(t, h, '강릉');
    await compose(t, 'ㄱ', 0);
    expect(h.edit.mode, EditMode.replace);
    expect(h.edit.composing, true);
    expect(find.byKey(const ValueKey('addh-child')), findsNothing); // 조합 중 + 버튼 숨김
    await compose(t, '가', 0);
    await press(t, LogicalKeyboardKey.enter); // 조합 중 Enter: 입력기 몫
    await commit(t, '가');
    expect(h.edit.mode, EditMode.replace); // 편집 계속
    expect(h.edit.controller.text, '가');
    expect(h.rev, 0);
    await press(t, LogicalKeyboardKey.enter);
    expect(h.edit.mode, EditMode.armed);
    expect(h.selTitle, '가');
    expect(h.nodeCount, n); // 형제 안 생김
    expect(h.text, contains('  - 가\n'));
    expect(h.rev, 1);
  });

  testWidgets('armed: 여러 음절 — 중간 조합 종료가 있어도 그대로', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '제주');
    for (final s in ['ㅎ', '하', '한']) {
      await compose(t, s, 0);
    }
    await commit(t, '한');
    for (final s in ['ㄱ', '그', '글']) {
      await compose(t, '한$s', 1);
    }
    await press(t, LogicalKeyboardKey.enter);
    await commit(t, '한글');
    expect(h.edit.controller.text, '한글');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.selTitle, '한글');
  });

  testWidgets('조합 중 Tab: 자식을 만들지 않고 포커스 유지, 다음 Tab에서 확정 후 자식', (t) async {
    final h = await pumpMap(t);
    final n = h.nodeCount;
    await select(t, h, '예산');
    await press(t, LogicalKeyboardKey.space);
    await compose(t, '예산ㄷ', 2);
    await compose(t, '예산도', 2);
    await press(t, LogicalKeyboardKey.tab);
    expect(h.edit.mode, EditMode.append);
    expect(h.edit.focusNode.hasFocus, true);
    expect(h.nodeCount, n);
    await commit(t, '예산도');
    await press(t, LogicalKeyboardKey.tab);
    expect(h.selTitle, '예산도');
    expect(h.edit.mode, EditMode.pending);
    expect(h.edit.focusNode.hasFocus, true);
  });

  testWidgets('웹: 조합 Tab의 keydown이 조합이 끝난 뒤 늦게 와도(엔진 큐) 초안·포커스 유지, 다음 새 Tab에만 확정·자식', (t) async {
    final h = await pumpMap(t);
    final n = h.nodeCount;
    await select(t, h, '예산');
    await press(t, LogicalKeyboardKey.space);
    await compose(t, '예산도', 2);
    await webComposingKey(t, LogicalKeyboardKey.tab, () => commit(t, '예산도'));
    expect(h.edit.mode, EditMode.append);
    expect(h.edit.controller.text, '예산도');
    expect(h.edit.focusNode.hasFocus, true);
    expect(h.nodeCount, n);
    expect(h.rev, 0);
    await press(t, LogicalKeyboardKey.tab);
    expect(h.selTitle, '예산도');
    expect(h.edit.mode, EditMode.pending);
    expect(h.edit.focusNode.hasFocus, true);
    // pending에서 조합 Enter도 같은 순서면 추가하지 않는다
    await compose(t, '가', 0);
    await webComposingKey(t, LogicalKeyboardKey.enter, () => commit(t, '가'));
    expect(h.edit.mode, EditMode.pending);
    expect(h.nodeCount, n);
    await press(t, LogicalKeyboardKey.enter);
    expect(h.nodeCount, n + 1);
    expect(h.selTitle, '가');
  });

  testWidgets('웹: compositionend 뒤에 isComposing인 Enter·Esc keydown이 와도 확정·취소하지 않음, 다음 새 키만', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '강릉');
    await press(t, LogicalKeyboardKey.space);
    for (final k in [LogicalKeyboardKey.enter, LogicalKeyboardKey.escape]) {
      await compose(t, '강릉가', 2);
      await webComposingKey(t, k, () => commit(t, '강릉가'), late: true, repeats: 2);
      expect(h.edit.mode, EditMode.append, reason: '$k');
      expect(h.edit.controller.text, '강릉가');
      expect(h.rev, 0);
    }
    await press(t, LogicalKeyboardKey.enter);
    expect(h.selTitle, '강릉가');
    expect(h.rev, 1);
  });

  test('웹: 조합 키 기록 스크립트가 Flutter 부트스트랩보다 먼저(엔진의 window capture keydown보다 먼저 듣는다)', () {
    final html = File('web/index.html').readAsStringSync();
    final hold = html.indexOf('__wmImeHeld');
    expect(hold, greaterThan(0));
    expect(hold, lessThan(html.indexOf('<script src="flutter_bootstrap.js"')));
  });

  testWidgets('조합 중 Esc·⇧Enter·⌘/는 조합만: 편집 유지·도움말 안 열림. Esc 한 번 더면 원래 제목', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '강릉');
    await press(t, LogicalKeyboardKey.space);
    await compose(t, '강릉ㅇ', 2);
    await press(t, LogicalKeyboardKey.escape);
    await commit(t, '강릉ㅇ');
    expect(h.edit.mode, EditMode.append);
    await compose(t, '강릉ㅇ역', 3);
    await press(t, LogicalKeyboardKey.enter, shift: true);
    await press(t, LogicalKeyboardKey.slash, meta: true);
    expect(h.helps, 0);
    await commit(t, '강릉ㅇ역');
    expect(h.edit.controller.text, '강릉ㅇ역');
    await press(t, LogicalKeyboardKey.escape);
    expect(h.edit.mode, EditMode.armed);
    expect(h.selTitle, '강릉');
  });

  testWidgets('pending(Tab·⌘Enter)에서 바로 한글: 조합 확정 Enter는 추가 안 함, 다음 Enter에서 1회', (t) async {
    final h = await pumpMap(t);
    final n = h.nodeCount;
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.tab);
    await compose(t, '간', 0);
    await commit(t, '가');
    await compose(t, '가나', 1);
    await press(t, LogicalKeyboardKey.enter);
    await commit(t, '가나');
    expect(h.edit.mode, EditMode.pending);
    expect(h.nodeCount, n);
    await press(t, LogicalKeyboardKey.enter);
    expect(h.nodeCount, n + 1);
    expect(h.selTitle, '가나');
    // 부모 삽입
    await select(t, h, '강릉');
    await press(t, LogicalKeyboardKey.enter, meta: true);
    await compose(t, '섬', 0);
    await press(t, LogicalKeyboardKey.enter);
    await commit(t, '섬');
    expect(h.edit.mode, EditMode.pending);
    final before = h.text;
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, before.replaceFirst('  - 강릉\n', '  - 섬\n    - 강릉\n'));
  });

  testWidgets('조합을 끝낸 Enter를 누르고 있는 동안(반복)은 확정하지 않음, 뗀 뒤 새 Enter만 / 일반 편집 Enter 길게 = 확정 1회', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '강릉');
    await compose(t, '가', 0);
    await t.sendKeyDownEvent(LogicalKeyboardKey.enter); // 조합을 끝내는 Enter
    await commit(t, '가');
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(h.edit.mode, EditMode.replace);
    expect(h.text, sample);
    expect(h.rev, 0);
    await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, sample.replaceFirst('  - 강릉\n', '  - 가\n'));
    expect(h.rev, 1);
    final n = h.nodeCount;
    await press(t, LogicalKeyboardKey.space);
    await type(t, '가역');
    await t.sendKeyDownEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 3; i++) {
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    }
    await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(h.edit.mode, EditMode.armed);
    expect(h.nodeCount, n);
    expect(h.rev, 2);
    expect(h.view.has(pendingId), false);
  });

  testWidgets('조합 중 다른 노드 클릭·더블클릭·확장 버튼은 무시 — 미확정 글자가 원문에 안 쓰이고 다음 확정도 원래 노드에만', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '강릉');
    final gang = h.s.selection;
    await compose(t, 'ㄱ', 0);
    await select(t, h, '예산');
    expect(h.s.selection, gang);
    expect(h.text, sample);
    expect(h.edit.composing, true);
    await clickAt(t, nodeCenter(t, h, h.idOf('예산')), double: true);
    final p = h.view.layout!.nodes[h.idOf('장소 후보')]!;
    await clickAt(t, t.getTopLeft(find.byType(MapView)) + Rect.fromLTWH(p.rect.right - 8, p.rect.center.dy - 9, 18, 18).center * h.view.scale + h.view.pan);
    expect(h.view.has(h.idOf('제주')), true);
    expect(h.s.selection, gang);
    await press(t, LogicalKeyboardKey.enter);
    await commit(t, '가');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, sample.replaceFirst('  - 강릉\n', '  - 가\n'));
    expect(h.rev, 1);
    expect(h.s.selection, gang);
  });

  testWidgets('웹 붙여넣기: ⌘V는 브라우저로 넘기고 그 paste 이벤트의 글자를 그 순간 선택에 cmd.paste(입력란에는 안 들어감)', (t) async {
    final h = await pumpMap(t, browserPaste: true);
    await select(t, h, '할 일');
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    expect(h.rev, 0);
    expect(h.router.onBrowserPaste('- 예산\n  - 항공\n'), isTrue); // 브라우저 paste 이벤트(clipboardData text/plain)
    await t.pump();
    expect(h.text, endsWith('여권 만료일 확인\n  - 예산\n    - 항공\n'));
    expect(h.rev, 1);
    expect(h.edit.mode, EditMode.armed);
    expect(h.edit.controller.text, '');
    // 그 뒤 글자는 평소처럼 새로 쓰기
    await type(t, 'x');
    expect(h.edit.mode, EditMode.replace);
    // 편집 중 paste 이벤트는 입력란 기본 동작(트리 붙여넣기 아님)
    expect(h.router.onBrowserPaste('- y\n'), isFalse);
    expect(h.rev, 1);
  });

  testWidgets('웹: ⌘V 뒤 paste 이벤트가 오지 않으면(빈 클립보드·미전달) 다음 글자는 평소처럼 제목 새로 쓰기', (t) async {
    final h = await pumpMap(t, browserPaste: true);
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    await type(t, '첫 글자');
    expect(h.text, sample);
    expect(h.edit.mode, EditMode.replace);
    expect(h.edit.controller.text, '첫 글자');
  });

  testWidgets('웹: 가상 루트(입력란 없음)의 ⌘V도 Clipboard API가 아니라 브라우저 paste 이벤트로', (t) async {
    final h = await pumpMap(t, md: '- 하나\n- 둘\n', name: 'multi', browserPaste: true);
    expect(h.router.mapFocus.hasPrimaryFocus, isTrue);
    h.clip.text = '- 클립보드 API\n'; // 읽으면(권한 창 경로) 이 글이 붙는다
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    await t.pump();
    expect(h.text, '- 하나\n- 둘\n');
    expect(h.router.onBrowserPaste('- 셋\n'), isTrue);
    await t.pump();
    expect(h.text, '- 하나\n- 둘\n- 셋\n');
    expect(h.rev, 1);
  });

  testWidgets('웹 메뉴 복사·잘라내기(DOM copy·cut): 하위 트리 원문을 setData, 잘라내기는 넣었을 때만 삭제(⌘Z 1회), 키와 같은 조건', (t) async {
    final h = await pumpMap(t, browserPaste: true);
    String? data;
    bool put(String t) {
      data = t;
      return true;
    }

    await select(t, h, '예산');
    expect(h.router.onBrowserCopy(false, put), isTrue);
    expect(data, '- 예산\n  - 항공 **40만**\n  - 숙소 1박 15만 이하\n');
    expect(h.rev, 0);
    // clipboardData 없음 = 복사 실패 → 지우지 않고 알림
    expect(h.router.onBrowserCopy(true, (_) => false), isTrue);
    expect(h.text, sample);
    expect(h.lastToast, '이 노드를 복사하지 못했습니다.');
    data = null;
    expect(h.router.onBrowserCopy(true, put), isTrue);
    expect(data, '- 예산\n  - 항공 **40만**\n  - 숙소 1박 15만 이하\n');
    expect(h.text, isNot(contains('예산')));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    // ⌘C 키 경로는 그대로(키가 처리 → 브라우저 copy 이벤트는 오지 않는다)
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.keyC, meta: true);
    expect(h.clip.text, '- 제주\n');
    // 맵 선택 상태가 아니면 브라우저 기본 동작: 대화상자·메뉴, 잠금·아웃라인 조합, 제목 조합, 편집 중
    data = null;
    h.modalFlag = true;
    expect(h.router.onBrowserCopy(true, put), isFalse);
    expect(h.router.onBrowserPaste('- x\n'), isFalse);
    h.modalFlag = false;
    h.busyFlag = true;
    expect(h.router.onBrowserCopy(true, put), isFalse);
    h.busyFlag = false;
    await compose(t, '가', 0);
    expect(h.edit.composing, isTrue);
    expect(h.router.onBrowserCopy(true, put), isFalse);
    expect(h.router.onBrowserPaste('- x\n'), isFalse);
    await commit(t, '가');
    expect(h.edit.editing, isTrue);
    expect(h.router.onBrowserCopy(true, put), isFalse);
    expect(data, isNull);
    expect(h.text, sample);
  });
}
