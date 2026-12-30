// 「맵」 설정
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Color, ColoredBox, CustomPaint, EditableText, ValueKey;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/map/deco.dart';
import 'package:woohey_mindmap/map/layout.dart';
import 'package:woohey_mindmap/map/map_style.dart';
import 'package:woohey_mindmap/map/map_view.dart';
import 'package:woohey_mindmap/ui/fonts.dart' show codeFamily, mapMono, uiFontFamily;

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<AppEnv> openWh(WidgetTester t, m.TDoc d) async {
  final fa = FakeAccess()..set('map.whmind', m.encodePackage(m.Package(d, const {})));
  final e = await pumpApp(t, fa: fa);
  fa.queue.add('map.whmind');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  return e;
}

m.TDoc doc({bool fillB = false, bool grayC = false}) => m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [m.TNode(title: 'A1')]),
      m.TNode(title: 'B', note: '첫 줄\n\n둘째 줄 [링크](http://x)\n![사진](a.png)', style: fillB ? {'fill': 'blue'} : null),
      m.TNode(title: 'C', style: grayC ? {'branch': 'gray'} : null),
      m.TNode(title: 'D'),
      m.TNode(id: 'n_float', title: 'F', style: {'float': {'x': 300.0, 'y': -250.0}}),
    ]));

