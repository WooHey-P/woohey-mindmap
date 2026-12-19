// 구조 갤러리 — 자유 배치·겹치기
import 'dart:convert';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Focus, FocusManager, Size, Text, ValueKey;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/map/edges.dart' show bracePaths;
import 'package:woohey_mindmap/map/layout.dart';
import 'package:woohey_mindmap/map/map_view.dart' show MapView;

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<AppEnv> openWh(WidgetTester t, m.TDoc d) async {
  final fa = FakeAccess()..set('map.whmind', m.encodePackage(m.Package(d, const {})));
  final e = await pumpApp(t, fa: fa);
  fa.queue.add('map.whmind');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  return e;
}

m.TDoc doc() => m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [m.TNode(title: 'A1')]),
      m.TNode(title: 'B'),
      m.TNode(title: 'C'),
    ]));

Future<void> drag(WidgetTester t, Offset from, Offset by, {bool alt = false}) async {
  if (alt) await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
  await g.moveBy(by / 2);
  await t.pump();
  await g.moveBy(by / 2);
  await t.pump();
  if (alt) await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft); // ⌥는 누른 순간 정해져 떼도 바뀌지 않는다
  await g.up();
  await t.pumpAndSettle();
}

void main() {
  tearDown(() => layoutOffsets = const {});

  testWidgets('자유 배치: 끌면 하위째 자리 옮기기(파일 style.offset, 실행 취소 한 단계), 자식은 자기 오프셋을 따로, 선은 마주 보는 변끼리', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    e.c.setMapOption('overlap', true);
    await t.pumpAndSettle();
    expect(e.c.view.freeActive, true);
    Rect r(String x) => e.c.view.screenRectOf(x)!.shift(t.getTopLeft(find.byType(MapView)));
    final a0 = e.c.view.rectOf(id('A'))!, a10 = e.c.view.rectOf(id('A1'))!;
    final sc = e.c.view.scale;
    await drag(t, r(id('A')).center, Offset(0, -120 * sc));
    expect(m.nodeOffset(s.t.nodeOf(id('A'))!), (dx: 0.0, dy: -120.0));
    expect(e.c.view.rectOf(id('A'))!.top, closeTo(a0.top - 120, 1e-6));
    expect(e.c.view.rectOf(id('A1'))!.top, closeTo(a10.top - 120, 1e-6)); // 하위째
    expect(e.c.view.layout!.nodes[id('A')]!.free, true);
    expect(s.t.tree.children.map((n) => n.title), ['A', 'B', 'C']); // 부모는 그대로
    // 자식만 다시: 자기 오프셋(조상 몫은 더하지 않는다)
    await drag(t, r(id('A1')).center, Offset(40 * sc, 0));
    expect(m.nodeOffset(s.t.nodeOf(id('A1'))!), (dx: 40.0, dy: 0.0));
    expect(m.nodeOffset(s.t.nodeOf(id('A'))!), (dx: 0.0, dy: -120.0));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(m.nodeOffset(s.t.nodeOf(id('A1'))!), isNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(m.nodeOffset(s.t.nodeOf(id('A'))!), isNull);
    expect(e.c.view.rectOf(id('A'))!, a0);
    await close(t, e);
  }, variant: mac);

  testWidgets('⌥를 누르고 끌면 부모 바꾸기(지금 끌기), Esc면 아무것도 안 바뀜', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    Rect r(String x) => e.c.view.screenRectOf(x)!.shift(t.getTopLeft(find.byType(MapView)));
    await drag(t, r(id('C')).center, r(id('A')).center - r(id('C')).center, alt: true); // A 가운데 = A의 자식
    expect(s.t.nodeOf(id('C'))!.parent!.id, id('A'));
    expect(m.nodeOffset(s.t.nodeOf(id('C'))!), isNull);
    // Esc 취소
    final g = await t.startGesture(r(id('B')).center, kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, 60));
    await t.pump();
    await g.moveBy(const Offset(0, 60));
    await t.pump();
    await press(t, LogicalKeyboardKey.escape);
    await g.up();
    await t.pumpAndSettle();
    expect(m.nodeOffset(s.t.nodeOf(id('B'))!), isNull);
    await close(t, e);
  }, variant: mac);

  testWidgets('겹쳐 놓기 허용이 꺼져 있으면 다른 노드 위에 놓아도 빈 자리로 밀어 저장', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    Rect r(String x) => e.c.view.screenRectOf(x)!.shift(t.getTopLeft(find.byType(MapView)));
    await drag(t, r(id('C')).center, r(id('B')).center - r(id('C')).center); // C를 B 위로
    final o = m.nodeOffset(s.t.nodeOf(id('C'))!);
    expect(o, isNotNull);
    final lay = e.c.view.layout!;
    for (final n in lay.nodes.values) {
      if (n.id == id('C')) continue;
      expect(lay.nodes[id('C')]!.rect.overlaps(n.rect), false, reason: s.t.nodeOf(n.id)?.title);
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('⌥⇧+방향키 = 20씩 옮기기(⌥+방향키는 지금 구조 바꾸기), 우클릭 「자리 되돌리기」·패널 「자리 모두 되돌리기」', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    e.c.setMapOption('overlap', true);
    await t.pumpAndSettle();
    Rect r(String x) => e.c.view.screenRectOf(x)!.shift(t.getTopLeft(find.byType(MapView)));
    await t.tapAt(r(id('C')).center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.arrowRight, alt: true, shift: true);
    await press(t, LogicalKeyboardKey.arrowRight, alt: true, shift: true);
    expect(m.nodeOffset(s.t.nodeOf(id('C'))!), (dx: 40.0, dy: 0.0));
    await t.tapAt(r(id('C')).center, buttons: 2, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ctx-reset-offset')));
    await t.pumpAndSettle();
    expect(m.nodeOffset(s.t.nodeOf(id('C'))!), isNull);
    await t.tapAt(r(id('B')).center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.arrowUp, alt: true, shift: true);
    e.c.resetAllOffsets();
    await t.pumpAndSettle();
    expect(s.t.doc.nodes.any((n) => m.nodeOffset(n) != null), false);
    await close(t, e);
  }, variant: mac);

  testWidgets('여러 노드 선택(⌘클릭) 끌기 = 함께 같은 만큼(하위째, 조상이 함께 골라진 자손은 조상을 따라), 실행 취소 한 단계·선택 유지, ⌥⇧+방향키도 함께', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    e.c.setMapOption('overlap', true);
    await t.pumpAndSettle();
    Rect r(String x) => e.c.view.screenRectOf(id(x))!.shift(t.getTopLeft(find.byType(MapView)));
    Future<void> cmdClick(String x) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.tapAt(r(x).center, kind: PointerDeviceKind.mouse);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pumpAndSettle();
    }

    await t.tapAt(r('A').center);
    await t.pumpAndSettle();
    await cmdClick('A1');
    await cmdClick('C');
    expect(e.c.multiIds, {id('A'), id('A1'), id('C')});
    final a10 = e.c.view.rectOf(id('A1'))!, b0 = e.c.view.rectOf(id('B'))!;
    final sc = e.c.view.scale;
    await drag(t, r('C').center, Offset(60 * sc, 0));
    expect(m.nodeOffset(s.t.nodeOf(id('A'))!), (dx: 60.0, dy: 0.0));
    expect(m.nodeOffset(s.t.nodeOf(id('C'))!), (dx: 60.0, dy: 0.0));
    expect(m.nodeOffset(s.t.nodeOf(id('A1'))!), isNull); // 조상 A를 따라 움직인다(두 번 더하지 않는다)
    expect(e.c.view.rectOf(id('A1'))!.left, closeTo(a10.left + 60, 1e-6));
    expect(e.c.view.rectOf(id('B'))!, b0); // 고르지 않은 노드는 그대로
    expect(e.c.multiIds, {id('A'), id('A1'), id('C')});
    await press(t, LogicalKeyboardKey.arrowDown, alt: true, shift: true);
    expect(m.nodeOffset(s.t.nodeOf(id('A'))!), (dx: 60.0, dy: 20.0));
    expect(m.nodeOffset(s.t.nodeOf(id('C'))!), (dx: 60.0, dy: 20.0));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    await press(t, LogicalKeyboardKey.keyZ, meta: true); // 끌기 한 번 = 한 단계
    expect(m.nodeOffset(s.t.nodeOf(id('A'))!), isNull);
    expect(m.nodeOffset(s.t.nodeOf(id('C'))!), isNull);
    // 겹쳐 놓기 허용 끔: 다른 노드 위에 놓으면 묶음 모양 그대로 함께 밀어 빈 자리로
    e.c.setMapOption('overlap', false);
    e.c.clearMulti();
    await t.tapAt(r('B').center);
    await t.pumpAndSettle();
    await cmdClick('C');
    await drag(t, r('B').center, r('A').center - r('B').center);
    final ob = m.nodeOffset(s.t.nodeOf(id('B'))!), oc = m.nodeOffset(s.t.nodeOf(id('C'))!);
    expect(ob, isNotNull);
    expect(oc, ob);
    final lay = e.c.view.layout!;
    for (final x in ['B', 'C']) {
      for (final y in ['R', 'A', 'A1']) {
        expect(lay.nodes[id(x)]!.rect.overlaps(lay.nodes[id(y)]!.rect), false, reason: '$x-$y');
      }
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('지원하지 않는 구조(타임라인)는 자리를 쓰지 않고 끌기도 부모 바꾸기, 값은 보존 — 돌아오면 다시 적용', (t) async {
    final d = doc();
    d.root.children[1].style = {'offset': {'dx': 0.0, 'dy': 200.0}};
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    final b1 = e.c.view.rectOf(id('B'))!;
    e.c.setLayout(MapStructure.timeline);
    await t.pumpAndSettle();
    expect(e.c.view.freeActive, false);
    expect(layoutOffsets, isEmpty);
    expect(e.c.view.layout!.nodes[id('B')]!.free, false);
    e.c.setLayout(MapStructure.right);
    await t.pumpAndSettle();
    expect(e.c.view.rectOf(id('B')), b1);
    await close(t, e);
  }, variant: mac);

  testWidgets('.md: 자유 배치 토글 없음, 명령도 받지 않음', (t) async {
    final fa = FakeAccess()..set('a.md', utf8.encode('# 가\n\n- 하나\n'));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('a.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    e.c.setMapOption('freeLayout', true);
    expect(e.c.view.style.freeLayout, false);
    await close(t, e);
  }, variant: mac);

  test('조상과 상쇄돼도 자기 오프셋이 있으면 free, 중괄호에서도 free 자식은 괄호 밖 선', () {
    final r = LNode('r', const Size(80, 30), [LNode('a', const Size(60, 24), [LNode('a1', const Size(50, 20)), LNode('a2', const Size(50, 20))])]);
    layoutOffsets = {'a': const Offset(200, 0), 'a1': const Offset(-200, 0)};
    final m = layoutMap(r, side: false);
    expect([m.nodes['a']!.free, m.nodes['a1']!.free, m.nodes['a2']!.free], [true, true, false]);
    final braces = bracePaths(m);
    expect(braces.where((b) => b.$2 == 'a1').length, 1); // a1은 따로(괄호 묶음에서 빠짐)
    expect(braces.where((b) => b.$2 == 'a2').length, 1); // a2는 혼자 남은 묶음(자식 하나 = 직선)
    layoutOffsets = const {};
  });

  test('형제 구간 장식은 묶은 자식 id(owners)를 안다', () {
    final r = LNode('r', const Size(80, 30), [LNode('a', const Size(60, 24), [LNode('a1', const Size(50, 20)), LNode('a2', const Size(50, 20))], false, null, 0, [const LGroup('b_1', 0, 1)])]);
    final m = layoutMap(r, side: false);
    expect(m.decos.single.owners, {'a1', 'a2'});
  });

  testWidgets('내 하위를 묶은 범위 경계는 장애물이 아니다 — 빈 곳으로 조금 옮기면 그 자리 그대로', (t) async {
    final d = doc();
    final a = d.root.children[0];
    a.children.add(m.TNode(title: 'A2'));
    d.boundaries.add({'id': 'b_x', 'parent': a.id, 'from': a.children[0].id, 'to': a.children[1].id, 'label': '범위'});
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    expect(e.c.view.layout!.decos.any((x) => x.owners.contains(id('A1'))), true, reason: '테스트 전제: 범위 장식');
    final sc = e.c.view.scale;
    await drag(t, e.c.view.screenRectOf(id('A'))!.shift(t.getTopLeft(find.byType(MapView))).center, Offset(-30 * sc, -150 * sc));
    expect(m.nodeOffset(s.t.nodeOf(id('A'))!), (dx: -30.0, dy: -150.0));
    await close(t, e);
  }, variant: mac);

  testWidgets('끄는 중에 자유 배치를 끄면 미리보기가 다시 생기지 않고 놓아도 명령 없음, 다시 열면 저장한 자리', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    e.c.setMapOption('overlap', true);
    await t.pumpAndSettle();
    final c0 = e.c.view.rectOf(id('C'))!;
    final g = await t.startGesture(e.c.view.screenRectOf(id('C'))!.shift(t.getTopLeft(find.byType(MapView))).center, kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, 80));
    await t.pump();
    e.c.setMapOption('freeLayout', false);
    await t.pump();
    await g.moveBy(const Offset(0, 80));
    await t.pump();
    expect(e.c.view.rectOf(id('C')), c0);
    expect(layoutOffsets, isEmpty);
    await g.up();
    await t.pumpAndSettle();
    expect(m.nodeOffset(s.t.nodeOf(id('C'))!), isNull);
    // 저장 → 다시 열기
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    await t.tapAt(e.c.view.screenRectOf(id('C'))!.shift(t.getTopLeft(find.byType(MapView))).center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.arrowDown, alt: true, shift: true);
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await e.c.flow.backupIdle();
    e.fa.queue.add('map.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await t.pumpAndSettle();
    final s2 = e.c.s as WhSession;
    expect(m.nodeOffset(s2.t.nodeOf(id('C'))!), (dx: 0.0, dy: 20.0));
    await close(t, e);
  }, variant: mac);

  testWidgets('범위로 묶인 자식의 깊은 자손을 옮겨도 그 범위 경계는 장애물이 아니다', (t) async {
    final d = doc();
    final a = d.root.children[0];
    a.children[0].children.add(m.TNode(title: 'A11'));
    a.children.add(m.TNode(title: 'A2'));
    d.boundaries.add({'id': 'b_x', 'parent': a.id, 'from': a.children[0].id, 'to': a.children[1].id, 'label': '범위'});
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    final sc = e.c.view.scale;
    await drag(t, e.c.view.screenRectOf(id('A11'))!.shift(t.getTopLeft(find.byType(MapView))).center, Offset(20 * sc, 0));
    expect(m.nodeOffset(s.t.nodeOf(id('A11'))!), (dx: 20.0, dy: 0.0));
    await close(t, e);
  }, variant: mac);

  // ---------- 기본은 정렬, 「배치」 체크박스, ⌥⌘0 정렬 ----------
  /// ⌥⌘0(웹 macOS처럼 논리 키는 「º」, 물리 키는 0)
  Future<void> tidyKey(WidgetTester t, {bool apple = true, PhysicalKeyboardKey physical = PhysicalKeyboardKey.digit0}) async {
    final mod = apple ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
    await t.sendKeyDownEvent(mod);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    // 웹 macOS ⌥+0 = 논리 「º」, Windows·Linux Ctrl+Alt+0 = 논리 키 그대로(0·숫자판 0)
    final logical = apple ? const LogicalKeyboardKey(0xba) : (physical == PhysicalKeyboardKey.numpad0 ? LogicalKeyboardKey.numpad0 : LogicalKeyboardKey.digit0);
    await t.sendKeyEvent(logical, physicalKey: physical, character: apple ? 'º' : null);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyUpEvent(mod);
    await t.pumpAndSettle();
  }

  m.TDoc moved() {
    final d = doc();
    d.root.children[0].style = {'offset': {'dx': 0.0, 'dy': -100.0}};
    d.root.children[0].children[0].style = {'offset': {'dx': 30.0, 'dy': 0.0}};
    d.root.children[1].style = {'offset': {'dx': 50.0, 'dy': 0.0}};
    d.root.children[2].style = {'offset': {'dx': 60.0, 'dy': 0.0}};
    return d;
  }

  testWidgets('패널 「배치」: 기본은 정렬(체크 해제) — 체크하면 자유 배치, 겹쳐 놓기는 켰을 때만, 보기 목록에는 없음', (t) async {
    final e = await openWh(t, moved());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    expect(e.c.view.layout!.nodes[id('B')]!.free, false); // 저장된 자리가 있어도 기본은 정렬
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + const Offset(30, 30));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-opt-overlap')), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('map-opt-freeLayout')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('map-opt-freeLayout')));
    await t.pumpAndSettle();
    expect(e.c.view.freeActive, true);
    expect(e.c.view.layout!.nodes[id('B')]!.free, true);
    expect(find.byKey(const ValueKey('map-opt-overlap')), findsOneWidget);
    final sem = t.getSemantics(find.byKey(const ValueKey('map-opt-freeLayout')));
    expect(sem.getSemanticsData().flagsCollection.isToggled.toString(), contains("isTrue"));
    await close(t, e);
  }, variant: mac);

  testWidgets('⌥⌘0 정렬: 선택한 가지와 하위만(웹 「º」 논리 키도), 맵 선택이면 전체, 실행 취소 한 단계, 자유 배치 꺼짐이면 알림만', (t) async {
    final e = await openWh(t, moved());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    Offset? off(String x) => e.c.view.offsetOf(id(x));
    await tidyKey(t);
    expect(e.c.toastMsg, contains('정렬할 것이 없습니다'));
    expect(off('B'), isNotNull);
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    await t.tapAt(e.c.view.screenRectOf(id('A'))!.shift(t.getTopLeft(find.byType(MapView))).center);
    await t.pumpAndSettle();
    await tidyKey(t);
    expect([off('A'), off('A1'), off('B')], [null, null, const Offset(50, 0)]);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect([off('A'), off('A1')], [const Offset(0, -100), const Offset(30, 0)]);
    // 맵 선택(빈 곳) = 전체, 맵 선택은 그대로
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + const Offset(20, 20));
    await t.pumpAndSettle();
    expect(e.c.mapSelected, true);
    await tidyKey(t);
    expect(e.c.mapSelected, true);
    expect(s.t.doc.nodes.any((n) => m.nodeOffset(n) != null), false);
    await close(t, e);
  }, variant: mac);

  testWidgets('⌥⌘0 정렬: 여러 노드 선택(⌘클릭)은 고른 것 모두·선택 유지, 형제 범위(⇧↓)도 범위 전체, Ctrl 플랫폼은 Ctrl+Alt+0', (t) async {
    final e = await openWh(t, moved());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    Offset? off(String x) => e.c.view.offsetOf(id(x));
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    Rect r(String x) => e.c.view.screenRectOf(id(x))!.shift(t.getTopLeft(find.byType(MapView)));
    await t.tapAt(r('B').center);
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tapAt(r('C').center, kind: PointerDeviceKind.mouse);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
    expect(e.c.multiIds, {id('B'), id('C')});
    await tidyKey(t);
    expect([off('B'), off('C'), off('A')], [null, null, const Offset(0, -100)]);
    expect(e.c.multiIds, {id('B'), id('C')});
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    e.c.clearMulti();
    await t.tapAt(r('B').center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.arrowDown, shift: true); // B..C 범위
    await tidyKey(t);
    expect([off('B'), off('C')], [null, null]);
    await close(t, e);
  }, variant: mac);

  testWidgets('⌥⌘0: 제목 편집 중·관계선 잇기 중에는 하지 않음, 우클릭 빈 곳 「전체 정렬」·토픽 「이 가지 정렬」', (t) async {
    final e = await openWh(t, moved());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    Offset? off(String x) => e.c.view.offsetOf(id(x));
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    Rect r(String x) => e.c.view.screenRectOf(id(x))!.shift(t.getTopLeft(find.byType(MapView)));
    await t.tapAt(r('B').center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.f2);
    await tidyKey(t);
    expect(off('B'), const Offset(50, 0));
    await press(t, LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.tapAt(r('C').center, buttons: 2, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ctx-tidy')));
    await t.pumpAndSettle();
    expect([off('C'), off('B')], [null, const Offset(50, 0)]);
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + const Offset(20, 20), buttons: 2, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ctx-tidy-all')));
    await t.pumpAndSettle();
    expect(s.t.doc.nodes.any((n) => m.nodeOffset(n) != null), false);
    await close(t, e);
  }, variant: mac);

  testWidgets('겹침 해소는 요약 괄호 선도 피한다(브라우저 확인에서 발견)', (t) async {
    final d = doc();
    final a = d.root.children[0];
    for (final x in ['A2', 'A3', 'A4', 'A5']) {
      a.children.add(m.TNode(title: x));
    }
    d.summaries.add({'id': 's_x', 'parent': a.id, 'from': a.children.first.id, 'to': a.children.last.id, 'label': '요약'});
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('freeLayout', true);
    e.c.setMapOption('overlap', true); // 먼저 그 자리에 놓고(겹쳐도), 그다음 겹침 해소를 켜고 ⌥⇧ 한 칸 옮겨 판정
    await t.pumpAndSettle();
    final lay = e.c.view.layout!;
    final deco = lay.decos.singleWhere((x) => x.id == 's_x');
    final br = deco.bracket!;
    final b = lay.nodes[id('B')]!.rect;
    // B 왼쪽 끝을 괄호 선 위, 괄호 위쪽 끝 높이에(요약 글자·자식과는 안 겹치게)
    final target = Offset(br.left - 1, br.top + 1);
    final off = target - b.topLeft;
    s.t.setOffset(id('B'), off.dx, off.dy);
    e.c.sync(false, true);
    await t.pumpAndSettle();
    final placed = e.c.view.rectOf(id('B'))!;
    expect(placed.overlaps(br), true, reason: '테스트 전제: 괄호 선과 겹침');
    expect(placed.overlaps(deco.rect), false, reason: '테스트 전제: 요약 글자와는 안 겹침');
    for (final n in lay.nodes.keys) {
      if (n == id('B')) continue;
      expect(placed.overlaps(e.c.view.rectOf(n)!), false, reason: '테스트 전제: 다른 노드와 안 겹침 ${s.t.nodeOf(n)?.title}');
    }
    e.c.setMapOption('overlap', false);
    await t.pumpAndSettle();
    await t.tapAt(e.c.view.screenRectOf(id('B'))!.shift(t.getTopLeft(find.byType(MapView))).center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.arrowDown, alt: true, shift: true); // 괄호 선을 따라 20 내려가도 여전히 괄호 위 — 겹침 해소가 피해야 함
    expect(e.c.view.rectOf(id('B'))!.overlaps(br), false);
    await close(t, e);
  }, variant: mac);

  testWidgets('물리 키 0·숫자판 0 모두, Ctrl 플랫폼 Ctrl+Alt+0, 관계선 잇기·반복 키·아웃라인 포커스에서는 안 함', (t) async {
    final fa = FakeAccess()..set('map.whmind', m.encodePackage(m.Package(moved(), const {})));
    final e = await pumpApp(t, fa: fa, apple: false);
    fa.queue.add('map.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: false); // 아래에서 Ctrl로 다시 연다
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyO);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    Offset? off(String x) => e.c.view.offsetOf(id(x));
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    Rect r(String x) => e.c.view.screenRectOf(id(x))!.shift(t.getTopLeft(find.byType(MapView)));
    await t.tapAt(r('B').center);
    await t.pumpAndSettle();
    // 관계선 잇기 중
    e.c.relationKey();
    await t.pumpAndSettle();
    await tidyKey(t, apple: false);
    expect(off('B'), const Offset(50, 0));
    await press(t, LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    // 반복 키만 오면 안 함
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.digit0, physicalKey: PhysicalKeyboardKey.digit0);
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(off('B'), const Offset(50, 0));
    // Ctrl+Alt+숫자판 0
    await tidyKey(t, apple: false, physical: PhysicalKeyboardKey.numpad0);
    expect(off('B'), isNull);
    // 아웃라인 포커스: 안 함
    await t.tapAt(r('C').center);
    await t.pumpAndSettle();
    e.c.toggleOutline();
    await t.pumpAndSettle();
    e.c.outline.focus();
    await t.pumpAndSettle();
    await tidyKey(t, apple: false);
    expect(off('C'), const Offset(60, 0));
    await close(t, e);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('여러 선택 메뉴는 연 때의 대상만(그새 지워진 것은 빼고) 정렬', (t) async {
    final e = await openWh(t, moved());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    Offset? off(String x) => e.c.view.offsetOf(id(x));
    e.c.setMapOption('freeLayout', true);
    await t.pumpAndSettle();
    Rect r(String x) => e.c.view.screenRectOf(id(x))!.shift(t.getTopLeft(find.byType(MapView)));
    final aId = id('A');
    await t.tapAt(r('B').center);
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tapAt(r('C').center, kind: PointerDeviceKind.mouse);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
    await t.tapAt(r('B').center, buttons: 2, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    final cId = id('C');
    s.t.removeMany([cId]); // 메뉴가 열린 사이 대상 하나가 사라짐
    await t.tap(find.byKey(const ValueKey('ctx-tidy-multi')));
    await t.pumpAndSettle();
    expect(off('B'), isNull);
    expect(s.t.nodeOf(cId), isNull);
    expect(e.c.view.offsetOf(aId), const Offset(0, -100)); // 대상 밖은 그대로
    await close(t, e);
  }, variant: mac);

  testWidgets('체크박스는 키보드(Enter)로도 켜고, 겹쳐 놓기에 포커스가 있을 때 자유 배치를 꺼도 포커스가 남는다', (t) async {
    final e = await openWh(t, moved());
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + const Offset(30, 30));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('map-opt-freeLayout')));
    await t.pumpAndSettle();
    Focus.of(t.element(find.descendant(of: find.byKey(const ValueKey('map-opt-freeLayout')), matching: find.byType(Text)).first)).requestFocus();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(e.c.view.style.freeLayout, true);
    Focus.of(t.element(find.descendant(of: find.byKey(const ValueKey('map-opt-overlap')), matching: find.byType(Text)).first)).requestFocus();
    await t.pumpAndSettle();
    e.c.setMapOption('freeLayout', false);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('map-opt-overlap')), findsNothing);
    expect(FocusManager.instance.primaryFocus, isNotNull);
    await t.sendKeyEvent(LogicalKeyboardKey.tab); // 포커스가 갈 곳이 있다(예외 없음)
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await close(t, e);
  }, variant: mac);
}
