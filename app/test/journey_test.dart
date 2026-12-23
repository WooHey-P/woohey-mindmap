// 사용자 여정: 상태 × 행동마다 눈에 보이는 입구와 돌아갈 길이 있고, 쓰던 글을 잃지 않는다
import 'package:flutter/gestures.dart' show kSecondaryMouseButton, PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/app/dialogs.dart';
import 'package:woohey_mindmap/app/gantt_panel.dart';
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/flow.dart' show Btn;
import 'package:woohey_mindmap/map/map_view.dart' show MapView;

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final android = TargetPlatformVariant.only(TargetPlatform.android);
const phoneSize = Size(390, 844);

Finder k(String key) => find.byKey(ValueKey(key));

Future<AppEnv> open(WidgetTester t, {Size size = const Size(1400, 900), bool touch = false}) async {
  final d = m.TDoc(root: m.TNode(title: '루트', children: [m.TNode(title: 'ab'), m.TNode(title: '둘')]));
  final fa = FakeAccess()..set('map.whmind', m.encodePackage(m.Package(d, const {})));
  final e = await pumpApp(t, fa: fa, size: size, touch: touch);
  fa.queue.add('map.whmind');
  await e.c.flow.open();
  await t.pumpAndSettle();
  return e;
}

WhSession ws(AppEnv e) => e.c.s as WhSession;
List<String> titles(AppEnv e) => [for (final n in ws(e).t.tree.children) n.title];
String idAt(AppEnv e, int i) => ws(e).idOf(ws(e).tree.children[i])!;

Future<void> tap(WidgetTester t, String key) async {
  await t.tap(k(key));
  await t.pumpAndSettle();
}