void main() {
  tearDown(() {
    layoutSpacing = 1;
    mapMono = false;
  });

  test('메모 보기 글: 빈 줄 빼고 그림·링크는 글자로(주소 안 괄호 한 겹까지), 빈 메모는 없음', () {
    expect(noteLines('첫 줄\n\n둘째 줄 [링크](http://x)\n![사진](a.png)\n![](b.png)'), '첫 줄\n둘째 줄 링크\n🖼 사진\n🖼 그림');
    expect(noteLines('[위키](https://x/a_(b)) 끝\n![그림](p_(1).png)'), '위키 끝\n🖼 그림');
    expect(noteLines('  \n\n'), isNull);
  });

  testWidgets('맵 설정마다: 패널 버튼 = 파일 값(이름·불리언), 실행 취소 한 단계, 같은 값은 단계 없음, 다시 열어도 그대로', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    final picks = <(String, Object)>[
      ('theme', 'ocean'), ('background', 'cream'), ('font', 'mono'), ('lineWidth', 'thick'), ('level3Shape', 'none'), ('level0Fill', 'none'), ('level2Fill', 'teal'), ('level1Size', 'large'), ('palette', '#112233,#445566'),
      for (final (k, _, d) in mapToggles) (k, !d),
    ];
    for (final (k, v) in picks) {
      final before = s.t.doc.layout[k];
      e.c.setMapOption(k, v);
      await t.pumpAndSettle();
      expect(s.t.doc.layout[k], v, reason: k);
      await press(t, LogicalKeyboardKey.keyZ, meta: true);
      expect(s.t.doc.layout[k], before, reason: '$k 실행 취소');
      await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
      expect(s.t.doc.layout[k], v);
    }
    e.c.setMapOption('theme', 'ocean'); // 같은 값: 단계 없음
    e.c.setMapOption('dots', false);
    await press(t, LogicalKeyboardKey.keyZ, meta: true); // 마지막 켜고 끄기만 되돌린다
    expect(s.t.doc.layout[mapToggles.last.$1], isNull);
    expect(s.t.doc.layout['theme'], 'ocean');
    await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await e.c.flow.backupIdle();
    e.fa.queue.add('map.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await t.pumpAndSettle();
    final st = e.c.view.style;
    expect([st.theme, st.background, st.font, st.lineWidth, st.dots, st.rainbow, st.compact], [MapTheme.ocean, MapBg.cream, MapFont.mono, LineWidth.thick, false, false, true]);
    await close(t, e);
  }, variant: mac);

  testWidgets('패널: 빈 곳을 눌러 「맵」 → 색 테마·보기 켜고 끄기 버튼, 맵 바탕이 테마 색', (t) async {
    final e = await openWh(t, doc());
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + const Offset(30, 30));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('map-opt-theme-night')));
    await t.tap(find.byKey(const ValueKey('map-opt-theme-night')));
    await t.pumpAndSettle();
    final bg = MapTheme.night.colors(MapColors.light).bg;
    expect(find.descendant(of: find.byType(MapView), matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == bg)), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('map-opt-dots')));
    await t.tap(find.byKey(const ValueKey('map-opt-dots')));
    await t.pumpAndSettle();
    expect(e.c.view.style.dots, false);
    await close(t, e);
  }, variant: mac);

  testWidgets('촘촘하게: 간격 0.6배(맵이 작아짐), 끄면 그대로', (t) async {
    final e = await openWh(t, doc());
    final w0 = e.c.view.layout!.bounds.width;
    e.c.setMapOption('compact', true);
    await t.pumpAndSettle();
    expect(layoutSpacing, 0.6);
    expect(e.c.view.layout!.bounds.width, lessThan(w0));
    e.c.setMapOption('compact', false);
    await t.pumpAndSettle();
    expect(e.c.view.layout!.bounds.width, w0);
    await close(t, e);
  }, variant: mac);

  testWidgets('균형 끄기 = 앞 절반 오른쪽·나머지 왼쪽, 그때 끌어 놓아도 좌우 기억은 그대로', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.radial);
    await t.pumpAndSettle();
    final remembered = {for (final x in ['A', 'B', 'C', 'D']) x: e.c.view.isLeft(id(x))};
    e.c.setMapOption('balance', false);
    await t.pumpAndSettle();
    expect([for (final x in ['A', 'B', 'C', 'D']) e.c.view.isLeft(id(x))], [false, false, true, true]);
    expect(e.c.view.isLeft('n_float'), false);
    expect(remembered['A'], true, reason: '테스트 전제: A는 방사형에서 왼쪽');
    // 오른쪽(B) 뒤에 A를 놓기 — 균형 켬이면 A의 기억이 오른쪽으로 바뀌었을 자리
    final origin = t.getTopLeft(find.byType(MapView));
    final g = await t.startGesture(e.c.view.screenRectOf(id('A'))!.shift(origin).center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(e.c.view.screenRectOf(id('B'))!.shift(origin).bottomCenter - const Offset(0, 2));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    e.c.setMapOption('balance', true);
    await t.pumpAndSettle();
    expect(e.c.view.isLeft(id('A')), remembered['A']);
    await close(t, e);
  }, variant: mac);

  testWidgets('무지개 = 주가지 순번 색(떠 있는 토픽 제외, 노드 지정이 이김, 하위 상속), 관계선 색은 같은 표', (t) async {
    final e = await openWh(t, doc(grayC: true));
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('rainbow', true);
    await t.pumpAndSettle();
    final c = MapColors.light;
    final col = e.c.view.edgeColorsFor(c);
    expect(col[id('A')], c.branchOf(DecoColor.red));
    expect(col[id('A1')], c.branchOf(DecoColor.red)); // 상속
    expect(col[id('B')], c.branchOf(DecoColor.orange));
    expect(col[id('C')], c.branchOf(DecoColor.gray)); // 노드 지정
    expect(col.containsKey('n_float'), false);
    await close(t, e);
  }, variant: mac);

  testWidgets('메모 보기 = 노드가 커지고(제목 아래 여러 줄), 화면 읽기에 메모, 루트·채우기 위 글자색은 배지 규칙, 편집 입력란은 노드를 덮어도 이웃과 안 겹침', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final h0 = e.c.view.viewOf(id('B'))!.natural.height;
    e.c.setMapOption('showNotes', true);
    await t.pumpAndSettle();
    final v = e.c.view.viewOf(id('B'))!;
    expect(v.note, '첫 줄\n둘째 줄 링크\n🖼 사진');
    expect(v.natural.height, greaterThan(h0 + 3 * 12));
    expect(v.label, contains('메모 첫 줄'));
    expect(e.c.view.viewOf(id('A'))!.note, isNull);
    final rb = e.c.view.rectOf(id('B'))!, rc = e.c.view.rectOf(id('C'))!;
    expect(rb.overlaps(rc), false);
    // 편집해도 C와 겹치지 않는다
    await t.tapAt(e.c.view.screenRectOf(id('B'))!.shift(t.getTopLeft(find.byType(MapView))).center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.f2);
    await t.pumpAndSettle();
    expect(e.c.view.rectOf(id('B'))!.overlaps(e.c.view.rectOf(id('C'))!), false);
    await press(t, LogicalKeyboardKey.escape);
    await close(t, e);
  }, variant: mac);

  testWidgets('채우기 노드 위 메모 글자색 = 채우기 글자색', (t) async {
    final e = await openWh(t, doc(fillB: true));
    final s = e.c.s as WhSession;
    e.c.setMapOption('showNotes', true);
    await t.pumpAndSettle();
    final vb = e.c.view.viewOf(s.t.doc.nodes.firstWhere((n) => n.title == 'B').id)!;
    expect(vb.noteSpan(MapColors.light).style!.color, MapColors.light.deco(DecoColor.blue).$2);
    await close(t, e);
  }, variant: mac);

  testWidgets('글꼴 고정폭: 크기를 다시 잰다(측정 키), 떠 있는 토픽 색: 채우기 없는 떠 있는 토픽만', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('font', 'mono');
    await t.pumpAndSettle();
    expect(mapMono, true);
    expect(e.c.view.viewOf(id('A'))!.span().style!.fontFamily, codeFamily); // 테스트 글꼴은 폭이 같아 크기 대신 글꼴로
    e.c.setMapOption('floatColor', true);
    await t.pumpAndSettle();
    final c = MapColors.light;
    expect(e.c.view.viewOf('n_float')!.fillOf(c), c.deco(DecoColor.red));
    e.c.setMapOption('topicFill', 'none');
    await t.pumpAndSettle();
    expect(e.c.view.viewOf('n_float')!.fillOf(c), c.deco(DecoColor.red)); // 토픽 채우기와 따로
    expect(e.c.view.viewOf(id('A'))!.fillOf(c), isNull);
    expect(s.t.nodeOf('n_float')!.style?['fill'], isNull); // 원문은 그대로
    await close(t, e);
  }, variant: mac);

  testWidgets('.md 문서: 맵 설정은 화면 값(원문·저장 상태·실행 취소 그대로, 다른 문서를 열어도 유지)', (t) async {
    final fa = FakeAccess()
      ..set('a.md', utf8.encode('# 가\n\n- 하나\n- 둘\n'))
      ..set('b.md', utf8.encode('# 나\n\n- 셋\n'));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('a.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    final text = e.c.s!.text;
    e.c.setMapOption('theme', 'forest');
    e.c.setMapOption('rainbow', true);
    await t.pumpAndSettle();
    expect([e.c.view.style.theme, e.c.view.style.rainbow], [MapTheme.forest, true]);
    expect(e.c.unsaved, false);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(e.c.s!.text, text);
    expect(e.c.view.style.rainbow, true);
    fa.queue.add('b.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(e.c.view.style.theme, MapTheme.forest);
    expect(AppController.autoSaveDelay, isNull);
    await close(t, e);
  }, variant: mac);

  testWidgets('설정 하나도 3초 뒤 자동 저장, 다시 열면 그대로', (t) async {
    AppController.autoSaveDelay = const Duration(seconds: 3);
    addTearDown(() => AppController.autoSaveDelay = null);
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    e.c.setMapOption('theme', 'night');
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(s.dirty, false);
    expect(m.decodePackage(e.fa.get('map.whmind')!).doc.layout['theme'], 'night');
    await close(t, e);
  }, variant: mac);

  testWidgets('관계선 색 켜면 그리는 선이 시작 토픽 색, 관계선 이름은 고정폭이어도 UI 글꼴', (t) async {
    final d = doc();
    final a = d.root.children[0], c = d.root.children[2];
    d.relationships.add({'id': 'r1', 'from': a.id, 'to': c.id, 'label': '이름'});
    final e = await openWh(t, d);
    e.c.setMapOption('rainbow', true);
    e.c.setMapOption('font', 'mono');
    await t.pumpAndSettle();
    Map<String, Color> tint() => (t.widget<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_RelPainter')).painter as dynamic).tint as Map<String, Color>;
    expect(tint(), isEmpty); // 끄면 강조색
    e.c.setMapOption('relationColor', true);
    await t.pumpAndSettle();
    expect(tint()[a.id], MapColors.light.branchOf(DecoColor.red));
    expect(relationSpan('이름', null).style!.fontFamily, uiFontFamily);
    await close(t, e);
  }, variant: mac);

  testWidgets('메모 보기는 6줄까지(넘쳐도 6줄 높이), 편집 입력란 사각형이 아래 노드와 겹치지 않음', (t) async {
    final six = List.generate(6, (i) => '줄$i').join('\n'), ten = List.generate(10, (i) => '줄$i').join('\n');
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'A', note: six), m.TNode(title: 'B', note: ten), m.TNode(title: 'C')])));
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('showNotes', true);
    await t.pumpAndSettle();
    expect(e.c.view.viewOf(id('B'))!.natural.height, e.c.view.viewOf(id('A'))!.natural.height);
    final origin = t.getTopLeft(find.byType(MapView));
    await t.tapAt(e.c.view.screenRectOf(id('B'))!.shift(origin).center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.f2);
    await t.pumpAndSettle();
    final input = t.getRect(find.byType(EditableText));
    expect(input.overlaps(e.c.view.screenRectOf(id('C'))!.shift(origin)), false);
    await press(t, LogicalKeyboardKey.escape);
    await close(t, e);
  }, variant: mac);
}
