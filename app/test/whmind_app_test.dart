// .whmind 앱 경로: 지금 맵 화면이 트리 세션 위에서 동작 — 열기·편집·꾸밈·실행 취소·저장(패키지 바이트)·dirty.
// 메모리 파일만.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ValueKey;
import 'package:mindmap_core/mindmap_core.dart' show RemoveOp, MoveSiblingOp, RenameOp, ExecFail, ExecOk, Sel;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/assets.dart' show ImageInput;
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/app/welcome.dart' show firstLine;

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Uint8List sample() {
  final d = m.TDoc(root: m.TNode(title: '루트', children: [
    m.TNode(title: '하나', style: {'fill': 'red', 'x-future': true}),
    m.TNode(title: '둘', note: '메모', children: [m.TNode(title: '셋')]),
  ]));
  d.boundaries.add({'id': 'b_1', 'node': d.root.children[1].id, 'label': '경계'});
  return m.encodePackage(m.Package(d, const {}));
}

Future<AppEnv> openWh(WidgetTester t, [Uint8List? bytes]) async {
  final fa = FakeAccess()..set('map.whmind', bytes ?? sample());
  final e = await pumpApp(t, fa: fa);
  fa.queue.add('map.whmind');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  expect(e.c.s, isA<WhSession>());
  return e;
}

m.TDoc saved(AppEnv e) => m.decodePackage(e.fa.get('map.whmind')!).doc;