Future<void> editRow(WidgetTester t, AppEnv e, int i, String text) async {
  e.c.outlineTree.tapRow(idAt(e, i), edit: true);
  await t.pumpAndSettle();
  await t.enterText(k('outline-tree-edit'), text);
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

void main() {
  testWidgets('1 아웃라인에서 고치다 닫으면 확정되고, 나중에 맵에서 고친 제목을 덮지 않는다', (t) async {
    final e = await open(t);
    await tap(t, 'btn-outline');
    await editRow(t, e, 0, 'z');
    await tap(t, 'btn-outline');
    expect(e.c.outlineOpen, false);
    expect(e.c.outlineTree.editing, isNull);
    expect(titles(e), ['z', '둘']);
    ws(e).t.rename(idAt(e, 0), '맵에서 고침');
    await t.pumpAndSettle();
    await tap(t, 'btn-outline');
    e.c.outlineTree.tapRow(idAt(e, 1));
    await t.pumpAndSettle();
    expect(titles(e), ['맵에서 고침', '둘']);
    await close(t, e);
  }, variant: mac);

  testWidgets('1 새 노드를 쓰다가 닫아도 그 노드가 남는다(좁은 창에서 다른 패널이 밀어낼 때도)', (t) async {
    final e = await open(t, size: const Size(460, 800));
    await tap(t, 'btn-outline');
    e.c.outlineTree.tapRow(idAt(e, 0));
    e.c.outlineTree.beginNew();
    await t.pumpAndSettle();
    await t.enterText(find.descendant(of: k('outline-tree-new'), matching: find.byType(TextField)), '새것');
    await tap(t, 'btn-gantt');
    expect(e.c.outlineOpen, false);
    expect(titles(e), ['ab', '새것', '둘']);
    await close(t, e);
  }, variant: mac);

  for (final size in [phoneSize, const Size(820, 1180)]) {
    testWidgets('2 터치 ${size.width.toInt()}: 아웃라인 제목을 화면 키보드 「완료」로 확정', (t) async {
      final e = await open(t, size: size, touch: true);
      await tap(t, 'btn-outline');
      await editRow(t, e, 0, '완료로');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(e.c.outlineTree.editing, isNull);
      expect(titles(e), ['완료로', '둘']);
      expect(e.c.outlineOpen, true);
      await close(t, e);
    }, variant: android);
  }

  testWidgets('3 Android 뒤로: 메뉴 → 제목 입력 → 메모 → 아웃라인 → 일정 → 꾸밈 → 홈, 한 번에 한 겹', (t) async {
    final e = await open(t, size: phoneSize, touch: true);
    final c = e.c;
    await tap(t, 'btn-file');
    expect(c.menuOpen, true);
    await back(t);
    expect(c.menuOpen, false);
    c.touchMenu();
    await t.pumpAndSettle();
    await back(t);
    expect(c.touchMenuOpen, false);
    ws(e).select(idAt(e, 0));
    c.sync(true, true);
    c.focusMap();
    await t.pumpAndSettle();
    await tap(t, 'touch-edit');
    expect(c.edit.editing, true);
    await back(t);
    expect(c.edit.editing, false);
    expect(c.screen, Screen.editor);
    for (final (open, isOpen) in <(VoidCallback, bool Function())>[(c.openNote, () => c.note.open), (c.toggleOutline, () => c.outlineOpen), (c.toggleGantt, () => c.ganttOpen), (c.toggleDeco, () => c.decoOpen)]) {
      open();
      await t.pumpAndSettle();
      expect(isOpen(), true);
      await back(t);
      expect(isOpen(), false);
      expect(c.screen, Screen.editor);
    }
    await tap(t, 'btn-more'); // 대화상자는 원래대로 닫힌다
    await back(t);
    expect(k('touch-more-fit'), findsNothing);
    expect(c.screen, Screen.editor);
    await back(t);
    expect(c.screen, Screen.welcome);
    await close(t, e);
  }, variant: android);

  testWidgets('3 저장 안 한 새 맵에서 뒤로: 묻고, 한 번 더 뒤로 = 취소', (t) async {
    final e = await pumpApp(t, whmind: true, size: phoneSize, touch: true);
    await tap(t, 'welcome-new');
    await t.enterText(find.byType(EditableText).first, '계획');
    await back(t); // 제목 확정
    await back(t);
    expect(find.text('저장하지 않은 변경이 있습니다'), findsOneWidget);
    await back(t);
    expect(e.c.screen, Screen.editor);
    expect(e.c.s!.text, contains('계획'));
    await close(t, e);
  }, variant: android);

  testWidgets('4 휴대폰: ⋯ 「일정」이 전체 화면으로 열리고, 토픽을 누르면 맵으로, ×로 닫힌다', (t) async {
    final e = await open(t, size: phoneSize, touch: true);
    final id = idAt(e, 1);
    e.c.setScheduleDates(id, '2026-12-01', '2026-12-05');
    await t.pumpAndSettle();
    await tap(t, 'btn-more');
    await tap(t, 'touch-more-gantt');
    expect(t.getSize(find.byType(GanttPanel)), t.getSize(find.byType(MapView)));
    expect(k('touch-bar'), findsNothing);
    expect(k('gantt-close').hitTestable(), findsOneWidget);
    await tap(t, 'gantt-row-$id');
    expect(e.c.ganttOpen, false);
    expect(e.c.s!.selection, id);
    await tap(t, 'btn-more');
    await tap(t, 'touch-more-gantt');
    await tap(t, 'btn-outline'); // 다른 전체 화면 패널로 바꿔도 겹치지 않는다
    expect((e.c.ganttOpen, e.c.outlineOpen), (false, true));
    expect(t.takeException(), isNull);
    await close(t, e);
  }, variant: android);

  for (final w in [460.0, 700.0, 1000.0, 1400.0]) {
    testWidgets('5 폭 ${w.toInt()}: 패널을 차례로 열어도 맵과 닫기 버튼이 보이고, 새로 연 패널은 남는다', (t) async {
      final e = await open(t, size: Size(w, 800));
      for (final (b, p, x) in [('btn-gantt', SidePanel.gantt, 'gantt-close'), ('btn-deco', SidePanel.deco, 'deco-close'), ('btn-outline', SidePanel.side, null), ('btn-gantt', SidePanel.gantt, 'gantt-close')]) {
        if (e.c.panelOpen(p)) continue;
        await tap(t, b);
        expect(t.takeException(), isNull);
        expect(e.c.panelOpen(p), true);
        expect(t.getSize(find.byType(MapView)).width, greaterThanOrEqualTo(SidePanel.values.where(e.c.panelOpen).length > 1 ? 200 : 130));
        if (x != null) expect(k(x).hitTestable(), findsOneWidget);
      }
      await close(t, e);
    }, variant: mac);
  }

  testWidgets('5 넓은 창에서 셋을 연 채 좁히면 넘치지 않고, 쓰던 메모는 남는다', (t) async {
    final e = await open(t, size: const Size(1700, 900));
    await tap(t, 'btn-gantt');
    await tap(t, 'btn-deco');
    e.c.openNote();
    await t.pumpAndSettle();
    e.c.note.setDraft('쓰던 메모');
    expect(SidePanel.values.every(e.c.panelOpen), true);
    t.view.physicalSize = const Size(500, 900);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect([for (final p in SidePanel.values) if (e.c.panelOpen(p)) p], [SidePanel.side]);
    expect(e.c.note.draft, '쓰던 메모');
    await close(t, e);
  }, variant: mac);

  for (final w in [360.0, 460.0, 790.0, 800.0, 1000.0, 1200.0]) {
    testWidgets('6·7 폭 ${w.toInt()}: 새 맵에 「파일로 저장…」이 보이고, 실행 취소·다시 실행이 된다', (t) async {
      final e = await pumpApp(t, whmind: true, size: Size(w, 800));
      await tap(t, 'welcome-new');
      await type(t, '계획');
      await press(t, LogicalKeyboardKey.enter);
      await press(t, LogicalKeyboardKey.tab);
      await type(t, '하나');
      await press(t, LogicalKeyboardKey.enter);
      expect(t.takeException(), isNull);
      expect(t.getRect(k('btn-save-file')).right, lessThanOrEqualTo(w));
      expect(k('btn-save-file').hitTestable(), findsOneWidget);
      // 가운데만 보이고 오른쪽이 잘린 버튼도 잡는다(Mac 기본 창 800)
      expect(k('btn-save-file').hitTestable(at: const Alignment(0.9, 0)), findsOneWidget);
      Future<void> history(String a) async {
        if (w < 800) await tap(t, 'btn-more');
        await tap(t, w < 800 ? 'touch-more-$a' : 'btn-$a');
      }

      await history('undo');
      expect(titles(e), isEmpty);
      await history('redo');
      expect(titles(e), ['하나']);
      await close(t, e);
    }, variant: mac);
  }

  testWidgets('7 제목을 쓰는 중에 실행 취소 버튼: 쓰던 글을 확정한 뒤 그 한 단계를 되돌린다', (t) async {
    final e = await open(t);
    ws(e).select(idAt(e, 0));
    e.c.sync(true, true);
    e.c.focusMap();
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.f2);
    await type(t, 'abc');
    await tap(t, 'btn-undo');
    expect(titles(e), ['ab', '둘']);
    await tap(t, 'btn-redo');
    expect(titles(e), ['abc', '둘']);
    await close(t, e);
  }, variant: mac);

  testWidgets('8 낮은 창: 노드 메뉴의 「삭제」, 파일 메뉴 끝 항목, 날짜 고르기 「취소」까지 닿는다', (t) async {
    final e = await open(t, size: const Size(900, 300));
    ws(e).select(idAt(e, 0));
    e.c.sync(true, true);
    await t.pumpAndSettle();
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + e.c.view.screenRectOf(idAt(e, 0))!.center, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.ensureVisible(k('ctx-delete'));
    await t.pumpAndSettle();
    expect(k('ctx-delete').hitTestable(), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    await tap(t, 'btn-file');
    await press(t, LogicalKeyboardKey.arrowUp); // 첫 항목에서 위 = 마지막 항목
    expect(find.text('map.whmind').hitTestable(), findsWidgets);
    await press(t, LogicalKeyboardKey.escape);
    e.c.pickSchedule(idAt(e, 0), start: true);
    await t.pumpAndSettle();
    expect(find.byType(DatePickDialog), findsOneWidget);
    await t.ensureVisible(k('date-cancel'));
    await t.pumpAndSettle();
    await tap(t, 'date-cancel');
    expect(find.byType(DatePickDialog), findsNothing);
    e.c.ask('제목', List.filled(30, '긴 설명').join('\n'), const [Btn('취소', 'cancel', start: true)]);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(k('dlg-cancel').hitTestable(), findsOneWidget);
    await tap(t, 'dlg-cancel');
    await close(t, e);
  }, variant: mac);

  testWidgets('9 스크린 리더: 아웃라인 행을 누르고 제목을 고칠 수 있다', (t) async {
    final h = t.ensureSemantics();
    final e = await open(t);
    await tap(t, 'btn-outline');
    final row = find.semantics.byLabel(RegExp(r'^둘, 2단계'));
    expect(row, findsWidgets);
    t.semantics.tap(row.last);
    await t.pumpAndSettle();
    expect(e.c.s!.selection, idAt(e, 1));
    await close(t, e);
    h.dispose();
  }, variant: mac);
}
