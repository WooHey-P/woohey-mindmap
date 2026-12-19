// 근접 붙이기: 토픽 근처로 끌면 붙을 자리 막대 + 부모 선, 놓으면 거기
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show CustomPaint;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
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
      m.TNode(title: 'A', children: [m.TNode(title: 'A1'), m.TNode(title: 'A2')]),
      m.TNode(title: 'B'),
      m.TNode(title: 'C'),
      m.TNode(id: 'n_float', title: 'F', style: {'float': {'x': 400.0, 'y': -260.0}}),
    ]));

void main() {
  // 같은 자리(A1 뒤 = A2 앞)를 가리키는데 막대가 오르내리고 모양이 바뀌던 결함
  testWidgets('같은 자리는 같은 막대: A1 뒤·A2 앞, 토픽 안·근처 어디로 가리켜도 A1·A2 사이 가운데 한 곳', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final v = e.c.view;
    Offset scr(Offset map) => map * v.scale + v.pan;
    final a1 = v.rectOf(id('A1'))!, a2 = v.rectOf(id('A2'))!;
    final midY = (a1.bottom + a2.top) / 2;
    final points = {
      '근처 A1 아래': Offset(a1.left - 10, a1.bottom + 1),
      '근처 A2 위': Offset(a1.left - 10, a2.top - 1),
      'A1 안 아래쪽': Offset(a1.center.dx, a1.bottom - 1),
      'A2 안 위쪽': Offset(a2.center.dx, a2.top + 1),
    };
    final slots = <Rect>[];
    for (final MapEntry(:key, :value) in points.entries) {
      final d = v.dropTarget(scr(value), {id('C')}, allowNear: true)!;
      expect([d.parent, d.child, d.slot != null, d.link != null], [id('A'), false, true, true], reason: key);
      expect(d.slot!.center.dy, closeTo(midY, 0.01), reason: key);
      slots.add(d.slot!);
    }
    expect(slots.toSet().length, 1, reason: '$slots');
    // 끝(A2 뒤)은 이웃이 없으니 A2 아래 한 칸
    final end = v.dropTarget(scr(Offset(a2.center.dx, a2.bottom - 1)), {id('C')}, allowNear: true)!;
    expect(end.slot!.top > a2.bottom, true);
    await close(t, e);
  }, variant: mac);

  // 방사형에서 좌우가 정해진 뒤 주가지를 더하면 자식 목록에 반대편 가지가 끼어든다 — 그래도 화면 이웃 사이 한 곳
  testWidgets('같은 자리는 같은 막대: 방사형, 자식 목록에서 반대편 가지가 사이에 끼어 있어도 위 토픽 뒤·아래 토픽 앞이 한 곳', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [for (final x in ['A', 'B', 'C', 'D']) m.TNode(title: x)])));
    final s = e.c.s as WhSession;
    final v = e.c.view;
    Offset scr(Offset map) => map * v.scale + v.pan;
    e.c.setLayout(MapStructure.radial);
    await t.pumpAndSettle();
    s.select(s.t.tree.id);
    await press(t, LogicalKeyboardKey.tab);
    await type(t, 'E');
    await submit(t);
    await t.pumpAndSettle();
    final kids = [for (final n in s.t.tree.children) n.id];
    final root = v.rectOf(s.t.tree.id)!;
    bool left(String id) => v.rectOf(id)!.center.dx < root.center.dx;
    // 화면에서 위아래로 붙은 같은 쪽 두 토픽 중 목록에서 떨어진 쌍
    (String, String)? pair;
    for (final side in [true, false]) {
      final col = [for (final k in kids) if (left(k) == side) k]..sort((a, b) => v.rectOf(a)!.top.compareTo(v.rectOf(b)!.top));
      for (var i = 0; i + 1 < col.length; i++) {
        if ((kids.indexOf(col[i]) - kids.indexOf(col[i + 1])).abs() > 1) pair = (col[i], col[i + 1]);
      }
    }
    expect(pair, isNotNull, reason: '반대편 가지가 끼어든 쌍이 있어야 한다: ${[for (final k in kids) '${s.t.doc.nodes.firstWhere((n) => n.id == k).title}${left(k) ? 'L' : 'R'}']}');
    final (up, low) = pair!;
    final drag = kids.firstWhere((k) => k != up && k != low);
    final a = v.rectOf(up)!, b = v.rectOf(low)!;
    final slots = {
      for (final p in [Offset(a.center.dx, a.bottom - 1), Offset(b.center.dx, b.top + 1)]) v.dropTarget(scr(p), {drag}, allowNear: true)!.slot!,
    };
    expect(slots.length, 1, reason: '$slots');
    expect(slots.single.center.dy, closeTo((a.bottom + b.top) / 2, 0.01));
    await close(t, e);
  }, variant: mac);

  testWidgets('근접: 자식 쪽 근처 = 그 토픽의 자식, 자식 사이 근처 = 그 사이, 60px 밖 = 없음, 자기 하위 위 = 없음, 미리보기 막대·선', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final v = e.c.view;
    final o = t.getTopLeft(find.byType(MapView));
    Offset scr(Offset map) => map * v.scale + v.pan; // 맵 → MapView 화면
    final b = v.rectOf(id('B'))!;
    // B 오른쪽 20(맵) = B의 자식(보이는 자식 없음 → 끝)
    final near = v.dropTarget(scr(b.centerRight + const Offset(20, 0)), {id('C')}, allowNear: true)!;
    expect([near.parent, near.child, near.slot != null, near.link != null], [id('B'), true, true, true]);
    // 화면 59px 안 / 61px 밖
    final a2 = v.rectOf(id('A2'))!; // 가장 오른쪽 잎(오른쪽에 다른 토픽 없음)
    expect(v.dropTarget(scr(a2.centerRight) + const Offset(59, 0), {id('C')}, allowNear: true)?.parent, id('A2'));
    expect(v.dropTarget(scr(a2.centerRight) + const Offset(61, 0), {id('C')}, allowNear: true), isNull);
    expect(v.dropTarget(scr(b.centerRight + const Offset(20, 0)), {id('C')}), isNull); // 근접 꺼짐(떠 있는 토픽 끌기)
    // A1과 A2 사이(A1 바로 아래) = A의 자식, A1 뒤
    final a1 = v.rectOf(id('A1'))!;
    final gap = Offset(a1.left - 10, a1.bottom + 4); // 자식 열 왼쪽(부모와의 사이), A1·A2 사이 높이 — 토픽 위(±4)는 아님
    final mid = v.dropTarget(scr(gap), {id('C')}, allowNear: true)!;
    expect([mid.parent, mid.child, mid.slot != null], [id('A'), false, true]);
    expect((mid.near == id('A1') && !mid.before) || (mid.near == id('A2') && mid.before), true, reason: 'A1 뒤 = A2 앞'); // 같은 거리면 위에 그린 것
    // 자기 하위 위 = 없음(근처의 이웃으로 새지 않음)
    expect(v.dropTarget(scr(a1.center), {id('A')}, allowNear: true), isNull);
    // 실제 끌기: C를 A1·A2 사이로 → 미리보기 막대가 그려지고 놓으면 A의 자식 A1 뒤
    final g = await t.startGesture(o + scr(v.rectOf(id('C'))!.center), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(o + scr(gap));
    await t.pump();
    final painters = t.widgetList<CustomPaint>(find.byType(CustomPaint)).where((w) => '${w.painter.runtimeType}' == '_DropPainter');
    expect(painters.any((w) => (w.painter as dynamic).slot != null), true);
    await g.up();
    await t.pumpAndSettle();
    expect([for (final n in s.t.nodeOf(id('A'))!.children) n.title], ['A1', 'C', 'A2']);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.tree.children.map((n) => n.title).take(3), ['A', 'B', 'C']);
    await close(t, e);
  }, variant: mac);

  testWidgets('근접: 형제 축 너머 = 그 토픽 앞·뒤 형제(B 바로 아래 = B 뒤), 루트는 자식만, 조직도는 아래가 자식 쪽', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final v = e.c.view;
    Offset scr(Offset map) => map * v.scale + v.pan;
    final b = v.rectOf(id('B'))!;
    final after = v.dropTarget(scr(b.bottomCenter + const Offset(0, 6)), {id('A')}, allowNear: true)!;
    expect([after.parent, after.near, after.before, after.child], [s.t.tree.id, id('B'), false, false]);
    final root = v.rectOf(s.t.tree.id)!;
    final rl = v.dropTarget(scr(root.centerLeft - const Offset(20, 0)), {id('C')}, allowNear: true);
    expect(rl, isNull); // 루트 반대쪽(부모 쪽) = 없음
    e.c.setLayout(MapStructure.down);
    await t.pumpAndSettle();
    final bd = v.rectOf(id('B'))!;
    final below = v.dropTarget(scr(bd.bottomCenter + const Offset(0, 20)), {id('C')}, allowNear: true)!;
    expect([below.parent, below.child], [id('B'), true]);
    await close(t, e);
  }, variant: mac);

  testWidgets('근접: 자유 배치 중 그냥 끌기는 자리 옮기기(근접 없음), ⌥+끌기는 근접 붙이기 / 떠 있는 토픽 끌기는 근접 없음', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final v = e.c.view;
    final o = t.getTopLeft(find.byType(MapView));
    Offset scr(Offset map) => map * v.scale + v.pan;
    // 떠 있는 토픽을 B 오른쪽 근처로: 붙지 않고 자리만
    final b = v.rectOf(id('B'))!;
    var g = await t.startGesture(o + scr(v.rectOf('n_float')!.center), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(o + scr(b.centerRight + const Offset(30, 0)) + Offset(v.rectOf('n_float')!.width * v.scale / 2 + 4, 0));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(m.floatPos(s.t.nodeOf('n_float')!), isNotNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true); // F를 원래 자리로(아래 근접 대상이 되지 않게)
    // 자유 배치
    e.c.setMapOption('freeLayout', true);
    e.c.setMapOption('overlap', true);
    await t.pumpAndSettle();
    final c0 = v.rectOf(id('C'))!;
    final target = scr(v.rectOf(id('B'))!.centerRight + const Offset(20, 0));
    g = await t.startGesture(o + scr(c0.center), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(o + target);
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(s.t.nodeOf(id('C'))!.parent!.id, s.t.tree.id); // 그냥 끌기 = 자리만
    expect(m.nodeOffset(s.t.nodeOf(id('C'))!), isNotNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    g = await t.startGesture(o + scr(v.rectOf(id('C'))!.center), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(o + target);
    await t.pump();
    await g.up();
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await t.pumpAndSettle();
    expect(s.t.nodeOf(id('C'))!.parent!.id, id('B')); // ⌥ = 근접 붙이기
    await close(t, e);
  }, variant: mac);

  Future<void> dragTo(WidgetTester t, Offset from, Offset to) async {
    final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(to);
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
  }

  testWidgets('근접: 같은 축 배치(트리 구조도)에서 마지막 잎 바로 아래 = 자식이 아니라 형제(자식·형제 같은 거리면 형제)', (t) async {
    // A가 마지막 주가지라 A2 아래엔 다른 토픽이 없다
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'C'), m.TNode(title: 'A', children: [m.TNode(title: 'A1'), m.TNode(title: 'A2')])])));
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final v = e.c.view;
    Offset scr(Offset map) => map * v.scale + v.pan;
    e.c.setLayout(MapStructure.indent);
    await t.pumpAndSettle();
    final a2 = v.rectOf(id('A2'))!;
    final at = v.dropTarget(scr(a2.bottomCenter + const Offset(0, 6)), {id('C')}, allowNear: true)!;
    expect([at.parent, at.child, at.near, at.before], [id('A'), false, id('A2'), false]);
    await close(t, e);
  }, variant: mac);

  testWidgets('근접: 방사형 루트 — 비어 있는 쪽에 놓아도 그 쪽으로(끄는 것이 그 쪽 유일한 주가지여도), 균형 끄기면 앞 절반(오른쪽)에 넣는다', (t) async {
    // 주가지 하나(왼쪽)를 루트 오른쪽 근처로 → 오른쪽
    var e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'A', children: [m.TNode(title: 'A1')])])));
    var s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    var v = e.c.view;
    var o = t.getTopLeft(find.byType(MapView));
    Offset scr(Offset map) => map * v.scale + v.pan;
    e.c.setLayout(MapStructure.radial);
    await t.pumpAndSettle();
    var root = v.rectOf(s.t.tree.id)!;
    expect(v.rectOf(id('A'))!.center.dx < root.center.dx, true, reason: '처음엔 왼쪽');
    final pre = v.dropTarget(scr(root.centerRight + const Offset(20, 0)), {id('A')}, allowNear: true)!;
    expect([pre.parent, pre.left], [s.t.tree.id, false]);
    await dragTo(t, o + scr(v.rectOf(id('A'))!.center), o + scr(root.centerRight + const Offset(20, 0)));
    root = v.rectOf(s.t.tree.id)!;
    expect(v.rectOf(id('A'))!.center.dx > root.center.dx, true, reason: '오른쪽에 놓았으니 오른쪽');
    await close(t, e);

    // 균형 끄기: A·B 오른쪽, C 왼쪽 → C를 루트 오른쪽 근처로 = A 뒤·B 앞(앞 절반) → C 오른쪽
    e = await openWh(t, doc());
    s = e.c.s as WhSession;
    v = e.c.view;
    o = t.getTopLeft(find.byType(MapView));
    e.c.setLayout(MapStructure.radial);
    e.c.setMapOption('balance', false);
    await t.pumpAndSettle();
    root = v.rectOf(s.t.tree.id)!;
    expect(v.rectOf(id('C'))!.center.dx < root.center.dx, true, reason: '균형 끄기: 셋째는 왼쪽');
    final target = root.centerRight + const Offset(20, 0);
    final at = v.dropTarget(scr(target), {id('C')}, allowNear: true)!;
    expect([at.parent, at.child, at.near, at.before], [s.t.tree.id, false, id('B'), true]);
    await dragTo(t, o + scr(v.rectOf(id('C'))!.center), o + scr(target));
    expect([for (final n in s.t.tree.children) n.title].take(3), ['A', 'C', 'B']);
    root = v.rectOf(s.t.tree.id)!;
    expect(v.rectOf(id('C'))!.center.dx > root.center.dx, true, reason: '오른쪽에 놓았으니 오른쪽');
    await close(t, e);

    // 균형 끄기 + 여러 선택: A·B·C·D에서 C·D를 함께 루트 오른쪽으로 → 둘 다 앞 절반(오른쪽)
    e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [for (final x in ['A', 'B', 'C', 'D']) m.TNode(title: x)])));
    s = e.c.s as WhSession;
    v = e.c.view;
    o = t.getTopLeft(find.byType(MapView));
    e.c.setLayout(MapStructure.radial);
    e.c.setMapOption('balance', false);
    await t.pumpAndSettle();
    e.c.marquee({id('C'), id('D')}, add: false, done: true);
    await t.pump();
    root = v.rectOf(s.t.tree.id)!;
    await dragTo(t, o + scr(v.rectOf(id('C'))!.center), o + scr(root.centerRight + const Offset(20, 0)));
    expect([for (final n in s.t.tree.children) n.title], ['C', 'D', 'A', 'B']);
    root = v.rectOf(s.t.tree.id)!;
    for (final x in ['C', 'D']) {
      expect(v.rectOf(id(x))!.center.dx > root.center.dx, true, reason: '$x 오른쪽');
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('근접: 끄는 중 화면 이동으로 빈 곳이 되면 이름 꼬리(떠 있는 토픽으로)도 함께 바뀐다', (t) async {
    final e = await openWh(t, doc());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final v = e.c.view;
    final o = t.getTopLeft(find.byType(MapView));
    Offset scr(Offset map) => map * v.scale + v.pan;
    final b = v.rectOf(id('B'))!;
    final g = await t.startGesture(o + scr(v.rectOf(id('C'))!.center), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(o + scr(b.centerRight + const Offset(20, 0)));
    await t.pump();
    expect(find.textContaining('떠 있는 토픽으로', findRichText: true), findsNothing);
    e.c.view.move(0, 900); // 끄는 중 화면 이동 → 포인터 아래가 빈 곳
    await t.pump();
    expect(find.textContaining('떠 있는 토픽으로', findRichText: true), findsOneWidget);
    await g.up();
    await t.pumpAndSettle();
    await close(t, e);
  }, variant: mac);
}
