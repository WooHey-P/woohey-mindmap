// 토픽 도구 막대: 상태(일반·루트·범위·여러 선택·떠 있는 토픽·.md·파일 이름 루트·관계선)마다 보이는 버튼과 누른 결과, 맵에서 요약 쓰기.
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mindmap_core/mindmap_core.dart' show MNode, RangeSel;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/app/topic_bar.dart';
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/input/router.dart' show TouchAct;
import 'package:woohey_mindmap/map/deco.dart' show DecoShape;
import 'package:woohey_mindmap/map/edit_session.dart' show PendingHow;
import 'package:woohey_mindmap/map/layout.dart' show MapStructure;
import 'package:woohey_mindmap/map/map_view.dart' show MapView;

import 'app_harness.dart';
import 'touch_harness.dart' show phone;

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final android = TargetPlatformVariant.only(TargetPlatform.android);

m.TNode nd(String id, String title, [List<m.TNode> kids = const []]) => m.TNode(id: id, title: title, children: [...kids]);

m.TDoc doc() => m.TDoc(documentId: 's_bar', root: nd('r', '루트', [nd('a', '가', [nd('a1', '가1'), nd('a2', '가2')]), nd('b', '나'), nd('c', '다')]));

Future<AppEnv> open(WidgetTester t, {bool touch = false, Size size = const Size(1400, 900), String? md, m.TDoc? d}) async {
  final name = md == null ? 'map.whmind' : 'memo.md';
  final fa = FakeAccess()..set(name, md == null ? m.encodePackage(m.Package(d ?? doc(), const {})) : utf(md));
  final e = await pumpApp(t, fa: fa, size: size, touch: touch);
  fa.queue.add(name);
  await e.c.flow.open();
  await t.pumpAndSettle();
  return e;
}

/// 제목으로 찾기 — 요약이 있는 토픽은 트리 제목 뒤에 ` <!-- mm: … -->`가 붙는다
String idOf(AppEnv e, String title) {
  final s = e.c.s!;
  String? hit;
  void walk(MNode n) {
    if (n.title.split(' <!--').first == title) hit ??= s.idOf(n);
    n.children.forEach(walk);
  }

  walk(s.tree);
  return hit!;
}

Offset nodeAt(WidgetTester t, AppEnv e, String title) => t.getTopLeft(find.byType(MapView)) + e.c.view.screenRectOf(idOf(e, title))!.center;

/// 토픽 누르기(시간을 띄워 두 번 누르기로 보지 않게)
Future<void> pick(WidgetTester t, AppEnv e, String title) async {
  await t.pump(const Duration(seconds: 1));
  e.c.reselect();
  e.c.clearMulti();
  e.c.s!.setRange(null);
  e.c.s!.select(idOf(e, title));
  e.c.sync(false);
  e.c.focusMap();
  await t.pumpAndSettle();
}

Finder k(String key) => find.byKey(ValueKey(key));
Future<void> tap(WidgetTester t, String key) async {
  await t.ensureVisible(k(key));
  await t.pumpAndSettle();
  await t.tap(k(key));
  await t.pumpAndSettle();
}

/// 보이는 막대 버튼. 「-」 = 흐림(못 누름)
List<String> bar() => [
      for (final e in find.descendant(of: k('topic-bar'), matching: find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('bar-'))).evaluate())
        '${(e.widget as dynamic).onPressed == null ? '-' : ''}${(e.widget.key! as ValueKey<String>).value.substring(4)}',
    ];

m.TDoc docOf(AppEnv e) => (e.c.s! as WhSession).t.doc;
Future<void> multi(WidgetTester t, AppEnv e, Set<String> ids) async {
  e.c.marquee(ids, add: false, done: true);
  await t.pumpAndSettle();
}

Offset summaryCenter(WidgetTester t, AppEnv e) {
  final r = e.c.view.layout!.decos.firstWhere((d) => d.summary).rect.center;
  return t.getTopLeft(find.byType(MapView)) + r * e.c.view.scale + e.c.view.pan;
}

