// 편집 화면 통합(조정자 규칙): 열기 → 제목 편집 → 저장은 그 줄만, 아웃라인 ⌘\·F6·타이핑 동기, 메모 ⌥Enter 적용,
// 도움말 ⌘/, 미저장 전환 취소, 레이아웃 전환, 상단 바·파일 메뉴 포커스 규칙. 메모리 파일만 — 실제 사용자 파일 없음.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/mindmap_core.dart' hide Clip, Path, Range, titleLines;
import 'package:woohey_mindmap/app/hints.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/flow.dart';
import 'package:woohey_mindmap/map/edit_session.dart';
import 'package:woohey_mindmap/note/note_panel.dart';
import 'package:woohey_mindmap/outline/outline_view.dart';

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

// BOM + CRLF: 저장은 고친 줄만 바뀌고 형식은 그대로여야 한다
const fixture = '﻿# 메모\r\n\r\n- 하나\r\n- 둘\r\n  - 셋\r\n';

Future<AppEnv> openFixture(WidgetTester t) async {
  final fa = FakeAccess()..set('memo.md', utf(fixture));
  final e = await pumpApp(t, fa: fa);
  fa.queue.add('memo.md');
  await press(t, LogicalKeyboardKey.keyO, meta: true); // 첫 화면에서 ⌘O
  expect(e.c.fileName, 'memo.md');
  return e;
}

String? idOf(DocSession s, String title) {
  String? hit;
  void walk(MNode n) {
    if (hit == null && n.title == title) hit = s.idOf(n);
    n.children.forEach(walk);
  }

  walk(s.tree);
  return hit;
}

