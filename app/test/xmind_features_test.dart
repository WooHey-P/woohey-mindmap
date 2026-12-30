// XMind식 기능: 가지 색, 레이아웃 3종(조직도), 형제 일부 요약·범위, 관계선, 떠 있는 토픽.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kPrimaryMouseButton, kSecondaryMouseButton, PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ValueKey, FocusManager;
import 'package:mindmap_core/model.dart' as m;
import 'package:mindmap_core/mindmap_core.dart' show RangeSel;
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/app/hints.dart' show HintKey;
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/input/router.dart' show TouchAct;
import 'package:woohey_mindmap/map/deco.dart';
import 'package:woohey_mindmap/map/layout.dart';
import 'package:woohey_mindmap/map/schedule.dart' show isoOf, dayLabel;
import 'package:woohey_mindmap/map/map_view.dart' show MapView, MapPointer, menuAction, relationGeom;
import 'package:woohey_mindmap/outline/outline_tree.dart' show OutlineTreePanel;
import 'package:flutter/semantics.dart' show CustomSemanticsAction, SemanticsAction;
import 'package:woohey_mindmap/outline/outline_tree.dart' show notePreview;

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<AppEnv> openWh(WidgetTester t, m.TDoc d) async {
  final fa = FakeAccess()..set('map.whmind', m.encodePackage(m.Package(d, const {})));
  final e = await pumpApp(t, fa: fa);
  fa.queue.add('map.whmind');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  return e;
}

