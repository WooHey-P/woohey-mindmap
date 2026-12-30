// 토픽 채우기·가지 색 묶음·내 디자인: 대비, 우선순위, 상태마다 입구(새 맵·기존 맵·.md·휴대폰), 저장 실패
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show AnimatedContainer, Border, BoxDecoration, Color, Colors, EditableText, Key, Slider, TextDecoration, TextSpan, ValueKey;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/app/designs.dart';
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/map/deco.dart';
import 'package:woohey_mindmap/map/layout.dart' show Connector;
import 'package:woohey_mindmap/map/map_style.dart';
import 'package:woohey_mindmap/map/map_view.dart';
import 'package:woohey_mindmap/map/title_render.dart' show TitleRun;

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
Key k(String s) => ValueKey(s);

m.TDoc doc([Map<String, Object?>? layout]) => m.TDoc(
      layout: layout,
      root: m.TNode(title: 'R', children: [
        m.TNode(title: 'A', children: [
          m.TNode(title: 'A1', children: [m.TNode(title: 'A11')]),
        ]),
        m.TNode(title: 'B', style: {'fill': 'blue'}, children: [m.TNode(title: 'B1')]),
        m.TNode(title: 'C', style: {'branch': 'gray'}),
        m.TNode(id: 'n_float', title: 'F', style: {'float': {'x': 300.0, 'y': -250.0}}),
      ]),
    );

Future<AppEnv> open(WidgetTester t, {m.TDoc? of, Map<String, Object?>? layout, String? designs, Size size = const Size(1400, 900), bool touch = false}) async {
  final fa = FakeAccess()..set('map.whmind', m.encodePackage(m.Package(of ?? doc(layout), const {})));
  final e = await pumpApp(t, fa: fa, whmind: true, designs: designs, size: size, touch: touch);
  fa.queue.add('map.whmind');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  return e;
}

NodeView view(AppEnv e, String title) => e.c.view.viewOf((e.c.s as WhSession).t.doc.nodes.firstWhere((n) => n.title == title).id)!;