void main() {
  testWidgets('파일 열기 → 제목 고치기 → ⌘S는 그 줄만 쓴다(BOM·CRLF 그대로)', (t) async {
    final e = await openFixture(t);
    final c = e.c;
    expect(c.saveStatus, SaveStatus.saved);
    expect(c.s!.selectedNode.title, '메모');
    expect(c.edit.focusNode.hasFocus, true); // 맵 입력 대상(armed)
    expect(c.hint.key, HintKey.root);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(c.s!.selectedNode.title, '하나');
    expect(c.live, '하나, 2단계, 선택됨');
    await type(t, '하나!');
    expect(c.hint.key, HintKey.edit);
    await press(t, LogicalKeyboardKey.enter);
    expect(c.saveStatus, SaveStatus.dirty);
    expect(c.windowTitle, '● memo.md — woohey mindmap');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await c.flow.backupIdle();
    await t.pumpAndSettle();
    expect(e.fa.get('memo.md'), [0xef, 0xbb, 0xbf, ...utf('# 메모\r\n\r\n- 하나!\r\n- 둘\r\n  - 셋\r\n')]);
    expect(c.saveStatus, SaveStatus.saved);
    expect(e.st.backups, isEmpty); // 저장 뒤 백업 정리
    await close(t, e);
  }, variant: mac);

  testWidgets('아웃라인: ⌘\\ 열기(포커스는 맵) → F6 → 타이핑이 150ms 뒤 맵에 → Esc 맵 → ⌘\\ 닫기', (t) async {
    final e = await openFixture(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.backslash, meta: true);
    expect(c.outlineOpen, true);
    expect(find.byType(OutlinePanel), findsOneWidget);
    expect(c.edit.focusNode.hasFocus, true);
    expect(c.hint.extra.map((x) => x.$1), ['F6', '⌘\\']);
    await press(t, LogicalKeyboardKey.f6);
    expect(c.outline.hasFocus, true);
    expect(c.hint.key, HintKey.outline2);
    final next = '${c.s!.text}- 넷\n';
    await type(t, next);
    expect(c.s!.text, next);
    expect(idOf(c.s!, '넷'), isNotNull);
    await t.pump(const Duration(milliseconds: 200)); // 아웃라인 타이핑 → 맵 선택·렌더는 150ms 뒤
    expect(c.s!.selectedNode.title, '넷');
    expect(c.view.has(c.s!.selection), true);
    await press(t, LogicalKeyboardKey.escape);
    expect(c.outline.hasFocus, false);
    expect(c.edit.focusNode.hasFocus, true);
    expect(c.outlineOpen, true); // 패널은 열린 채
    await press(t, LogicalKeyboardKey.backslash, meta: true);
    expect(c.outlineOpen, false);
    expect(find.byType(OutlinePanel), findsNothing);
    expect(c.edit.focusNode.hasFocus, true);
    await close(t, e);
  }, variant: mac);

  testWidgets('메모: ⌥Enter 열기 → 입력 → ⌥Enter 적용(실행 취소 한 번) → 연 노드로', (t) async {
    final e = await openFixture(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(c.s!.selectedNode.title, '둘');
    await press(t, LogicalKeyboardKey.enter, alt: true);
    expect(c.note.open, true);
    expect(c.note.hasFocus, true);
    expect(c.hint.key, HintKey.memo);
    expect(c.hint.items().firstWhere((i) => i.$1 == 'Esc').$2, '적용하고 「둘」로');
    expect(find.byType(NotePanelView), findsOneWidget);
    await type(t, '메모 내용');
    expect(c.saveStatus, SaveStatus.dirty); // 열린 미확정 입력도 「저장 안 됨」
    await press(t, LogicalKeyboardKey.enter, alt: true);
    expect(c.note.open, false);
    expect(c.s!.text, '# 메모\n\n- 하나\n- 둘\n\n  메모 내용\n\n  - 셋\n');
    expect(c.s!.selectedNode.title, '둘');
    expect(c.edit.focusNode.hasFocus, true);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(c.s!.text, '# 메모\n\n- 하나\n- 둘\n  - 셋\n');
    await close(t, e);
  }, variant: mac);

  testWidgets('도움말: ⌘/ 열고 ⌘/·Esc로 닫기, 편집 중이면 초안을 확정하지 않고 닫으면 이어 씀, 힌트 바 끄기', (t) async {
    final e = await openFixture(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.slash, meta: true);
    expect(find.text('단축키'), findsOneWidget);
    expect(find.text('자주 쓰는 키'), findsOneWidget);
    expect(focusIn(const ValueKey('help-close')), true);
    await press(t, LogicalKeyboardKey.slash, meta: true);
    expect(find.text('단축키'), findsNothing);
    expect(c.edit.focusNode.hasFocus, true);
    await press(t, LogicalKeyboardKey.arrowRight);
    await type(t, '초안');
    await press(t, LogicalKeyboardKey.slash, meta: true);
    expect(find.text('단축키'), findsOneWidget);
    expect(c.edit.mode, EditMode.replace);
    // 힌트 바 끄기(보는 사람 기기에 저장)
    expect(find.byType(HintBar), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('help-hint')));
    await t.tap(find.byKey(const ValueKey('help-hint')));
    await t.pumpAndSettle();
    expect(e.platform.hint, false);
    expect(find.byType(HintBar), findsNothing);
    await press(t, LogicalKeyboardKey.escape);
    expect(find.text('단축키'), findsNothing);
    expect(c.edit.mode, EditMode.replace);
    expect(c.edit.focusNode.hasFocus, true);
    expect(c.edit.controller.text, '초안');
    expect(c.s!.text, fixture.replaceAll('\r', '').substring(1)); // 확정하지 않았다
    await press(t, LogicalKeyboardKey.enter);
    expect(c.s!.selectedNode.title, '초안');
    await close(t, e);
  }, variant: mac);

  testWidgets('미저장 상태에서 ⌘O: 「저장하지 않은 변경이 있습니다」 버튼 순서·시작 포커스, Esc = 취소면 그대로', (t) async {
    final e = await openFixture(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.arrowRight);
    await type(t, '바꿈');
    await press(t, LogicalKeyboardKey.enter);
    final text = c.s!.text;
    final s = c.s;
    e.fa.set('other.md', utf('# 다른\n'));
    e.fa.queue.add('other.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(find.text('저장하지 않은 변경이 있습니다'), findsOneWidget);
    final xs = [for (final l in ['취소', '변경 버리기…', '저장']) t.getCenter(find.text(l)).dx];
    expect(xs[0] < xs[1] && xs[1] < xs[2], true); // 왼쪽부터 취소 — 대안 — 기본
    expect(focusIn(const ValueKey('dlg-save')), true);
    expect(c.locked, true);
    expect(find.text('파일 전환 중… 입력을 잠시 막습니다'), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    expect(find.text('저장하지 않은 변경이 있습니다'), findsNothing);
    expect(c.locked, false);
    expect(identical(c.s, s), true);
    expect(c.s!.text, text);
    expect(c.s!.selectedNode.title, '바꿈');
    expect(e.fa.queue, ['other.md']); // 피커를 열지 않았다
    expect(c.saveStatus, SaveStatus.dirty);
    expect(c.edit.focusNode.hasFocus, true);
    // 다시: 변경 버리기… → 확인 → 다른 파일
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await t.tap(find.byKey(const ValueKey('dlg-discard')));
    await t.pumpAndSettle();
    expect(find.text('저장하지 않은 변경을 버릴까요?'), findsOneWidget);
    expect(focusIn(const ValueKey('dlg-cancel')), true); // 데이터를 잃는 확인은 취소가 시작 포커스
    await t.tap(find.byKey(const ValueKey('dlg-ok')));
    await t.pumpAndSettle();
    expect(c.fileName, 'other.md');
    expect(c.s!.text, '# 다른\n');
    expect(c.edit.focusNode.hasFocus, true);
    await close(t, e);
  }, variant: mac);

  testWidgets('레이아웃 전환(버튼·⇧⌘L)은 원문 그대로, 상단 바 포커스: Esc → 파일 버튼, 상단 바 Esc → 맵, ⇧Tab → 도움말, 파일 메뉴 Esc', (t) async {
    final e = await openFixture(t);
    final c = e.c;
    final text = c.s!.text;
    await t.tap(find.byKey(const ValueKey('btn-layout')));
    await t.pumpAndSettle();
    expect(c.layoutName, '왼쪽 트리');
    expect(find.bySemanticsLabel('레이아웃 전환, 현재 왼쪽 트리'), findsOneWidget);
    expect(c.view.layout!.nodes.values.where((p) => p.parent != null).every((p) => p.left), true);
    expect(c.s!.text, text);
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true);
    expect(c.layoutName, '양쪽 방사형');
    expect(c.view.side, true);
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true);
    expect(c.layoutName, '아래로 조직도');
    expect(c.view.layout!.down, true);
    expect(c.view.layout!.up, false);
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true);
    expect(c.layoutName, '위로 조직도');
    expect(c.view.layout!.up, true);
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true);
    expect(c.layoutName, '오른쪽 트리');
    expect(c.s!.text, text);
    // 포커스 이동 규칙
    await press(t, LogicalKeyboardKey.escape);
    expect(c.fileButton.hasFocus, true);
    expect(c.s!.selectedNode.title, '메모');
    await press(t, LogicalKeyboardKey.escape);
    expect(c.edit.focusNode.hasFocus, true);
    await press(t, LogicalKeyboardKey.tab, shift: true);
    expect(c.helpButton.hasFocus, true);
    // 파일 메뉴: ↓로 열면 첫 항목, Esc → 파일 버튼, 한 번 더 Esc → 맵
    c.fileButton.requestFocus();
    await t.pump();
    final sem = t.ensureSemantics();
    expect(t.getSemantics(find.byKey(const ValueKey('btn-file'))), isSemantics(hasExpandedState: true, isExpanded: false));
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(c.menuOpen, true);
    expect(t.getSemantics(find.byKey(const ValueKey('btn-file'))), isSemantics(hasExpandedState: true, isExpanded: true));
    sem.dispose();
    expect(find.text('다른 이름으로 저장…'), findsOneWidget);
    expect(find.text('최근 파일'), findsOneWidget);
    expect(c.hint.key, HintKey.menu);
    expect(c.modalOpen(), true);
    await press(t, LogicalKeyboardKey.keyS, meta: true); // 메뉴가 열려 있으면 전역 키 없음
    expect(find.text('저장할 파일 이름'), findsNothing);
    await press(t, LogicalKeyboardKey.escape);
    expect(c.menuOpen, false);
    expect(c.fileButton.hasFocus, true);
    await press(t, LogicalKeyboardKey.escape);
    expect(c.edit.focusNode.hasFocus, true);
    await close(t, e);
  }, variant: mac);

  // 웹의 기본 단축키는 Enter를 ButtonActivateIntent로 보낸다(ActivateIntent는 Space뿐) — 웹 실기기에서 Enter가 버튼·메뉴를 누르지 못하던 결함
  testWidgets('웹 Enter(ButtonActivateIntent): 상단 바 버튼·대화상자 버튼·파일 메뉴 항목이 눌린다', (t) async {
    final e = await openFixture(t);
    final c = e.c;
    Future<void> webEnter() async {
      Actions.maybeInvoke(FocusManager.instance.primaryFocus!.context!, const ButtonActivateIntent());
      await t.pumpAndSettle();
    }

    await press(t, LogicalKeyboardKey.tab, shift: true);
    expect(c.helpButton.hasFocus, true);
    await webEnter(); // 도움말 열기
    expect(find.text('단축키'), findsOneWidget);
    await webEnter(); // 시작 포커스 「닫기」
    expect(find.text('단축키'), findsNothing);
    c.fileButton.requestFocus();
    await t.pump();
    await webEnter(); // 파일 메뉴 열기 → 첫 항목 「새 맵」
    expect(c.menuOpen, true);
    await webEnter();
    expect(c.menuOpen, false);
    expect(c.fileName, '제목 없음');
    await close(t, e);
  }, variant: mac);

  testWidgets('복구: 저장 안 한 편집이 백업에 남고, 다시 열면 「저장하지 않은 편집이 있습니다」 → 복구하면 미확정 제목도 입력란에', (t) async {
    final e = await openFixture(t);
    await press(t, LogicalKeyboardKey.arrowRight);
    await type(t, '확정');
    await press(t, LogicalKeyboardKey.enter);
    await press(t, LogicalKeyboardKey.arrowDown);
    await type(t, '미확정');
    await e.c.flow.backupIdle();
    await t.pumpAndSettle();
    expect(e.c.backupState, BackupState.done);
    expect(find.text('백업됨'), findsOneWidget);
    await close(t, e);
    final e2 = await pumpApp(t, fa: e.fa, st: e.st);
    e2.fa.queue.add('memo.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(find.text('저장하지 않은 편집이 있습니다'), findsOneWidget);
    expect(focusIn(const ValueKey('dlg-restore')), true);
    await press(t, LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    final c = e2.c;
    expect(c.s!.text, '# 메모\n\n- 확정\n- 둘\n  - 셋\n');
    expect(c.edit.mode, EditMode.append);
    expect(c.edit.controller.text, '미확정');
    expect(c.edit.focusNode.hasFocus, true);
    await press(t, LogicalKeyboardKey.enter);
    expect(c.s!.text, '# 메모\n\n- 확정\n- 미확정\n  - 셋\n');
    await close(t, e2);
  }, variant: mac);

  testWidgets('제목 편집 중 ⌘O를 취소하면 원문 불변, 제목 초안·캐럿·포커스 그대로', (t) async {
    final e = await pumpApp(t);
    e.fa.set('probe.md', utf('# 뿌리\n\n- A\n- B\n'));
    e.fa.queue.add('probe.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await press(t, LogicalKeyboardKey.space);
    await type(t, '초안');
    e.c.edit.controller.selection = const TextSelection.collapsed(offset: 1);
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await press(t, LogicalKeyboardKey.escape);
    expect(e.text, '# 뿌리\n\n- A\n- B\n');
    expect(e.c.edit.draft, '초안');
    expect(e.c.edit.controller.selection.baseOffset, 1);
    expect(e.c.edit.focusNode.hasFocus, isTrue);
    await close(t, e);
  });
}