void main() {
  testWidgets('상태별 입구(.whmind): 일반·루트·떠 있는 토픽·범위·여러 선택·맵 선택·편집 중', (t) async {
    final e = await open(t);
    const all = ['relation', 'summary', 'boundary', 'note', 'todo', 'deco', 'more'];
    await pick(t, e, '가');
    expect(bar(), all);
    await pick(t, e, '루트');
    expect(bar(), [for (final x in all) x == 'summary' ? '-summary' : x]);
    (e.c.s! as WhSession).t.addFloatingTopic('뜬', 400, 300);
    await t.pumpAndSettle();
    await pick(t, e, '뜬');
    expect(bar(), all);
    await pick(t, e, '나');
    e.c.s!.setRange(const RangeSel(anchor: 'a', focus: 'b'));
    e.c.s!.select('b');
    e.c.s!.setRange(const RangeSel(anchor: 'a', focus: 'b'));
    e.c.sync(false);
    await t.pumpAndSettle();
    expect(bar(), ['summary', 'boundary', 'deco']);
    await multi(t, e, {'b', 'c'});
    expect(bar(), ['summary', 'boundary', 'todo', 'deco', 'more']);
    await multi(t, e, {'a', 'c'}); // 떨어진 형제
    expect(bar().first, '-summary');
    await multi(t, e, {'a1', 'b'}); // 다른 부모
    expect(bar().first, '-summary');
    e.c.selectMap();
    await t.pumpAndSettle();
    expect(k('topic-bar'), findsNothing);
    await pick(t, e, '나');
    await press(t, LogicalKeyboardKey.f2);
    expect(e.c.edit.editing, true);
    expect(k('topic-bar'), findsNothing);
    await press(t, LogicalKeyboardKey.escape);
    expect(k('topic-bar'), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('상태별 입구(.md): 관계선·할 일 없음, 파일 이름 루트는 메모·메뉴만, 요약은 제목 주석에', (t) async {
    final e = await open(t, md: '# 메모\n\n- 하나\n  - 둘\n');
    await pick(t, e, '하나');
    expect(bar(), ['summary', 'boundary', 'note', 'deco', 'more']);
    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), '묶음');
    await submit(t);
    expect(e.text, contains('summary=묶음'));
    await close(t, e);
    final v = await open(t, md: '- 하나\n');
    v.c.s!.select(v.c.s!.idOf(v.c.s!.tree)!);
    v.c.sync(false);
    await t.pumpAndSettle();
    expect(bar(), ['note', 'more']);
    await close(t, v);
  }, variant: mac);

  testWidgets('막대로 켜고 끄기: 경계·할 일·꾸밈·메모, 누른 뒤에도 맵이 키를 받는다', (t) async {
    final e = await open(t);
    await pick(t, e, '가');
    await tap(t, 'bar-boundary');
    expect(docOf(e).boundaries, hasLength(1));
    await tap(t, 'bar-boundary');
    expect(docOf(e).boundaries, isEmpty);
    await tap(t, 'bar-todo');
    expect(e.c.s!.selectedNode.checked, false);
    await type(t, '새 제목'); // 바로 타이핑 = 제목 새로 쓰기
    await press(t, LogicalKeyboardKey.enter);
    expect(e.c.s!.selectedNode.title, '새 제목');
    await tap(t, 'bar-deco');
    expect(e.c.decoOpen, true);
    await tap(t, 'bar-deco');
    expect(e.c.decoOpen, false);
    await tap(t, 'bar-more');
    expect(k('ctx-summary'), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    await tap(t, 'bar-note');
    expect(e.c.note.open, true);
    await close(t, e);
  }, variant: mac);

  testWidgets('요약: ⇧⌘U로 쓰기 → 상자를 눌러 고치기 → 비우면 지움, 실행 취소 한 단계씩, 상자 두 번 누르기는 떠 있는 토픽을 만들지 않는다', (t) async {
    final e = await open(t);
    await pick(t, e, '가');
    await press(t, LogicalKeyboardKey.keyU, meta: true, shift: true);
    expect(k('map-summary'), findsOneWidget);
    expect(bar(), ['text-commit', 'text-cancel']);
    await t.enterText(k('map-summary'), '합계');
    await submit(t);
    expect(docOf(e).summaryOf('a')?['label'], '합계');
    expect(k('map-summary'), findsNothing);

    await pick(t, e, '다');
    final at = summaryCenter(t, e);
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 50));
    await t.tapAt(at);
    await t.pumpAndSettle();
    expect(e.c.s!.selection, 'a');
    expect(k('map-summary'), findsOneWidget);
    expect(docOf(e).root.children, hasLength(3));
    await t.enterText(k('map-summary'), '버림');
    await press(t, LogicalKeyboardKey.escape);
    expect(docOf(e).summaryOf('a')?['label'], '합계');

    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), '');
    await submit(t);
    expect(docOf(e).summaryOf('a'), isNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(docOf(e).summaryOf('a')?['label'], '합계');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(docOf(e).summaryOf('a'), isNull);
    await close(t, e);
  }, variant: mac);

  testWidgets('요약: 여러 선택의 이어진 형제는 한 구간으로 묶는다, 구간 요약 상자를 누르면 그 구간을 고친다', (t) async {
    final e = await open(t);
    await multi(t, e, {'b', 'c'});
    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), '둘');
    await submit(t);
    var x = docOf(e).summaries.single;
    expect([x['parent'], x['from'], x['to'], x['label']], ['r', 'b', 'c', '둘']);
    expect(e.c.barMode, BarMode.range);
    await pick(t, e, '가');
    await t.tapAt(summaryCenter(t, e));
    await t.pumpAndSettle();
    await t.enterText(k('map-summary'), '둘 다');
    await submit(t);
    x = docOf(e).summaries.single;
    expect([x['from'], x['to'], x['label']], ['b', 'c', '둘 다']);
    await multi(t, e, {'a', 'c'});
    await press(t, LogicalKeyboardKey.keyU, meta: true, shift: true);
    expect(e.c.summaryEdit, isNull);
    expect(e.c.toastMsg, contains('이어진 형제'));
    await close(t, e);
  }, variant: mac);

  testWidgets('요약: 쓸 수 없는 글자는 이유를 보이고 남는다(다른 토픽을 눌러도), 고치면 다른 토픽을 누를 때 먼저 반영', (t) async {
    final e = await open(t);
    await pick(t, e, '가');
    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), 'a > b');
    await submit(t);
    expect(k('map-text-error'), findsOneWidget);
    await t.tapAt(nodeAt(t, e, '나'));
    await t.pumpAndSettle();
    expect(e.c.s!.selection, 'a');
    expect(e.c.summaryText, 'a > b');
    expect(t.widget<TextField>(k('map-summary')).focusNode!.hasFocus, true); // 맵을 눌러도 Esc·글자가 계속 듣는다
    expect(e.c.hint.mode, '요약 쓰는 중');
    await t.enterText(k('map-summary'), 'a와 b');
    expect(e.c.drafts().map((d) => d['text']), contains('a와 b')); // 앱이 꺼져도 남는다
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(nodeAt(t, e, '나'));
    await t.pumpAndSettle();
    expect([e.c.s!.selection, docOf(e).summaryOf('a')?['label']], ['b', 'a와 b']);
    expect(e.c.drafts(), isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('요약: 꾸밈 패널이 열려 있어도 패널의 옛 글자가 맵에서 쓴 요약을 덮지 않는다', (t) async {
    final e = await open(t);
    await pick(t, e, '가');
    await tap(t, 'bar-deco');
    await t.ensureVisible(k('deco-summary'));
    await t.enterText(k('deco-summary'), '옛');
    await submit(t);
    await pick(t, e, '가');
    await tap(t, 'bar-summary');
    expect(t.widget<TextField>(k('deco-summary')).enabled, false);
    await t.enterText(k('map-summary'), '새');
    expect(e.c.commitTitle(), true); // 저장 직전 확정
    expect(e.c.decoRelease(), true); // 다시 그리기 전에 한 번 더
    await t.pumpAndSettle();
    expect(docOf(e).summaryOf('a')?['label'], '새');
    expect(t.widget<TextField>(k('deco-summary')).controller!.text, '새');
    await close(t, e);
  }, variant: mac);

  testWidgets('요약: 쓰는 사이 대상이 사라지면(토픽 삭제·구간 끝 이동) 글자는 보존한 입력으로', (t) async {
    final e = await open(t);
    final s = e.c.s! as WhSession;
    await pick(t, e, '가');
    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), '아까운 글');
    final gone = m.cloneDoc(docOf(e))..root.children.removeAt(0);
    s.t.applyRemote(m.cloneDoc(gone));
    await t.pumpAndSettle();
    expect([e.c.summaryEdit, ...e.c.orphans], [null, '아까운 글']);

    await multi(t, e, {'b', 'c'});
    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), '구간 글');
    final cut = m.cloneDoc(docOf(e));
    cut.root.children.first.children.add(cut.root.children.removeLast()); // 다 → 나의 자식
    s.t.applyRemote(m.cloneDoc(cut));
    await t.pumpAndSettle();
    expect([e.c.summaryEdit, ...e.c.orphans], [null, '아까운 글', '구간 글']);
    await close(t, e);
  }, variant: mac);

  testWidgets('요약 입력란은 구조 11종에서 모두 맵 안에 뜨고, 반영하면 상자가 그려진다', (t) async {
    final e = await open(t);
    for (final x in MapStructure.values) {
      e.c.setLayout(x);
      await t.pumpAndSettle();
      await pick(t, e, '가');
      e.c.editSummary();
      await t.pumpAndSettle();
      final map = t.getRect(find.byType(MapView)), f = t.getRect(k('map-summary'));
      expect(map.contains(f.topLeft) && map.contains(f.bottomRight), true, reason: x.name);
      await t.enterText(k('map-summary'), x.name);
      await submit(t);
      expect(e.c.view.layout!.decos.where((d) => d.summary), hasLength(1), reason: x.name);
      expect(docOf(e).summaryOf('a')?['label'], x.name);
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('관계선: 막대 → 마우스 따라 미리보기 → 토픽 누르기 → 선이 골라짐 → 이름·모양 되돌리기·삭제, 취소', (t) async {
    final e = await open(t);
    await pick(t, e, '나');
    await tap(t, 'bar-relation');
    expect(bar(), ['link-cancel']);
    LinkPainter p() => t.widget<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is LinkPainter)).painter! as LinkPainter;
    expect(p().end, isNull);
    final g = await t.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: nodeAt(t, e, '나') + const Offset(300, 60));
    await g.moveBy(const Offset(5, 5));
    await t.pump();
    expect([p().end != null, p().to], [true, null]);
    await g.moveTo(nodeAt(t, e, '다'));
    await t.pump();
    expect(p().to, e.c.view.screenRectOf('c'));
    await g.removePointer();
    await tap(t, 'bar-link-cancel');
    expect(e.c.relFrom, isNull);
    expect(find.byType(LinkPreview), findsNothing);

    await tap(t, 'bar-relation');
    await press(t, LogicalKeyboardKey.arrowUp); // 방향키로 고르면 그 토픽까지
    expect(p().to, e.c.view.screenRectOf('a'));
    await t.tapAt(nodeAt(t, e, '다'));
    await t.pumpAndSettle();
    final r = docOf(e).relationships.single;
    expect([r['from'], r['to'], e.c.relationSelected], ['b', 'c', r['id']]);
    expect(bar(), ['rel-edit', 'rel-delete']);
    await tap(t, 'bar-rel-edit');
    await t.enterText(k('rel-name'), '참고');
    await submit(t);
    expect(docOf(e).relationships.single['label'], '참고');
    e.c.relationBend('${r['id']}', const Offset(40, 0));
    await t.pumpAndSettle();
    expect(bar(), ['rel-edit', 'rel-reset', 'rel-delete']);
    await press(t, LogicalKeyboardKey.f10, shift: true); // 키보드로도 모양 되돌리기
    await tap(t, 'ctx-rel-reset');
    expect(bar(), ['rel-edit', 'rel-delete']);
    await tap(t, 'bar-rel-delete');
    expect(docOf(e).relationships, isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('자리: 맨 아래 토픽을 누르면 막대가 위로(맵은 그대로 — 두 번 누르면 제목 편집), 좁은 폭에서도 넘치지 않는다', (t) async {
    final e = await open(t, size: const Size(700, 700));
    final map = t.getRect(find.byType(MapView));
    final at = nodeAt(t, e, '다') - map.topLeft;
    e.c.view.move(map.width / 2 - at.dx, map.height - 40 - at.dy);
    await t.pumpAndSettle();
    final low = nodeAt(t, e, '다');
    expect(low.dy, greaterThan(map.bottom - 90));
    await t.tapAt(low);
    await t.pump(const Duration(milliseconds: 60));
    expect(t.getRect(k('topic-bar')).top, lessThan(map.top + 30));
    expect(nodeAt(t, e, '다'), low);
    await t.tapAt(low);
    await t.pumpAndSettle();
    expect(e.c.edit.editing, true);
    await press(t, LogicalKeyboardKey.escape);
    for (final w in [1400.0, 1000.0, 700.0, 390.0]) {
      t.view.physicalSize = Size(w, 700);
      await t.pumpAndSettle();
      final b = t.getRect(k('topic-bar')), mm = t.getRect(find.byType(MapView));
      expect(b.left >= mm.left && b.right <= mm.right, true, reason: '$w');
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('터치(휴대폰): 막대 대신 도구줄 — 관계선·요약·경계·할 일, 잇는 중 취소, 관계선 삭제, 요약 확정·취소·뒤로', (t) async {
    final e = await open(t, touch: true, size: phone);
    await pick(t, e, '가');
    expect(find.descendant(of: find.byType(MapView), matching: k('topic-bar')), findsNothing);
    expect(k('topic-bar'), findsNothing);
    await tap(t, 'touch-boundary');
    expect(docOf(e).boundaries, hasLength(1));
    await tap(t, 'touch-todo');
    expect(e.c.s!.selectedNode.checked, false);

    await tap(t, 'touch-summary');
    expect(k('touch-child'), findsNothing);
    await t.enterText(k('map-summary'), '하나');
    await tap(t, 'touch-text-cancel');
    expect(docOf(e).summaryOf('a'), isNull);
    await tap(t, 'touch-summary');
    await t.enterText(k('map-summary'), '하나');
    await tap(t, 'touch-text-commit');
    expect(docOf(e).summaryOf('a')?['label'], '하나');
    await tap(t, 'touch-summary');
    await t.enterText(k('map-summary'), 'x > y');
    e.c.back(); // 뒤로: 걸리면 남고
    await t.pumpAndSettle();
    expect(e.c.summaryError, isNotNull);
    await t.enterText(k('map-summary'), '둘');
    e.c.back(); // 되면 반영
    await t.pumpAndSettle();
    expect([e.c.summaryEdit, docOf(e).summaryOf('a')?['label'], e.c.screen], [null, '둘', Screen.editor]);

    await tap(t, 'touch-relation');
    await tap(t, 'touch-link-cancel');
    expect(e.c.relFrom, isNull);
    await tap(t, 'touch-relation');
    await t.tapAt(nodeAt(t, e, '나'));
    await t.pumpAndSettle();
    expect(e.c.relationSelected, isNotNull);
    await tap(t, 'touch-rel-delete');
    expect(docOf(e).relationships, isEmpty);

    await pick(t, e, '나');
    await t.longPressAt(nodeAt(t, e, '나'));
    await t.pumpAndSettle();
    for (final x in ['summary', 'boundary', 'todo', 'relation']) {
      expect(k('touch-menu-$x'), findsOneWidget);
    }
    await tap(t, 'touch-menu-summary');
    expect(k('map-summary'), findsOneWidget);
    await close(t, e);
  }, variant: android);

  /// 입력기 조합 중인 글자
  Future<void> compose(WidgetTester t, String field, String text) async {
    await t.showKeyboard(k(field));
    t.testTextInput.updateEditingValue(TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length), composing: TextRange(start: 0, end: text.length)));
    await t.pump();
  }

  testWidgets('막대 확정·취소(키보드 없는 휴대폰 웹): 요약·관계선 이름, 마우스로 「취소」를 눌러도 먼저 반영하지 않는다', (t) async {
    final e = await open(t);
    await pick(t, e, '가');
    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), '버림');
    await t.tap(k('bar-text-cancel'), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect([e.c.summaryEdit, docOf(e).summaryOf('a')], [null, null]);
    await tap(t, 'bar-summary');
    await compose(t, 'map-summary', '한글');
    await tap(t, 'bar-text-commit');
    expect(docOf(e).summaryOf('a')?['label'], '한글');

    await tap(t, 'bar-relation');
    await t.tapAt(nodeAt(t, e, '나'));
    await t.pumpAndSettle();
    await tap(t, 'bar-rel-edit');
    await t.enterText(k('rel-name'), '버림');
    await t.tap(k('bar-text-cancel'), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect([e.c.relEditing, docOf(e).relationships.single['label']], [null, null]);
    await tap(t, 'bar-rel-edit');
    await t.enterText(k('rel-name'), '이름');
    await tap(t, 'bar-text-commit');
    expect(docOf(e).relationships.single['label'], '이름');
    await close(t, e);
  }, variant: mac);

  testWidgets('터치: 조합 중에도 확정·다른 토픽 누르기가 되고, + 버튼은 요약을 먼저 반영한다, 마우스로 취소', (t) async {
    final e = await open(t, touch: true, size: phone);
    await pick(t, e, '가');
    await tap(t, 'touch-summary');
    expect(t.getRect(k('map-summary')).overlaps(t.getRect(find.byType(MapView)).intersect(e.c.view.screenRectOf('a')!.shift(t.getTopLeft(find.byType(MapView))))), false); // 좁은 화면에서도 쓰는 토픽을 덮지 않는다
    await compose(t, 'map-summary', '한글');
    await tap(t, 'touch-text-commit');
    expect(docOf(e).summaryOf('a')?['label'], '한글');
    await tap(t, 'touch-summary');
    await compose(t, 'map-summary', '둘째');
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(nodeAt(t, e, '다'));
    await t.pumpAndSettle();
    expect([e.c.s!.selection, docOf(e).summaryOf('a')?['label']], ['c', '둘째']);
    await pick(t, e, '가');
    await tap(t, 'touch-summary');
    await t.enterText(k('map-summary'), '버림');
    await t.tap(k('touch-text-cancel'), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(docOf(e).summaryOf('a')?['label'], '둘째');
    await tap(t, 'touch-summary');
    await t.enterText(k('map-summary'), 'a > b');
    e.c.router.addFromHandle(PendingHow.child);
    await t.pumpAndSettle();
    expect([e.c.edit.editing, e.c.summaryError != null], [false, true]);
    await t.enterText(k('map-summary'), '셋째');
    e.c.router.addFromHandle(PendingHow.child);
    await t.pumpAndSettle();
    expect([e.c.edit.editing, docOf(e).summaryOf('a')?['label']], [true, '셋째']);
    e.c.edit.cancel();
    await close(t, e);
  }, variant: android);

  testWidgets('터치: 범위 모드가 아닌 형제 범위(외장 키보드·요약 상자)도 범위 도구줄 — 꾸밈·범위 해제', (t) async {
    final e = await open(t, touch: true, size: phone);
    await pick(t, e, '나');
    e.c.s!.setRange(const RangeSel(anchor: 'b', focus: 'c'));
    e.c.sync(false);
    await t.pumpAndSettle();
    expect([k('touch-todo').evaluate().length, k('touch-deco').evaluate().length], [0, 1]);
    await tap(t, 'touch-summary');
    await t.enterText(k('map-summary'), '둘');
    await tap(t, 'touch-text-commit');
    expect([docOf(e).summaries.single['from'], docOf(e).summaries.single['to']], ['b', 'c']);
    await tap(t, 'touch-range-clear');
    expect([e.c.s!.range, k('touch-todo').evaluate().length], [null, 1]);
    await close(t, e);
  }, variant: android);

  testWidgets('구간 요약을 쓰는 사이 가운데 토픽이 빠지면 달라진 구간에 붙이지 않고 보존한다', (t) async {
    final e = await open(t);
    await multi(t, e, {'a', 'b', 'c'});
    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), '셋');
    (e.c.s! as WhSession).t.applyRemote(m.cloneDoc(m.cloneDoc(docOf(e))..root.children.removeAt(1)));
    await t.pumpAndSettle();
    expect([e.c.summaryEdit, ...e.c.orphans], [null, '셋']);
    expect(docOf(e).summaries, isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('맨 아래에서 걸리면 이유를 입력란 위에, 화면 밖 관계선 이름 칸은 안으로 당긴다', (t) async {
    final e = await open(t, size: const Size(1400, 420));
    await pick(t, e, '다');
    e.c.view.move(0, 3000);
    await t.pumpAndSettle();
    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), '>');
    await submit(t);
    final map = t.getRect(find.byType(MapView));
    final f0 = t.getRect(k('map-summary'));
    expect(f0.bottom, greaterThan(map.bottom - 60));
    expect(t.getRect(k('map-text-error')).bottom, lessThanOrEqualTo(f0.top));
    await tap(t, 'bar-text-cancel');
    (e.c.s! as WhSession).t.addRelationship('a', 'b');
    final id = (e.c.s! as WhSession).t.lastRelationship!;
    e.c.view.move(0, 3000);
    await t.pumpAndSettle();
    e.c.editRelation(id);
    await t.pumpAndSettle();
    final f = t.getRect(k('rel-name'));
    expect(map.contains(f.topLeft) && map.contains(f.bottomRight - const Offset(1, 1)), true);
    await close(t, e);
  }, variant: mac);

  testWidgets('여러 선택 중 지금 토픽이 사라지거나(다른 기기) 실행 취소가 선택을 옮겨도 꾸밈·할 일은 고른 토픽에만', (t) async {
    Future<void> paint(AppEnv e) async {
      final d = e.c.decoTarget();
      expect(e.c.decoApply(d, d.deco.copyWith(shape: DecoShape.pill), d.visible), null);
      e.c.toggleCheck();
      await t.pumpAndSettle();
    }

    List<String> painted(AppEnv e) => [for (final n in docOf(e).nodes) if (n.style != null || n.checked != null) n.id];

    final e = await open(t);
    await multi(t, e, {'a', 'b', 'c'});
    expect(e.c.s!.selection, 'a');
    (e.c.s! as WhSession).t.applyRemote(m.cloneDoc(m.cloneDoc(docOf(e))..root.children.removeAt(0)));
    await t.pumpAndSettle();
    await paint(e);
    expect(painted(e), ['b', 'c']);
    await close(t, e);

    final v = await open(t);
    await pick(t, v, '가1');
    (v.c.s! as WhSession).t.rename('a1', '고침');
    await t.pumpAndSettle();
    await multi(t, v, {'b', 'c'});
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(v.c.multiIds, {'b', 'c'});
    await paint(v);
    expect(painted(v), ['b', 'c']);
    await close(t, v);
  }, variant: mac);

  testWidgets('여러 선택이 모두 접혀 숨으면 꾸밈·할 일이 조상에 적용되지 않는다', (t) async {
    final e = await open(t);
    await multi(t, e, {'a1', 'a2'});
    (e.c.s! as WhSession).t.toggleFold('a');
    e.c.sync(false);
    await t.pumpAndSettle();
    expect([e.c.multiActive, e.c.multiCount], [true, 0]);
    expect(e.c.decoTarget().why, contains('접혀'));
    e.c.toggleCheck();
    expect(docOf(e).nodes.where((n) => n.checked != null), isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('꾸밈 패널: 여러 선택의 요약도 막대처럼 이어진 형제를 하나로 묶고, 묶을 수 없으면 막고 까닭을 보인다', (t) async {
    final e = await open(t);
    TextField field() => t.widget<TextField>(k('deco-summary'));
    await pick(t, e, '나');
    await tap(t, 'bar-summary');
    await t.enterText(k('map-summary'), '나만');
    await submit(t);
    await multi(t, e, {'b', 'c'});
    await tap(t, 'bar-deco');
    await t.ensureVisible(k('deco-summary'));
    expect(field().controller!.text, ''); // 지금 토픽 「나」의 요약이 아니라 묶음의 요약
    await t.enterText(k('deco-summary'), '둘');
    await submit(t);
    Map<String, Object?> range() => docOf(e).summaries.singleWhere((x) => x['from'] != null);
    expect([range()['from'], range()['to'], range()['label']], ['b', 'c', '둘']);
    expect([docOf(e).summaryOf('b')?['label'], docOf(e).summaryOf('c')], ['나만', null]); // 토픽마다의 요약은 그대로
    expect(e.c.multiIds, {'b', 'c'}); // 이어서 색도 바꿀 수 있게 선택은 그대로

    await tap(t, 'deco-boundary'); // 다른 꾸밈은 고른 토픽마다, 요약은 건드리지 않는다
    expect([docOf(e).boundaries.length, range()['label'], docOf(e).summaryOf('b')?['label']], [2, '둘', '나만']);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    await t.ensureVisible(k('deco-summary'));
    await t.enterText(k('deco-summary'), '');
    await submit(t);
    expect([for (final x in docOf(e).summaries) x['label']], ['나만']);
    await press(t, LogicalKeyboardKey.keyZ, meta: true); // 한 단계
    expect(range()['label'], '둘');

    await multi(t, e, {'a', 'c'});
    expect([field().enabled, field().controller!.text], [false, '']);
    expect(find.textContaining('이어진 형제만'), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  for (final md in [false, true]) {
    testWidgets('⌥.: 형제 범위(⇧↓)도 여러 선택처럼 모두 접고 편다 — ${md ? '.md' : '.whmind'}', (t) async {
      final e = await open(
        t,
        md: md ? '# 루트\n\n- 가\n  - 가1\n- 나\n  - 나1\n- 다\n- 라\n  - 라1\n' : null,
        d: m.TDoc(documentId: 's_fold', root: nd('r', '루트', [nd('a', '가', [nd('a1', '가1')]), nd('b', '나', [nd('b1', '나1')]), nd('c', '다'), nd('d', '라', [nd('d1', '라1')])])),
      );
      Set<String> folded() => {for (final x in ['가', '나', '라']) if (e.c.s!.folded.contains(idOf(e, x))) x};
      Future<void> fold() => press(t, LogicalKeyboardKey.period, alt: true);
      await pick(t, e, '가');
      await press(t, LogicalKeyboardKey.arrowDown, shift: true);
      await press(t, LogicalKeyboardKey.arrowDown, shift: true); // 가~다, 끝(다)은 하위 없음
      expect([e.c.s!.rangeNodes()!.length, e.c.foldOpens], [3, false]);
      await fold();
      expect([folded(), e.c.s!.rangeNodes()!.length, e.c.foldOpens], [{'가', '나'}, 3, true]); // 범위는 그대로
      await fold();
      expect(folded(), isEmpty);
      e.c.s!.toggleFold(idOf(e, '가')); // 섞여 있으면 모두 접기
      e.c.router.touch(TouchAct.fold); // 메뉴·터치 도구줄도 같은 동작
      await t.pumpAndSettle();
      expect(folded(), {'가', '나'});
      await fold();
      await pick(t, e, '가'); // 하나만 고르면 그 토픽만
      await fold();
      expect(folded(), {'가'});
      await fold();
      if (!md) {
        await multi(t, e, {'a', 'd'}); // 떨어진 여러 선택
        await fold();
        expect(folded(), {'가', '라'});
        e.c.s!.toggleFold(idOf(e, '라')); // 접힌 가·펼친 라: 메뉴 이름 「접기」대로 둘 다 접힌다
        expect(e.c.foldOpens, false);
        e.c.router.touch(TouchAct.fold);
        await t.pumpAndSettle();
        expect(folded(), {'가', '라'});
      }
      await close(t, e);
    }, variant: mac);
  }
}