void main() {
  test('첫 화면 복구 목록 이름: 루트 제목의 꾸밈 주석(일정·색)은 뗀다', () {
    expect(firstLine('# Plan <!-- mm: end=2027-01-06 -->\n\n- 가\n'), 'Plan');
    expect(firstLine('# 계획\n'), '계획');
  });

  testWidgets('열기: 트리가 맵에 그대로(꾸밈은 투영 주석으로 — 맵에는 안 보임), 저장 상태', (t) async {
    final e = await openWh(t);
    final c = e.c;
    expect(c.s!.tree.children.map((n) => n.title).toList(), ['하나 <!-- mm: fill=red -->', '둘 <!-- mm: boundary=경계 -->']);
    expect(find.text('하나', findRichText: true), findsOneWidget);
    expect(find.textContaining('mm:', findRichText: true), findsNothing);
    expect(c.s!.dirty, false);
    expect(c.view.layout!.decos.where((d) => !d.summary), hasLength(1)); // 경계 상자
    await close(t, e);
  }, variant: mac);

  testWidgets('편집 → ⌘S: 패키지로 저장, 꾸밈·모르는 키 보존, 실행 취소로 저장 상태면 깨끗', (t) async {
    final e = await openWh(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.arrowRight); // 하나
    await type(t, '첫째');
    await press(t, LogicalKeyboardKey.enter);
    expect(c.s!.dirty, true);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(c.s!.dirty, false); // 저장 내용과 같아지면 깨끗
    await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '자식');
    await press(t, LogicalKeyboardKey.enter);
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await c.flow.backupIdle();
    await t.pumpAndSettle();
    expect(c.s!.dirty, false);
    final d = saved(e);
    final one = d.root.children[0];
    expect(one.title, '첫째');
    expect(one.style, {'fill': 'red', 'x-future': true}); // 덮어쓰기 편집에도 스타일·모르는 키 보존
    expect(one.children.single.title, '자식');
    expect(d.boundaries.single['label'], '경계');
    await close(t, e);
  }, variant: mac);

  testWidgets('꾸밈 패널 = 스타일 필드로 저장(주석 아님), 접기는 저장 대상', (t) async {
    final e = await openWh(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    await t.tap(find.byKey(const ValueKey('deco-scope-one')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('deco-fill-blue')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('deco-summary')), '요약');
    await submit(t); // 반영하고 맵으로
    await press(t, LogicalKeyboardKey.arrowDown); // 둘
    c.s!.toggleFold(c.s!.selection);
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await c.flow.backupIdle();
    await t.pumpAndSettle();
    final d = saved(e);
    expect(d.root.children[0].title, '하나');
    expect(d.root.children[0].style!['fill'], 'blue');
    expect(d.summaryOf(d.root.children[0].id)!['label'], '요약');
    expect(d.root.children[1].folded, true);
    expect(jsonEncode(m.docToJson(d)), isNot(contains('mm:')));
    await close(t, e);
  }, variant: mac);

  testWidgets('.whmind 손상 파일은 md로 열지 않고 안내', (t) async {
    final bad = Uint8List.fromList(sample().sublist(0, 200));
    final fa = FakeAccess()..set('map.whmind', bad);
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('map.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(e.c.s, isNull);
    expect(find.text('이 파일을 열 수 없습니다'), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('그림 붙여넣기: 폴더 묻지 않고 파일 안 resources/로, 저장하면 패키지에 들어감', (t) async {
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    final e = await openWh(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.arrowRight);
    (c.router.clipboard as MemClipboard).image = ImageInput(png.length, () async => png);
    await t.runAsync(() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyV);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dlg-pick')), findsNothing);
    final rn = m.resourceName(png, 'png');
    expect((c.s as WhSession).t.selectedNode.note, '![]($rn)');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await c.flow.backupIdle();
    await t.pumpAndSettle();
    final p = m.decodePackage(e.fa.get('map.whmind')!);
    expect(p.resources[rn], png);
    await close(t, e);
  }, variant: mac);

  testWidgets('백업 v2: 저장 안 한 편집·그림이 백업에 남고, 다시 열면 복구 — 실행 취소 한 번에 파일 상태', (t) async {
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    final e = await openWh(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.arrowRight);
    await type(t, '백업될 제목');
    await press(t, LogicalKeyboardKey.enter);
    (c.router.clipboard as MemClipboard).image = ImageInput(png.length, () async => png);
    await t.runAsync(() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyV);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    await t.runAsync(() => c.flow.backupIdle());
    await t.pumpAndSettle();
    final b = e.st.backups.values.single;
    expect(b['v'], 2);
    expect((b['res'] as Map).keys.single, m.resourceName(png, 'png')); // 참조하는 그림 전부
    await close(t, e);
    final e2 = await pumpApp(t, fa: e.fa, st: e.st);
    e2.fa.queue.add('map.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(find.text('저장하지 않은 편집이 있습니다'), findsOneWidget);
    await press(t, LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    final s2 = e2.c.s as WhSession;
    expect(s2.t.tree.children[0].title, '백업될 제목');
    expect(s2.resources[m.resourceName(png, 'png')], png);
    await press(t, LogicalKeyboardKey.escape);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s2.t.tree.children[0].title, '하나');
    expect(s2.dirty, false);
    await close(t, e2);
  }, variant: mac);

  testWidgets('기본 형식(.whmind): .md 열기 = 가져오기(원본 불변·꾸밈 주석은 필드로), 저장하면 .whmind 다른 이름 저장', (t) async {
    const md = '# 계획\n\n- 할 일 <!-- mm: fill=red -->\n  - 세부\n';
    final fa = FakeAccess()..set('plan.md', utf(md));
    final e = await pumpApp(t, fa: fa, whmind: true);
    fa.queue.add('plan.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    final s = e.c.s as WhSession;
    expect(s.untitled, true);
    expect(s.t.tree.title, '계획');
    expect(s.t.tree.children.single.style, {'fill': 'red'});
    expect(e.fa.get('plan.md'), utf(md)); // 원본 그대로
    expect(e.c.flow.handle, isNull); // 파일 연결 없음 — 저장은 다른 이름으로
    await close(t, e);
  }, variant: mac);

  testWidgets('기본 형식(.whmind): 새 맵은 .whmind 세션, 무지개 가지로 시작(편집 아님 — 실행 취소 없음)', (t) async {
    final e = await pumpApp(t, whmind: true);
    await press(t, LogicalKeyboardKey.enter); // 첫 화면 「새 맵」
    final s = e.c.s as WhSession;
    expect([s.t.doc.layout['rainbow'], e.c.view.style.rainbow, s.dirty, s.t.canUndo], [true, true, false, false]);
    // 새 맵 이름 = 루트의 보이는 제목(일정·색 꾸밈 주석은 이름이 아니다)
    s.t.rename(s.t.tree.id, 'Plan');
    s.setSchedule(s.t.tree.id, null, '2027-01-06');
    e.c.flow.refresh();
    expect(e.c.fileName, 'Plan');
    await close(t, e);
  }, variant: mac);

  // ---------- 재검증 회귀 ----------
  testWidgets('재검증 1A: ⌘X는 실제 서브트리 글(꾸밈·메모·자식)을 클립보드에, ⌘V로 경계까지 되살린다', (t) async {
    final e = await openWh(t);
    final c = e.c;
    final clip = c.router.clipboard as MemClipboard;
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.arrowDown); // 둘
    await press(t, LogicalKeyboardKey.keyX, meta: true);
    await t.pumpAndSettle();
    expect(clip.text, '- 둘 <!-- mm: boundary=경계 -->\n\n  메모\n\n  - 셋\n');
    final s = c.s as WhSession;
    expect(s.t.tree.children.map((n) => n.title), ['하나']);
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    await t.pumpAndSettle();
    final two = s.t.doc.nodes.singleWhere((n) => n.title == '둘');
    expect(two.note, '메모');
    expect(two.children.single.title, '셋');
    expect(s.t.doc.boundaryOf(two.id)!['label'], '경계');
    await close(t, e);
  }, variant: mac);

  testWidgets('재검증 1B: 메모 편집기는 기존 메모를 보여 준다(덮어쓰지 않음)', (t) async {
    final e = await openWh(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.arrowDown); // 둘
    await press(t, LogicalKeyboardKey.enter, alt: true);
    expect(c.note.open, true);
    expect(c.note.controller.text, '메모');
    expect(find.textContaining('도 메모로 남음', findRichText: true), findsOneWidget); // .whmind 안내(새 노드를 만들지 않음)
    await close(t, e);
  }, variant: mac);

  testWidgets('재검증 6: 접힌 노드에 Tab 자식 → 실행 취소하면 접힘·저장 상태 그대로', (t) async {
    final d = m.TDoc(root: m.TNode(title: '루트', children: [
      m.TNode(title: '가', folded: true, children: [m.TNode(title: '속')]),
    ]));
    final e = await openWh(t, m.encodePackage(m.Package(d, const {})));
    final c = e.c;
    final s = c.s as WhSession;
    await press(t, LogicalKeyboardKey.arrowRight); // 가
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '새 자식');
    await press(t, LogicalKeyboardKey.enter);
    expect(s.t.tree.children.single.children.length, 2);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.tree.children.single.folded, true);
    expect(s.dirty, false);
    await close(t, e);
  }, variant: mac);

  testWidgets('재검증 5: 제목에 직접 쓴 mm 주석은 제목 글자로 남고 꾸밈은 그대로', (t) async {
    final e = await openWh(t);
    final c = e.c;
    final s = c.s as WhSession;
    await press(t, LogicalKeyboardKey.arrowRight); // 하나(fill=red)
    await type(t, '설명 <!-- mm: future=1 -->');
    await press(t, LogicalKeyboardKey.enter);
    final one = s.t.tree.children[0];
    expect(one.title, '설명 <!-- mm: future=1 -->');
    expect(one.style!['fill'], 'red');
    await press(t, LogicalKeyboardKey.arrowDown); // 둘(경계)
    await type(t, '깨짐 <!-- mm: boundary="x -->');
    await press(t, LogicalKeyboardKey.enter);
    final two = s.t.tree.children[1];
    expect(two.title, '깨짐 <!-- mm: boundary="x -->');
    expect(s.t.doc.boundaryOf(two.id)!['label'], '경계');
    await close(t, e);
  }, variant: mac);

  testWidgets('재검증 11: 들여쓰기 글·꾸밈 주석 붙여넣기', (t) async {
    final e = await openWh(t);
    final c = e.c;
    final s = c.s as WhSession;
    final clip = c.router.clipboard as MemClipboard;
    clip.text = 'ㄱ\n\tㄴ\nㄷ';
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    await t.pumpAndSettle();
    final g = s.t.doc.nodes.singleWhere((n) => n.title == 'ㄱ');
    expect(g.children.single.title, 'ㄴ');
    expect(s.t.doc.nodes.where((n) => n.title == 'ㄷ'), hasLength(1));
    clip.text = '- a <!-- mm: fill=red boundary=상자 -->\n- b\n';
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    await t.pumpAndSettle();
    final a = s.t.doc.nodes.singleWhere((n) => n.title == 'a');
    expect(a.style, {'fill': 'red'});
    expect(s.t.doc.boundaryOf(a.id)!['label'], '상자');
    await close(t, e);
  }, variant: mac);

  test('재검증 13: 범위 개수가 틀리면 한 노드로 줄이지 않고 거부', () {
    final s = WhSession.open(sample(), name: 'map');
    final before = m.encodeContent(s.t.doc);
    expect(s.execute(const RemoveOp([0], count: 0)), isA<ExecFail>());
    expect(s.execute(const RemoveOp([1], count: 2)), isA<ExecFail>());
    expect(s.execute(const MoveSiblingOp([0], -1, count: 3)), isA<ExecFail>());
    expect(m.encodeContent(s.t.doc), before);
    expect(s.execute(const RemoveOp([0], count: 2)), isA<ExecOk>());
  });

  test('재검증 4: 겹친 저장 — 앞 요청이 성공하면 그 내용이 저장 기준', () {
    final s = WhSession.open(sample(), name: 'map');
    s.execute(const RenameOp([0], 'A'));
    final a = s.snapshotForSave();
    s.execute(const RenameOp([0], 'B'));
    s.snapshotForSave(); // 두 번째 요청(실패한다고 본다)
    s.markSaved(a.bytes, a.rev);
    expect(s.dirty, true);
    s.undo(); // B → A
    expect(s.dirty, false);
    s.undo(); // A → 처음(디스크는 A)
    expect(s.dirty, true);
  });

  test('재검증 1C·14: 투영 좌표는 내보낸 글과 맞고, 커서는 rev가 바뀌어도 유지, 선두 #는 글자로', () {
    final d = m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: '# 해시', note: '메모')]));
    final s = WhSession.open(m.encodePackage(m.Package(d, const {})), name: 'map');
    final n = s.tree.children.single;
    expect(s.text.substring(n.start, n.end), '- \\# 해시\n\n  메모');
    expect(s.idOf(n), d.root.children.single.id);
    expect(s.tree.children.single.inline.single['value'], '# 해시');
    expect(s.dispatch(s.state.update(selection: Sel(n.start + 2))), true);
    s.execute(const RenameOp([0], '바꿈'));
    expect(s.state.selection.head, n.start + 2);
  });

  // ---------- OS에서 파일로 열기 ----------
  testWidgets('OS 열기: 앱을 띄운 파일은 준비되면 열고, 실행 중에 온 파일은 미저장 확인 뒤 연다', (t) async {
    final fa = FakeAccess()
      ..set('map.whmind', sample())
      ..set('plan.md', utf('# 계획\n\n- 하나\n'));
    fa.launch(['map.whmind']); // 앱이 뜨기 전에 온 파일
    final e = await pumpApp(t, fa: fa, whmind: true);
    await t.pumpAndSettle();
    expect(e.c.s, isA<WhSession>());
    expect(e.c.flow.handle?.name, 'map.whmind');
    await press(t, LogicalKeyboardKey.arrowRight);
    await type(t, '바꿈');
    await press(t, LogicalKeyboardKey.enter);
    fa.launch(['plan.md']);
    await t.pumpAndSettle();
    expect(find.text('저장하지 않은 변경이 있습니다'), findsOneWidget); // ⌘O와 같은 확인
    await press(t, LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(e.c.flow.handle?.name, 'map.whmind'); // 취소 = 그대로
    await close(t, e);
  }, variant: mac);

  testWidgets('OS 열기: 여러 파일이면 첫 파일만 열고 안내, 도움말이 열려 있으면 닫힌 뒤', (t) async {
    final fa = FakeAccess()
      ..set('a.whmind', sample())
      ..set('b.whmind', sample());
    final e = await pumpApp(t, fa: fa, whmind: true);
    e.c.incoming([FakeFile('a.whmind'), FakeFile('b.whmind')]);
    await t.pumpAndSettle();
    expect(e.c.flow.handle?.name, 'a.whmind');
    expect(find.textContaining('첫 파일 「a.whmind」만'), findsOneWidget);
    await press(t, LogicalKeyboardKey.slash, meta: true); // 도움말
    expect(find.text('단축키'), findsOneWidget);
    e.c.incoming([FakeFile('b.whmind')]);
    await t.pump(const Duration(milliseconds: 700));
    expect(e.c.flow.handle?.name, 'a.whmind'); // 도움말이 닫힐 때까지 기다린다
    await press(t, LogicalKeyboardKey.escape);
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(e.c.flow.handle?.name, 'b.whmind');
    await close(t, e);
  }, variant: mac);

  testWidgets('OS 열기 요청은 차례대로 모두 열고, 다른 이름 저장(피커·이름 입력) 중에는 기다린다', (t) async {
    final fa = FakeAccess()
      ..set('a.whmind', sample())
      ..set('b.whmind', sample())
      ..set('c.whmind', sample());
    final e = await pumpApp(t, fa: fa, whmind: true);
    e.c.incoming([FakeFile('a.whmind')]);
    e.c.incoming([FakeFile('b.whmind')]); // 따로 온 두 번째 요청 — 덮어쓰지 않는다
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(e.st.recents.values.map((r) => r.name).toSet(), {'a.whmind', 'b.whmind'});
    expect(e.c.flow.handle?.name, 'b.whmind');
    // 다른 이름 저장의 이름 입력 중: OS 요청은 끝날 때까지 기다린다
    final saving = e.c.flow.saveAs();
    await t.pumpAndSettle();
    e.c.incoming([FakeFile('c.whmind')]);
    await t.pump(const Duration(milliseconds: 700));
    expect(e.c.flow.handle?.name, 'b.whmind');
    await press(t, LogicalKeyboardKey.escape); // 이름 입력 취소
    await t.runAsync(() => saving);
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(e.c.flow.handle?.name, 'c.whmind');
    await close(t, e);
  }, variant: mac);
}
