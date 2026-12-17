// 탭 넘겨받기: 기다리는 탭의 「이 탭에서 쓰기」, 쥔 탭의 거절·멈춤·재개·떠남.
// 실제 잠금 큐·steal 의미는 가짜로 못 본다 — Orca 브라우저(실제 Chromium)에서 따로 확인
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/app/controller.dart' show Screen;
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/instance.dart';

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<AppEnv> openWh(WidgetTester t, {FakeAccess? fa}) async {
  final a = fa ?? FakeAccess();
  a.set('map.whmind', m.encodePackage(m.Package(m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'A')])), const {})));
  final e = await pumpApp(t, fa: a);
  a.queue.add('map.whmind');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  return e;
}

void main() {
  testWidgets('기다리는 탭: 「이 탭에서 쓰기」(Enter로) → 넘겨받는 중 → 거절 이유 → 답 없음 → 넘겨받으면 첫 화면', (t) async {
    final inst = FakeInstance(free: false);
    final e = await pumpApp(t, inst: inst);
    expect(e.c.screen, Screen.busy);
    expect(find.text(webBusyTitle), findsOneWidget);
    expect(find.text(handOverLabel), findsOneWidget);
    await press(t, LogicalKeyboardKey.enter); // 버튼에 처음 포커스
    expect(find.text(handOverAsking), findsOneWidget);
    await press(t, LogicalKeyboardKey.enter); // 묻는 중에는 다시 묻지 않는다
    inst.answer(HandOver.no, '그 탭에 열린 창(대화상자·메뉴)이 있습니다.');
    await t.pumpAndSettle();
    expect(find.text(handOverRefused('그 탭에 열린 창(대화상자·메뉴)이 있습니다.')), findsOneWidget);
    await press(t, LogicalKeyboardKey.enter); // 포커스는 버튼에 남아 다시 누를 수 있다
    inst.answer(HandOver.timeout);
    await t.pumpAndSettle();
    expect(find.text(handOverNoAnswer), findsOneWidget);
    await t.tap(find.text(handOverLabel));
    await t.pump();
    inst.answer(HandOver.ok);
    await t.pumpAndSettle();
    expect(e.c.screen, Screen.welcome);
    expect(e.c.flow.active, true);
    await close(t, e);
  }, variant: mac);

  testWidgets('데스크톱·모바일(창 잠금): 버튼 없음', (t) async {
    final e = await pumpApp(t, inst: FakeInstance(free: false, canHandOver: false));
    expect(e.c.screen, Screen.busy);
    expect(find.text(handOverLabel), findsNothing);
    await close(t, e);
  }, variant: mac);

  testWidgets('쥔 탭: 빈 제목 입력·대화상자·저장 중이면 거절(멈추지 않음), 아니면 저장·백업을 멈추고 마지막 편집까지 백업 → 잃으면 경고 없이 새로 고침', (t) async {
    final fa = FakeAccess();
    final e = await openWh(t, fa: fa);
    final inst = e.inst;
    expect(inst.prepare, isNotNull);
    // 빈 새 토픽 입력(Tab) — 비운 입력은 백업에 안 들어간다
    await press(t, LogicalKeyboardKey.tab);
    expect(await inst.prepare!(), '그 탭에 비어 있는 제목 입력이 있습니다.');
    expect(e.c.flow.active, true);
    await type(t, '새 토픽');
    await press(t, LogicalKeyboardKey.enter);
    // 대화상자
    await press(t, LogicalKeyboardKey.slash, meta: true);
    expect(await inst.prepare!(), '그 탭에 열린 창(대화상자·메뉴)이 있습니다.');
    await press(t, LogicalKeyboardKey.escape);
    // 저장 중
    fa.delay = const Duration(seconds: 2);
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    expect(e.c.flow.saving, true);
    expect(await inst.prepare!(), '그 탭에서 파일 작업 중입니다.');
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    fa.delay = Duration.zero;
    // 저장 뒤 편집 하나 더(파일엔 없고 백업에만)
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '백업만');
    await press(t, LogicalKeyboardKey.enter);
    expect(await inst.prepare!(), isNull);
    expect([e.c.flow.active, e.c.locked], [false, true]);
    final docId = e.c.s!.docId;
    expect('${e.st.backups[docId]?['content']}', contains('백업만'));
    expect(await e.c.flow.autoSave(), false, reason: '멈춘 동안 자동 저장 없음');
    final writes = fa.writes;
    await e.c.flow.save();
    expect(fa.writes, writes, reason: '멈춘 동안 저장 없음');
    expect(e.platform.unsaved!(), true, reason: '떠나기 전엔 경고');
    inst.lost!();
    expect(e.platform.reloads, 1);
    expect(e.platform.unsaved!(), false, reason: '넘기고 떠날 때는 경고 없음');
    await close(t, e);
  }, variant: mac);

  testWidgets('쥔 탭: 마지막 백업이 끝나지 않으면(저장소 멈춤) 넘기지 않고 3초 뒤 편집으로 돌아간다', (t) async {
    final e = await openWh(t);
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '멈춘 백업');
    await press(t, LogicalKeyboardKey.enter);
    await e.c.flow.backupIdle();
    e.st.backupDelay = const Duration(seconds: 30);
    final why = e.inst.prepare!();
    await t.pump(const Duration(seconds: 4));
    expect(await why, '그 탭의 저장·백업이 끝나지 않았습니다.');
    await t.pumpAndSettle();
    expect([e.c.flow.active, e.c.locked], [true, false]);
    await t.pump(const Duration(seconds: 30));
    e.st.backupDelay = Duration.zero;
    await close(t, e);
  }, variant: mac);

  testWidgets('쥔 탭(첫 화면): 넘김 준비 뒤에는 「복구할 수 있는 새 맵」 백업 버리기가 저장소를 건드리지 않는다', (t) async {
    final e = await pumpApp(t);
    e.st.backups['n_x'] = {'docId': 'n_x', 'rev': 1, 'text': '# 남김', 'baseHash': '', 'name': '제목 없음', 'untitled': true, 'savedAt': 1};
    expect(await e.inst.prepare!(), isNull);
    await e.c.flow.discardUntitled(e.st.backups['n_x']!);
    expect(e.st.backups.containsKey('n_x'), true);
    expect(find.text('백업한 편집을 버릴까요?'), findsNothing);
    await close(t, e);
  }, variant: mac);

  testWidgets('쥔 탭: 넘김 준비 뒤 잠금을 잃지 않으면 풀고 편집을 잇는다', (t) async {
    final e = await openWh(t);
    final inst = e.inst;
    expect(await inst.prepare!(), isNull);
    expect(e.c.locked, true);
    inst.resume!();
    await t.pumpAndSettle();
    expect([e.c.flow.active, e.c.locked], [true, false]);
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '다시 편집');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.c.s!.text, contains('다시 편집'));
    expect(e.platform.reloads, 0);
    await close(t, e);
  }, variant: mac);
}
