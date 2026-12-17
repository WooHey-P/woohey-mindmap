// .whmind 트리 아웃라인: 행 = 노드, 키로 이동·추가·고치기·들여쓰기·옮기기·지우기·실행 취소, 맵 선택과 동기.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ValueKey, TextField;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/outline/outline_tree.dart';

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<AppEnv> openTree(WidgetTester t) async {
  final d = m.TDoc(root: m.TNode(title: '루트', children: [
    m.TNode(title: '하나', note: '첫 메모 줄\n둘째 줄', style: {'fill': 'red'}),
    m.TNode(title: '둘', children: [m.TNode(title: '셋')]),
  ]));
  final fa = FakeAccess()..set('map.whmind', m.encodePackage(m.Package(d, const {})));
  final e = await pumpApp(t, fa: fa);
  fa.queue.add('map.whmind');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  await press(t, LogicalKeyboardKey.backslash, meta: true); // 아웃라인 열기
  await press(t, LogicalKeyboardKey.f6); // 아웃라인으로
  return e;
}

WhSession ws(AppEnv e) => e.c.s as WhSession;
List<String> titles(AppEnv e) => [for (final n in ws(e).t.tree.children) n.title];

void main() {
  testWidgets('트리 목록: 행 = 노드(메모 미리보기), 커서 이동이 맵 선택을 따라 옮긴다', (t) async {
    final e = await openTree(t);
    expect(find.byType(OutlineTreePanel), findsOneWidget);
    expect(e.c.outlineTree.hasFocus, true);
    expect(find.text('하나'), findsWidgets);
    expect(find.text('첫 메모 줄'), findsOneWidget); // 메모 첫 줄 미리보기
    expect(find.textContaining('mm:'), findsNothing);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(ws(e).t.nodeOf(e.c.s!.selection)!.title, '하나');
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(ws(e).t.nodeOf(e.c.s!.selection)!.title, '셋');
    await press(t, LogicalKeyboardKey.arrowLeft); // 부모로
    expect(ws(e).t.nodeOf(e.c.s!.selection)!.title, '둘');
    await press(t, LogicalKeyboardKey.arrowLeft); // 접기(파일 접힘)
    expect(ws(e).t.tree.children[1].folded, true);
    expect(find.text('셋'), findsNothing);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(find.text('셋'), findsWidgets);
    await close(t, e);
  }, variant: mac);

  testWidgets('Enter 새 노드 · F2·글자 제목 · Tab 들여쓰기 · ⌥↑ 옮기기 · ⌫ 지우기 · ⌘Z 한 번씩', (t) async {
    final e = await openTree(t);
    await press(t, LogicalKeyboardKey.arrowDown); // 하나
    await press(t, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('outline-tree-new')), findsOneWidget);
    await t.enterText(find.byType(TextField).last, '새 노드');
    await press(t, LogicalKeyboardKey.enter);
    expect(titles(e), ['하나', '새 노드', '둘']);
    expect(ws(e).t.nodeOf(e.c.s!.selection)!.title, '새 노드');
    await press(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(TextField).last, '고친 노드');
    await press(t, LogicalKeyboardKey.enter);
    expect(titles(e), ['하나', '고친 노드', '둘']);
    await press(t, LogicalKeyboardKey.tab); // 하나의 자식으로
    expect(titles(e), ['하나', '둘']);
    expect(ws(e).t.tree.children[0].children.single.title, '고친 노드');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(titles(e), ['하나', '고친 노드', '둘']);
    await press(t, LogicalKeyboardKey.arrowUp, alt: true);
    expect(titles(e), ['고친 노드', '하나', '둘']);
    await press(t, LogicalKeyboardKey.backspace);
    expect(titles(e), ['하나', '둘']);
    // 꾸밈 있는 노드 제목 고치기: 스타일 보존
    await press(t, LogicalKeyboardKey.arrowUp);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(ws(e).t.nodeOf(e.c.s!.selection)!.title, '하나');
    await press(t, LogicalKeyboardKey.keyA); // 글자 = 새로 쓰기
    await t.enterText(find.byType(TextField).last, '에이');
    await press(t, LogicalKeyboardKey.enter);
    expect(ws(e).t.tree.children[0].title, '에이');
    expect(ws(e).t.tree.children[0].style, {'fill': 'red'});
    await close(t, e);
  }, variant: mac);

  testWidgets('Esc는 맵으로, 맵에서 고른 노드로 목록 커서가 따라온다', (t) async {
    final e = await openTree(t);
    await press(t, LogicalKeyboardKey.escape);
    expect(e.c.outlineTree.hasFocus, false);
    await press(t, LogicalKeyboardKey.arrowRight); // 맵: 하나
    await press(t, LogicalKeyboardKey.arrowDown); // 둘
    final id = e.c.s!.selection;
    expect(e.c.outlineTree.cursor, id);
    await press(t, LogicalKeyboardKey.f6);
    await press(t, LogicalKeyboardKey.arrowDown); // 목록: 셋
    expect(ws(e).t.nodeOf(e.c.s!.selection)!.title, '셋');
    await close(t, e);
  }, variant: mac);

  testWidgets('미확정 트리 제목은 ⌘S에서 확정·저장, 「저장 안 됨」·백업 초안에 든다', (t) async {
    final e = await openTree(t);
    await press(t, LogicalKeyboardKey.arrowDown); // 하나
    await press(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(TextField).last, '미확정');
    expect(e.c.unsaved, true);
    expect(e.c.hasDraft(), true);
    expect(e.c.drafts().single['text'], '미확정');
    await press(t, LogicalKeyboardKey.escape); // 맵으로 나가도 입력은 남는다(확정 안 함)
    // 이 시점 Esc는 입력 취소 — 다시 열어 ⌘S
    await press(t, LogicalKeyboardKey.f6);
    await press(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(TextField).last, '저장될 제목');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await e.c.flow.backupIdle();
    await t.pumpAndSettle();
    expect(m.decodePackage(e.fa.get('map.whmind')!).doc.root.children[0].title, '저장될 제목');
    expect(e.c.outlineTree.editing, isNull);
    await close(t, e);
  }, variant: mac);

  testWidgets('권장 5·사소 9: ⇧글자로 바로 쓰기, 루트 Enter의 입력 행은 목록 끝', (t) async {
    final e = await openTree(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA, character: 'A');
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    expect(e.c.outlineTree.editing, isNotNull);
    expect(e.c.outlineTree.editor.text, 'A');
    await press(t, LogicalKeyboardKey.escape);
    await press(t, LogicalKeyboardKey.enter); // 루트
    final rows = e.c.outlineTree.rows();
    final newRow = t.getTopLeft(find.byKey(const ValueKey('outline-tree-new')));
    final lastRow = t.getTopLeft(find.text(rows.last.n.title).last);
    expect(newRow.dy, greaterThan(lastRow.dy));
    await close(t, e);
  }, variant: mac);

  testWidgets('트리 제목 입력을 Esc로 취소하면 백업의 미확정 제목도 지운다', (t) async {
    final e = await openTree(t);
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(TextField).last, '취소할 글');
    await t.runAsync(() => e.c.flow.backupIdle());
    expect(e.st.backups.values.single['editing'], isNotEmpty);
    await press(t, LogicalKeyboardKey.escape);
    await t.runAsync(() => e.c.flow.backupIdle());
    expect(e.st.backups, isEmpty); // 깨끗한 문서 + 초안 없음 = 백업 지움
    await close(t, e);
  }, variant: mac);

  testWidgets('루트 Enter 입력 행은 첫 단계 깊이(마지막 손자 깊이가 아님)', (t) async {
    final e = await openTree(t);
    await press(t, LogicalKeyboardKey.enter); // 루트
    final fresh = t.getTopLeft(find.descendant(of: find.byKey(const ValueKey('outline-tree-new')), matching: find.byType(TextField)));
    final one = t.getTopLeft(find.text('하나').last);
    expect((fresh.dx - one.dx).abs(), lessThan(2));
    await close(t, e);
  }, variant: mac);

  testWidgets('이미 고친 문서에서 취소하면 본문 백업은 남고 초안만, 같은 제목으로 Enter도 초안 정리', (t) async {
    final e = await openTree(t);
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(TextField).last, '바뀐 하나');
    await press(t, LogicalKeyboardKey.enter); // 문서 dirty
    await press(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(TextField).last, '버릴 글');
    await t.runAsync(() => e.c.flow.backupIdle());
    await press(t, LogicalKeyboardKey.escape);
    await t.runAsync(() => e.c.flow.backupIdle());
    final b = e.st.backups.values.single;
    expect(b['editing'] ?? const [], isEmpty);
    expect(b['text'], contains('바뀐 하나'));
    // 같은 제목으로 Enter(명령 없음)도 초안을 정리
    await press(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(TextField).last, '바뀐 하나 ');
    await t.runAsync(() => e.c.flow.backupIdle());
    await t.enterText(find.byType(TextField).last, '바뀐 하나');
    await press(t, LogicalKeyboardKey.enter);
    await t.runAsync(() => e.c.flow.backupIdle());
    expect(e.st.backups.values.single['editing'] ?? const [], isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('제목 입력 중 한글 조합 Enter 한 번 = 조합이 끝나면 확정', (t) async {
    final e = await openTree(t);
    await press(t, LogicalKeyboardKey.arrowDown); // 하나
    await press(t, LogicalKeyboardKey.f2);
    await t.enterText(find.byType(TextField).last, '');
    t.testTextInput.updateEditingValue(const TextEditingValue(text: '가', selection: TextSelection.collapsed(offset: 1), composing: TextRange(start: 0, end: 1)));
    await t.pump();
    await press(t, LogicalKeyboardKey.enter); // 조합 중
    expect(titles(e), ['하나', '둘']);
    t.testTextInput.updateEditingValue(const TextEditingValue(text: '가', selection: TextSelection.collapsed(offset: 1)));
    await t.pump();
    await t.pump();
    expect(titles(e), ['가', '둘']);
    expect(e.c.outlineTree.editing, isNull);
    await close(t, e);
  }, variant: mac);

  testWidgets('아웃라인에서 떠 있는 토픽 행 Enter = 자식(맵과 같게)', (t) async {
    final d = m.TDoc(root: m.TNode(title: '루트', children: [m.TNode(title: '하나'), m.TNode(id: 'n_f', title: '쪽지', style: {'float': {'x': 300.0, 'y': -100.0}})]));
    final fa = FakeAccess()..set('map.whmind', m.encodePackage(m.Package(d, const {})));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('map.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await press(t, LogicalKeyboardKey.backslash, meta: true);
    await press(t, LogicalKeyboardKey.f6);
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.arrowDown); // 쪽지
    expect(e.c.s!.selection, 'n_f');
    await press(t, LogicalKeyboardKey.enter);
    await t.enterText(find.byType(TextField).last, '세부');
    await press(t, LogicalKeyboardKey.enter);
    expect([for (final c in ws(e).t.nodeOf('n_f')!.children) c.title], ['세부']);
    expect(titles(e), ['하나', '쪽지']);
    await close(t, e);
  }, variant: mac);
}
