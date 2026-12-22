// 앱 부팅·첫 화면·첫 저장(새 맵 흐름). 메모리 파일만 — 실제 사용자 파일 없음.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/flow.dart';
import 'package:woohey_mindmap/file/instance.dart';
import 'package:woohey_mindmap/map/edit_session.dart';
import 'package:woohey_mindmap/app/hints.dart';

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  testWidgets('첫 화면 → 새 맵(Enter) → 루트 제목 → Tab 자식 → ⌘S 첫 저장: 폴더 취소·이름 취소는 그대로, 저장하면 그 바이트', (t) async {
    final e = await pumpApp(t);
    final c = e.c;
    expect(c.screen, Screen.welcome);
    expect(find.text('woohey mindmap'), findsOneWidget);
    expect(find.textContaining('내 .md 파일을 키보드로 펼치는 마인드맵'), findsOneWidget);
    expect(focusIn(const ValueKey('welcome-new')), true); // 시작 포커스 = 새 맵
    await press(t, LogicalKeyboardKey.enter);
    expect(c.screen, Screen.editor);
    expect(c.edit.mode, EditMode.replace); // Enter 한 번이면 루트 제목 입력
    expect(c.hint.key, HintKey.rootfirst);
    await type(t, '여행');
    await press(t, LogicalKeyboardKey.tab);
    expect(c.edit.mode, EditMode.pending);
    await type(t, '제주');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.text, '# 여행\n\n- 제주\n');
    expect(c.s!.selectedNode.title, '제주');
    expect(c.saveStatus, SaveStatus.dirty);
    expect(find.text('저장 안 됨'), findsOneWidget);

    // 폴더 선택 취소: 내용·선택·「저장 안 됨」 그대로
    e.fa.dirCancel = true;
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    expect(e.fa.dirPicks, 1);
    expect(e.text, '# 여행\n\n- 제주\n');
    expect(c.saveStatus, SaveStatus.dirty);
    // 이름 입력 Esc: 그대로, 포커스는 맵 입력란으로
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    expect(find.text('저장할 파일 이름'), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const ValueKey('dlg-name'))).controller!.text, '여행.md');
    await press(t, LogicalKeyboardKey.escape);
    expect(find.text('저장할 파일 이름'), findsNothing);
    expect(e.fa.files, isEmpty);
    expect(c.saveStatus, SaveStatus.dirty);
    expect(c.s!.selectedNode.title, '제주');
    expect(c.edit.focusNode.hasFocus, true);
    // Enter로 저장
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await c.flow.backupIdle();
    await t.pumpAndSettle();
    expect(e.fa.get('여행.md'), utf('# 여행\n\n- 제주\n'));
    expect(c.saveStatus, SaveStatus.saved);
    expect(c.fileName, '여행.md');
    expect(c.windowTitle, '여행.md — woohey mindmap');
    expect(c.edit.focusNode.hasFocus, true);
    await close(t, e);
  }, variant: mac);

  // 새 맵은 루트 제목이 이름, 「파일로 저장…」 한 번이면 그다음부터 자동 저장(「자동 저장 대기」 → 「저장됨」)
  testWidgets('새 맵: 이름 = 루트 제목, 「파일로 저장…」 → 자동 저장 안내, 편집하면 「자동 저장 대기」 뒤 3초 후 저장', (t) async {
    AppController.autoSaveDelay = const Duration(seconds: 3);
    addTearDown(() => AppController.autoSaveDelay = null);
    final e = await pumpApp(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.enter);
    expect(c.fileName, '제목 없음');
    await type(t, '여행');
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '제주');
    await press(t, LogicalKeyboardKey.enter);
    await t.pump(const Duration(seconds: 4)); // 파일이 없으면 자동 저장하지 않는다
    expect(e.fa.files, isEmpty);
    expect(c.fileName, '여행');
    expect(find.text('저장 안 됨'), findsOneWidget);
    expect(find.byKey(const ValueKey('btn-save-file')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('btn-save-file')));
    await t.pumpAndSettle();
    expect(find.text('저장할 파일 이름'), findsOneWidget);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await c.flow.backupIdle();
    await t.pump();
    expect(e.fa.get('여행.md'), utf('# 여행\n\n- 제주\n'));
    expect(c.saveStatus, SaveStatus.saved);
    expect(c.toastMsg, contains('3초 뒤 자동 저장'));
    expect(find.byKey(const ValueKey('btn-save-file')), findsNothing);

    c.focusMap();
    await t.pump();
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '성산');
    await press(t, LogicalKeyboardKey.enter);
    expect(find.text('자동 저장 대기'), findsOneWidget);
    expect(find.text('저장 안 됨'), findsNothing);
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(c.saveStatus, SaveStatus.saved);
    expect(utf8.decode(e.fa.get('여행.md')!), contains('성산'));
    await close(t, e);
  }, variant: mac);

  testWidgets('다른 인스턴스가 쓰는 중: 안내만(파일 기능 없음) → 놓으면 첫 화면', (t) async {
    final inst = FakeInstance(free: false);
    final fa = FakeAccess()..set('a.md', utf('# A\n'));
    fa.queue.add('a.md');
    final e = await pumpApp(t, fa: fa, inst: inst);
    expect(e.c.screen, Screen.busy);
    expect(find.text(webBusyTitle), findsOneWidget);
    expect(find.text(webBusyBody), findsOneWidget);
    expect(e.c.flow.active, false);
    expect(await e.c.flow.open(), false); // 잠금 없는 인스턴스는 열지 않는다
    expect(fa.queue, ['a.md']);
    expect(() => e.st.checkWrite(), throwsStateError);
    inst.release();
    await t.pumpAndSettle();
    expect(e.c.screen, Screen.welcome);
    expect(e.st.writable, true);
    expect(focusIn(const ValueKey('welcome-new')), true);
    await close(t, e);
  }, variant: mac);

  testWidgets('미지원 브라우저: 안내 한 장만', (t) async {
    final e = await pumpApp(t, fa: FakeAccess()..isSupported = false);
    expect(e.c.screen, Screen.unsupported);
    expect(find.text(unsupportedTitle), findsOneWidget);
    expect(find.text(unsupportedBody), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('최근 파일: ↑↓ 이동, 사라진 파일은 안내 + [다시 찾기…][목록에서 지우기], 백업은 「복구할 수 있는 새 맵」으로', (t) async {
    final fa = FakeAccess()
      ..set('a.md', utf('# A\n'))
      ..set('b.md', utf('# B\n'));
    final e = await pumpApp(t, fa: fa);
    // 두 파일을 한 번씩 열어 최근 목록을 만든다
    for (final n in ['a.md', 'b.md']) {
      fa.queue.add(n);
      await e.c.flow.open();
      await t.pumpAndSettle();
    }
    // b를 고친 뒤 백업만 남기고 첫 화면으로 다시(새 앱)
    await type(t, 'B2');
    await press(t, LogicalKeyboardKey.enter);
    await e.c.flow.backupIdle();
    await close(t, e);
    fa.remove('b.md');
    final e2 = await pumpApp(t, fa: fa, st: e.st);
    expect(find.text('최근 파일'), findsOneWidget);
    expect(find.text('b.md'), findsOneWidget);
    expect(find.text('a.md'), findsOneWidget);
    await press(t, LogicalKeyboardKey.tab); // 파일 열기
    await press(t, LogicalKeyboardKey.tab); // 첫 최근 파일(b)
    final rows = e2.st.recents.values.toList()..sort((a, b) => b.openedAt.compareTo(a.openedAt));
    expect(focusIn(ValueKey('recent-${rows[0].docId}')), true);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(focusIn(ValueKey('recent-${rows[1].docId}')), true);
    await press(t, LogicalKeyboardKey.arrowDown); // 끝에서 처음으로
    expect(focusIn(ValueKey('recent-${rows[0].docId}')), true);
    await press(t, LogicalKeyboardKey.enter); // 사라진 b
    expect(find.text('b.md — 파일을 찾을 수 없습니다'), findsOneWidget);
    expect(find.text('다시 찾기…'), findsOneWidget);
    expect(find.text('복구할 수 있는 새 맵'), findsOneWidget);
    expect(find.textContaining('b 백업'), findsOneWidget);
    expect(e2.c.screen, Screen.welcome);
    await press(t, LogicalKeyboardKey.tab); // 다시 찾기… 다음 = 목록에서 지우기
    await press(t, LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('b.md — 파일을 찾을 수 없습니다'), findsNothing);
    expect(e2.st.recents.length, 1);
    expect(focusIn(const ValueKey('welcome-new')), true);
    await close(t, e2);
  }, variant: mac);
}