Future<void> tap(WidgetTester t, String key) async {
  await t.ensureVisible(find.byKey(k(key)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(k(key)));
  await t.pumpAndSettle();
}

/// 상단 「꾸밈」 → 맵 탭
Future<void> openMap(WidgetTester t) async {
  await tap(t, 'btn-deco');
  await tap(t, 'deco-tab-map');
}

Future<void> save(WidgetTester t, String name) async {
  await tap(t, 'design-save');
  await t.enterText(find.byKey(k('dlg-name')), name);
  await tap(t, 'dlg-ok');
}

void main() {
  test('대비: 모든 테마 × 바탕 × 색 묶음·임의 색 — 채우기 글자·완료 글자·배지·코드 4.5:1, 선은 밝은 바탕 2:1·어두운 바탕 3:1', () {
    final r = math.Random(1);
    final hues = <Hue>[
      grayHue,
      for (final p in MapPalette.values) ...paletteHues(p.name),
      for (final x in [0xff000000, 0xffffffff, 0xffffff00, 0xff0000ff, 0xff777777]) (deco: null, custom: Color(x)),
      for (var i = 0; i < 60; i++) (deco: null, custom: Color(0xff000000 | r.nextInt(0x1000000))),
    ];
    for (final sys in [MapColors.light, MapColors.dark]) {
      for (final th in MapTheme.values) {
        for (final b in MapBg.values) {
          final c = MapStyle(theme: th, background: b).apply(sys);
          for (final h in hues) {
            final why = '${sys.isDark} $th $b $h';
            expect(contrastOf(c.paint(h).line, c.bg), greaterThanOrEqualTo(c.isDark ? 3 : 2), reason: '선 $why');
            for (final soft in [false, true]) {
              final v = NodeView('a', NodeKind.main, false, [TitleRun('x'), TitleRun('c', code: true), TitleRun('m', mark: true)], true, true, 0, false, false)
                ..autoFill = h
                ..soft = soft;
              final (bg, fg) = v.fillOf(c)!;
              expect(contrastOf(fg, bg), greaterThanOrEqualTo(4.5), reason: '글자 $soft $why');
              expect(contrastOf(v.badgeColor(c, c.faint), bg), greaterThanOrEqualTo(4.5), reason: '배지 $soft $why');
              final span = v.span(c);
              expect(contrastOf(span.style!.color!, bg), greaterThanOrEqualTo(4.5), reason: '완료 $soft $why');
              for (final x in span.children!.cast<TextSpan>().where((x) => x.style!.backgroundColor != null)) {
                expect(contrastOf(x.style!.color ?? span.style!.color!, x.style!.backgroundColor!), greaterThanOrEqualTo(4.5), reason: '${x.text} $soft $why');
              }
            }
          }
        }
      }
    }
  });

  test('색 묶음 값: 이름·색 목록만, 틀린 색은 버리고 최대 7개, 남은 것이 없으면 기본', () {
    String p(Object? v) => MapStyle.parse({'palette': v}).palette;
    expect([p(null), p(3), p('없는이름'), p('#12'), p('vivid')], ['basic', 'basic', 'basic', 'basic', 'vivid']);
    expect(p('#AABBCC,red,#112233'), '#aabbcc,#112233');
    expect(p(List.filled(9, '#112233').join(',')).split(',').length, paletteMax);
    for (final x in MapPalette.values) {
      expect(paletteHues(x.name).length, 7);
      expect(paletteHues(x.name).every((h) => (h.deco == null) != (h.custom == null)), true);
    }
  });

  test('디자인 목록: 다시 읽어도 같고, 깨진 글·모르는 값은 기본으로', () {
    final d = decodeDesigns(encodeDesigns([Design('가', {'theme': 'ocean', 'palette': '#112233', 'connector': 'elbow'}, forNew: true)])).single;
    expect([d.name, d.forNew, d.values['theme'], d.values['palette'], d.values['connector'], d.values.length], ['가', true, 'ocean', '#112233', 'elbow', designKeys.length]);
    expect(decodeDesigns('{깨짐'), isEmpty);
    final x = decodeDesigns('[{"name":"나","values":{"theme":9,"topicShape":"x","connector":1}},{"name":3}]').single;
    expect([x.values['theme'], x.values['level1Shape'], x.values['connector'], x.values['level2Fill']], ['auto', 'rect', null, 'auto']);
    // 레벨 값이 없던 때 저장한 디자인: 옛 값으로 레벨을 정한다
    final old = Design('옛', {'topicShape': 'pill', 'topicFill': 'main'}).values;
    expect([for (var i = 0; i < 4; i++) (old['level${i}Shape'], old['level${i}Fill'])], [('rect', 'auto'), ('pill', 'auto'), ('pill', 'none'), ('pill', 'auto')]);
  });

  testWidgets('기존 맵(값 없음): 열면 바로 새 모습 — 1단계 진하게·2단계 연하게·3단계 흰 상자, 파일은 그대로', (t) async {
    final e = await open(t);
    final c = MapColors.light;
    expect(view(e, 'A').fillOf(c), c.deco(DecoColor.red));
    final (soft, ink) = view(e, 'A1').fillOf(c)!;
    expect([soft != c.node, soft != c.deco(DecoColor.red).$1, ink], [true, true, c.text]);
    expect(view(e, 'A11').fillOf(c), isNull);
    expect(view(e, 'R').fillOf(c), isNull);
    expect(view(e, 'B').fillOf(c), c.deco(DecoColor.blue)); // 직접 준 채우기가 이긴다
    expect(view(e, 'B1').autoFill!.deco, DecoColor.orange); // 하위는 가지 색
    expect(view(e, 'C').fillOf(c), c.deco(DecoColor.gray)); // 가지 색 지정
    expect(view(e, 'F').fillOf(c), isNull); // 떠 있는 토픽은 가지 색이 없다
    expect([(e.c.s as WhSession).t.doc.layout, e.c.unsaved], [<String, Object?>{}, false]);
    await close(t, e);
  }, variant: mac);

  testWidgets('기존 맵(무지개 가지를 끈 맵): 회색으로 단계만 구분', (t) async {
    final e = await open(t, layout: {'rainbow': false});
    final c = MapColors.light;
    expect(view(e, 'A').fillOf(c), c.deco(DecoColor.gray));
    expect(e.c.view.edgeColorsFor(c).containsKey((e.c.s as WhSession).t.doc.root.children.first.id), false); // 선은 기본 색
    await close(t, e);
  }, variant: mac);

  testWidgets('입구: 꾸밈 → 레벨 채우기, 맵 탭 → 가지 색 → 직접 고르기', (t) async {
    final e = await open(t);
    final s = e.c.s as WhSession;
    await tap(t, 'btn-deco');
    await tap(t, 'level-1');
    await tap(t, 'level-fill-none');
    expect([s.t.doc.layout['level1Fill'], view(e, 'A').fillOf(MapColors.light)], ['none', null]);
    await tap(t, 'level-fill-auto');
    await tap(t, 'level-2');
    await tap(t, 'level-fill-none');
    expect([view(e, 'A').autoFill != null, view(e, 'A1').autoFill], [true, null]);
    await tap(t, 'deco-tab-map');
    await tap(t, 'map-opt-palette-vivid');
    expect(view(e, 'A').fillOf(MapColors.light)!.$1, parseHex('#d13438'));

    await tap(t, 'map-palette-custom');
    await t.enterText(find.byKey(k('palette-hex')), '#123456');
    for (var i = 0; i < 6; i++) {
      await tap(t, 'palette-1');
      await tap(t, 'palette-remove');
    }
    await tap(t, 'palette-0');
    await tap(t, 'dlg-ok');
    expect(s.t.doc.layout['palette'], '#123456');
    expect(view(e, 'A').fillOf(MapColors.light)!.$1, const Color(0xff123456));

    // 틀린 값: 「쓰기」를 막고 알린다. # 없이 써도 된다
    await tap(t, 'map-palette-custom');
    await t.enterText(find.byKey(k('palette-hex')), '#12345');
    await tap(t, 'dlg-ok');
    expect(find.text('#rrggbb 꼴로 적으세요'), findsOneWidget);
    await t.enterText(find.byKey(k('palette-hex')), '654321');
    await tap(t, 'dlg-ok');
    expect(s.t.doc.layout['palette'], '#654321');
    e.c.setMapOption('palette', '#123456');
    await t.pumpAndSettle();

    // 막대로 바꾸고 색 추가, 취소하면 그대로
    await tap(t, 'map-palette-custom');
    t.widget<Slider>(find.byKey(k('palette-밝기'))).onChanged!(1);
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(find.descendant(of: find.byKey(k('palette-hex')), matching: find.byType(EditableText))).controller.text, isNot('#123456'));
    await tap(t, 'palette-add');
    await tap(t, 'dlg-cancel');
    expect(s.t.doc.layout['palette'], '#123456');
    await close(t, e);
  }, variant: mac);

  testWidgets('내 디자인: 저장 → 다른 모습 → 적용(실행 취소 한 단계) → 새 맵에 쓰기 → 이름 바꾸기 → 지우기', (t) async {
    final e = await open(t, layout: {'theme': 'ocean', 'palette': '#123456', 'connector': 'elbow'});
    await openMap(t);
    await save(t, '바다');
    expect(decodeDesigns(e.platform.designs).single.name, '바다');
    e.c.setMapOption('theme', 'night');
    e.c.setMapOption('palette', 'calm');
    e.c.setConnector(Connector.curve);
    await t.pumpAndSettle();
    await tap(t, 'design-바다');
    expect([e.c.view.style.theme, e.c.view.style.palette, e.c.view.pickedConnector], [MapTheme.ocean, '#123456', Connector.elbow]);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect([e.c.view.style.theme, e.c.view.style.palette, e.c.view.pickedConnector], [MapTheme.night, 'calm', Connector.curve]);

    // 같은 이름: 묻고, 취소하면 그대로
    await save(t, '바다');
    await tap(t, 'dlg-cancel');
    expect(e.c.designs.single.values['theme'], 'ocean');

    await tap(t, 'design-new-바다');
    expect(e.c.newMapLayout()['theme'], 'ocean');
    await tap(t, 'design-rename-바다');
    await t.enterText(find.byKey(k('dlg-name')), '파도');
    await tap(t, 'dlg-ok');
    expect([e.c.designs.single.name, e.c.designs.single.forNew], ['파도', true]);
    await tap(t, 'design-delete-파도');
    await tap(t, 'dlg-delete');
    expect([e.c.designs, decodeDesigns(e.platform.designs), e.c.newMapLayout()], [isEmpty, isEmpty, {'rainbow': true}]);
    await close(t, e);
  }, variant: mac);

  testWidgets('앱을 다시 켜도 새 맵은 고른 디자인으로(편집 아님)', (t) async {
    final e = await pumpApp(t, whmind: true, designs: encodeDesigns([Design('숲', {'theme': 'forest', 'rainbow': false}, forNew: true)]));
    await press(t, LogicalKeyboardKey.enter); // 첫 화면 「새 맵」
    expect([e.c.view.style.theme, e.c.view.style.rainbow, e.c.s!.dirty, (e.c.s as WhSession).t.canUndo], [MapTheme.forest, false, false, false]);
    await close(t, e);
  }, variant: mac);

  testWidgets('다른 창이 저장한 디자인을 지우지 않고, 저장 실패는 알리고 목록 그대로', (t) async {
    final e = await open(t);
    await openMap(t);
    e.platform.designs = encodeDesigns([Design('다른 창', {})]);
    await save(t, '내 것');
    expect([for (final d in e.c.designs) d.name], ['다른 창', '내 것']);
    e.platform.designsFail = true;
    await save(t, '실패');
    expect(find.textContaining('디자인을 이 기기에 저장하지 못했습니다'), findsOneWidget);
    expect(e.c.designs.length, 2);
    await t.pump(const Duration(seconds: 10));
    await close(t, e);
  }, variant: mac);

  testWidgets('다른 탭에서 넘겨받음: 앞 탭이 바꾼 목록으로 시작하고, 오래된 이름·같은 이름으로 디자인을 잃지 않는다', (t) async {
    final inst = FakeInstance(free: false);
    final e = await pumpApp(t, inst: inst, whmind: true, designs: encodeDesigns([Design('A', {'theme': 'ocean'}, forNew: true)]));
    e.platform.designs = encodeDesigns([Design('B', {'theme': 'forest'}, forNew: true)]); // 앞 탭에서 이름을 바꿈
    inst.release();
    await t.pumpAndSettle();
    expect([e.c.designs.single.name, e.c.newMapLayout()['theme']], ['B', 'forest']);
    // 화면 목록이 오래됐어도(다른 창): 없는 이름을 바꾸면 그대로, 같은 이름은 최신 목록으로 묻는다
    e.platform.designs = encodeDesigns([Design('C', {'theme': 'night'})]);
    final r = e.c.renameDesign('B');
    await t.pumpAndSettle();
    await t.enterText(find.byKey(k('dlg-name')), 'C');
    await tap(t, 'dlg-ok');
    await tap(t, 'dlg-replace');
    await r;
    expect([for (final d in decodeDesigns(e.platform.designs)) (d.name, d.values['theme'])], [('C', 'night')]);
    // 겹친 변경은 차례로: 두 번 누르면 켰다 꺼진다
    await Future.wait([e.c.toggleDesignForNew('C'), e.c.toggleDesignForNew('C')]);
    expect(e.c.designs.single.forNew, false);
    await close(t, e);
  }, variant: mac);

  testWidgets('밑줄 모양은 상자가 아니라 제목 글자에, 단계와 상관없이 가지 선 색', (t) async {
    final e = await open(t, layout: {'topicShape': 'plain'});
    final c = MapColors.light;
    for (final x in ['A', 'A1', 'A11']) {
      expect([view(e, x).fillOf(c), c.paint(view(e, x).hue!).line], [null, c.branchOf(DecoColor.red)]);
      final text = (view(e, x).span(c).children!.single as TextSpan).style!;
      expect([text.decoration, text.decorationColor], [TextDecoration.underline, c.branchOf(DecoColor.red)]);
      final box = t.widget<AnimatedContainer>(find.descendant(of: find.byWidgetPredicate((w) => w is NodeBox && w.view == view(e, x)), matching: find.byType(AnimatedContainer)).first);
      expect(((box.decoration as BoxDecoration).border as Border).bottom.color, Colors.transparent);
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('.md: 기본 빌드는 새 .whmind로 가져와 새 모습, 원본 .md 모드는 적용만(「새 맵」 없음)', (t) async {
    for (final wh in [true, false]) {
      final fa = FakeAccess()..set('a.md', utf('# 가\n\n- 하나\n  - 둘\n'));
      final e = await pumpApp(t, fa: fa, whmind: wh, designs: encodeDesigns([Design('숲', {'theme': 'forest', 'topicShape': 'pill'})]));
      fa.queue.add('a.md');
      await press(t, LogicalKeyboardKey.keyO, meta: true);
      expect(e.c.s is WhSession, wh);
      final text = e.c.s!.text;
      expect(e.c.view.viewOf(e.c.s!.idOf(e.c.s!.tree.children.first)!)!.autoFill, isNotNull);
      await openMap(t);
      expect(find.byKey(k('design-new-숲')), wh ? findsOneWidget : findsNothing);
      await tap(t, 'design-숲');
      expect([e.c.view.style.theme, e.c.view.style.levels[1].shape], [MapTheme.forest, DecoShape.pill]);
      expect(e.c.s!.text, text);
      await close(t, e);
    }
  }, variant: mac);

  testWidgets('휴대폰: 아래쪽 시트에서 토픽 채우기·디자인 저장·색 고르기까지 닿는다', (t) async {
    final e = await open(t, size: const Size(390, 800), touch: true);
    await tap(t, 'btn-more');
    await tap(t, 'touch-more-design');
    await tap(t, 'deco-tab-style');
    await tap(t, 'level-2');
    await tap(t, 'level-fill-none');
    expect(e.c.view.style.levels[2].fill, LevelFill.none);
    await tap(t, 'deco-tab-map');
    await tap(t, 'map-palette-custom');
    await tap(t, 'dlg-ok');
    await save(t, '아주아주아주아주아주 긴 디자인 이름을 가진 디자인');
    expect(e.c.designs.length, 1);
    expect(t.takeException(), isNull);
    await close(t, e);
  }, variant: mac);
}