void main() {
  // 여러 토픽을 고른 상태의 기능은 고른 토픽 모두에
  testWidgets('여러 선택: ⌥. 모두 접기·펼치기, ⇧⌘X 할 일·⇧⌘B 경계·꾸밈 패널 색·일정 지우기는 모두에 + 실행 취소 한 단계, 선택은 그대로', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [m.TNode(title: 'A1')]),
      m.TNode(title: 'B', children: [m.TNode(title: 'B1')]),
      m.TNode(title: 'C'),
    ])));
    final c = e.c;
    final s = c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => splitDecoText(n.title).title.trim() == title).id;
    final abc = [id('A'), id('B'), id('C')];
    Deco deco(String x) => parseDeco(splitDeco(s.nodeOf(x)!).raw);
    s.select(id('A'));
    c.sync(false);
    c.focusMap();
    await t.pump();
    await press(t, LogicalKeyboardKey.keyA, meta: true, alt: true); // 형제 모두
    expect(c.multiIds, abc.toSet());

    await press(t, LogicalKeyboardKey.period, alt: true);
    expect([for (final x in abc) s.isFolded(s.nodeOf(x)!)], [true, true, false]); // 하위가 없는 C는 그대로
    expect(c.multiActive, true);
    await press(t, LogicalKeyboardKey.period, alt: true);
    expect([for (final x in abc) s.isFolded(s.nodeOf(x)!)], [false, false, false]);

    await press(t, LogicalKeyboardKey.keyX, meta: true, shift: true);
    expect([for (final x in abc) s.nodeOf(x)!.checked], [false, false, false]);
    expect(c.multiIds, abc.toSet());
    expect(s.selection, id('A')); // 지금 토픽도 그대로
    await press(t, LogicalKeyboardKey.keyZ, meta: true); // 한 번에 모두 되돌림
    expect([for (final x in abc) s.nodeOf(x)!.checked], [null, null, null]);

    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    expect([for (final x in abc) deco(x).boundary], ['', '', '']);
    expect(s.selection, id('A'));
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    expect([for (final x in abc) deco(x).boundary], [null, null, null]);

    // 꾸밈 패널에서 색 하나 = 고른 토픽 모두, 제목 글자는 그대로
    final tg = c.decoTarget();
    expect(tg.name, '고른 토픽 3개');
    c.decoApply(tg, tg.deco.copyWith(fill: () => DecoColor.red), tg.visible);
    await t.pumpAndSettle();
    expect([for (final x in abc) deco(x).fill], [DecoColor.red, DecoColor.red, DecoColor.red]);
    expect([for (final x in abc) splitDeco(s.nodeOf(x)!).visible], ['A', 'B', 'C']);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect([for (final x in abc) deco(x).fill], [null, null, null]);

    for (final x in abc) {
      s.setSchedule(x, '2026-12-20', '2026-12-24');
    }
    c.clearSchedule(id('B'));
    await t.pumpAndSettle();
    expect([for (final x in abc) s.scheduleOf(x)], [null, null, null]);
    await close(t, e);
  }, variant: mac);

  // 지금 토픽에 없는 꾸밈도 「기본」으로 나머지에서 지워진다. 경계는 토픽마다 뒤집히지 않고 한쪽으로
  testWidgets('여러 선택 + 꾸밈 패널: 지금 토픽이 이미 기본이어도 채우기·모양·가지 색 기본은 모두에, 경계는 한쪽으로, 실행 취소 한 단계', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A'),
      m.TNode(title: 'B <!-- mm: fill=blue shape=pill branch=red boundary=묶음 -->'),
      m.TNode(title: 'C <!-- mm: fill=green summary=요약 -->'),
    ])));
    final c = e.c;
    final s = c.s as WhSession;
    final ids = [for (final x in ['A', 'B', 'C']) s.t.doc.nodes.firstWhere((n) => n.title.startsWith(x)).id];
    List<String> titles() => [for (final x in ids) s.nodeOf(x)!.title];
    s.select(ids.first);
    c.sync(false);
    c.focusMap();
    await t.pump();
    await press(t, LogicalKeyboardKey.keyA, meta: true, alt: true);
    expect(c.multiCount, 3);
    expect(c.decoTarget().deco.fill, null); // 지금 토픽 = A
    c.toggleDeco();
    await t.pumpAndSettle();
    Future<void> tap(String key) async {
      await t.ensureVisible(find.byKey(ValueKey(key)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(ValueKey(key)));
      await t.pumpAndSettle();
    }

    final before = titles();
    await tap('deco-fill-none');
    final noFill = ['A', 'B <!-- mm: shape=pill branch=red boundary=묶음 -->', 'C <!-- mm: summary=요약 -->'];
    expect(titles(), noFill);
    expect((c.multiCount, s.selection), (3, ids.first)); // 지금 토픽도 그대로
    await tap('deco-fill-none'); // 바뀔 것이 없으면 실행 취소 단계도 없다
    s.undo();
    expect(titles(), before); // 한 단계
    await tap('deco-fill-none');

    await tap('deco-shape-rect');
    await tap('deco-branch-none');
    expect(titles(), ['A', 'B <!-- mm: boundary=묶음 -->', 'C <!-- mm: summary=요약 -->']);
    await tap('deco-boundary'); // A가 꺼짐 → 모두 켜기, 있던 경계 제목은 그대로
    expect(titles(), ['A <!-- mm: boundary -->', 'B <!-- mm: boundary=묶음 -->', 'C <!-- mm: boundary summary=요약 -->']);
    await tap('deco-boundary');
    expect(titles(), ['A', 'B', 'C <!-- mm: summary=요약 -->']);
    await tap('deco-marker-⭐'); // 제목 글자는 지금 토픽만
    expect(titles(), ['⭐ A', 'B', 'C <!-- mm: summary=요약 -->']);
    await close(t, e);
  }, variant: mac);

  // 전체·형제·자식 한꺼번에 고르기 키
  testWidgets('⌘A 전체 · ⌥⌘A 형제 · ⇧⌥⌘A 자식 = 여러 노드 선택(루트·접혀 숨은 토픽 빼고), 없으면 이유', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [m.TNode(title: 'A1'), m.TNode(title: 'A2', children: [m.TNode(title: 'A21')])]),
      m.TNode(title: 'B'),
      m.TNode(title: 'C'),
    ])));
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    Future<void> pick(String title) async {
      e.c.clearMulti();
      s.select(id(title));
      e.c.sync(false);
      e.c.focusMap();
      await t.pump();
    }

    Future<void> key({bool alt = false, bool shift = false}) async {
      await press(t, LogicalKeyboardKey.keyA, meta: true, alt: alt, shift: shift);
      await t.pumpAndSettle();
    }

    await pick('A1');
    await key(alt: true);
    expect(e.c.multiIds, {id('A1'), id('A2')});
    await pick('A');
    await key(alt: true, shift: true);
    expect(e.c.multiIds, {id('A1'), id('A2')});
    await pick('B');
    await key();
    expect(e.c.multiIds, {for (final x in ['A', 'A1', 'A2', 'A21', 'B', 'C']) id(x)});
    // 접힌 A2의 자식은 고르지 않는다
    s.toggleFold(id('A2'));
    e.c.sync(false, true);
    await pick('B');
    await key();
    expect(e.c.multiIds.contains(id('A21')), false);
    // 루트 형제·잎 자식 = 이유만
    await pick('R');
    await key(alt: true);
    expect([e.c.multiActive, e.c.toastMsg], [false, '루트에는 형제가 없습니다.']);
    await pick('C');
    await key(alt: true, shift: true);
    expect([e.c.multiActive, e.c.toastMsg], [false, '자식 토픽이 없습니다.']);
    await close(t, e);
  }, variant: mac);

  // 여러 노드 선택에서 ⌘C·⌘X = 고른 토픽 모두(하위·꾸밈째), 붙이면 같은 모양
  testWidgets('여러 노드 선택 ⌘C·⌘X: 고른 토픽마다 하위·꾸밈째 복사(선택 유지), 붙이면 그대로, 잘라내기는 실행 취소 1회', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', style: {'fill': 'red'}, children: [m.TNode(title: 'A1', children: [m.TNode(title: 'A11')])]),
      m.TNode(title: 'B'),
      m.TNode(title: 'C', style: {'branch': 'teal'}),
      m.TNode(title: 'D'),
    ])));
    final s = e.c.s as WhSession;
    final clip = e.c.router.clipboard as MemClipboard;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    s.select(id('A'));
    e.c.sync(false);
    e.c.toggleMulti(id('C'));
    e.c.toggleMulti(id('A1')); // 조상(A)과 함께 고른 토픽은 A 안에 한 번만
    await t.pump();
    expect(e.c.multiIds, {id('A'), id('A1'), id('C')});
    await press(t, LogicalKeyboardKey.keyC, meta: true);
    await t.pumpAndSettle();
    expect(e.c.multiIds, {id('A'), id('A1'), id('C')}); // 복사는 선택을 풀지 않는다
    final text = clip.text!;
    expect(RegExp(r'A1\b').allMatches(text).length, 1, reason: text);
    expect([text.contains('A11'), text.contains('fill=red'), text.contains('branch=teal'), text.contains('B')], [true, true, true, false], reason: text);
    // D에 붙이기: A(꾸밈·하위)와 C가 D의 자식으로
    e.c.clearMulti();
    s.select(id('D'));
    e.c.sync(false);
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    await t.pumpAndSettle();
    final d = s.t.nodeOf(id('D'))!;
    expect(d.children.map((n) => n.title), ['A', 'C']);
    expect(d.children[0].style, {'fill': 'red'});
    expect(d.children[0].children.single.children.single.title, 'A11');
    expect(d.children[1].style, {'branch': 'teal'});
    // 잘라내기: B·C 모두 지우고 클립보드에, 실행 취소 한 번에 둘 다 돌아온다
    s.select(id('B'));
    e.c.sync(false);
    e.c.toggleMulti(s.t.doc.root.children[2].id);
    await t.pump();
    await press(t, LogicalKeyboardKey.keyX, meta: true);
    await t.pumpAndSettle();
    expect(s.t.doc.root.children.map((n) => n.title), ['A', 'D']);
    expect([clip.text!.contains('B'), clip.text!.contains('C')], [true, true]);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    await t.pumpAndSettle();
    expect(s.t.doc.root.children.map((n) => n.title), ['A', 'B', 'C', 'D']);
    // 깊이가 다른 토픽(C·A11)도 문서 순서대로 형제처럼 복사
    clip.text = null;
    s.select(s.t.doc.root.children[2].id);
    e.c.sync(false);
    e.c.toggleMulti(s.t.doc.root.children[0].children.single.children.single.id);
    await t.pump();
    await press(t, LogicalKeyboardKey.keyC, meta: true);
    await t.pumpAndSettle();
    expect(clip.text, isNotNull, reason: e.c.toastMsg);
    expect(clip.text!.indexOf('A11') < clip.text!.indexOf('C'), true, reason: clip.text);
    await close(t, e);
  }, variant: mac);

  test('가지 색: 꾸밈 주석 branch=…(앱 꼴), .whmind style.branch와 왕복', () {
    final d = parseDeco('<!-- mm: fill=red branch=blue -->');
    expect(d.branch, DecoColor.blue);
    expect(writeDeco(null, const Deco(branch: DecoColor.green)), '<!-- mm: branch=green -->');
    expect(decoKnownOnly('<!-- mm: branch=green -->'), true);
    expect(styleOf(d, {'x': 1}), {'x': 1, 'fill': 'red', 'branch': 'blue'});
    final doc = m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'a', style: {'branch': 'teal'})]));
    expect(decoComment(doc, doc.root.children.single), '<!-- mm: branch=teal -->');
  });

  test('조직도 배치: 자식은 아래 한 줄 가운데 맞춤, 방향키 ↓ 자식 · ↑ 부모 · ←→ 형제', () {
    const s = Size(40, 20);
    final root = LNode('r', s, [LNode('a', s, [LNode('a1', s)]), LNode('b', s)]);
    final mm = layoutMap(root, side: false, down: true);
    final r = mm.nodes['r']!.rect, a = mm.nodes['a']!.rect, b = mm.nodes['b']!.rect, a1 = mm.nodes['a1']!.rect;
    expect(a.top, greaterThan(r.bottom));
    expect(a.top, b.top);
    expect(a.center.dx, lessThan(r.center.dx));
    expect(b.center.dx, greaterThan(r.center.dx));
    expect(a1.top, greaterThan(a.bottom));
    final r3 = LNode('r', s, [LNode('x', s), LNode('y', s), LNode('z', s)]);
    expect(navigate(layoutMap(r3, side: false, down: true), 'r', NavKey.down), 'x'); // 조직도 루트 ↓ = 첫 자식
    expect(navigate(mm, 'a', NavKey.up), 'r');
    expect(navigate(mm, 'a', NavKey.right), 'b');
    expect(navigate(mm, 'b', NavKey.left), 'a');
    expect(navigate(mm, 'a', NavKey.down), 'a1');
  });

  testWidgets('레이아웃(.whmind): ⇧⌘L은 파일에 저장되는 편집(저장 안 됨 → 실행 취소로 되돌림), 다시 열면 그 배치', (t) async {
    final e = await openWh(t, m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'a')])));
    final s = e.c.s as WhSession;
    expect(e.c.layoutName, '오른쪽 트리');
    for (var i = 0; i < 3; i++) {
      await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true); // 왼쪽 → 방사형 → 아래
    }
    expect(e.c.layoutName, '아래로 조직도');
    expect(s.t.doc.layout['structure'], 'down');
    expect(e.c.view.layout!.down, true);
    expect(s.dirty, true);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(e.c.layoutName, '양쪽 방사형');
    await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await e.c.flow.backupIdle();
    await t.pumpAndSettle();
    expect(m.decodePackage(e.fa.get('map.whmind')!).doc.layout['structure'], 'down');
    await close(t, e);
  }, variant: mac);

  m.TDoc three() => m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: '가'), m.TNode(title: '나'), m.TNode(title: '다')]));

  testWidgets('형제 구간(.whmind): ⇧↓로 둘 고르고 꾸밈 패널 = 범위·요약만 → 누를 때마다 구간 장식, 실행 취소 한 단계씩', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    await press(t, LogicalKeyboardKey.arrowRight); // 나(가운데)
    await press(t, LogicalKeyboardKey.arrowUp); // 가
    await press(t, LogicalKeyboardKey.arrowDown, shift: true); // 가..나
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    expect(find.byKey(const ValueKey('deco-fill-none')), findsNothing); // 범위·요약만
    await t.tap(find.byKey(const ValueKey('deco-boundary')));
    await t.pumpAndSettle();
    expect(s.t.doc.boundaries.single['from'], s.t.tree.children[0].id);
    await t.enterText(find.byKey(const ValueKey('deco-summary')), '앞 둘');
    await submit(t);
    expect(s.t.doc.summaries.single['label'], '앞 둘');
    expect(e.c.view.layout!.decos.where((d) => d.text == '앞 둘'), hasLength(1));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.doc.summaries, isEmpty);
    expect(s.t.doc.boundaries, hasLength(1));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.doc.boundaries, isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('관계선: 꾸밈 시트 「관계선 잇기…」 → 방향키로 고르고 Enter → 이름 → 선, 시트 목록에서 지우기', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    await press(t, LogicalKeyboardKey.arrowRight); // 나(가운데)
    await press(t, LogicalKeyboardKey.arrowUp); // 가
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    await t.ensureVisible(find.byKey(const ValueKey('deco-relation')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('deco-relation')));
    await t.pumpAndSettle();
    expect(e.c.hint.key.name, 'relation');
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.arrowDown); // 다
    await press(t, LogicalKeyboardKey.keyX); // 고르는 동안 편집 키는 무시
    expect(e.c.edit.editing, false);
    await press(t, LogicalKeyboardKey.enter); // 이름은 묻지 않고 바로 잇는다
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('dlg-ok')), findsNothing);
    var r = s.t.doc.relationships.single;
    expect([r['from'], r['to'], r['label']], [s.t.tree.children[0].id, s.t.tree.children[2].id, null]);
    expect(e.c.relFrom, isNull);
    // 선을 더블클릭 → 이름 자리 입력란 → Enter = 반영(실행 취소 한 단계), 다시 더블클릭 후 Esc = 그대로
    // 처음엔 이름이 없어 이름 상자가 없다 — 토픽에 가리지 않은 선 위 한 점을 더블클릭. 이름이 생기면 이름 상자(토픽 위여도)
    Offset spot() {
      final v = e.c.view, lb = v.relationLabelAt(r['id'] as String)!;
      if ((r['label'] as String?)?.isNotEmpty ?? false) return lb;
      final g = relationGeom(v.rectOf(r['from'] as String)!, v.rectOf(r['to'] as String)!);
      final metric = g.path.computeMetrics().first;
      for (var d = 0.0; d <= metric.length; d += 2) {
        final at = metric.getTangentForOffset(d)!.position * v.scale + v.pan;
        if (v.hitTest(at, 1).nodeId == null) return at;
      }
      throw StateError('선이 모두 토픽에 가림');
    }

    Future<void> dbl() async {
      final at = t.getTopLeft(find.byType(MapView)) + spot();
      await t.tapAt(at);
      await t.pump(const Duration(milliseconds: 50));
      await t.tapAt(at);
      await t.pumpAndSettle();
    }

    await dbl();
    expect(find.byKey(const ValueKey('rel-name')), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('rel-name')), '참고');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('rel-name')), findsNothing);
    r = s.t.doc.relationships.single;
    expect(r['label'], '참고');
    await dbl();
    await t.enterText(find.byKey(const ValueKey('rel-name')), '버림');
    await press(t, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('rel-name')), findsNothing);
    expect(s.t.doc.relationships.single['label'], '참고');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.doc.relationships.single['label'], isNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
    expect(s.t.doc.relationships.single['label'], '참고');
    // 맵 선택에서 돌아와 토픽 고르기(아래 지우기 경로)
    e.c.reselect();
    s.select(s.t.tree.children[2].id);
    e.c.sync(false);
    e.c.focusMap();
    await t.pump();
    // 지우기: 「가」의 꾸밈 시트 목록
    await press(t, LogicalKeyboardKey.arrowUp);
    await press(t, LogicalKeyboardKey.arrowUp);
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    await t.ensureVisible(find.byKey(ValueKey('deco-unrel-${r['id']}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey('deco-unrel-${r['id']}')));
    await t.pumpAndSettle();
    expect(s.t.doc.relationships, isEmpty);
    await close(t, e);
  }, variant: mac);

  // 떠 있는 토픽 = 루트의 자식 + 자기 자리(다른 토픽처럼)
  String floatId(WhSession s) => s.t.tree.children.firstWhere((n) => m.floatPos(n) != null).id;
  Rect floatRect(WidgetTester t, AppEnv e, String id) => e.c.view.screenRectOf(id)!.shift(t.getTopLeft(find.byType(MapView)));

  testWidgets('떠 있는 토픽: 패널 「추가…」 → 바로 제목 쓰기, 누르면 고르기, Tab으로 자식, 끌면 자리 옮김(자식도 함께), ⌫로 삭제', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const ValueKey('deco-float')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('deco-float')));
    await t.pumpAndSettle();
    expect(e.c.edit.editing, true); // 바로 제목 쓰기
    await type(t, '쪽지');
    await press(t, LogicalKeyboardKey.enter);
    final id = floatId(s);
    expect(s.t.nodeOf(id)!.title, '쪽지');
    expect(e.c.view.layout!.detached, {id});
    await press(t, LogicalKeyboardKey.tab); // 자식
    await type(t, '자식');
    await press(t, LogicalKeyboardKey.enter);
    expect([for (final c in s.t.nodeOf(id)!.children) c.title], ['자식']);
    final kid = s.t.nodeOf(id)!.children.single.id;
    final x0 = m.floatPos(s.t.nodeOf(id)!)!.x, kidX0 = e.c.view.rectOf(kid)!.left;
    await t.drag(find.byType(MapView), Offset.zero, warnIfMissed: false); // 포커스만
    await t.dragFrom(floatRect(t, e, id).center, const Offset(-60, 30));
    await t.pumpAndSettle();
    expect(m.floatPos(s.t.nodeOf(id)!)!.x, lessThan(x0));
    expect(e.c.view.rectOf(kid)!.left, lessThan(kidX0)); // 자식도 함께
    await t.tapAt(floatRect(t, e, id).center);
    await t.pumpAndSettle();
    expect(s.selection, id); // 누르면 고르기
    await press(t, LogicalKeyboardKey.backspace);
    expect(s.t.nodeOf(id), isNull);
    await close(t, e);
  }, variant: mac);

  test('주가지 구간 범위(제목 있음)는 앞 주가지와 겹치지 않는다', () {
    const s = Size(40, 20);
    final root = LNode('r', s, [LNode('a', s), LNode('b', s), LNode('c', s)], false, null, 0,
        [const LGroup('g', 1, 2, text: 'G')]);
    final mm = layoutMap(root, side: false);
    final box = mm.decos.singleWhere((d) => d.id == 'g').rect;
    expect(box.top, greaterThanOrEqualTo(mm.nodes['a']!.rect.bottom));
  });

  testWidgets('관계선 고르기는 ⌥방향키(옮기기)를 막고, 다른 문서를 열면 끝난다', (t) async {
    final fa = FakeAccess()
      ..set('a.whmind', m.encodePackage(m.Package(three(), const {})))
      ..set('b.whmind', m.encodePackage(m.Package(three(), const {})));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('a.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    final s = e.c.s as WhSession;
    final before = m.encodeContent(s.t.doc);
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    await t.ensureVisible(find.byKey(const ValueKey('deco-relation')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('deco-relation')));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.arrowUp, alt: true);
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    expect(m.encodeContent(s.t.doc), before); // 구조 그대로
    expect(e.c.relFrom, isNotNull);
    fa.queue.add('b.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(e.c.flow.handle?.name, 'b.whmind');
    expect(e.c.relFrom, isNull);
    await press(t, LogicalKeyboardKey.arrowRight);
    await type(t, '새 제목'); // 평소대로 바로 편집(고르기 모드가 남지 않음)
    await press(t, LogicalKeyboardKey.enter);
    expect((e.c.s as WhSession).t.nodeOf(e.c.s!.selection)!.title, '새 제목');
    await close(t, e);
  }, variant: mac);

  testWidgets('떠 있는 토픽 끌기가 취소되면 제자리로(파일 위치와 같게) — 옛 floating 목록은 열 때 노드로', (t) async {
    final d = three()..floating.add({'id': 'f_1', 'title': '쪽지', 'x': 200.0, 'y': -100.0});
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    expect(m.floatPos(s.t.nodeOf('f_1')!), (x: 200.0, y: -100.0));
    final start = floatRect(t, e, 'f_1').topLeft;
    final g = await t.startGesture(floatRect(t, e, 'f_1').center);
    await g.moveBy(const Offset(-80, 40));
    await t.pump();
    await g.moveBy(const Offset(-20, 10));
    await t.pump();
    expect(floatRect(t, e, 'f_1').topLeft, isNot(start));
    await g.cancel();
    await t.pumpAndSettle();
    expect(floatRect(t, e, 'f_1').topLeft, start);
    expect(m.floatPos(s.t.nodeOf('f_1')!)!.x, 200.0);
    await close(t, e);
  }, variant: mac);

  test('방사형에서 양쪽에 걸친 주가지 구간은 한쪽으로 모아 구간 밖 가지를 덮지 않는다', () {
    const s = Size(40, 20);
    final root = LNode('r', s, [LNode('a', s), LNode('b', s), LNode('c', s), LNode('d', s)], false, null, 0, [const LGroup('g', 1, 2, text: 'G')]);
    final mm = layoutMap(root, side: true, sides: {'a': true, 'b': false, 'c': true, 'd': false});
    final box = mm.decos.singleWhere((d) => d.id == 'g').rect;
    expect(mm.nodes['b']!.left, mm.nodes['c']!.left);
    for (final out in ['a', 'd']) {
      expect(box.overlaps(mm.nodes[out]!.rect), false, reason: out);
    }
  });

  testWidgets('한글 조합 중에는 떠 있는 토픽 끌기를 시작부터 받지 않는다(편집 중이면 다른 토픽처럼 확정 후 끌기)', (t) async {
    final d = three()..floating.add({'id': 'f_1', 'title': '쪽지', 'x': 200.0, 'y': -100.0});
    final e = await openWh(t, d);
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.f2);
    t.testTextInput.updateEditingValue(const TextEditingValue(text: '나ㄱ', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 1, end: 2)));
    await t.pump();
    expect(e.c.edit.composing, true);
    final start = floatRect(t, e, 'f_1').topLeft;
    final g = await t.startGesture(floatRect(t, e, 'f_1').center);
    await g.moveBy(const Offset(-80, 40));
    await t.pump();
    expect(floatRect(t, e, 'f_1').topLeft, start);
    await g.up();
    await t.pumpAndSettle();
    expect(m.floatPos((e.c.s as WhSession).t.nodeOf('f_1')!)!.x, 200.0);
    await close(t, e);
  }, variant: mac);

  test('겹치는 주가지 구간들은 생성 순서와 무관하게 한쪽으로 — 구간 밖 가지를 덮지 않는다', () {
    const s = Size(40, 20);
    for (final groups in [
      [const LGroup('g1', 1, 2, text: 'G1'), const LGroup('g2', 0, 1, text: 'G2')],
      [const LGroup('g2', 0, 1, text: 'G2'), const LGroup('g1', 1, 2, text: 'G1')],
      [const LGroup('g1', 1, 2, text: 'G1'), const LGroup('s', 0, 1, summary: true, size: Size(30, 20), text: 'S')],
    ]) {
      final root = LNode('r', s, [LNode('a', s), LNode('b', s), LNode('c', s), LNode('d', s)], false, null, 0, groups);
      final mm = layoutMap(root, side: true, sides: {'a': true, 'b': false, 'c': true, 'd': false});
      expect({for (final id in ['a', 'b', 'c']) mm.nodes[id]!.left}, hasLength(1), reason: '$groups');
      final g1 = mm.decos.singleWhere((d) => d.id == 'g1').rect;
      expect(g1.overlaps(mm.nodes['a']!.rect), false);
      expect(g1.overlaps(mm.nodes['d']!.rect), false);
    }
  });

  // ---------- ⇧⌘B 경계 · ⌘L 관계선 · 빈 곳 더블클릭 떠 있는 토픽 · 자동 저장 ----------
  testWidgets('⇧⌘B: 노드 경계 켜기·끄기, 형제 범위면 범위 경계 — 각각 실행 취소 한 번', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    await press(t, LogicalKeyboardKey.arrowRight); // 나
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    expect(parseDeco(splitDeco(s.selectedNode).raw).boundary, '');
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    expect(parseDeco(splitDeco(s.selectedNode).raw).boundary, isNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(parseDeco(splitDeco(s.selectedNode).raw).boundary, '');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    await press(t, LogicalKeyboardKey.arrowDown, shift: true); // 나..다
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    expect(s.t.doc.boundaries.single['from'], s.t.tree.children[1].id);
    expect(s.t.doc.boundaries.single['to'], s.t.tree.children[2].id);
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    expect(s.t.doc.boundaries, isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('⇧⌘B(.md): 제목 끝 꾸밈 주석에 boundary', (t) async {
    final e = await pumpApp(t, fa: FakeAccess()..set('a.md', utf8.encode('# R\n\n- 가\n')));
    e.fa.queue.add('a.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    expect(e.c.s!.text, contains('가 <!-- mm: boundary -->'));
    await close(t, e);
  }, variant: mac);

  // 관계선 몸통(양 끝 빼고)을 끌어 옮기기
  testWidgets('관계선 몸통 끌기 = 곡선 가운데 옮김(파일 값 bend, 양 끝은 토픽에), 실행 취소 한 단계, 양 끝 근처는 잡히지 않음', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final ga = s.t.tree.children[0].id, da = s.t.tree.children[2].id;
    s.t.addRelationship(ga, da);
    e.c.sync(true, true);
    await t.pumpAndSettle();
    final id = s.t.doc.relationships.single['id'] as String;
    final v = e.c.view, o = t.getTopLeft(find.byType(MapView));
    // 몸통의 한 점: 토픽에 가리지 않고 양 끝에서 떨어진 곳
    Offset body() {
      final g = relationGeom(v.rectOf(ga)!, v.rectOf(da)!, v.relationBendOf(id));
      final metric = g.path.computeMetrics().first;
      for (var d = metric.length / 4; d <= metric.length * 3 / 4; d += 2) {
        final at = metric.getTangentForOffset(d)!.position * v.scale + v.pan;
        if (v.hitTest(at, 1).nodeId == null) return at;
      }
      throw StateError('몸통이 모두 토픽에 가림');
    }

    final from = body();
    final g = await t.startGesture(o + from, kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
    await g.moveBy(const Offset(10, 0));
    await t.pump();
    await g.moveBy(const Offset(30, 0));
    await t.pump();
    expect(v.relationBendOf(id).dx, closeTo(40 / v.scale, 0.01)); // 끄는 동안 바로 보인다
    expect(s.t.doc.relationships.single['bend'], isNull); // 아직 저장 안 함
    await g.up();
    await t.pumpAndSettle();
    final b = s.t.doc.relationships.single['bend'] as Map;
    expect([(b['x'] as num).toDouble(), b['y']], [closeTo(40 / v.scale, 0.01), 0]);
    expect(e.c.multiActive, false); // 상자 선택이 아니다
    expect(e.c.relationSelected, id); // 고르지 않은 선을 끌어도 그 선이 골라진다
    // 양 끝(시작 토픽 테두리 옆)은 잡히지 않는다
    final g0 = relationGeom(v.rectOf(ga)!, v.rectOf(da)!, v.relationBendOf(id));
    expect(v.relationAt(g0.p0 * v.scale + v.pan + const Offset(0, 6), bodyOnly: true), isNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.doc.relationships.single['bend'], isNull);
    expect(s.t.doc.relationships.single['from'], ga); // 양 끝은 그대로
    await close(t, e);
  }, variant: mac);

  // 고른 관계선이 토픽 위를 지날 때 끌면 토픽이 끌렸다
  testWidgets('고른 관계선의 몸통이 토픽 위를 지나면 그 자리 끌기는 관계선 모양 옮기기(토픽은 그대로)', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final ga = s.t.tree.children[0].id, da = s.t.tree.children[2].id;
    s.t.addRelationship(ga, da);
    e.c.sync(true, true);
    await t.pumpAndSettle();
    final id = s.t.doc.relationships.single['id'] as String;
    final v = e.c.view, o = t.getTopLeft(find.byType(MapView));
    final g0 = relationGeom(v.rectOf(ga)!, v.rectOf(da)!, Offset.zero);
    final metric = g0.path.computeMetrics().first;
    Offset? over;
    for (var d = metric.length / 4; d <= metric.length * 3 / 4 && over == null; d += 2) {
      final at = metric.getTangentForOffset(d)!.position * v.scale + v.pan;
      final n = v.hitTest(at, 1).nodeId;
      if (n != null && n != ga && n != da && v.relationAt(at, bodyOnly: true) == id) over = at;
    }
    expect(over, isNotNull, reason: '몸통이 가운데 토픽 위를 지나야 한다');
    e.c.selectRelation(id);
    await t.pumpAndSettle();
    final g = await t.startGesture(o + over!, kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
    await g.moveBy(const Offset(10, 0));
    await t.pump();
    await g.moveBy(const Offset(30, 0));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    final b = s.t.doc.relationships.single['bend'] as Map;
    expect((b['x'] as num).toDouble(), closeTo(40 / v.scale, 0.01));
    expect(s.t.tree.children.map((n) => n.id).toList()[0], ga); // 토픽 순서 그대로
    expect(s.t.tree.children.length, 3);
    await close(t, e);
  }, variant: mac);

  // 관계선도 토픽처럼 고르고 ⌫·Enter·⌘C·⌘X·우클릭 메뉴
  testWidgets('관계선 고르기: 누르면 선택(토픽 선택 숨김), Enter 이름·⌫ 삭제, 복사·잘라내기는 없음(⌘C·⌘X = 직전 토픽으로), 우클릭 메뉴', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final clip = e.c.router.clipboard as MemClipboard;
    final ga = s.t.tree.children[0].id, da = s.t.tree.children[2].id;
    s.select(ga);
    s.t.addRelationship(ga, da, '참고');
    e.c.sync(true, true);
    e.c.focusMap();
    await t.pumpAndSettle();
    final id = s.t.doc.relationships.single['id'] as String;
    s.setRelationBend(id, const Offset(160, 0)); // 가운데 토픽(나)을 비켜 몸통을 옆으로
    e.c.sync(true, true);
    await t.pumpAndSettle();
    final v = e.c.view, o = t.getTopLeft(find.byType(MapView));
    Offset body() {
      final g = relationGeom(v.rectOf(ga)!, v.rectOf(da)!, v.relationBendOf(id));
      final metric = g.path.computeMetrics().first;
      Offset scr(Offset x) => x * v.scale + v.pan;
      for (var d = 0.0; d <= metric.length; d += 2) {
        final at = scr(metric.getTangentForOffset(d)!.position);
        final ends = (at - scr(g.p0)).distance > 24 && (at - scr(g.p3)).distance > 24; // 양 끝 18px은 끌기·고르기가 몸통이 아니다
        if (ends && v.hitTest(at, 1).nodeId == null && (at - v.relationLabelAt(id)!).distance > 30) return at;
      }
      throw StateError('몸통이 모두 가림');
    }

    Future<void> pick() async {
      // 테스트 누름은 시각이 모두 0이라 같은 자리 두 번 = 더블클릭 — 먼 빈 곳을 한 번 눌러 짝을 끊는다
      await t.tapAt(o + const Offset(4, 4), kind: PointerDeviceKind.mouse);
      await t.pumpAndSettle();
      await t.tapAt(o + body(), kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 400)); // 다음 누름과 더블클릭으로 짝지어지지 않게
      await t.pumpAndSettle();
    }

    await pick();
    expect([e.c.relationSelected, e.c.mapSelected, e.c.hint.key.name], [id, true, 'relsel']);
    await press(t, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('rel-name')), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('rel-name')), findsNothing);
    expect(e.c.relationSelected, id);
    // 복사·잘라내기 없음: ⌘X는 지우지도 클립보드에 넣지도 않고, 다른 키처럼 직전 토픽으로
    clip.text = null;
    await press(t, LogicalKeyboardKey.keyX, meta: true);
    await t.pumpAndSettle();
    expect([clip.text, s.t.doc.relationships.length, e.c.relationSelected], [null, 1, null]);
    // 다른 키(방향키) = 직전 토픽 다시 고르기
    await pick();
    await press(t, LogicalKeyboardKey.arrowDown);
    expect([e.c.relationSelected, e.c.mapSelected, s.selection], [null, false, ga]);
    // 우클릭 메뉴 → 삭제
    await t.tapAt(o + body(), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(e.c.relationSelected, id);
    expect([find.byKey(const ValueKey('ctx-rel-copy')), find.byKey(const ValueKey('ctx-rel-cut'))].every((f) => f.evaluate().isEmpty), true); // 메뉴에도 없음
    await t.tap(find.byKey(const ValueKey('ctx-rel-delete')));
    await t.pumpAndSettle();
    expect(s.t.doc.relationships, isEmpty);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    // ⌫ 삭제
    await pick();
    await press(t, LogicalKeyboardKey.backspace);
    expect(s.t.doc.relationships, isEmpty);
    expect(s.t.nodeOf(ga), isNotNull); // 토픽은 그대로
    await close(t, e);
  }, variant: mac);

  // 마우스로 실행한 기능에 단축키가 있으면 가볍게 알려 주기
  testWidgets('단축키 안내: 우클릭 메뉴·상단 버튼으로 실행하면 오른쪽 아래에 「기능 — 단축키」, 같은 단축키는 두 번까지, 키가 아닌 안내는 없음', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final ga = s.t.tree.children[0].id;
    await t.tapAt(t.getTopLeft(find.byType(MapView)) + e.c.view.screenRectOf(ga)!.center, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ctx-relation')));
    await t.pumpAndSettle();
    expect(e.c.relFrom, ga);
    expect(e.c.keyTipMsg, (what: '관계선 잇기', key: '⌘L'));
    expect(find.byKey(const ValueKey('key-tip')), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
    expect(find.byKey(const ValueKey('key-tip')), findsNothing); // 3초 뒤 사라짐
    await press(t, LogicalKeyboardKey.escape);
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    expect(e.c.keyTipMsg, (what: '꾸밈 패널', key: '⇧⌘K'));
    e.c.keyTip('꾸밈 패널', '⇧⌘K'); // 두 번째
    expect(e.c.keyTipMsg, isNotNull);
    e.c.keyTipMsg = null;
    e.c.keyTip('꾸밈 패널', '⇧⌘K'); // 세 번째는 띄우지 않는다
    e.c.keyTip('떼어서 띄우기', '빈 곳에 끌기'); // 키가 아닌 안내
    expect(e.c.keyTipMsg, isNull);
    await t.pump(const Duration(seconds: 4));
    await close(t, e);
  }, variant: mac);

  // 토픽 일정(날짜만) + 간트
  testWidgets('일정: 꾸밈 패널 달력으로 시작·종료 → 맵 배지·간트 줄, 거꾸로 고르면 다른 쪽도 그날, 간트 줄 누르면 그 토픽, 실행 취소', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final ga = s.t.tree.children[0].id, da = s.t.tree.children[2].id;
    s.select(ga);
    e.c.sync(true);
    e.c.focusMap();
    await t.pump();
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true); // 꾸밈 패널
    // 시작: 달력에서 방향키로 옮겨 Enter
    await t.tap(find.byKey(const ValueKey('deco-start')));
    await t.pumpAndSettle();
    expect(find.text('시작 날짜'), findsOneWidget);
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    await press(t, LogicalKeyboardKey.arrowRight); // 내일
    await press(t, LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    final d1 = DateTime(today.year, today.month, today.day + 1);
    expect(s.scheduleOf(ga), (start: isoOf(d1), end: null));
    // 종료: 시작보다 앞(오늘)을 고르면 시작도 그날로
    await t.tap(find.byKey(const ValueKey('deco-end')));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.arrowLeft); // 시작(내일)에서 하루 앞 = 오늘
    await press(t, LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(s.scheduleOf(ga), (start: isoOf(today), end: isoOf(today)));
    expect(e.c.view.viewOf(ga)?.dates, dayLabel(today)); // 맵 배지(같은 날은 하루)
    // 간트: 일정 있는 토픽만, 줄 누르면 그 토픽
    s.setSchedule(da, null, isoOf(DateTime(today.year, today.month, today.day + 5)));
    e.c.sync(true, true);
    await t.tap(find.byKey(const ValueKey('btn-gantt')));
    await t.pumpAndSettle();
    expect(find.byKey(ValueKey('gantt-row-$ga')), findsOneWidget);
    expect(find.byKey(ValueKey('gantt-row-$da')), findsOneWidget);
    expect(find.byKey(ValueKey('gantt-row-${s.t.tree.children[1].id}')), findsNothing);
    await t.tap(find.byKey(ValueKey('gantt-row-$da')));
    await t.pumpAndSettle();
    expect(s.selection, da);
    // 지우기 · 실행 취소
    s.select(ga);
    e.c.sync(true);
    await t.pump();
    await t.tap(find.byKey(const ValueKey('deco-sched-clear')));
    await t.pumpAndSettle();
    expect(s.scheduleOf(ga), isNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.scheduleOf(ga), (start: isoOf(today), end: isoOf(today)));
    await close(t, e);
  }, variant: mac);

  testWidgets('일정 복사·붙여넣기: ⌘C 글의 꾸밈 주석에 start·end가 실리고, 붙이면 날짜째(제목 고치기에도 날짜 유지)', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final clip = e.c.router.clipboard as MemClipboard;
    final ga = s.t.tree.children[0].id, da = s.t.tree.children[2].id;
    s.setSchedule(ga, '2026-12-20', '2026-12-31');
    s.select(ga);
    e.c.sync(true, true);
    e.c.focusMap();
    await t.pump();
    await press(t, LogicalKeyboardKey.keyC, meta: true);
    await t.pumpAndSettle();
    expect(clip.text, contains('start=2026-12-20 end=2026-12-31'));
    s.select(da);
    e.c.sync(true);
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    await t.pumpAndSettle();
    final pasted = s.t.nodeOf(da)!.children.single;
    expect([pasted.title, s.scheduleOf(pasted.id)], ['가', (start: '2026-12-20', end: '2026-12-31')]);
    // 제목 고치기(F2 → 글자 → Enter)는 날짜를 지우지 않는다
    s.select(ga);
    e.c.sync(true);
    await press(t, LogicalKeyboardKey.f2);
    await type(t, '가나');
    await press(t, LogicalKeyboardKey.enter);
    expect(s.scheduleOf(ga), (start: '2026-12-20', end: '2026-12-31'));
    await close(t, e);
  }, variant: mac);

  testWidgets('간트 막대 끌기: 가운데 = 기간째, 끝 = 종료만, 시작 끝은 종료를 넘지 않음, 마름모 = 그 날짜, 각각 실행 취소 한 단계 · 달력 탭', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final ga = s.t.tree.children[0].id, na = s.t.tree.children[1].id;
    s.setSchedule(ga, '2026-12-10', '2026-12-12');
    s.setSchedule(na, null, '2026-12-20'); // 마감만
    e.c.sync(true, true);
    await t.tap(find.byKey(const ValueKey('btn-gantt')));
    await t.pumpAndSettle();
    final bar = find.byKey(ValueKey('gantt-bar-$ga'));
    final dayW = (t.getSize(bar).width + 2) / 3;
    Future<void> drag(Finder f, double days) async {
      final g = await t.startGesture(t.getCenter(f));
      await g.moveBy(Offset(days * dayW / 2, 0));
      await t.pump();
      await g.moveBy(Offset(days * dayW / 2, 0));
      await t.pump();
      await g.up();
      await t.pumpAndSettle();
    }

    await drag(bar, 2); // 기간째 이틀 뒤로
    expect(s.scheduleOf(ga), (start: '2026-12-12', end: '2026-12-14'));
    await drag(find.descendant(of: find.byKey(ValueKey('gantt-bar-$ga')), matching: find.byKey(const ValueKey('gantt-grip-end'))), 3);
    expect(s.scheduleOf(ga), (start: '2026-12-12', end: '2026-12-17'));
    await drag(find.descendant(of: find.byKey(ValueKey('gantt-bar-$ga')), matching: find.byKey(const ValueKey('gantt-grip-start'))), 9); // 종료(17일)를 넘지 않음
    expect(s.scheduleOf(ga), (start: '2026-12-17', end: '2026-12-17'));
    await drag(find.byKey(ValueKey('gantt-bar-$na')), -1); // 마름모(마감만)
    expect(s.scheduleOf(na), (start: null, end: '2026-12-19'));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.scheduleOf(na), (start: null, end: '2026-12-20'));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.scheduleOf(ga), (start: '2026-12-12', end: '2026-12-17'));
    // 달력: 2026년 12월(일정이 있는 달), 기간의 모든 날·마감일에 칩, 누르면 그 토픽
    await t.tap(find.byKey(const ValueKey('gantt-tab-cal')));
    await t.pumpAndSettle();
    expect(find.text('2026년 12월'), findsOneWidget);
    for (final d in ['12', '15', '17']) {
      expect(find.byKey(ValueKey('cal-chip-2026-12-$d-$ga')), findsOneWidget, reason: d);
    }
    expect(find.byKey(ValueKey('cal-chip-2026-12-18-$ga')), findsNothing);
    expect(find.byKey(ValueKey('cal-chip-2026-12-20-$na')), findsOneWidget);
    await t.tap(find.byKey(ValueKey('cal-chip-2026-12-20-$na')));
    await t.pumpAndSettle();
    expect(s.selection, na);
    await t.tap(find.byKey(const ValueKey('cal-next')));
    await t.pumpAndSettle();
    expect(find.text('2027년 1월'), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('⌘L: 선택 노드에서 관계선 잇기 시작 → 방향키·Enter로 끝', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.arrowUp); // 가
    await press(t, LogicalKeyboardKey.keyL, meta: true);
    expect(e.c.relFrom, s.t.tree.children[0].id);
    await press(t, LogicalKeyboardKey.arrowDown); // 나
    await press(t, LogicalKeyboardKey.enter); // 이름은 묻지 않는다
    await t.pumpAndSettle();
    final r = s.t.doc.relationships.single;
    expect([r['from'], r['to']], [s.t.tree.children[0].id, s.t.tree.children[1].id]);
    expect(e.c.layoutName, '오른쪽 트리'); // ⌘L은 레이아웃을 바꾸지 않는다(⇧⌘L만)
    await close(t, e);
  }, variant: mac);

  testWidgets('빈 곳 더블클릭: 그 자리에 떠 있는 토픽(맵 좌표) + 바로 제목 쓰기, 떨어진 두 클릭은 아님', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final at = t.getTopLeft(find.byType(MapView)) + const Offset(40, 40);
    final want = e.c.view.toMap(const Offset(40, 40));
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 50));
    await t.tapAt(at);
    await t.pumpAndSettle();
    expect(e.c.edit.editing, true);
    await type(t, '메모 쪽지');
    await press(t, LogicalKeyboardKey.enter);
    final f = s.t.nodeOf(floatId(s))!;
    expect(f.title, '메모 쪽지');
    expect([m.floatPos(f)!.x.round(), m.floatPos(f)!.y.round()], [want.dx.round(), want.dy.round()]);
    // 멀리 떨어진 두 클릭은 더블클릭이 아니다
    await t.pump(const Duration(seconds: 1));
    await t.tapAt(at + const Offset(0, 300));
    await t.pump(const Duration(milliseconds: 50));
    await t.tapAt(at + const Offset(300, 300));
    await t.pumpAndSettle();
    expect([for (final n in s.t.tree.children) if (m.floatPos(n) != null) n], hasLength(1));
    await close(t, e);
  }, variant: mac);

  testWidgets('자동 저장: 마지막 행동 뒤 잠잠하면 파일에 저장, 편집 중이면 미룸, 외부 변경이면 멈추고 알림', (t) async {
    AppController.autoSaveDelay = const Duration(seconds: 3);
    addTearDown(() => AppController.autoSaveDelay = null);
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final saved0 = e.fa.get('map.whmind');
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.tab); // 새 자식 입력 중
    await type(t, '자동');
    await t.pump(const Duration(seconds: 5));
    expect(e.fa.get('map.whmind'), saved0); // 입력 중에는 쓰지 않는다
    await press(t, LogicalKeyboardKey.enter);
    expect(s.dirty, true);
    await t.pump(const Duration(seconds: 2));
    expect(e.fa.get('map.whmind'), saved0); // 아직 3초가 안 됨
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(s.dirty, false);
    final d1 = m.decodePackage(e.fa.get('map.whmind')!).doc;
    expect(d1.root.children[1].children.single.title, '자동');
    // 다른 앱이 바꾸면: 쓰지 않고 멈춤 + 알림
    e.fa.set('map.whmind', m.encodePackage(m.Package(three(), const {})));
    final ext = e.fa.get('map.whmind');
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(e.fa.get('map.whmind'), ext);
    expect(e.c.toastMsg, contains('자동 저장을 멈췄습니다'));
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(find.text('다른 앱에서 파일이 바뀌었습니다'), findsNothing); // 멈춘 뒤에는 대화상자로 조르지 않는다
    expect(e.fa.get('map.whmind'), ext);
    await close(t, e);
  }, variant: mac);

  testWidgets('자동 저장이 오래 걸리는 동안 생긴 편집도 끝난 뒤 다시 자동 저장', (t) async {
    AppController.autoSaveDelay = const Duration(seconds: 3);
    addTearDown(() => AppController.autoSaveDelay = null);
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    e.fa.delay = const Duration(seconds: 8);
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true); // 편집 1
    await t.pump(const Duration(seconds: 4)); // 자동 저장 시작(쓰기 8초)
    expect(e.c.flow.saving, true);
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true); // 편집 2(저장 중)
    await t.pump(const Duration(seconds: 20));
    await t.pumpAndSettle();
    expect(s.dirty, false);
    expect(m.decodePackage(e.fa.get('map.whmind')!).doc.boundaries, isEmpty); // 편집 2(끄기)까지 파일에
    await close(t, e);
  }, variant: mac);

  // ---------- UX 개선: 할 일 체크 상자 · 아웃라인 메모 미리보기 ----------
  testWidgets('할 일: ⇧⌘X 없음→할 일→완료→없음, 맵 체크 상자를 누르면 완료↔미완료, 패널 할 일 줄', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    await press(t, LogicalKeyboardKey.arrowRight); // 나
    final id = s.selection;
    await press(t, LogicalKeyboardKey.keyX, meta: true, shift: true);
    expect(s.t.nodeOf(id)!.checked, false);
    await press(t, LogicalKeyboardKey.keyX, meta: true, shift: true);
    expect(s.t.nodeOf(id)!.checked, true);
    await press(t, LogicalKeyboardKey.keyX, meta: true, shift: true);
    expect(s.t.nodeOf(id)!.checked, isNull);
    await press(t, LogicalKeyboardKey.keyX, meta: true, shift: true); // 할 일
    // 체크 상자 누르기: 글자 앞 상자 자리
    final r = e.c.view.screenRectOf(id)!;
    final v = e.c.view.viewOf(id)!;
    final at = t.getTopLeft(find.byType(MapView)) + r.topLeft + Offset(v.padding.left + 1 + v.checkSize / 2, v.padding.top + 1 + v.fontSize * 1.5 / 2);
    await t.tapAt(at);
    await t.pumpAndSettle();
    expect(s.t.nodeOf(id)!.checked, true);
    await t.tapAt(at); // 연달아 눌러도 편집으로 들어가지 않는다
    await t.pumpAndSettle();
    expect(s.t.nodeOf(id)!.checked, false);
    expect(e.c.edit.editing, false);
    // 패널
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('deco-check-none')));
    await t.pumpAndSettle();
    expect(s.t.nodeOf(id)!.checked, isNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.nodeOf(id)!.checked, false);
    await close(t, e);
  }, variant: mac);

  test('아웃라인 메모 미리보기: 그림 원문 대신 「🖼 그림」, 링크는 글만', () {
    expect(notePreview('\n![](resources/0443.png)\n둘째 줄'), '🖼 그림');
    expect(notePreview('![지도](a.png) 와 [설명](https://x.y) 참고'), '🖼 지도 와 설명 참고');
  });

  // ---------- 우클릭 메뉴 · 누르기로 관계선 잇기 ----------
  Offset nodeAt(WidgetTester t, AppEnv e, String id) => t.getTopLeft(find.byType(MapView)) + e.c.view.screenRectOf(id)!.center;

  Future<void> rightClick(WidgetTester t, Offset at) async {
    await t.tapAt(at, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
  }

  testWidgets('우클릭 메뉴: 노드면 그 노드를 고르고 노드 메뉴(할 일·삭제 등), 빈 곳이면 맵 메뉴(떠 있는 토픽)', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final da = s.t.tree.children[2].id; // 다
    await rightClick(t, nodeAt(t, e, da));
    expect(s.selection, da);
    expect(find.byKey(const ValueKey('ctx-check')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ctx-check')));
    await t.pumpAndSettle();
    expect(s.t.nodeOf(da)!.checked, false);
    await rightClick(t, nodeAt(t, e, da));
    await press(t, LogicalKeyboardKey.escape); // Esc = 닫기
    expect(find.byKey(const ValueKey('ctx-check')), findsNothing);
    await rightClick(t, nodeAt(t, e, da));
    await t.tap(find.byKey(const ValueKey('ctx-delete')));
    await t.pumpAndSettle();
    expect(s.t.nodeOf(da), isNull);
    await rightClick(t, t.getTopLeft(find.byType(MapView)) + const Offset(40, 40));
    await t.tap(find.byKey(const ValueKey('ctx-float')));
    await t.pumpAndSettle();
    await type(t, '여기');
    await press(t, LogicalKeyboardKey.enter);
    expect(s.t.nodeOf(floatId(s))!.title, '여기');
    await close(t, e);
  }, variant: mac);

  testWidgets('관계선: ⌘L 뒤 이을 노드를 누르면 잇는다(마우스·터치), 처음 노드를 다시 누르면 그만', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final ga = s.t.tree.children[0].id, da = s.t.tree.children[2].id;
    await t.tapAt(nodeAt(t, e, ga));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.keyL, meta: true);
    await t.tapAt(nodeAt(t, e, da));
    await t.pumpAndSettle();
    final r = s.t.doc.relationships.single;
    expect([r['from'], r['to']], [ga, da]);
    expect(e.c.relationSelected, r['id']); // 이은 선을 고른 채(이름·삭제가 바로 보이게)
    e.c.reselect();
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.keyL, meta: true); // 다에서 시작
    expect(e.c.relFrom, da);
    await t.tapAt(nodeAt(t, e, da));
    await t.pumpAndSettle();
    expect(e.c.relFrom, isNull);
    expect(s.t.doc.relationships, hasLength(1));
    await close(t, e);
  }, variant: mac);

  testWidgets('끌어 옮기기: 노드 가운데에 놓으면 마지막 자식, 위쪽이면 앞 형제, 자기 하위에는 안 놓임, 실행 취소 한 번', (t) async {
    final d = m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: '가', children: [m.TNode(title: '가1')]), m.TNode(title: '나'), m.TNode(title: '다')]));
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final origin = t.getTopLeft(find.byType(MapView));
    Rect rect(String title) => e.c.view.screenRectOf(id(title))!.shift(origin);
    Future<void> drag(String from, Offset to) async {
      final g = await t.startGesture(rect(from).center);
      await g.moveBy(const Offset(0, 12));
      await t.pump();
      await g.moveTo(to);
      await t.pump();
      expect(find.byKey(const ValueKey('drag-ghost')), findsOneWidget);
      await g.up();
      await t.pumpAndSettle();
    }

    await drag('다', rect('나').center); // 나의 자식
    expect(s.t.nodeOf(id('다'))!.parent!.title, '나');
    await drag('다', rect('가').topCenter + const Offset(0, 2)); // 가 앞
    expect([for (final n in s.t.tree.children) n.title], ['다', '가', '나']);
    await drag('가', rect('가1').center); // 자기 하위 — 안 놓임
    expect([for (final n in s.t.tree.children) n.title], ['다', '가', '나']);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(s.t.nodeOf(id('다'))!.parent!.title, '나');
    await close(t, e);
  }, variant: mac);

  testWidgets('아웃라인 새 노드 입력이 남은 채 패널 요약을 쓰고 ⌘S — 요약은 쓰던 노드에, 새 노드도 확정', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    await press(t, LogicalKeyboardKey.arrowRight); // 나
    final na = s.selection;
    await press(t, LogicalKeyboardKey.backslash, meta: true); // 아웃라인
    await press(t, LogicalKeyboardKey.f6);
    await press(t, LogicalKeyboardKey.enter); // 새 노드 입력 행
    await type(t, '새것');
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    final target = e.c.decoTarget();
    await t.enterText(find.byKey(const ValueKey('deco-summary')), '요약');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await e.c.flow.backupIdle();
    await t.pumpAndSettle();
    final saved = m.decodePackage(e.fa.get('map.whmind')!).doc;
    expect(saved.summaryOf(target.nodeId!)?['label'], '요약');
    expect(saved.nodes.any((n) => n.title == '새것'), true);
    expect(target.nodeId, na);
    await close(t, e);
  }, variant: mac);

  testWidgets('방사형에서 범위로 쪽이 모인 주가지 옆에 놓으면 화면에 보이는 그 쪽으로', (t) async {
    final d = m.TDoc(root: m.TNode(title: 'R', children: [for (final x in ['가', '나', '다', '라']) m.TNode(title: x)]));
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true); // 양쪽 방사형
    final k = [for (final n in s.t.tree.children) n.id];
    s.t.setRangeDeco(s.t.tree.id, k[0], k[1], boundary: () => '');
    e.c.sync(false, true);
    await t.pumpAndSettle();
    final lay = e.c.view.layout!;
    final near = lay.nodes[k[1]]!;
    final origin = t.getTopLeft(find.byType(MapView));
    final from = e.c.view.screenRectOf(k[3])!.shift(origin).center;
    final to = e.c.view.screenRectOf(k[1])!.shift(origin).bottomCenter - const Offset(0, 2); // 나 뒤
    final g = await t.startGesture(from);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(to);
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect([for (final n in s.t.tree.children) n.title], ['가', '나', '라', '다']);
    expect(e.c.view.layout!.nodes[k[3]]!.left, near.left);
    await close(t, e);
  }, variant: mac);

  // ---------- 상자 선택(빈 곳을 끌어 여러 노드 → 지우기·옮기기, 화면 이동은 오른쪽 끌기) ----------
  Future<void> boxSelect(WidgetTester t, Rect r) async {
    final g = await t.startGesture(r.topLeft, kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
    await g.moveTo(r.center);
    await t.pump();
    expect(find.byKey(const ValueKey('marquee')), findsOneWidget);
    await g.moveTo(r.bottomRight);
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
  }

  testWidgets('상자 선택: 빈 곳을 끌어 두 노드 → ⌫로 함께 삭제, 실행 취소 한 번에 되돌림', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    final a = e.c.view.screenRectOf(k[1])!.shift(origin), b = e.c.view.screenRectOf(k[2])!.shift(origin);
    await boxSelect(t, Rect.fromLTRB(a.left - 14, a.top - 4, b.right + 10, b.bottom + 6));
    expect(e.c.multiIds, {k[1], k[2]});
    expect(e.c.hint.key.name, 'multi');
    await press(t, LogicalKeyboardKey.backspace);
    expect([for (final n in s.t.tree.children) n.title], ['가']);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect([for (final n in s.t.tree.children) n.title], ['가', '나', '다']);
    await close(t, e);
  }, variant: mac);

  testWidgets('상자 선택한 노드 하나를 끌면 모두 함께 옮긴다(한 번 = 실행 취소 한 단계), 밖을 누르면 풀린다', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    Rect r(String id) => e.c.view.screenRectOf(id)!.shift(origin);
    await boxSelect(t, Rect.fromLTRB(r(k[1]).left - 14, r(k[1]).top - 4, r(k[2]).right + 10, r(k[2]).bottom + 6));
    final g = await t.startGesture(r(k[2]).center, kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
    await g.moveBy(const Offset(0, -12));
    await t.pump();
    await g.moveTo(r(k[0]).center); // 가의 자식으로
    await t.pump();
    expect(find.text('노드 2개', findRichText: true), findsOneWidget);
    await g.up();
    await t.pumpAndSettle();
    expect([for (final n in s.t.tree.children) n.title], ['가']);
    expect([for (final n in s.t.tree.children.single.children) n.title], ['나', '다']);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect([for (final n in s.t.tree.children) n.title], ['가', '나', '다']);
    await t.tapAt(origin + const Offset(30, 30)); // 빈 곳 누르기 = 풀기
    await t.pumpAndSettle();
    expect(e.c.multiCount, 0);
    await close(t, e);
  }, variant: mac);

  testWidgets('마우스 오른쪽 끌기 = 화면 이동(메뉴 안 뜸), 오른쪽 클릭(안 움직임) = 메뉴, 왼쪽 빈 곳 끌기는 이동 안 함', (t) async {
    final e = await openWh(t, three());
    final origin = t.getTopLeft(find.byType(MapView));
    final pan0 = e.c.view.pan;
    final g = await t.startGesture(origin + const Offset(40, 40), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await g.moveBy(const Offset(60, 30));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(e.c.view.pan, pan0 + const Offset(60, 30));
    expect(find.byKey(const ValueKey('ctx-float')), findsNothing);
    await t.tapAt(origin + const Offset(40, 40), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('ctx-float')), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    final pan1 = e.c.view.pan;
    final g2 = await t.startGesture(origin + const Offset(40, 40), kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
    await g2.moveBy(const Offset(60, 30));
    await t.pump();
    await g2.up();
    await t.pumpAndSettle();
    expect(e.c.view.pan, pan1);
    await close(t, e);
  }, variant: mac);

  // ---------- 상자 선택 회귀 ----------
  testWidgets('키보드 범위가 있어도 상자 확정 때 풀린다, 루트가 상자에 들어가도 다른 노드는 지워진다', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    Rect r(String id) => e.c.view.screenRectOf(id)!.shift(origin);
    await press(t, LogicalKeyboardKey.arrowRight); // 나
    await press(t, LogicalKeyboardKey.arrowUp); // 가
    await press(t, LogicalKeyboardKey.arrowDown, shift: true); // 가..나 범위(선택 나)
    await boxSelect(t, Rect.fromLTRB(r(k[1]).left - 14, r(k[1]).top - 3, r(k[1]).right + 6, r(k[1]).bottom + 3)); // 나 하나
    expect(s.range, isNull);
    await press(t, LogicalKeyboardKey.backspace);
    expect([for (final n in s.t.tree.children) n.title], ['가', '다']);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    final root = e.c.view.screenRectOf(s.t.tree.id)!.shift(origin);
    await boxSelect(t, Rect.fromLTRB(root.left - 10, r(k[0]).top - 6, r(k[1]).right + 10, r(k[1]).bottom + 3)); // 루트 + 가 + 나
    expect(e.c.multiIds, {k[0], k[1]});
    await press(t, LogicalKeyboardKey.backspace);
    expect([for (final n in s.t.tree.children) n.title], ['다']);
    await close(t, e);
  }, variant: mac);

  testWidgets('다른 문서를 열면 선택이 풀린다, ⇧ 상자를 줄이면 벗어난 노드는 빠진다', (t) async {
    final same = m.encodePackage(m.Package(three(), const {})); // 같은 노드 id(옛 선택이 새 문서에서도 「있는 노드」로 보이는 경우)
    final fa = FakeAccess()
      ..set('a.whmind', same)
      ..set('b.whmind', same);
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('a.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    Rect r(String id) => e.c.view.screenRectOf(id)!.shift(origin);
    // ⇧ 상자: 가까지 넓혔다가 나·다만 남게 줄인다
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final start = Offset(r(k[2]).right + 10, r(k[2]).bottom + 6);
    final g = await t.startGesture(start, kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
    await g.moveTo(Offset(r(k[0]).left - 14, r(k[0]).top - 4));
    await t.pump();
    await g.moveTo(Offset(r(k[1]).left - 14, r(k[1]).top - 3));
    await t.pump();
    await g.up();
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    expect(e.c.multiIds, {k[1], k[2]});
    fa.queue.add('b.whmind');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    expect(e.c.flow.handle?.name, 'b.whmind');
    expect(e.c.multiCount, 0);
    await close(t, e);
  }, variant: mac);

  testWidgets('접어서 숨은 노드는 지우는 대상에서 빠진다', (t) async {
    final d = m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'P', children: [m.TNode(title: 'A')]), m.TNode(title: 'Q', children: [m.TNode(title: 'B')])]));
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final origin = t.getTopLeft(find.byType(MapView));
    Rect r(String i) => e.c.view.screenRectOf(i)!.shift(origin);
    final a = r(id('A')), b = r(id('B'));
    final g = await t.startGesture(Offset(math.max(a.right, b.right) + 8, b.bottom + 4), kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton); // 빈 곳(오른쪽 아래)에서
    await g.moveTo(Offset(math.min(a.left, b.left) + 4, a.top + 2));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(e.c.multiIds, {id('A'), id('B')});
    s.toggleFold(id('P'));
    e.c.sync(false, true);
    await t.pumpAndSettle();
    expect(e.c.multiIds.contains(id('A')), false);
    final ida = id('A'), idb = id('B'), idp = id('P');
    await press(t, LogicalKeyboardKey.backspace); // 실제 키 경로(접기가 선택을 P로 옮겨도 P·A는 지우지 않는다)
    expect(s.t.nodeOf(idp), isNotNull);
    expect(s.t.nodeOf(ida), isNotNull);
    expect(s.t.nodeOf(idb), isNull);
    await close(t, e);
  }, variant: mac);

  testWidgets('떠 있는 토픽 위 오른쪽 끌기 = 화면 이동(메뉴 없음), 안 움직이고 떼면 노드 메뉴', (t) async {
    final d = three()..floating.add({'id': 'f_1', 'title': '쪽지', 'x': 200.0, 'y': -100.0});
    final e = await openWh(t, d);
    final pan0 = e.c.view.pan;
    final g = await t.startGesture(floatRect(t, e, 'f_1').center, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await g.moveBy(const Offset(40, 20));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(e.c.view.pan, pan0 + const Offset(40, 20));
    expect(find.byKey(const ValueKey('ctx-child')), findsNothing);
    await t.tapAt(floatRect(t, e, 'f_1').center, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('ctx-child')), findsOneWidget); // 다른 토픽과 같은 노드 메뉴
    await close(t, e);
  }, variant: mac);

  testWidgets('⌘클릭: 노드를 하나씩 여러 노드 선택에 넣고 뺀다(지금 선택 노드와 함께 시작), ⌫ 함께 삭제', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    Offset at(String id) => e.c.view.screenRectOf(id)!.shift(origin).center;
    await t.tapAt(at(k[0]));
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tapAt(at(k[2]), kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 50));
    expect(e.c.multiIds, {k[0], k[2]});
    await t.tapAt(at(k[1]), kind: PointerDeviceKind.mouse);
    await t.pump(const Duration(milliseconds: 50));
    expect(e.c.multiIds, {k[0], k[1], k[2]});
    await t.tapAt(at(k[1]), kind: PointerDeviceKind.mouse); // 다시 ⌘클릭 = 빼기(더블클릭 편집 아님)
    await t.pump(const Duration(milliseconds: 50));
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
    expect(e.c.multiIds, {k[0], k[2]});
    expect(e.c.edit.editing, false);
    await press(t, LogicalKeyboardKey.backspace);
    expect([for (final n in s.t.tree.children) n.title], ['나']);
    await close(t, e);
  }, variant: mac);

  testWidgets('편집 중 ⌘클릭도 넣기(편집은 끝냄), ⌘를 마우스보다 먼저 놓아도 선택 유지·편집 안 함', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    Offset at(String id) => e.c.view.screenRectOf(id)!.shift(origin).center;
    await t.tapAt(at(k[0]));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.f2); // 가 편집 중
    expect(e.c.edit.editing, true);
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tapAt(at(k[1]), kind: PointerDeviceKind.mouse);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
    expect(e.c.edit.editing, false);
    expect(e.c.multiIds, {k[0], k[1]});
    // ⌘ down → 마우스 down → ⌘ up → 마우스 up (두 번)
    for (var i = 0; i < 2; i++) {
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final g = await t.startGesture(at(k[2]), kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await g.up();
      await t.pump(const Duration(milliseconds: 30));
    }
    await t.pumpAndSettle();
    expect(e.c.multiIds, {k[0], k[1]}); // 넣었다가 뺐다(풀리지 않음)
    expect(e.c.edit.editing, false);
    await close(t, e);
  }, variant: mac);

  // ---------- 떠 있는 토픽 회귀 ----------
  m.TDoc withFloat() => m.TDoc(root: m.TNode(title: 'R', children: [
        m.TNode(title: 'A'),
        m.TNode(id: 'n_float', title: 'F', style: {'float': {'x': 300.0, 'y': -200.0}}),
        m.TNode(title: 'B'),
        m.TNode(title: 'C'),
      ]));

  testWidgets('떠 있는 형제가 끼어 있어도 끌어 놓은 자리가 맞다, 여러 선택 중 떠 있는 토픽을 잡아도 함께 옮긴다', (t) async {
    final e = await openWh(t, withFloat());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    Rect r(String i) => floatRect(t, e, i);
    final g = await t.startGesture(r(id('B')).center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(r(id('C')).bottomCenter - const Offset(0, 2)); // C 뒤
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect([for (final n in s.t.tree.children) n.title], ['A', 'F', 'C', 'B']);
    // A + F를 ⌘클릭으로 고르고 F를 잡아 C 가운데로 → 둘 다 C의 자식
    await t.tapAt(r(id('A')).center);
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tapAt(r('n_float').center, kind: PointerDeviceKind.mouse);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
    expect(e.c.multiIds, {id('A'), 'n_float'});
    final g2 = await t.startGesture(r('n_float').center, kind: PointerDeviceKind.mouse, buttons: kPrimaryMouseButton);
    await g2.moveBy(const Offset(0, 12));
    await t.pump();
    await g2.moveTo(r(id('C')).center);
    await t.pump();
    await g2.up();
    await t.pumpAndSettle();
    expect([for (final n in s.t.nodeOf(id('C'))!.children) n.title], ['A', 'F']);
    await close(t, e);
  }, variant: mac);

  testWidgets('겹치면 위의 떠 있는 토픽을 고른다, 떠 있는 토픽이 섞인 범위는 묶지 않는다, 화면 읽기 탭으로 고른다', (t) async {
    final e = await openWh(t, withFloat());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    // F를 A 위로 옮겨 겹치게
    final a = e.c.view.rectOf(id('A'))!;
    s.t.setFloatPos('n_float', a.left + 4, a.top + 2);
    e.c.sync(false, true);
    await t.pumpAndSettle();
    final overlap = floatRect(t, e, id('A')).intersect(floatRect(t, e, 'n_float')).center;
    await t.tapAt(overlap);
    await t.pumpAndSettle();
    expect(s.selection, 'n_float');
    // A..B(사이에 F) 범위 → 묶기 거부
    await t.tapAt(floatRect(t, e, id('B')).center);
    await t.pumpAndSettle();
    s.setRange(RangeSel(anchor: id('A'), focus: id('B')));
    e.c.sync(false);
    await press(t, LogicalKeyboardKey.keyB, meta: true, shift: true);
    expect(s.t.doc.boundaries, isEmpty);
    // 화면 읽기 탭
    e.c.view.semTap!(id('C'));
    await t.pumpAndSettle();
    expect(s.selection, id('C'));
    await close(t, e);
  }, variant: mac);

  testWidgets('겹친 떠 있는 토픽 위에 놓으면 그 토픽 아래로, 덮인 확장 버튼은 누르지 않는다, 화면 읽기 탭은 꾸밈 초안을 먼저 반영', (t) async {
    final d = m.TDoc(root: m.TNode(title: 'R', children: [
      m.TNode(title: 'A', children: [m.TNode(title: 'A1')]),
      m.TNode(id: 'n_float', title: '아주 긴 떠 있는 토픽 제목', style: {'float': {'x': 300.0, 'y': -200.0}}),
      m.TNode(title: 'B'),
    ]));
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    // F를 A의 확장 버튼까지 덮게 A 위에 겹친다
    final a = e.c.view.rectOf(id('A'))!;
    s.t.setFloatPos('n_float', a.left + 4, a.top + 2);
    e.c.sync(false, true);
    await t.pumpAndSettle();
    final f = floatRect(t, e, 'n_float'), ar = floatRect(t, e, id('A'));
    // 덮인 확장 버튼 자리(A 오른쪽 끝 바깥) 누르기 = F 고르기, A는 접히지 않음
    final exp = Offset(ar.right + 1 * e.c.view.scale, ar.center.dy); // 확장 버튼 가운데 부근(map_view _expanderRect)
    expect(f.contains(exp), true, reason: '테스트 전제: F가 확장 버튼을 덮는다');
    expect(e.c.view.hitTest(exp - t.getTopLeft(find.byType(MapView)), kPrimaryMouseButton).nodeId, 'n_float');
    await t.tapAt(exp);
    await t.pumpAndSettle();
    expect(s.selection, 'n_float');
    expect(s.folded.contains(id('A')), false);
    // B를 F 가운데에 놓기 = F의 자식
    final g = await t.startGesture(floatRect(t, e, id('B')).center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    final both = ar.intersect(f).center; // A와 F가 겹친 자리
    expect(ar.contains(both) && f.contains(both), true, reason: '테스트 전제: 겹친 자리에 놓는다');
    await g.moveTo(both);
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(s.t.nodeOf(id('B'))!.parent!.id, 'n_float');
    // 꾸밈 초안 + 화면 읽기 탭
    await t.tapAt(floatRect(t, e, 'n_float').center);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('deco-summary')), '요약 초안');
    final sem = t.ensureSemantics();
    t.semantics.tap(find.semantics.byLabel('A1'));
    await t.pumpAndSettle();
    sem.dispose();
    expect(s.selection, id('A1'));
    expect(s.t.doc.summaryOf('n_float')?['label'], '요약 초안');
    await close(t, e);
  }, variant: mac);

  // ---------- 떠 있는 토픽 붙이기·떼어서 띄우기 ----------
  testWidgets('떠 있는 토픽을 토픽 위에 놓으면 그 자식(보통 토픽), 토픽을 빈 곳에 놓으면 하위째 떠 있는 토픽 — 실행 취소 한 번씩', (t) async {
    final e = await openWh(t, withFloat());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    // F → C 가운데
    var g = await t.startGesture(floatRect(t, e, 'n_float').center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(floatRect(t, e, id('C')).center);
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(s.t.nodeOf('n_float')!.parent!.id, id('C'));
    expect(m.floatPos(s.t.nodeOf('n_float')!), isNull);
    expect(e.c.view.layout!.detached, isEmpty);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(m.floatPos(s.t.nodeOf('n_float')!), isNotNull);
    // A → 빈 곳(맵 왼쪽 위)
    final origin = t.getTopLeft(find.byType(MapView));
    g = await t.startGesture(floatRect(t, e, id('A')).center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(origin + const Offset(60, 60));
    await t.pump();
    expect(find.textContaining('떠 있는 토픽으로', findRichText: true), findsOneWidget);
    await g.up();
    await t.pumpAndSettle();
    expect(m.floatPos(s.t.nodeOf(id('A'))!), isNotNull);
    expect(e.c.view.layout!.detached, containsAll([id('A'), 'n_float']));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(m.floatPos(s.t.nodeOf(id('A'))!), isNull);
    await close(t, e);
  }, variant: mac);

  testWidgets('우클릭 「떼어서 띄우기」·「맵에 붙이기」', (t) async {
    final d = m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'A', children: [m.TNode(title: 'A1')])]));
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    await rightClick(t, floatRect(t, e, id('A1')).center);
    await t.tap(find.byKey(const ValueKey('ctx-detach')));
    await t.pumpAndSettle();
    expect(s.t.nodeOf(id('A1'))!.parent, s.t.tree);
    expect(m.floatPos(s.t.nodeOf(id('A1'))!), isNotNull);
    await rightClick(t, floatRect(t, e, id('A1')).center);
    expect(find.byKey(const ValueKey('ctx-detach')), findsNothing);
    await t.tap(find.byKey(const ValueKey('ctx-attach')));
    await t.pumpAndSettle();
    expect(m.floatPos(s.t.nodeOf(id('A1'))!), isNull);
    expect(e.c.view.layout!.detached, isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('끄는 중 Esc = 끌기 취소(놓아도 떼거나 붙지 않음)', (t) async {
    final e = await openWh(t, withFloat());
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    final origin = t.getTopLeft(find.byType(MapView));
    final g = await t.startGesture(floatRect(t, e, id('A')).center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(origin + const Offset(60, 60)); // 빈 곳
    await t.pump();
    await press(t, LogicalKeyboardKey.escape);
    await g.up();
    await t.pumpAndSettle();
    expect(m.floatPos(s.t.nodeOf(id('A'))!), isNull);
    final g2 = await t.startGesture(floatRect(t, e, 'n_float').center);
    await g2.moveBy(const Offset(0, 12));
    await t.pump();
    await g2.moveTo(floatRect(t, e, id('C')).center);
    await t.pump();
    await press(t, LogicalKeyboardKey.escape);
    await g2.up();
    await t.pumpAndSettle();
    expect(m.floatPos(s.t.nodeOf('n_float')!), (x: 300.0, y: -200.0)); // 붙지도 옮겨지지도 않음
    await close(t, e);
  }, variant: mac);

  // ---------- 맵 선택 ----------
  testWidgets('맵 선택: 배경 클릭 = 토픽 선택 해제(표시 숨김), 패널은 맵 설정(레이아웃), 아무 키나 = 직전 토픽만 다시 고르기, ⌘Z는 그대로', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    await t.tapAt(floatRect(t, e, k[1]).center); // 나
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('level-fill-red')), findsOneWidget);
    await t.tapAt(origin + const Offset(30, 30)); // 배경
    await t.pumpAndSettle();
    expect(e.c.mapSelected, true);
    expect(e.c.hint.key, HintKey.map);
    expect(find.byKey(const ValueKey('addh-child')), findsNothing);
    expect(find.byKey(const ValueKey('level-fill-red')), findsNothing);
    await t.tap(find.byKey(const ValueKey('map-layout-down')));
    await t.pumpAndSettle();
    expect(e.c.layoutName, '아래로 조직도');
    expect(e.c.mapSelected, true);
    await press(t, LogicalKeyboardKey.keyZ, meta: true); // 전역 키는 그대로
    expect(e.c.layoutName, '오른쪽 트리');
    final n = s.t.tree.children.length;
    await press(t, LogicalKeyboardKey.tab); // 다시 고르기만
    expect(e.c.mapSelected, false);
    expect(s.selection, k[1]);
    expect(s.t.tree.children.length, n);
    expect(s.t.nodeOf(k[1])!.children, isEmpty);
    expect(find.byKey(const ValueKey('level-fill-red')), findsOneWidget);
    await press(t, LogicalKeyboardKey.tab); // 이제 자식
    await type(t, '새');
    await press(t, LogicalKeyboardKey.enter);
    expect([for (final c in s.t.nodeOf(k[1])!.children) c.title], ['새']);
    // 맵 선택 중 토픽 누르기 = 그 토픽 고르기
    await t.tapAt(origin + const Offset(30, 30));
    await t.pumpAndSettle();
    await t.tapAt(floatRect(t, e, k[2]).center);
    await t.pumpAndSettle();
    expect(e.c.mapSelected, false);
    expect(s.selection, k[2]);
    await close(t, e);
  }, variant: mac);

  testWidgets('방사형에서 떠 있는 토픽을 주가지 옆에 놓으면 그 주가지 쪽으로', (t) async {
    final e = await openWh(t, withFloat());
    final s = e.c.s as WhSession;
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true); // 양쪽 방사형
    final lay = e.c.view.layout!;
    final mains = [for (final n in s.t.tree.children) if (n.id != 'n_float') n.id];
    final lefts = mains.where((i) => lay.nodes[i]!.left).toList(), rights = mains.where((i) => !lay.nodes[i]!.left).toList();
    final more = lefts.length > rights.length; // 많은 쪽 옆에 놓는다(균형대로면 반대쪽으로 갈 자리)
    expect(lefts.length, isNot(rights.length), reason: '테스트 전제: 한쪽이 더 많다');
    final near = (more ? lefts : rights).last;
    final g = await t.startGesture(floatRect(t, e, 'n_float').center);
    await g.moveBy(const Offset(0, 12));
    await t.pump();
    await g.moveTo(floatRect(t, e, near).bottomCenter - const Offset(0, 2));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(m.floatPos(s.t.nodeOf('n_float')!), isNull);
    expect(s.t.nodeOf('n_float')!.parent!.id, s.t.tree.id);
    expect(e.c.view.layout!.nodes['n_float']!.left, more);
    await close(t, e);
  }, variant: mac);

  testWidgets('맵 선택 중 터치 도구줄·브라우저 잘라내기·붙여넣기는 숨은 토픽에 걸지 않는다, 레이아웃을 바꿔도 제목 입력란이 살아나지 않는다', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    var bg = 0;
    Future<void> mapSel() async {
      await t.tapAt(origin + Offset(30.0, 30.0 + 200 * (bg++ % 2))); // 빈 곳 같은 자리 두 번 = 더블클릭(떠 있는 토픽)이 되지 않게
      await t.pumpAndSettle();
      expect(e.c.mapSelected, true);
    }

    await t.tapAt(floatRect(t, e, k[1]).center);
    await t.pumpAndSettle();
    await mapSel();
    e.c.router.touch(TouchAct.delete);
    await t.pumpAndSettle();
    expect(s.t.nodeOf(k[1]), isNotNull); // 지우지 않고
    expect(e.c.mapSelected, false); // 다시 고르기만
    expect(s.selection, k[1]);
    await mapSel();
    expect(e.c.router.onBrowserCopy(true, (_) => true), false);
    expect(e.c.router.onBrowserPaste('- 붙임\n'), false);
    await t.pumpAndSettle();
    expect(s.t.nodeOf(k[1]), isNotNull);
    expect(s.t.doc.nodes.where((n) => n.title == '붙임'), isEmpty);
    e.c.setLayout(MapStructure.down);
    await t.pumpAndSettle();
    expect(e.c.mapSelected, true);
    expect(FocusManager.instance.primaryFocus, isNot(e.c.edit.focusNode));
    await close(t, e);
  }, variant: mac);

  testWidgets('같은 토픽을 화면 읽기 탭·우클릭·상자·⌘클릭으로 골라도 맵 선택이 끝난다', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    Future<void> mapSel() async {
      await t.tapAt(floatRect(t, e, k[1]).center);
      await t.pumpAndSettle();
      await t.tapAt(origin + const Offset(30, 30));
      await t.pumpAndSettle();
      expect(e.c.mapSelected, true);
    }

    await mapSel();
    e.c.view.semTap!(k[1]);
    await t.pumpAndSettle();
    expect(e.c.mapSelected, false);
    expect(e.c.view.selectionHidden, false);
    await mapSel();
    await rightClick(t, floatRect(t, e, k[1]).center);
    expect(e.c.mapSelected, false);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await mapSel();
    e.c.marquee({k[1], k[2]}, add: false, done: true);
    await t.pumpAndSettle();
    expect(e.c.mapSelected, false);
    expect(e.c.view.selectionHidden, false);
    expect(e.c.multiIds, {k[1], k[2]});
    e.c.clearMulti();
    await mapSel();
    await t.tap(find.byKey(const ValueKey('btn-deco')));
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true); // 패널로 포커스
    expect(e.c.decoFocus.hasFocus, true);
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tapAt(floatRect(t, e, k[2]).center, kind: PointerDeviceKind.mouse); // 실제 ⌘클릭
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
    expect(e.c.decoFocus.hasFocus, false);
    expect(e.c.edit.focusNode.hasFocus || e.c.router.mapFocus.hasFocus, true);
    expect(e.c.mapSelected, false);
    expect(s.selection, k[2]);
    expect(e.c.multiIds, isEmpty); // 숨어 있던 직전 토픽은 넣지 않음
    await close(t, e);
  }, variant: mac);

  testWidgets('떼기·붙이기 키보드·화면 읽기 경로: ⇧F10 = 선택 토픽 메뉴, 화면 읽기 「메뉴 열기」 동작', (t) async {
    final d = m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'A', children: [m.TNode(title: 'A1')])]));
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    await t.tapAt(floatRect(t, e, id('A1')).center);
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.f10, shift: true);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('ctx-detach')));
    await t.pumpAndSettle();
    expect(m.floatPos(s.t.nodeOf(id('A1'))!), isNotNull);
    await t.pump(const Duration(seconds: 1));
    final sem = t.ensureSemantics();
    final node = find.semantics.byLabel('A1').evaluate().single;
    expect(node.getSemanticsData().customSemanticsActionIds, contains(CustomSemanticsAction.getIdentifier(menuAction)));
    node.owner!.performAction(node.id, SemanticsAction.customAction, CustomSemanticsAction.getIdentifier(menuAction));
    await t.pumpAndSettle();
    sem.dispose();
    await t.tap(find.byKey(const ValueKey('ctx-attach')));
    await t.pumpAndSettle();
    expect(m.floatPos(s.t.nodeOf(id('A1'))!), isNull);
    expect(s.t.nodeOf(id('A1'))!.parent, s.t.tree);
    await close(t, e);
  }, variant: mac);

  testWidgets('화면 읽기 이름, ⌘K는 다시 고르기·⇧⌘K는 그대로, 늦게 끝난 잘라내기는 숨은 토픽을 지우지 않음, 아웃라인 같은 줄 누르기 = 맵 선택 끝', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    final origin = t.getTopLeft(find.byType(MapView));
    var bg = 0;
    Future<void> mapSel() async {
      await t.tapAt(floatRect(t, e, k[1]).center);
      await t.pumpAndSettle();
      await t.tapAt(origin + Offset(30.0, 30.0 + 200 * (bg++ % 2))); // 같은 자리 두 번 = 더블클릭이 되지 않게
      await t.pumpAndSettle();
      expect(e.c.mapSelected, true);
    }

    await mapSel();
    expect(e.c.inputLabel, startsWith('맵 선택됨'));
    await press(t, LogicalKeyboardKey.keyK, meta: true, shift: true);
    expect(e.c.mapSelected, true); // 꾸밈 패널(전역)
    await press(t, LogicalKeyboardKey.escape); // 패널 → 맵
    await press(t, LogicalKeyboardKey.keyK, meta: true);
    expect(e.c.mapSelected, false); // ⌘K는 토픽 키 — 다시 고르기만
    // 늦게 끝나는 잘라내기
    final clip = e.c.router.clipboard as MemClipboard;
    clip.hold = Completer<void>();
    await press(t, LogicalKeyboardKey.keyX, meta: true);
    await t.tapAt(origin + Offset(30.0, 30.0 + 200 * (bg++ % 2)));
    await t.pumpAndSettle();
    expect(e.c.mapSelected, true);
    clip.hold!.complete();
    await t.pumpAndSettle();
    expect(s.t.nodeOf(k[1]), isNotNull);
    // 아웃라인 같은 줄
    await press(t, LogicalKeyboardKey.backslash, meta: true);
    await t.pumpAndSettle();
    expect(e.c.outlineOpen, true);
    await mapSel();
    await t.tap(find.descendant(of: find.byType(OutlineTreePanel), matching: find.text('나', findRichText: true)).first);
    await t.pump(const Duration(milliseconds: 500)); // 두 번 누르기 판정이 끝나야 한 번 누르기
    await t.pumpAndSettle();
    expect(e.c.mapSelected, false);
    expect(e.c.view.selectionHidden, false);
    await close(t, e);
  }, variant: mac);

  testWidgets('여러 선택 중 ⇧F10·메뉴 키 = 여러 선택 메뉴, 화면 밖으로 밀린 토픽의 메뉴도 화면 안에', (t) async {
    final e = await openWh(t, three());
    final s = e.c.s as WhSession;
    final k = [for (final n in s.t.tree.children) n.id];
    await t.tapAt(floatRect(t, e, k[0]).center);
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tapAt(floatRect(t, e, k[1]).center, kind: PointerDeviceKind.mouse);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
    expect(e.c.multiIds, {k[0], k[1]});
    await press(t, LogicalKeyboardKey.contextMenu);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('ctx-delete-multi')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ctx-delete-multi')));
    await t.pumpAndSettle();
    expect([for (final n in s.t.tree.children) n.id], [k[2]]);
    // 화면 밖 노드의 앵커(음수·너무 큰 전역 좌표)도 메뉴는 화면 안
    for (final at in const [Offset(-500, -400), Offset(5000, 4000)]) {
      e.c.contextMenu(MapPointer(nodeId: k[2], buttons: 0, position: Offset.zero), at);
      await t.pumpAndSettle();
      final r = t.getRect(find.byKey(const ValueKey('ctx-child')));
      final view = t.view.physicalSize / t.view.devicePixelRatio;
      expect(r.left >= 0 && r.top >= 0 && r.right <= view.width && r.bottom <= view.height, true, reason: '$at → $r');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
    }
    await close(t, e);
  }, variant: mac);

  testWidgets('여러 선택을 접어 모두 숨긴 뒤 메뉴 키 = 오류 없이 지금 선택의 메뉴', (t) async {
    final d = m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'P', children: [m.TNode(title: 'c1'), m.TNode(title: 'c2')])]));
    final e = await openWh(t, d);
    final s = e.c.s as WhSession;
    String id(String title) => s.t.doc.nodes.firstWhere((n) => n.title == title).id;
    await t.tapAt(floatRect(t, e, id('c1')).center);
    await t.pumpAndSettle();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tapAt(floatRect(t, e, id('c2')).bottomCenter - const Offset(0, 4), kind: PointerDeviceKind.mouse); // 가운데는 c1의 「+형제」 버튼이 덮는다
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
    expect(e.c.multiIds, {id('c1'), id('c2')});
    s.t.toggleFold(id('P'));
    e.c.sync(false, true);
    await t.pumpAndSettle();
    expect(e.c.multiIds, isEmpty);
    await press(t, LogicalKeyboardKey.contextMenu);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('ctx-barrier')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await close(t, e);
  }, variant: mac);
}
