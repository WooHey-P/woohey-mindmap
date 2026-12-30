// 꾸밈 주석 보존: 입력란에는 보이는 제목만, 확정 때 주석을 다시 붙인다. 메모리 파일만.
import 'dart:convert';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton, PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' show ValueKey, TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/map/map_view.dart' show MapView;
import 'package:woohey_mindmap/map/edit_session.dart';

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

const deco = '<!-- mm: fill=red -->';
const fixture = '# 메모\n\n- 하나 $deco\n- 둘\n';

Future<AppEnv> openDeco(WidgetTester t) async {
  final fa = FakeAccess()..set('deco.md', utf(fixture));
  final e = await pumpApp(t, fa: fa);
  fa.queue.add('deco.md');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  await press(t, LogicalKeyboardKey.arrowRight); // 「하나」
  return e;
}

Future<void> tapNode(WidgetTester t, AppController c, String id) async {
  await t.tapAt(t.getTopLeft(find.byType(MapView)) + c.view.screenRectOf(id)!.center);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('맵·화면 읽기에는 주석이 없다', (t) async {
    final e = await openDeco(t);
    expect(e.c.live, '하나, 2단계, 선택됨');
    await close(t, e);
  }, variant: mac);

  testWidgets('선택 상태에서 바로 타이핑(덮어쓰기) → 확정해도 주석 유지, 실행 취소 한 번에 원래대로', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await type(t, '새 제목');
    await press(t, LogicalKeyboardKey.enter);
    expect(c.s!.text, '# 메모\n\n- 새 제목 $deco\n- 둘\n');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(c.s!.text, fixture);
    await close(t, e);
  }, variant: mac);

  testWidgets('F2 이어쓰기: 입력란은 보이는 제목만, 고치지 않고 확정하면 원문 불변, 고치면 주석 재부착', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.f2);
    expect(c.edit.mode, EditMode.append);
    expect(c.edit.controller.text, '하나');
    await press(t, LogicalKeyboardKey.enter);
    expect(c.s!.text, fixture);
    await press(t, LogicalKeyboardKey.f2);
    await type(t, '하나!');
    await press(t, LogicalKeyboardKey.enter);
    expect(c.s!.text, '# 메모\n\n- 하나! $deco\n- 둘\n');
    await close(t, e);
  }, variant: mac);

  testWidgets('Esc 취소는 원문 불변', (t) async {
    final e = await openDeco(t);
    await press(t, LogicalKeyboardKey.f2);
    await type(t, 'xx');
    await press(t, LogicalKeyboardKey.escape);
    expect(e.c.s!.text, fixture);
    await close(t, e);
  }, variant: mac);

  testWidgets('예전 형식 백업 초안(입력란 글에 주석 포함)을 복구하면 주석을 떼고 연다', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    final n = c.s!.selectedNode;
    await press(t, LogicalKeyboardKey.escape);
    c.restoreDrafts([
      {'kind': 'title', 'pos': n.start, 'check': n.title, 'text': '고친 하나 $deco'},
    ]);
    await t.pump();
    expect(c.edit.mode, EditMode.append);
    expect(c.edit.controller.text, '고친 하나');
    await press(t, LogicalKeyboardKey.enter);
    expect(c.s!.text, '# 메모\n\n- 고친 하나 $deco\n- 둘\n');
    await close(t, e);
  }, variant: mac);

  testWidgets('백업 초안: 고치지 않은 이어쓰기는 초안이 아니다(보이는 제목 기준 비교)', (t) async {
    final e = await openDeco(t);
    await press(t, LogicalKeyboardKey.f2);
    expect(e.c.drafts().where((x) => x['kind'] == 'title'), isEmpty);
    await type(t, '하나!');
    final d = e.c.drafts().singleWhere((x) => x['kind'] == 'title');
    expect(d['text'], '하나!');
    expect(d['check'], '하나 $deco'); // 원문 정체성 확인은 전체 제목
    await close(t, e);
  }, variant: mac);

  Future<void> tap(WidgetTester t, String key) async {
    // 토픽 하나의 채우기·모양은 스타일 탭의 「이 토픽만」에 있다
    if (RegExp('^deco-(fill|shape|branch)-').hasMatch(key) && find.byKey(ValueKey(key)).evaluate().isEmpty) await tap(t, 'deco-scope-one');
    await t.ensureVisible(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey(key)));
    await t.pumpAndSettle();
  }

  testWidgets('꾸밈 패널(상단 버튼): 누를 때마다 바로 반영 = 제목 줄 주석 변경, 실행 취소 한 단계씩, 맵이 키를 지킨다', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await tap(t, 'btn-deco'); // 상단 「꾸밈」 버튼 — 패널을 열기만(포커스는 맵)
    expect(c.decoOpen, true);
    expect(find.byKey(const ValueKey('level-fill-red')), findsOneWidget); // 레벨 전체로 시작
    await tap(t, 'deco-fill-blue');
    expect(c.s!.text, '# 메모\n\n- 하나 <!-- mm: fill=blue -->\n- 둘\n');
    await tap(t, 'deco-shape-pill');
    await tap(t, 'deco-marker-⭐');
    await t.enterText(find.byKey(const ValueKey('deco-summary')), '4~50');
    await submit(t);
    expect(c.s!.text, '# 메모\n\n- ⭐ 하나 <!-- mm: fill=blue shape=pill summary=4~50 -->\n- 둘\n');
    for (var i = 0; i < 4; i++) {
      await press(t, LogicalKeyboardKey.keyZ, meta: true);
    }
    expect(c.s!.text, fixture);
    // 맵 키: 패널을 연 채 ↓로 다른 노드 → 패널이 따라간다
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(find.text('꾸밈 — 둘'), findsOneWidget);
    await tap(t, 'deco-close');
    expect(c.decoOpen, false);
    await close(t, e);
  }, variant: mac);

  testWidgets('⇧⌘K: 열면 패널로 포커스, Esc는 맵으로(패널 유지), 패널 안 ⇧⌘K는 닫기', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    expect(c.decoOpen, true);
    expect(c.decoFocus.hasFocus, true);
    await press(t, LogicalKeyboardKey.escape);
    expect(c.decoOpen, true);
    expect(c.decoFocus.hasFocus, false);
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true); // 열린 채 밖 → 패널로
    expect(c.decoFocus.hasFocus, true);
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true); // 패널 안 → 닫기
    expect(c.decoOpen, false);
    expect(c.s!.text, fixture);
    await close(t, e);
  }, variant: mac);

  testWidgets('꾸밈을 모두 끄면 주석이 사라진다, 주석 없는 노드에 처음 꾸밈', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await tap(t, 'btn-deco');
    await tap(t, 'deco-fill-none');
    expect(c.s!.text, '# 메모\n\n- 하나\n- 둘\n');
    await press(t, LogicalKeyboardKey.arrowDown); // 「둘」
    await tap(t, 'deco-boundary');
    expect(c.s!.text, '# 메모\n\n- 하나\n- 둘 <!-- mm: boundary -->\n');
    await close(t, e);
  }, variant: mac);

  testWidgets('주석을 깨는 요약 글자는 거부(알림, 원문 불변)', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await tap(t, 'btn-deco');
    await t.enterText(find.byKey(const ValueKey('deco-summary')), 'a-->b');
    await submit(t);
    expect(find.byKey(const ValueKey('deco-error')), findsOneWidget);
    expect(c.s!.text, fixture);
    await close(t, e);
  }, variant: mac);

  testWidgets('파일 이름 루트(첫 H1 없음)는 꾸밀 수 없다(패널은 이유만)', (t) async {
    final fa = FakeAccess()..set('list.md', utf('- a\n- b\n'));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('list.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(e.c.s!.selectedNode.virtual, true);
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    expect(find.byKey(const ValueKey('deco-fill-red')), findsNothing);
    expect(e.c.s!.text, '- a\n- b\n');
    await close(t, e);
  }, variant: mac);

  testWidgets('.md 키보드 범위 선택 중에는 꾸밀 수 없다(패널은 이유만)', (t) async {
    final e = await openDeco(t);
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    expect(e.c.s!.rangeNodes()?.length, 2);
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    expect(find.byKey(const ValueKey('deco-fill-red')), findsNothing);
    expect(e.c.s!.text, fixture);
    await close(t, e);
  }, variant: mac);

  testWidgets('루트 요약은 그리지 않을 뿐 지우지 않는다, 바꾼 것 없으면 원문 그대로(탭 포함)', (t) async {
    const md = '# 루트\t<!-- mm:\tsummary=보존  fill=red -->\n\n- a\n';
    final fa = FakeAccess()..set('r.md', utf(md));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('r.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await tap(t, 'btn-deco');
    expect(e.c.s!.text, md); // 열기만 해서는 바뀌지 않는다
    expect(e.c.s!.dirty, false);
    await tap(t, 'deco-fill-blue');
    expect(e.c.s!.text, '# 루트 <!-- mm: summary=보존 fill=blue -->\n\n- a\n');
    await close(t, e);
  }, variant: mac);

  testWidgets('꺼진 경계의 기존 값에 > 가 있어도 경계 끄기는 된다', (t) async {
    const md = '# 메모\n\n- a <!-- mm: boundary="a>b" -->\n';
    final fa = FakeAccess()..set('b.md', utf(md));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('b.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await press(t, LogicalKeyboardKey.arrowRight);
    await tap(t, 'btn-deco');
    await tap(t, 'deco-boundary');
    expect(e.c.s!.text, '# 메모\n\n- a\n');
    await close(t, e);
  }, variant: mac);

  testWidgets('파일 전환 잠금 중에는 꾸밈 패널을 열지 않는다(그림 넣기 대상 보존)', (t) async {
    final e = await openDeco(t);
    e.c.locked = true;
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    expect(find.byKey(const ValueKey('deco-fill-red')), findsNothing);
    // 라우터를 거치지 않는 경로(상단 「꾸밈」 버튼이 직접 부른다)도 막힌다
    await e.c.decorate();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('deco-fill-red')), findsNothing);
    e.c.locked = false;
    await close(t, e);
  }, variant: mac);

  testWidgets('꾸밈 패널: 제목 편집 중에는 이유만 보이고 눌러도 바뀌지 않는다', (t) async {
    final e = await openDeco(t);
    await tap(t, 'btn-deco');
    await press(t, LogicalKeyboardKey.f2);
    expect(e.c.edit.editing, true);
    expect(find.byKey(const ValueKey('deco-why')), findsOneWidget);
    await tap(t, 'deco-fill-blue');
    expect(e.c.edit.editing, true);
    await press(t, LogicalKeyboardKey.escape);
    expect(e.c.s!.text, fixture);
    await close(t, e);
  }, variant: mac);

  testWidgets('휴대폰: 도구줄 「꾸밈」은 맵 아래쪽 시트로 같은 패널', (t) async {
    final fa = FakeAccess()..set('deco.md', utf(fixture));
    final e = await pumpApp(t, fa: fa, touch: true, size: const Size(390, 844));
    fa.queue.add('deco.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await press(t, LogicalKeyboardKey.arrowRight);
    await tap(t, 'touch-deco');
    expect(find.byKey(const ValueKey('deco-panel')), findsOneWidget);
    await tap(t, 'deco-fill-blue');
    expect(e.c.s!.text, '# 메모\n\n- 하나 <!-- mm: fill=blue -->\n- 둘\n');
    await tap(t, 'deco-close');
    expect(find.byKey(const ValueKey('deco-panel')), findsNothing);
    await close(t, e);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('요약을 쓰다 다른 노드를 누르거나 ⌘S하면 쓰던 노드에 먼저 반영', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await tap(t, 'btn-deco');
    await t.enterText(find.byKey(const ValueKey('deco-summary')), '요약 하나');
    expect(c.unsaved, true); // 반영 전 글자도 미저장
    // 맵에서 「둘」을 누른다
    await tapNode(t, c, c.s!.idOf(c.s!.tree.children[1])!);
    expect(c.s!.text, '# 메모\n\n- 하나 <!-- mm: fill=red summary="요약 하나" -->\n- 둘\n');
    expect(find.text('꾸밈 — 둘'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('deco-summary')), '요약 둘');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await c.flow.backupIdle();
    await t.pumpAndSettle();
    expect(utf8.decode(e.fa.get('deco.md')!), contains('둘 <!-- mm: summary="요약 둘" -->'));
    // 검증에 걸리면 선택을 바꾸지 않는다
    await t.enterText(find.byKey(const ValueKey('deco-summary')), 'a-->b');
    await tapNode(t, c, c.s!.idOf(c.s!.tree.children[0])!);
    expect(find.text('꾸밈 — 둘'), findsOneWidget);
    expect(find.byKey(const ValueKey('deco-error')), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('휴대폰 시트는 도구줄을 가리지 않는다', (t) async {
    final fa = FakeAccess()..set('deco.md', utf(fixture));
    final e = await pumpApp(t, fa: fa, touch: true, size: const Size(390, 844));
    fa.queue.add('deco.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await press(t, LogicalKeyboardKey.arrowRight);
    await tap(t, 'touch-deco');
    await tap(t, 'deco-fill-blue');
    await t.ensureVisible(find.byKey(const ValueKey('touch-undo'))); // 도구줄은 가로로 밀린다
    await t.pumpAndSettle();
    await tap(t, 'touch-undo'); // 시트를 연 채 도구줄 실행 취소
    expect(e.c.s!.text, fixture);
    await close(t, e);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('요약이 검증에 걸리면 다른 노드 더블클릭·끌기로도 선택이 바뀌지 않는다', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await tap(t, 'btn-deco');
    await t.enterText(find.byKey(const ValueKey('deco-summary')), 'a-->b');
    final two = c.s!.idOf(c.s!.tree.children[1])!;
    final at = t.getTopLeft(find.byType(MapView)) + c.view.screenRectOf(two)!.center;
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 50));
    await t.tapAt(at);
    await t.pumpAndSettle();
    expect(c.edit.editing, false);
    expect(find.text('꾸밈 — 하나'), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('걸린 요약은 Enter·Esc 뒤에도 칸에 남는다, 패널에서 연 우클릭 복사도 된다', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await tap(t, 'btn-deco');
    await t.enterText(find.byKey(const ValueKey('deco-summary')), 'a-->b');
    await submit(t);
    expect(find.byKey(const ValueKey('deco-error')), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape); // 맵으로
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byKey(const ValueKey('deco-summary'))).controller!.text, 'a-->b');
    await press(t, LogicalKeyboardKey.arrowDown); // 대상을 바꾸지 않는다
    expect(find.text('꾸밈 — 하나'), findsOneWidget);
    // 고치면 풀린다
    await t.enterText(find.byKey(const ValueKey('deco-summary')), '');
    await submit(t);
    // 패널 칸에 포커스를 둔 채 노드 우클릭 → 복사
    await t.tap(find.byKey(const ValueKey('deco-summary')));
    await t.pump();
    final one = c.s!.idOf(c.s!.tree.children[0])!;
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + c.view.screenRectOf(one)!.center, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ctx-copy')));
    await t.pumpAndSettle();
    expect((c.router.clipboard as MemClipboard).text, contains('하나'));
    await close(t, e);
  }, variant: mac);

  testWidgets('걸린 요약을 남긴 채 다른 꾸밈 버튼을 눌러도 초안이 남고 버튼 동작은 하지 않는다', (t) async {
    final e = await openDeco(t);
    await tap(t, 'btn-deco');
    await t.enterText(find.byKey(const ValueKey('deco-summary')), 'a-->b');
    await submit(t);
    await press(t, LogicalKeyboardKey.escape);
    await tap(t, 'deco-fill-blue');
    expect(t.widget<TextField>(find.byKey(const ValueKey('deco-summary'))).controller!.text, 'a-->b');
    expect(e.c.s!.text, fixture);
    await close(t, e);
  }, variant: mac);

  testWidgets('아웃라인 타이핑 직후 다른 노드 우클릭 → 삭제는 우클릭한 노드만', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await press(t, LogicalKeyboardKey.backslash, meta: true); // 아웃라인
    await t.pumpAndSettle();
    final two = c.s!.idOf(c.s!.tree.children[1])!; // 「둘」
    await press(t, LogicalKeyboardKey.f6); // 「하나」 줄 끝
    // 「하나」 줄에 한 글자(커서는 그 줄) — 150ms 동기화 전에 바로 우클릭
    final next = fixture.replaceFirst('- 하나', '- 하나!');
    t.testTextInput.updateEditingValue(TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.indexOf('하나!') + 3)));
    await t.pump();
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + c.view.screenRectOf(two)!.center, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ctx-delete')));
    await t.pumpAndSettle();
    expect(c.s!.text, contains('하나!'));
    expect(c.s!.text, isNot(contains('- 둘')));
    await close(t, e);
  }, variant: mac);

  testWidgets('걸린 글자를 저장된 값으로 되돌리면 풀리고, ⌘Z한 요약을 ⌘S가 되살리지 않는다', (t) async {
    final e = await openDeco(t);
    final c = e.c;
    await tap(t, 'btn-deco');
    TextField field() => t.widget<TextField>(find.byKey(const ValueKey('deco-summary')));
    await t.enterText(find.byKey(const ValueKey('deco-summary')), 'S');
    await submit(t); // 정상 반영
    await t.tap(find.byKey(const ValueKey('deco-summary')));
    await t.pump();
    await t.enterText(find.byKey(const ValueKey('deco-summary')), 'a-->b');
    await submit(t);
    expect(find.byKey(const ValueKey('deco-error')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('deco-summary')), 'S'); // 저장된 값으로 되돌림
    await submit(t);
    expect(find.byKey(const ValueKey('deco-error')), findsNothing);
    await press(t, LogicalKeyboardKey.keyZ, meta: true); // 요약 S 실행 취소
    await t.pumpAndSettle();
    expect(c.s!.text, fixture);
    expect(field().controller!.text, ''); // 칸도 문서를 따른다
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await c.flow.backupIdle();
    await t.pumpAndSettle();
    expect(utf8.decode(e.fa.get('deco.md')!), fixture);
    await close(t, e);
  }, variant: mac);
}
