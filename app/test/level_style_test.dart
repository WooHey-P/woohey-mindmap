// 레벨별 공통 꾸밈: 옛 맵 모습 그대로, 우선순위, 글자 색, 상태마다 입구(토픽·여러 토픽·배경·범위·가상 루트·편집 중·휴대폰)
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/app/widgets.dart' show AppButton;
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/map/deco.dart';
import 'package:woohey_mindmap/map/map_style.dart';
import 'package:woohey_mindmap/map/map_view.dart';
import 'package:woohey_mindmap/map/title_render.dart' show TitleRun;

import 'app_harness.dart';
import 'design_test.dart' show k, mac, open, save, tap, view;

void main() {
  WhSession wh(AppEnv e) => e.c.s as WhSession;
  String id(AppEnv e, String title) => wh(e).t.doc.nodes.firstWhere((n) => n.title == title).id;
  bool enabled(WidgetTester t, String key) => t.widget<AppButton>(find.byKey(k(key))).onPressed != null;
  bool pressed(WidgetTester t, String key) => t.widget<AppButton>(find.byKey(k(key))).pressed == true;
  Future<void> pick(WidgetTester t, AppEnv e, String title) async {
    wh(e).select(id(e, title));
    e.c.sync(false);
    await t.pumpAndSettle();
  }

  test('파일 값: 옛 키는 레벨 값이 없을 때만, 모르는 값은 기본, 화면 값 = 저장 값', () {
    List<Object?> read(Map<String, Object?> l) => [for (final x in levelKeys) MapStyle.parse(l).valueOf(x)];
    expect(read({}), ['rect', 'auto', 'normal', 'rect', 'auto', 'normal', 'rect', 'auto', 'normal', 'rect', 'auto', 'normal']);
    expect(read({'topicShape': 'plain', 'topicFill': 'none'}), ['rect', 'auto', 'normal', 'plain', 'none', 'normal', 'plain', 'none', 'normal', 'plain', 'auto', 'normal']);
    expect(read({'topicShape': 'plain', 'topicFill': 'none', 'level1Shape': 'rect', 'level1Fill': 'auto', 'level3Fill': 'teal', 'level3Size': 'large'}),
        ['rect', 'auto', 'normal', 'rect', 'auto', 'normal', 'plain', 'none', 'normal', 'plain', 'teal', 'large']);
    expect(read({'level0Shape': 3, 'level0Fill': '분홍', 'level0Size': null}).take(3), ['rect', 'auto', 'normal']);
    expect(MapStyle.parse({'level3Size': 'large'}) == MapStyle.parse({}), false);
    expect(MapStyle.parse({'level3Size': 'large'}), MapStyle.parse({'level3Size': 'large'}));
  });

  test('대비: 상자 없음·밑줄·메인 채우기 없음의 글자와 배지 — 모든 테마 × 바탕', () {
    for (final sys in [MapColors.light, MapColors.dark]) {
      for (final th in MapTheme.values) {
        for (final b in MapBg.values) {
          final c = MapStyle(theme: th, background: b).apply(sys);
          void check(NodeView v, Color bg, String why) {
            for (final x in [v.span(c).style!.color!, v.badgeColor(c, c.faint)]) {
              expect(contrastOf(x, bg), greaterThanOrEqualTo(4.5), reason: '${sys.isDark} $th $b $why');
            }
          }

          for (final kind in NodeKind.values) {
            for (final sh in [DecoShape.none, DecoShape.plain]) {
              check(NodeView('a', kind, false, [TitleRun('x')], true, true, 0, false, false, Deco(shape: sh)), c.bg, '$kind $sh');
            }
          }
          check(NodeView('a', NodeKind.root, false, [TitleRun('x')], true, true, 0, false, false)..bare = true, c.node, '메인 채우기 없음');
        }
      }
    }
  });

  testWidgets('레벨 3 이하 「없음」: 그 레벨과 더 아래만, 직접 칠한 토픽은 상자로, 실행 취소 한 단계, 원문은 그대로', (t) async {
    final e = await open(t, of: m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [
        m.TNode(title: 'B', children: [
          m.TNode(title: 'C', children: [m.TNode(title: 'D')]),
          m.TNode(title: 'E', style: {'fill': 'yellow', 'branch': 'red', 'x-future': 1}),
          m.TNode(title: 'F', style: {'shape': 'pill'}),
          m.TNode(title: '# 해시', style: {'fill': 'red'}), // 맞추기가 제목을 바꾸면 안 된다
          m.TNode(title: '', style: {'fill': 'red'}), // 빈 제목이 있어도 나머지가 된다
        ]),
      ]),
    ])));
    await pick(t, e, 'C');
    e.c.toggleDeco();
    await t.pumpAndSettle();
    expect(pressed(t, 'level-3'), true); // 고른 토픽의 레벨로 시작
    await tap(t, 'level-shape-none');
    DecoShape sh(String x) => view(e, x).deco.shape;
    expect([for (final x in ['R', 'A', 'B', 'C', 'D', 'E', 'F']) sh(x)], [DecoShape.rect, DecoShape.rect, DecoShape.rect, DecoShape.none, DecoShape.none, DecoShape.rect, DecoShape.pill]);
    expect(view(e, 'E').fillOf(MapColors.light), MapColors.light.deco(DecoColor.yellow));
    expect([for (final n in wh(e).t.doc.nodes) n.style], [null, null, null, null, null, {'fill': 'yellow', 'branch': 'red', 'x-future': 1}, {'shape': 'pill'}, {'fill': 'red'}, {'fill': 'red'}]);
    expect([enabled(t, 'level-fill-strong'), enabled(t, 'level-fill-red')], [false, false]); // 칠할 상자가 없다
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(sh('C'), DecoShape.rect);
    await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);

    // 따로 꾸민 토픽 맞추기: 접힌 하위까지, 실행 취소 한 단계
    wh(e).toggleFold(id(e, 'A'));
    await t.pumpAndSettle();
    await tap(t, 'level-3');
    expect(find.text('4개도 이 레벨에 맞추기'), findsOneWidget);
    await tap(t, 'level-clear-own');
    expect([for (final n in wh(e).t.doc.nodes.skip(5)) [n.title, n.style]], [['E', {'branch': 'red', 'x-future': 1}], ['F', null], ['# 해시', null], ['', null]]);
    expect(find.byKey(k('level-clear-own')), findsNothing);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect([for (final x in ['E', 'F']) wh(e).t.nodeOf(id(e, x))!.style], [{'fill': 'yellow', 'branch': 'red', 'x-future': 1}, {'shape': 'pill'}]);
    await close(t, e);
  }, variant: mac);

  testWidgets('레벨 채우기: 진하게·연하게·색, 메인 채우기 없음·모양, 글자 크기는 상자 크기까지, 떠 있는 토픽', (t) async {
    final e = await open(t);
    final c = MapColors.light;
    Future<void> set(String key, String v) async {
      e.c.setMapOption(key, v);
      await t.pumpAndSettle();
    }

    await set('level3Fill', 'strong');
    expect(view(e, 'A11').fillOf(c), c.deco(DecoColor.red));
    await set('level1Fill', 'soft');
    expect([view(e, 'A').soft, view(e, 'A').fillOf(c)!.$1 != c.deco(DecoColor.red).$1], [true, true]);
    expect(view(e, 'F').autoFill, grayHue); // 가지 색 없는 떠 있는 토픽
    e.c.setMapOption('floatColor', true);
    await t.pumpAndSettle();
    expect(view(e, 'F').fillOf(c), c.deco(DecoColor.red)); // 떠 있는 토픽 색이 앞선다
    await set('level1Fill', 'teal');
    expect([view(e, 'A').fillOf(c), view(e, 'B').fillOf(c)], [c.deco(DecoColor.teal), c.deco(DecoColor.blue)]);

    expect(view(e, 'R').span(c).style!.color, c.rootText);
    await set('level0Fill', 'none');
    expect(view(e, 'R').span(c).style!.color, c.text);
    await set('level0Fill', 'auto');
    await set('level0Shape', 'none');
    expect([view(e, 'R').fillOf(c), view(e, 'R').span(c).style!.color], [null, c.text]);

    final before = view(e, 'A1').natural;
    await set('level2Size', 'large');
    expect([view(e, 'A1').fontSize, view(e, 'A1').natural.height > before.height, view(e, 'A11').fontSize], [17, true, 14]);
    await set('level2Size', 'normal');
    expect(view(e, 'A1').natural, before);
    await close(t, e);
  }, variant: mac);

  testWidgets('입구: 토픽 = 스타일 탭(레벨 전체), 배경 = 맵 탭, 탭으로도 오가고 켜진 탭은 아무 일도 안 한다', (t) async {
    final e = await open(t);
    await pick(t, e, 'A1');
    await tap(t, 'btn-deco');
    expect([pressed(t, 'deco-tab-style'), pressed(t, 'deco-scope-level'), pressed(t, 'level-2')], [true, true, true]);
    expect(t.getSize(find.byKey(k('deco-tab-map'))).width, greaterThan(120)); // 두 탭이 패널 폭을 나눠 채운다
    expect(find.byKey(k('deco-marker-⭐')), findsOneWidget); // 마커·할 일은 적용 대상과 상관없이
    await tap(t, 'level-0'); // 다른 레벨을 고쳐도 선택은 그대로
    expect([wh(e).selection, e.c.mapSelected], [id(e, 'A1'), false]);
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + const Offset(30, 30));
    await t.pumpAndSettle();
    expect([e.c.mapSelected, pressed(t, 'deco-tab-map')], [true, true]);
    expect(find.byKey(k('map-layout-up')), findsOneWidget);
    await tap(t, 'deco-tab-style');
    expect([e.c.mapSelected, wh(e).selection, pressed(t, 'level-2')], [false, id(e, 'A1'), true]);

    // 맵 탭으로 들어갔으면 닫을 때 직전 토픽으로, 배경을 눌렀으면 맵 선택 그대로
    await tap(t, 'deco-tab-map');
    await tap(t, 'deco-close');
    expect([e.c.mapSelected, wh(e).selection], [false, id(e, 'A1')]);
    await tap(t, 'btn-deco');
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + const Offset(30, 300)); // 앞에서 누른 자리와 떨어뜨린다(더블클릭 = 떠 있는 토픽)
    await t.pumpAndSettle();
    expect(e.c.mapSelected, true);
    await tap(t, 'deco-close');
    expect(e.c.mapSelected, true);
    await tap(t, 'btn-deco');
    await tap(t, 'deco-tab-style');

    // 맵을 골랐던 자리(A1)로 되돌아가지 않는다. 걸린 글자도 남는다
    await pick(t, e, 'B');
    await t.enterText(find.byKey(k('deco-summary')), 'a-->b');
    await submit(t);
    await tap(t, 'deco-tab-style');
    expect(wh(e).selection, id(e, 'B'));
    await tap(t, 'deco-tab-map'); // 걸린 글자가 있으면 옮기지 않는다
    expect([e.c.mapSelected, find.byKey(k('deco-error')).evaluate().length, find.text('a-->b').evaluate().length], [false, 1, 1]);
    await t.enterText(find.byKey(k('deco-summary')), '');
    await submit(t);

    // 이 토픽만: 다음 토픽에서도 유지
    await tap(t, 'deco-scope-one');
    await tap(t, 'deco-shape-none');
    expect([view(e, 'B').deco.shape, wh(e).t.nodeOf(id(e, 'B'))!.style?['shape'], enabled(t, 'deco-fill-red')], [DecoShape.none, 'none', false]);
    await pick(t, e, 'A');
    expect(pressed(t, 'deco-scope-one'), true);
    await close(t, e);
  }, variant: mac);

  testWidgets('키보드로 탭을 누르면 포커스가 패널에 남는다', (t) async {
    final e = await open(t);
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    for (final map in [true, false]) {
      e.c.decoTab(map: map);
      await t.pumpAndSettle();
      expect([e.c.mapSelected, e.c.decoFocus.hasFocus], [map, true]);
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('입구: 여러 토픽 = 고른 토픽만으로 시작, 형제 범위 = 레벨 꾸밈과 경계·요약, 제목 편집 중 = 막힘', (t) async {
    final e = await open(t);
    await pick(t, e, 'A');
    await tap(t, 'btn-deco');
    e.c.focusMap();
    await t.pump();
    await press(t, LogicalKeyboardKey.keyA, meta: true, alt: true);
    expect([e.c.multiActive, pressed(t, 'deco-scope-one')], [true, true]);
    await tap(t, 'deco-scope-level');
    await tap(t, 'level-shape-pill');
    expect([e.c.view.style.levels[1].shape, e.c.multiActive], [DecoShape.pill, true]);
    // 지금 토픽은 같아도 고른 토픽이 바뀌면 다시 「고른 토픽만」
    for (final add in ['A11', 'B1']) {
      e.c.clearMulti();
      await pick(t, e, 'A');
      e.c.marquee({id(e, 'A'), id(e, add)}, add: false, done: true);
      await t.pumpAndSettle();
      expect([e.c.multiCount, pressed(t, 'deco-scope-one')], [2, true], reason: add);
      await tap(t, 'deco-scope-level');
    }
    await pick(t, e, 'A');
    e.c.clearMulti();
    await t.pumpAndSettle();
    expect(pressed(t, 'deco-scope-level'), true);

    e.c.focusMap();
    await t.pump();
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    expect(wh(e).rangeNodes()!.length, 2);
    expect([find.byKey(k('deco-scope-one')).evaluate().length, enabled(t, 'level-shape-plain'), find.byKey(k('deco-boundary')).evaluate().length], [0, true, 1]);

    await pick(t, e, 'A');
    e.c.focusMap();
    await t.pump();
    await press(t, LogicalKeyboardKey.f2);
    expect(e.c.edit.editing, true);
    expect([for (final x in ['deco-tab-map', 'level-shape-plain', 'level-size-large']) enabled(t, x)], [false, false, false]);
    await press(t, LogicalKeyboardKey.escape);
    expect(enabled(t, 'deco-tab-map'), true);
    await close(t, e);
  }, variant: mac);

  testWidgets('입구: 따로 꾸밀 수 없는 파일 이름 루트(.md 화면 값)에서도 레벨 꾸밈은 된다', (t) async {
    final fa = FakeAccess()..set('list.md', utf('- a\n  - b\n    - c\n'));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('list.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(e.c.s!.selectedNode.virtual, true);
    await tap(t, 'btn-deco');
    expect(find.byKey(k('deco-why')), findsOneWidget);
    await tap(t, 'level-1');
    await tap(t, 'level-shape-none');
    expect([e.c.view.style.levels[1].shape, e.c.s!.text, e.c.unsaved], [DecoShape.none, '- a\n  - b\n    - c\n', false]);
    expect(find.byKey(k('level-clear-own')), findsNothing);
    await close(t, e);
  }, variant: mac);

  testWidgets('저장 → 다시 열기, 디자인으로 다른 맵에 적용(실행 취소 한 단계)', (t) async {
    final e = await open(t, layout: {'topicFill': 'none'});
    await tap(t, 'btn-deco');
    await tap(t, 'level-3');
    await tap(t, 'level-shape-none');
    await tap(t, 'level-size-small');
    await tap(t, 'deco-tab-map');
    await save(t, '글자만');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await e.c.flow.backupIdle();
    await t.pumpAndSettle();
    final l = m.decodePackage(e.fa.get('map.whmind')!).doc.layout;
    expect([l['level3Shape'], l['level3Size'], l['level1Shape'], l['topicFill']], ['none', 'small', null, 'none']); // 바꾼 것만 쓴다
    e.fa.queue.add('map.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect([e.c.view.style.levels[3].shape, e.c.view.style.levels[3].size, e.c.view.style.levels[1].fill], [DecoShape.none, LevelSize.small, LevelFill.none]);

    for (final x in ['level3Shape', 'level1Fill']) {
      e.c.setMapOption(x, x == 'level3Shape' ? 'pill' : 'auto');
    }
    await t.pumpAndSettle();
    if (!e.c.decoOpen || !e.c.mapSelected) {
      if (!e.c.decoOpen) await tap(t, 'btn-deco');
      await tap(t, 'deco-tab-map');
    }
    await tap(t, 'design-글자만');
    expect([e.c.view.style.levels[3].shape, e.c.view.style.levels[1].fill], [DecoShape.none, LevelFill.none]);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect([e.c.view.style.levels[3].shape, e.c.view.style.levels[1].fill], [DecoShape.pill, LevelFill.auto]);
    await close(t, e);
  }, variant: mac);

  testWidgets('입구: 휴대폰 — 도구줄 꾸밈 = 스타일 탭, 더 보기 → 맵 디자인 = 맵 탭, 좁은 폭에서 넘치지 않음', (t) async {
    final e = await open(t, size: const Size(320, 640), touch: true);
    await pick(t, e, 'A');
    await tap(t, 'touch-deco');
    expect([pressed(t, 'deco-tab-style'), pressed(t, 'level-1')], [true, true]);
    await tap(t, 'level-3');
    await tap(t, 'level-shape-none');
    expect(e.c.view.style.levels[3].shape, DecoShape.none);
    await tap(t, 'deco-close');
    await tap(t, 'btn-more');
    await tap(t, 'touch-more-design');
    expect(pressed(t, 'deco-tab-map'), true);
    expect(t.takeException(), isNull);
    await close(t, e);
  }, variant: mac);
}
