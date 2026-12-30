// 구조 갤러리: 왼쪽 트리·위로 조직도·선 모양·토픽 모양·「맵」 패널 갤러리
import 'dart:convert';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Tooltip, ValueKey;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/app/structure_thumb.dart';
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/map/deco.dart';
import 'package:woohey_mindmap/map/layout.dart';
import 'package:woohey_mindmap/map/map_view.dart' show MapView, pendingId;

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<AppEnv> openWh(WidgetTester t, m.TDoc d) async {
  final fa = FakeAccess()..set('map.whmind', m.encodePackage(m.Package(d, const {})));
  final e = await pumpApp(t, fa: fa);
  fa.queue.add('map.whmind');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  return e;
}

Rect rectOf(WidgetTester t, AppEnv e, String id) => e.c.view.screenRectOf(id)!.shift(t.getTopLeft(find.byType(MapView)));

m.TDoc doc() => m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [m.TNode(title: 'A1'), m.TNode(title: 'A2')]),
      m.TNode(title: 'B'),
      m.TNode(title: 'C'),
      m.TNode(id: 'n_float', title: 'F', style: {'float': {'x': 300.0, 'y': -250.0}}, children: [m.TNode(title: 'F1')]),
    ]));

void main() {
  testWidgets('확장 버튼은 선이 나가는 자리: 가지(가로 기본)는 하위 토픽도 옆 가운데, 곡선은 아래 끝 바깥', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [m.TNode(title: 'B', children: [m.TNode(title: 'B1')])]),
    ])));
    final s = e.c.s as WhSession;
    final v = e.c.view;
    final b = v.rectOf(s.t.doc.nodes.firstWhere((n) => n.title == 'B').id)!;
    String? at(Offset map) => v.hitTest(map * v.scale + v.pan, kPrimaryMouseButton).expander;
    final bid = s.t.doc.nodes.firstWhere((n) => n.title == 'B').id;
    expect(v.connector, Connector.branch);
    expect(at(Offset(b.right + 1, b.center.dy)), bid, reason: '가지: 오른쪽 가운데');
    expect(at(Offset(b.right + 16, b.bottom + 6)), isNull, reason: '가지: 아래 끝 바깥에는 없음');
    e.c.setConnector(Connector.curve);
    await t.pumpAndSettle();
    expect(at(Offset(b.right + 16, b.bottom + 6)), bid, reason: '곡선: 아래 끝 바깥');
    await close(t, e);
  }, variant: mac);

  testWidgets('「맵」 패널 갤러리: 구조·선 모양·토픽 모양을 누르면 파일 값(이름으로 저장, 실행 취소 한 단계씩), 저장 후 다시 열어도 그대로', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + const Offset(30, 30)); // 맵 선택 → 맵 패널
    await t.pumpAndSettle();
    expect(e.c.mapSelected, true);
    await t.ensureVisible(find.byKey(const ValueKey('map-layout-up')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('map-layout-up')));
    await t.pumpAndSettle();
    expect(s.t.doc.layout['structure'], 'up');
    expect(e.c.view.layout!.up, true);
    await t.ensureVisible(find.byKey(const ValueKey('map-connector-straight')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('map-connector-straight')));
    await t.pumpAndSettle();
    expect(s.t.doc.layout['connector'], 'straight');
    expect(e.c.view.connector, Connector.straight);
    await t.tap(find.byKey(const ValueKey('deco-tab-style')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('level-1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('level-shape-pill')));
    await t.pumpAndSettle();
    expect(s.t.doc.layout['level1Shape'], 'pill');
    expect(s.dirty, true);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.doc.layout['level1Shape'], isNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.doc.layout['connector'], isNull);
    expect(e.c.view.connector, Connector.elbow); // 세로 구조 기본
    await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
    await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await e.c.flow.backupIdle();
    await t.pumpAndSettle();
    final saved = m.decodePackage(e.fa.get('map.whmind')!).doc.layout;
    expect([saved['structure'], saved['connector'], saved['level1Shape']], ['up', 'straight', 'pill']);
    // 실제로 다시 열기
    e.fa.queue.add('map.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await t.pumpAndSettle();
    expect(e.c.s, isNot(same(s)));
    expect([e.c.view.structure, e.c.view.connector, e.c.view.style.levels[1].shape], [MapStructure.up, Connector.straight, DecoShape.pill]);
    expect((e.c.s as WhSession).dirty, false);
    await close(t, e);
  }, variant: mac);

  testWidgets('고른 선 모양은 구조를 바꿔도 유지(구조 기본과 같아도 이름으로 저장)', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    e.c.setLayout(MapStructure.down);
    e.c.setConnector(Connector.elbow); // 조직도 기본과 같다
    await t.pumpAndSettle();
    expect(s.t.doc.layout['connector'], 'elbow');
    e.c.setLayout(MapStructure.right);
    await t.pumpAndSettle();
    expect(e.c.view.connector, Connector.elbow); // 오른쪽 트리 기본(가지)으로 바뀌지 않음
    await close(t, e);
  }, variant: mac);

  testWidgets('토픽 모양을 바꾸면 크기를 다시 재고(둥근은 넓다), 노드 꾸밈 원문에는 모양을 쓰지 않는다', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    double w() => e.c.view.viewOf(id('B'))!.natural.width;
    final w0 = w();
    e.c.setMapOption('level1Shape', 'pill');
    await t.pumpAndSettle();
    expect(w(), w0 + 16); // 둥근: 좌우 여백 +8씩
    expect(e.c.view.viewOf(id('B'))!.deco.shape, DecoShape.pill);
    expect(e.c.view.viewOf(s.t.tree.id)!.deco.shape, DecoShape.rect); // 루트는 상자
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(w(), w0);
    await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
    expect(w(), w0 + 16);
    // 맵 기본이 둥근일 때 노드 채우기만 바꿔도 shape를 쓰지 않는다
    await t.tapAt(rectOf(t, e, id('B')).center);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('deco-scope-one')));
    await t.pumpAndSettle();
    expect(find.text('레벨 따름'), findsWidgets); // 「모양」 첫 버튼
    await t.tap(find.byKey(const ValueKey('deco-fill-red')));
    await t.pumpAndSettle();
    expect(s.t.nodeOf(id('B'))!.style?['fill'], 'red');
    expect(s.t.nodeOf(id('B'))!.style?['shape'], isNull);
    await close(t, e);
  }, variant: mac);

  testWidgets('왼쪽 트리에서 끌어 놓아도 방사형 좌우 기억은 그대로', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.radial);
    await t.pumpAndSettle();
    final before = {for (final x in ['A', 'B', 'C']) x: e.c.view.isLeft(id(x))};
    final right = before.entries.firstWhere((x) => !x.value).key;
    final other = before.keys.firstWhere((x) => x != right);
    e.c.setLayout(MapStructure.left);
    await t.pumpAndSettle();
    final g = await t.startGesture(rectOf(t, e, id(right)).center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(rectOf(t, e, id(other)).bottomCenter - const Offset(0, 2)); // 형제 뒤
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    final kids = [for (final n in s.t.tree.children) n.title];
    expect(kids.indexOf(right), kids.indexOf(other) + 1, reason: '테스트 전제: 형제 뒤로 옮겨짐');
    e.c.setLayout(MapStructure.radial);
    await t.pumpAndSettle();
    expect(e.c.view.isLeft(id(right)), false);
    await close(t, e);
  }, variant: mac);

  testWidgets('왼쪽 트리면 떠 있는 토픽도 왼쪽으로(자신·하위 left, 자식은 왼쪽에), 위로 조직도면 위로', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.left);
    await t.pumpAndSettle();
    final lay = e.c.view.layout!;
    expect(lay.nodes['n_float']!.left && lay.nodes[id('F1')]!.left, true);
    expect(lay.nodes[id('F1')]!.rect.right <= lay.nodes['n_float']!.rect.left, true);
    expect(lay.detached, {'n_float'});
    // + 버튼(자식)은 왼쪽
    await t.tapAt(rectOf(t, e, 'n_float').center);
    await t.pumpAndSettle();
    expect(t.getCenter(find.byKey(const ValueKey('addh-child'))).dx < rectOf(t, e, 'n_float').left, true);
    e.c.setLayout(MapStructure.up);
    await t.pumpAndSettle();
    final up = e.c.view.layout!;
    expect(up.up, true);
    expect(up.nodes[id('F1')]!.rect.bottom <= up.nodes['n_float']!.rect.top, true);
    await close(t, e);
  }, variant: mac);

  testWidgets('위로 조직도: 자식은 위, + 자식 버튼은 위, 확장 버튼은 위 가운데(누르면 접힘), 방향키 ↑ 자식', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.up);
    await t.pumpAndSettle();
    final a = rectOf(t, e, id('A'));
    expect(rectOf(t, e, id('A1')).bottom < a.top, true);
    await t.tapAt(a.center);
    await t.pumpAndSettle();
    expect(t.getCenter(find.byKey(const ValueKey('addh-child'))).dy < a.top, true);
    await press(t, LogicalKeyboardKey.arrowUp);
    expect(s.selection, id('A1'));
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(s.selection, id('A'));
    // 확장 버튼: 위 가운데(마우스를 올려야 보이지만 누르기는 된다)
    await t.tapAt(Offset(a.center.dx, a.top + 1), kind: PointerDeviceKind.mouse); // 위쪽 끝(+ 자식 버튼과 겹치지 않는 곳)
    await t.pumpAndSettle();
    expect(s.folded.contains(id('A')), true);
    await close(t, e);
  }, variant: mac);

  testWidgets('구조 카드 썸네일의 선 = 누른 뒤의 선(고른 선이 없으면 그 구조의 기본)', (t) async {
    final e = await openWh(t, doc());
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + const Offset(30, 30));
    await t.pumpAndSettle();
    Connector thumbOf(MapStructure st) =>
        t.widget<StructureThumb>(find.descendant(of: find.byKey(ValueKey('map-layout-${st.name}')), matching: find.byType(StructureThumb))).connector;
    for (final st in MapStructure.gallery) {
      final shown = thumbOf(st);
      await t.ensureVisible(find.byKey(ValueKey('map-layout-${st.name}')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey('map-layout-${st.name}')));
      await t.pumpAndSettle();
      expect(e.c.view.connector, shown, reason: st.name);
    }
    e.c.setConnector(Connector.straight);
    await t.pumpAndSettle();
    expect({for (final st in MapStructure.gallery) thumbOf(st)}, {Connector.straight});
    await close(t, e);
  }, variant: mac);

  testWidgets('선 모양·토픽 모양마다 한 단계 실행 취소, 자동 저장, .md는 화면 값만(원문·dirty·실행 취소 그대로, 문서를 바꿔도 유지)', (t) async {
    AppController.autoSaveDelay = const Duration(seconds: 3);
    addTearDown(() => AppController.autoSaveDelay = null);
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    Object? prev = s.t.doc.layout['connector'];
    for (final k in Connector.values) {
      e.c.setConnector(k);
      await t.pumpAndSettle();
      expect(s.t.doc.layout['connector'], k.name);
      await press(t, LogicalKeyboardKey.keyZ, meta: true); // 값마다 한 단계
      expect(s.t.doc.layout['connector'], prev, reason: k.name);
      await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
      expect(s.t.doc.layout['connector'], k.name);
      prev = k.name;
    }
    Object? prevShape = s.t.doc.layout['level1Shape'];
    for (final sh in [DecoShape.pill, DecoShape.rect, DecoShape.plain]) {
      e.c.setMapOption('level1Shape', sh.name);
      await t.pumpAndSettle();
      await press(t, LogicalKeyboardKey.keyZ, meta: true);
      expect(s.t.doc.layout['level1Shape'], prevShape, reason: sh.name);
      await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
      expect(s.t.doc.layout['level1Shape'], sh.name);
      prevShape = sh.name;
    }
    e.c.setConnector(Connector.straight);
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(s.dirty, false);
    final saved = m.decodePackage(e.fa.get('map.whmind')!).doc.layout;
    expect([saved['connector'], saved['level1Shape']], ['straight', 'plain']);
    await close(t, e);
  }, variant: mac);

  testWidgets('.md 문서: 선 모양·토픽 모양은 화면 값(원문·저장 상태 그대로), 다른 .md를 열어도 유지', (t) async {
    final fa = FakeAccess()
      ..set('a.md', utf8.encode('# 가\n\n- 하나\n- 둘\n'))
      ..set('b.md', utf8.encode('# 나\n\n- 셋\n'));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('a.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    final text = e.c.s!.text;
    e.c.setConnector(Connector.straight);
    e.c.setMapOption('level1Shape', 'pill');
    await t.pumpAndSettle();
    expect([e.c.view.connector, e.c.view.style.levels[1].shape], [Connector.straight, DecoShape.pill]);
    expect(e.c.s!.text, text);
    expect(e.c.unsaved, false);
    await press(t, LogicalKeyboardKey.keyZ, meta: true); // 실행 취소할 것이 없다(화면 값은 이력 밖)
    expect(e.c.s!.text, text);
    expect([e.c.view.connector, e.c.view.style.levels[1].shape], [Connector.straight, DecoShape.pill]);
    fa.queue.add('b.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(e.c.fileName, 'b.md');
    expect([e.c.view.connector, e.c.view.style.levels[1].shape], [Connector.straight, DecoShape.pill]);
    await close(t, e);
  }, variant: mac);

  testWidgets('위로 조직도 끌어 놓기 — 오른쪽 끝 = 뒤 형제(세로 막대 표시), 가운데 = 자식', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.up);
    await t.pumpAndSettle();
    final b = rectOf(t, e, id('B'));
    final origin = t.getTopLeft(find.byType(MapView));
    // B 오른쪽 끝 = B 뒤(좌우 판정 — 세로 막대 표시), 왼쪽 끝 = B 앞
    final after = e.c.view.dropTarget(Offset(b.right - 3, b.center.dy) - origin, {id('C')})!;
    expect([after.near, after.before, after.child], [id('B'), false, false]);
    expect(after.mark.height > after.mark.width && after.mark.left >= e.c.view.rectOf(id('B'))!.right, true);
    final before = e.c.view.dropTarget(Offset(b.left + 3, b.center.dy) - origin, {id('C')})!;
    expect([before.near, before.before], [id('B'), true]);
    final g = await t.startGesture(rectOf(t, e, id('C')).center);
    await g.moveBy(const Offset(0, -12));
    await t.pump();
    await g.moveTo(Offset(b.left + 3, b.center.dy)); // B 앞으로
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect([for (final n in s.t.tree.children) n.title].take(3), ['A', 'C', 'B']);
    final g2 = await t.startGesture(rectOf(t, e, id('C')).center);
    await g2.moveBy(const Offset(0, -12));
    await t.pump();
    await g2.moveTo(rectOf(t, e, id('A')).center); // 가운데 = A의 자식
    await t.pump();
    await g2.up();
    await t.pumpAndSettle();
    expect(s.t.nodeOf(id('C'))!.parent!.id, id('A'));
    await close(t, e);
  }, variant: mac);

  // ---------- 새 배치 ----------
  testWidgets('타임라인: + 형제 버튼은 오른쪽(다음 형제 쪽), 주가지 오른쪽 끝에 놓으면 그 뒤, ⇧⌘L은 오른쪽 트리로, 떠 있는 하위는 오른쪽 트리', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.timeline);
    await t.pumpAndSettle();
    final lay = e.c.view.layout!;
    expect(lay.spatial, true);
    expect(lay.nodes['n_float']!.route, isNull); // 떠 있는 토픽은 축에 잇지 않음
    expect(lay.nodes[id('F1')]!.indent || lay.nodes[id('F1')]!.route != null, false); // 그 하위는 오른쪽 트리 선
    final a = rectOf(t, e, id('A'));
    await t.tapAt(a.center);
    await t.pumpAndSettle();
    expect(t.getCenter(find.byKey(const ValueKey('addh-sibling'))).dx > a.right, true);
    expect(t.widget<Tooltip>(find.ancestor(of: find.byKey(const ValueKey('addh-sibling')), matching: find.byType(Tooltip))).message, '오른쪽에 형제 추가');
    // C를 A 오른쪽 끝에 = A 뒤
    final origin = t.getTopLeft(find.byType(MapView));
    final after = e.c.view.dropTarget(Offset(a.right - 3, a.center.dy) - origin, {id('C')})!;
    expect([after.near, after.before, after.mark.height > after.mark.width], [id('A'), false, true]);
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true);
    expect(e.c.view.structure, MapStructure.right);
    await close(t, e);
  }, variant: mac);

  testWidgets('피시본: 다음 형제가 왼쪽이라 주가지 왼쪽 끝 = 뒤, 오른쪽 끝 = 앞(표시선은 가리킨 쪽)', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.fishbone);
    await t.pumpAndSettle();
    final origin = t.getTopLeft(find.byType(MapView));
    final b = rectOf(t, e, id('B'));
    final l = e.c.view.dropTarget(Offset(b.left + 3, b.center.dy) - origin, {id('C')})!;
    final r = e.c.view.dropTarget(Offset(b.right - 3, b.center.dy) - origin, {id('C')})!;
    expect([l.before, r.before], [false, true]);
    expect(l.mark.right <= e.c.view.rectOf(id('B'))!.left, true);
    final g = await t.startGesture(rectOf(t, e, id('C')).center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(Offset(b.right - 3, b.center.dy)); // B 앞으로
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect([for (final n in s.t.tree.children) n.title].take(3), ['A', 'C', 'B']);
    await close(t, e);
  }, variant: mac);

  testWidgets('트리 구조도: 확장 버튼은 왼쪽 아래(누르면 접힘), + 자식은 오른쪽, 방향키는 공간 탐색(↓ = 아래 줄)', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.indent);
    await t.pumpAndSettle();
    final a = rectOf(t, e, id('A'));
    await t.tapAt(a.center);
    await t.pumpAndSettle();
    expect(t.getCenter(find.byKey(const ValueKey('addh-child'))).dx > a.right, true); // 확장 버튼(왼쪽 아래)을 피해 오른쪽
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(s.selection, id('A1'));
    await press(t, LogicalKeyboardKey.arrowUp);
    expect(s.selection, id('A'));
    await t.tapAt(Offset(a.left + 12, a.bottom + 4), kind: PointerDeviceKind.mouse); // 확장 버튼(왼쪽 아래)
    await t.pumpAndSettle();
    expect(s.folded.contains(id('A')), true);
    await close(t, e);
  }, variant: mac);

  testWidgets('공간 탐색은 입력 중 임시 노드를 건너뛴다', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.indent);
    await t.pumpAndSettle();
    final lay = e.c.view.layout!;
    expect(navigate(lay, id('A2'), NavKey.down, exclude: {id('B')}), isNot(id('B')));
    await close(t, e);
  }, variant: mac);

  testWidgets('확장 버튼 가운데를 누르면 접히고(트리 구조도·타임라인 위쪽) 다시 누르면 펼침 — + 버튼이 가로채지 않음', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    for (final st in [MapStructure.indent, MapStructure.timeline]) {
      e.c.setLayout(st);
      await t.pumpAndSettle();
      Rect a() => rectOf(t, e, id('A'));
      await t.tapAt(a().center);
      await t.pumpAndSettle();
      final up = e.c.view.layout!.nodes[id('A')]!.flow == Dir.up;
      Offset center() => Offset(a().left + 12, up ? a().top - 6 : a().bottom + 6); // 확장 버튼 가운데
      await t.tapAt(center(), kind: PointerDeviceKind.mouse);
      await t.pumpAndSettle();
      expect(s.folded.contains(id('A')), true, reason: st.name);
      expect(e.c.edit.editing, false);
      await t.tapAt(center(), kind: PointerDeviceKind.mouse);
      await t.pumpAndSettle();
      expect(s.folded.contains(id('A')), false, reason: st.name);
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('실제 입력 중 임시 노드가 있어도 방향키 탐색은 그 너머로(view.nav)', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.indent);
    await t.pumpAndSettle();
    await t.tapAt(rectOf(t, e, id('A2')).center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.enter); // A2 아래 임시 형제
    await t.pumpAndSettle();
    expect(e.c.view.layout!.nodes.containsKey(pendingId), true);
    expect(s.selection, id('A2'));
    expect(e.c.view.nav(NavKey.down), id('B'));
    await press(t, LogicalKeyboardKey.escape);
    await close(t, e);
  }, variant: mac);

  testWidgets('타임라인 위쪽 하위(다음 형제가 위): 노드 위쪽 끝 = 뒤, 아래쪽 끝 = 앞', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.timeline);
    await t.pumpAndSettle();
    final origin = t.getTopLeft(find.byType(MapView));
    final a1 = rectOf(t, e, id('A1'));
    expect(e.c.view.layout!.nodes[id('A1')]!.sibDir, Dir.up);
    final top = e.c.view.dropTarget(Offset(a1.center.dx, a1.top + 2) - origin, {id('B')})!;
    final bottom = e.c.view.dropTarget(Offset(a1.center.dx, a1.bottom - 2) - origin, {id('B')})!;
    expect([top.before, bottom.before], [false, true]);
    await close(t, e);
  }, variant: mac);

  testWidgets('새 배치에서 + 버튼은 다른 노드·확장 버튼을 덮지 않고(축소 30%·촘촘하게 포함), 촘촘하게 트리 구조도의 자식이 확장 버튼을 덮지 않음', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [m.TNode(title: 'A1')]), m.TNode(title: 'B'), m.TNode(title: 'C'), m.TNode(title: 'D'),
      m.TNode(title: 'E'), m.TNode(title: 'G'), m.TNode(title: 'H'), // 잎 주가지들(같은 쪽 다음 잎이 + 형제 자리)
    ])));
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('compact', true);
    for (final st in [MapStructure.indent, MapStructure.timeline, MapStructure.fishbone]) {
      e.c.setLayout(st);
      await t.pumpAndSettle();
      // 자식 본문 ↔ 부모 확장 버튼(맵 좌표)
      final lay = e.c.view.layout!;
      final a = lay.nodes[id('A')]!, a1 = lay.nodes[id('A1')]!;
      if (a.flow == Dir.down || a.flow == Dir.up) {
        final ex = Rect.fromLTWH(a.rect.left + 3, a.flow == Dir.down ? a.rect.bottom - 3 : a.rect.top - 15, 18, 18);
        expect(ex.overlaps(a1.rect), false, reason: '${st.name} 확장 버튼');
      }
      for (final zoom in [1.0, 0.3]) {
        while (e.c.view.scale > zoom + 0.05) {
          e.c.view.zoom(-0.1);
        }
        await t.pumpAndSettle();
        for (final sel in ['A', 'E', 'G']) {
          await t.tapAt(rectOf(t, e, id(sel)).center);
          await t.pumpAndSettle();
          for (final k in ['addh-child', 'addh-sibling']) {
            final f = find.byKey(ValueKey(k));
            if (f.evaluate().isEmpty) continue;
            final br = t.getRect(f);
            // 독립 계산: 다른 노드 화면 사각형과 겹치지 않음(coversNode를 다시 쓰지 않는다)
            for (final n in e.c.view.layout!.nodes.keys) {
              if (n == id(sel)) continue;
              expect(rectOf(t, e, n).overlaps(br), false, reason: '${st.name} $zoom $sel $k ↔ $n');
            }
          }
        }
      }
      e.c.view.fit();
      await t.pumpAndSettle();
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('촘촘하게 트리 구조도에서 접힌 노드의 확장 버튼을 다음 형제가 덮지 않음 — 가운데를 눌러 펼침', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'A', children: [m.TNode(title: 'A1')]), m.TNode(title: 'B')])));
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('compact', true);
    e.c.setLayout(MapStructure.indent);
    await t.pumpAndSettle();
    s.toggleFold(id('A'));
    e.c.sync(false, true);
    await t.pumpAndSettle();
    final a = e.c.view.rectOf(id('A'))!, b = e.c.view.rectOf(id('B'))!;
    final ex = Rect.fromLTWH(a.left + 3, a.bottom - 3, 18, 18); // 독립 계산(map_view _expanderRect 아래 흐름)
    expect(ex.overlaps(b), false);
    final ar = rectOf(t, e, id('A'));
    await t.tapAt(Offset(ar.left + 12 * e.c.view.scale, ar.bottom + 6 * e.c.view.scale), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(s.folded.contains(id('A')), false);
    await close(t, e);
  }, variant: mac);

  // ---------- 칸 배치 ----------
  for (final st in [MapStructure.treeTable, MapStructure.matrix, MapStructure.grid]) {
    testWidgets('${st.label}: 칸 안에서 Tab으로 자식 추가(임시 노드도 칸 안), 접기, 끌어 놓기 앞뒤는 다음 형제 쪽', (t) async {
      final e = await openWh(t, doc());
      final s = e.c.s as WhSession;
      String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
      e.c.setLayout(st);
      await t.pumpAndSettle();
      bool inCell(String n) => e.c.view.layout!.cells.any((c) => c.$1.inflate(0.01).contains(e.c.view.rectOf(n)!.topLeft) && c.$1.inflate(0.01).contains(e.c.view.rectOf(n)!.bottomRight));
      await t.tapAt(rectOf(t, e, id('B')).center);
      await t.pumpAndSettle();
      await press(t, LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(inCell(pendingId), true);
      await type(t, '새');
      await press(t, LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(inCell(id('새')), true);
      // 접기
      s.toggleFold(id('A'));
      e.c.sync(false, true);
      await t.pumpAndSettle();
      expect(e.c.view.has(id('A1')), false);
      expect(inCell(id('A')), true);
      // 끌어 놓기: 주가지 B의 다음 형제 쪽 끝 = 뒤
      final b = e.c.view.layout!.nodes[id('B')]!;
      final origin = t.getTopLeft(find.byType(MapView));
      final br = rectOf(t, e, id('B'));
      final end = b.sibDir == Dir.down ? Offset(br.center.dx, br.bottom - 2) : Offset(br.right - 2, br.center.dy);
      final drop = e.c.view.dropTarget(end - origin, {id('C')})!;
      expect([drop.near, drop.before, drop.child], [id('B'), false, false]);
      await close(t, e);
    }, variant: mac);
  }

  testWidgets('칸 배치 × 촘촘하게 × 확대 100·30%에서 + 버튼이 다른 노드를 덮지 않음, 긴 제목 편집 입력란이 이웃과 안 겹침, 실제 드롭 결과', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setMapOption('compact', true);
    for (final st in [MapStructure.treeTable, MapStructure.matrix, MapStructure.grid]) {
      e.c.setLayout(st);
      await t.pumpAndSettle();
      for (final zoom in [1.0, 0.3]) {
        while (e.c.view.scale > zoom + 0.05) {
          e.c.view.zoom(-0.1);
        }
        await t.pumpAndSettle();
        for (final sel in ['A', 'B', 'A1']) {
          await t.tapAt(rectOf(t, e, id(sel)).center);
          await t.pumpAndSettle();
          for (final k in ['addh-child', 'addh-sibling']) {
            final f = find.byKey(ValueKey(k));
            if (f.evaluate().isEmpty) continue;
            final br = t.getRect(f);
            for (final n in e.c.view.layout!.nodes.keys) {
              if (n == id(sel)) continue;
              expect(rectOf(t, e, n).overlaps(br), false, reason: '${st.name} $zoom $sel $k ↔ $n');
            }
          }
        }
      }
      e.c.view.fit();
      await t.pumpAndSettle();
      // 긴 제목 편집: 입력란(예약)이 이웃 노드와 겹치지 않음
      await t.tapAt(rectOf(t, e, id('A1')).center);
      await t.pumpAndSettle();
      await press(t, LogicalKeyboardKey.f2);
      await type(t, ' 아주 긴 제목을 이어서 써 본다 아주 긴 제목을 이어서');
      await t.pumpAndSettle();
      // 입력란 예약으로 커진 노드 사각형이 이웃과 겹치지 않음(EditableText 자체가 노드보다 몇 px 큰 것은 옛 배치에서도 같은 기존 동작이라 여기서 보지 않는다)
      final input = rectOf(t, e, id('A1'));
      expect(input.width, greaterThan(200));
      for (final n in e.c.view.layout!.nodes.keys) {
        if (n == id('A1')) continue;
        expect(rectOf(t, e, n).overlaps(input), false, reason: '${st.name} 입력란 ↔ $n');
      }
      await press(t, LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
    }
    // 트리 테이블 실제 드롭: C를 B 왼쪽 끝 = B 앞
    e.c.setLayout(MapStructure.treeTable);
    await t.pumpAndSettle();
    final b = rectOf(t, e, id('B'));
    final g = await t.startGesture(rectOf(t, e, id('C')).center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(Offset(b.left + 3, b.center.dy));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect([for (final n in s.t.tree.children) n.title].take(3), ['A', 'C', 'B']);
    await close(t, e);
  }, variant: mac);

  testWidgets('접힌 노드를 편집해 입력란 예약이 켜져도, 떠 있는 트리 구조도 하위의 접힌 자손도 다음 형제가 확장 버튼을 덮지 않음', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [m.TNode(title: 'A1')]), m.TNode(title: 'B'),
      m.TNode(id: 'n_float', title: 'F', style: {'float': {'x': 400.0, 'y': 200.0}}, children: [m.TNode(title: 'F1', children: [m.TNode(title: 'F11')]), m.TNode(title: 'F2')]),
    ])));
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    e.c.setLayout(MapStructure.indent);
    s.toggleFold(id('A'));
    s.toggleFold(id('F1'));
    e.c.sync(false, true);
    await t.pumpAndSettle();
    void check(String folded, String next) {
      final a = e.c.view.rectOf(id(folded))!;
      expect(Rect.fromLTWH(a.left + 3, a.bottom - 3, 18, 18).overlaps(e.c.view.rectOf(id(next))!), false, reason: '$folded ↔ $next');
    }
    check('F1', 'F2');
    await t.tapAt(rectOf(t, e, id('A')).center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.f2);
    await type(t, ' 길게 길게 길게 길게');
    await t.pumpAndSettle();
    check('A', 'B');
    await press(t, LogicalKeyboardKey.escape);
    await close(t, e);
  }, variant: mac);
}
