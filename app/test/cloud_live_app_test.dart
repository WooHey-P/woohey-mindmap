// 3단계 실시간 사용자 여정(상태별 입구): 클라우드 맵 열기 → 연결·맞춤, 편집은 방으로(HTTP 저장 없음)·⌘S = 바로 보내기,
// 다른 기기 편집·선택 표시, 끊김 → 계속 편집·「다시 연결」, 원격 반영 중 제목 입력 유지, 맵 삭제 bye.
import 'dart:convert';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show TextField, ValueKey;
import 'package:mindmap_core/mindmap_core.dart' show RangeSel;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/cloud/live.dart';
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/cloud_access.dart' show CloudFile;
import 'package:woohey_mindmap/map/map_view.dart' show MapView;

import 'app_harness.dart';
import 'cloud_app_test.dart' show menu, savedToCloud, settle, addChild, answer, pickLogin;
import 'cloud_fake.dart';
import 'cloud_live_test.dart' show FakeRoom, MemLiveStore;

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

/// 소켓·기록 타이머(50ms)·선택(200ms)이 돌게
Future<void> flushLive(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
  await t.pumpAndSettle();
}

/// 같은 방의 다른 기기(화면 없음)
CloudLive otherDevice(FakeRoom room, m.TreeSession tree) => CloudLive(
      t: tree,
      connect: () => room.connect('iPhone'),
      store: MemLiveStore(),
      resource: (_) => null,
      upload: (_, _) async {},
      fetch: (_) async {},
      notice: (_) {},
      onBye: (_) {},
    )..start();

Future<(AppEnv, FakeCloud, FakeRoom, String)> openLive(WidgetTester t, {Size size = const Size(1400, 900), bool touch = false}) async {
  liveEnabled = true;
  final cloud = FakeCloud();
  final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'), size: size, touch: touch);
  final id = await savedToCloud(t, e, cloud);
  final room = FakeRoom(m.decodePackage(cloud.maps[id]!.bytes).doc);
  liveOpen = (_) => room.connect('웹');
  await menu(t, '홈');
  await t.tap(find.byKey(ValueKey('cloud-$id')));
  await settle(t);
  await flushLive(t);
  return (e, cloud, room, id);
}

/// 루트 아래 두 가지 X(x1)·Y(y1)를 만든 맵과 다른 기기. (가지 id, 자식 id)
Future<(AppEnv, FakeRoom, CloudLive, (String, String), (String, String))> twoBranches(WidgetTester t) async {
  final (e, _, room, _) = await openLive(t);
  final other = otherDevice(room, m.TreeSession(m.cloneDoc(room.doc), name: 'o')..selective = true);
  await flushLive(t);
  final root = room.doc.root.id;
  for (final (p, c) in [('X', 'x1'), ('Y', 'y1')]) {
    other.t.addChild(root, p);
    other.t.addChild(other.t.doc.nodes.firstWhere((n) => n.title == p).id, c);
  }
  await flushLive(t);
  String id(String title) => room.doc.nodes.firstWhere((n) => n.title == title).id;
  return (e, room, other, (id('X'), id('x1')), (id('Y'), id('y1')));
}

void main() {
  tearDown(() {
    liveEnabled = false;
    liveOpen = liveOpenDefault;
  });

  testWidgets('열면 「클라우드와 맞춤」, 편집은 방으로 가고 HTTP 저장은 없다, ⌘S도', (t) async {
    final (e, cloud, room, id) = await openLive(t);
    expect(e.c.cloudLive, isNotNull);
    expect(find.text('클라우드와 맞춤'), findsOneWidget);
    cloud.log.clear();
    await addChild(t, '실시간 편집');
    await flushLive(t);
    expect([for (final n in room.doc.root.children) n.title], contains('실시간 편집'));
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await flushLive(t);
    expect(cloud.log.where((x) => x.startsWith('PUT /api/maps/$id')), isEmpty);
    expect(find.text('클라우드와 맞춤'), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('휴대폰: 상태 칩이 짧게, 파일 이름 뒤로 밀리지 않고 화면 안(아웃라인 버튼 왼쪽)에 보인다', (t) async {
    final (e, _, room, _) = await openLive(t, size: const Size(390, 844), touch: true);
    bool visible() => t.getRect(find.byKey(const ValueKey('status'))).right <= t.getRect(find.byKey(const ValueKey('btn-outline'))).left;
    expect(find.text('맞춤'), findsOneWidget);
    expect(visible(), isTrue);
    room.down = true;
    room.dropAll();
    await flushLive(t);
    await addChild(t, '오프라인');
    await flushLive(t);
    expect(find.text('끊김 · 1개'), findsOneWidget);
    expect(visible(), isTrue);
    room.down = false;
    await close(t, e);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('다른 기기 편집이 보이고, 그 기기가 고른 토픽에 기기 이름·「2개 기기」', (t) async {
    final (e, _, room, _) = await openLive(t);
    final other = otherDevice(room, m.TreeSession(m.cloneDoc(room.doc), name: 'o')..selective = true);
    await flushLive(t);
    final rootId = room.doc.root.id;
    other.t.rename(rootId, '원격 제목');
    other.selected([rootId]);
    await flushLive(t);
    expect((e.c.s! as WhSession).tree.title, '원격 제목');
    expect(find.byKey(const ValueKey('live-peers')), findsOneWidget);
    expect(find.text('2개 기기'), findsOneWidget);
    expect(find.text('iPhone'), findsOneWidget); // 테두리 이름표
    await t.tap(find.byKey(const ValueKey('live-peers')));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('iPhone'), findsNWidgets(2)); // 눌러서 기기 목록(터치)
    await t.pump(const Duration(seconds: 2));
    other.dispose();
    await flushLive(t);
    await close(t, e);
  }, variant: mac);

  testWidgets('끊김: 계속 편집, 「연결 끊김 · 보낼 편집 1개」, 다시 연결하면 보내고 맞춤', (t) async {
    final (e, _, room, _) = await openLive(t);
    room.down = true;
    room.dropAll();
    await flushLive(t);
    expect(find.text('연결 끊김'), findsOneWidget);
    await addChild(t, '오프라인 편집');
    await flushLive(t);
    expect(find.text('연결 끊김 · 보낼 편집 1개'), findsOneWidget);
    room.down = false;
    await t.tap(find.byKey(const ValueKey('btn-live-retry')));
    await flushLive(t);
    expect(find.text('클라우드와 맞춤'), findsOneWidget);
    expect([for (final n in room.doc.root.children) n.title], contains('오프라인 편집'));
    await close(t, e);
  }, variant: mac);

  testWidgets('제목 입력 중 다른 기기 편집이 와도 입력란·글자는 그대로, 끝내면 내 것이 들어간다', (t) async {
    final (e, _, room, _) = await openLive(t);
    final other = otherDevice(room, m.TreeSession(m.cloneDoc(room.doc), name: 'o')..selective = true);
    await flushLive(t);
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '쓰는 중');
    other.t.rename(room.doc.root.id, '원격');
    await flushLive(t);
    expect(e.c.edit.editing, true);
    expect(e.c.edit.draft, '쓰는 중');
    await press(t, LogicalKeyboardKey.enter);
    await flushLive(t);
    expect([for (final n in room.doc.root.children) n.title], contains('쓰는 중'));
    expect(room.doc.root.title, '원격');
    other.dispose();
    await flushLive(t);
    await close(t, e);
  }, variant: mac);

  testWidgets('다른 기기가 접으면 화면도 접히고, 여러 선택 접기는 다른 기기로 간다', (t) async {
    final (e, room, other, x, y) = await twoBranches(t);
    final s = e.c.s! as WhSession;
    s.select(room.doc.root.id);
    other.t.toggleFold(x.$1);
    await flushLive(t);
    expect((e.c.view.has(x.$1), e.c.view.has(x.$2)), (true, false));
    other.t.toggleFold(x.$1);
    await flushLive(t);
    expect(e.c.view.has(x.$2), true);
    other.t.select(room.doc.root.id); // 고른 토픽의 조상은 그 기기 화면에서 펼쳐 두므로
    e.c.marquee({x.$1, y.$1}, add: false, done: true);
    e.c.foldMulti();
    await flushLive(t);
    expect(other.t.folded, containsAll([x.$1, y.$1]));
    other.dispose();
    await close(t, e);
  }, variant: mac);

  testWidgets('제목 입력·자식 추가·아웃라인 미확정 제목 중 다른 기기가 그 위를 접어도 입력 자리는 보인다', (t) async {
    final (e, room, other, x, y) = await twoBranches(t);
    final s = e.c.s! as WhSession;
    // 맵 제목 입력
    s.select(x.$2);
    e.c.sync(true);
    await press(t, LogicalKeyboardKey.f2);
    await type(t, '쓰는 중');
    other.t.toggleFold(x.$1);
    await flushLive(t);
    expect((e.c.edit.draft, e.c.view.has(x.$2), room.doc.byId(x.$1)!.folded), ('쓰는 중', true, true));
    await press(t, LogicalKeyboardKey.escape);
    other.t.toggleFold(x.$1);
    await flushLive(t);
    // 자식 추가 입력: 그 토픽 자체가 접힘
    s.select(x.$1);
    e.c.sync(true);
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '새 자식');
    other.t.toggleFold(x.$1);
    await flushLive(t);
    expect((e.c.edit.draft, e.c.view.has(x.$2)), ('새 자식', true));
    await press(t, LogicalKeyboardKey.enter);
    await flushLive(t);
    expect([for (final n in room.doc.byId(x.$1)!.children) n.title], contains('새 자식'));
    // 아웃라인 미확정 제목을 둔 채 맵에서 다른 가지 선택
    await t.tap(find.byKey(const ValueKey('btn-outline')));
    await t.pumpAndSettle();
    e.c.outlineTree.tapRow(y.$2, edit: true);
    await t.pumpAndSettle();
    e.c.outlineTree.editor.text = '초안';
    s.select(x.$1);
    e.c.sync(false);
    other.t.toggleFold(y.$1);
    await flushLive(t);
    expect(room.doc.byId(y.$1)!.folded, true);
    expect(e.c.outlineTree.rows().map((r) => r.id), contains(y.$2));
    expect(e.c.outlineTree.draft?.text, '초안');
    other.dispose();
    await flushLive(t);
    await close(t, e);
  }, variant: mac);

  testWidgets('형제 추가 입력 중 다른 기기가 그 위를 접어도 입력이 이어지고, 자식 추가를 취소하면 접힌 대로 돌아간다', (t) async {
    final (e, room, other, x, _) = await twoBranches(t);
    final s = e.c.s! as WhSession;
    s.select(x.$2);
    e.c.sync(true);
    await press(t, LogicalKeyboardKey.enter);
    await type(t, '새 형제');
    other.t.toggleFold(x.$1);
    await flushLive(t);
    expect((e.c.edit.draft, e.c.view.has(x.$2)), ('새 형제', true));
    await press(t, LogicalKeyboardKey.enter);
    await flushLive(t);
    expect([for (final n in room.doc.byId(x.$1)!.children) n.title], ['x1', '새 형제']);
    other.t.toggleFold(x.$1);
    s.select(x.$1);
    e.c.sync(true);
    await flushLive(t);
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '버릴 자식');
    other.t.toggleFold(x.$1);
    await flushLive(t);
    expect((e.c.edit.draft, e.c.view.has(x.$2)), ('버릴 자식', true));
    await press(t, LogicalKeyboardKey.escape);
    if (e.c.edit.editing) await press(t, LogicalKeyboardKey.escape);
    await flushLive(t);
    expect((e.c.edit.editing, e.c.view.has(x.$2), s.selection), (false, false, x.$1));
    other.dispose();
    await close(t, e);
  }, variant: mac);

  testWidgets('관계선 이름 입력 중 다른 기기가 끝점 위를 접어도 쓰던 이름이 남는다', (t) async {
    final (e, room, other, x, y) = await twoBranches(t);
    final s = e.c.s! as WhSession;
    s.t.addRelationship(x.$2, y.$2);
    s.select(room.doc.root.id);
    await flushLive(t);
    e.c.editRelation(s.relations().single.id);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('rel-name')), '쓰던 이름');
    other.t.toggleFold(x.$1);
    await flushLive(t);
    expect(find.text('쓰던 이름'), findsOneWidget);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await flushLive(t);
    expect(room.doc.relationships.single['label'], '쓰던 이름');
    other.dispose();
    await close(t, e);
  }, variant: mac);

  testWidgets('요약을 쓰는 중 다른 기기가 다른 곳을 고치거나 위를 접어도 이어지고, 구간 토픽을 옮기거나 대상을 지우면 글자는 「보존한 입력」', (t) async {
    final (e, room, other, (x, x1), (y, y1)) = await twoBranches(t);
    final field = find.byKey(const ValueKey('map-summary'));
    Future<void> write(String id, String text) async {
      e.c.s!.setRange(null);
      e.c.s!.select(id);
      e.c.sync(false);
      e.c.editSummary();
      await t.pumpAndSettle();
      await t.enterText(field, text);
    }

    await write(x1, '묶음');
    other.t.rename(y1, 'y1 고침');
    other.t.toggleFold(x);
    await flushLive(t);
    expect(t.widget<TextField>(field).controller!.text, '묶음');
    await submit(t);
    await flushLive(t);
    expect(room.doc.summaryOf(x1)?['label'], '묶음'); // 다른 기기까지

    e.c.s!.select(x);
    e.c.s!.setRange(RangeSel(anchor: x, focus: y));
    e.c.sync(false);
    e.c.editSummary();
    await t.pumpAndSettle();
    await t.enterText(field, '구간 글');
    other.t.moveTo(y, x, 0);
    await flushLive(t);
    expect([e.c.summaryEdit, ...e.c.orphans], [null, '구간 글']);

    await write(y1, '지워질 곳의 글');
    other.t.remove(y1);
    await flushLive(t);
    expect([e.c.summaryEdit, ...e.c.orphans], [null, '구간 글', '지워질 곳의 글']);
    expect(room.doc.summaryOf(y1), isNull);
    other.dispose();
    await flushLive(t);
    await close(t, e);
  }, variant: mac);

  testWidgets('여러 가지에서 고른 토픽은 다른 기기가 접어도 줄지 않는다, 내가 접어 숨긴 것은 되살리지 않는다', (t) async {
    final (e, room, other, x, y) = await twoBranches(t);
    final s = e.c.s! as WhSession;
    e.c.marquee({x.$2, y.$2}, add: false, done: true);
    other.t.toggleFold(x.$1);
    other.t.toggleFold(y.$1);
    await flushLive(t);
    expect((room.doc.byId(x.$1)!.folded, room.doc.byId(y.$1)!.folded), (true, true));
    expect(e.c.multiIds, {x.$2, y.$2});
    final hide = s.selection == x.$2 ? y : x; // 키보드 선택이 아닌 쪽
    s.toggleFold(hide.$1);
    await flushLive(t);
    other.t.rename(room.doc.root.id, '원격');
    await flushLive(t);
    expect(e.c.view.has(hide.$2), false);
    other.dispose();
    await close(t, e);
  }, variant: mac);

  testWidgets('다른 기기의 접기는 보던 화면을 옮기지 않고, 끌던 토픽·관계선도 버리지 않는다', (t) async {
    final (e, room, other, x, y) = await twoBranches(t);
    final s = e.c.s! as WhSession;
    final v = e.c.view;
    s.t.addRelationship(x.$1, room.doc.root.id);
    var far = x.$2;
    for (var i = 0; i < 4; i++) {
      s.t.addChild(far, '오른쪽으로 멀리 뻗는 토픽 $i');
      far = s.selection;
    }
    e.c.sync(true);
    await flushLive(t);
    v.move(3000, 0); // 고른 토픽(오른쪽 끝)이 화면 밖
    await t.pumpAndSettle();
    final pan = v.pan;
    expect(v.screenRectOf(far)!.left, greaterThan(t.getSize(find.byType(MapView)).width - 50));
    other.t.toggleFold(y.$1);
    await flushLive(t);
    expect((v.has(y.$2), v.pan), (false, pan));
    s.select(room.doc.root.id);
    e.c.sync(false);
    v.toCenter();
    e.c.setMapOption('freeLayout', true);
    e.c.setMapOption('overlap', true); // 놓은 자리 그대로(겹침 피하기 보정 없이)
    await flushLive(t);
    final origin = t.getTopLeft(find.byType(MapView));
    Future<void> dragDuringFold(Offset from) async {
      final g = await t.startGesture(from, kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(0, 40));
      await t.pump();
      other.t.toggleFold(y.$1);
      await flushLive(t);
      await g.moveBy(const Offset(0, 40));
      await t.pump();
      await g.up();
      await flushLive(t);
    }

    await dragDuringFold(v.screenRectOf(x.$1)!.shift(origin).center);
    expect(m.nodeOffset(room.doc.byId(x.$1)!)?.dy, closeTo(80 / v.scale, 1));
    await dragDuringFold(v.relationLabelAt(s.relations().single.id)! + origin);
    expect(s.relations().single.bend.dy, closeTo(80 / v.scale, 1));
    other.dispose();
    await close(t, e);
  }, variant: mac);

  testWidgets('제목 입력 중 다른 기기가 그 토픽을 지우면, Enter 때 입력한 글을 클립보드로 옮기고 알린다', (t) async {
    final (e, _, room, _) = await openLive(t);
    await addChild(t, '지워질 것');
    await flushLive(t);
    final id = room.doc.root.children.single.id;
    final other = otherDevice(room, m.TreeSession(m.cloneDoc(room.doc), name: 'o')..selective = true);
    await flushLive(t);
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await press(t, LogicalKeyboardKey.f2);
    await type(t, ' 고침');
    other.t.remove(id);
    await flushLive(t);
    await press(t, LogicalKeyboardKey.enter);
    await flushLive(t);
    expect(copied, '고침');
    expect(find.textContaining('입력한 글은 클립보드에 복사했습니다'), findsOneWidget);
    expect(e.c.edit.editing, false);
    other.dispose();
    await close(t, e);
  }, variant: mac);

  testWidgets('다른 기기 그림을 아직 못 받았으면 다른 이름 저장을 막고 알린다, 받은 뒤에는 그림째 저장', (t) async {
    final (e, cloud, room, id) = await openLive(t);
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    final name = m.resourceName(png, 'png');
    final other = CloudLive(
      t: m.TreeSession(m.cloneDoc(room.doc), name: 'o')..selective = true,
      connect: () => room.connect('iPhone'),
      store: MemLiveStore(),
      resource: (n) => n == name ? png : null,
      upload: (n, b) async => room.res[n] = b,
      fetch: (_) async {},
      notice: (_) {},
      onBye: (_) {},
    )..start();
    await flushLive(t);
    other.t.setNote(room.doc.root.id, '![]($name)');
    await flushLive(t);
    expect(e.c.s!.text, contains(name)); // 연산은 받았고 그림 바이트는 아직(서버 GET 404)
    await menu(t, '다른 이름으로 저장…');
    expect(find.textContaining('그림을 아직 받지 못했습니다'), findsOneWidget);
    expect(e.fa.get('사본.whmind'), isNull);
    cloud.res['$id/${name.substring('resources/'.length)}'] = png; // 이제 받을 수 있음
    await menu(t, '다른 이름으로 저장…');
    await answer(t, '사본.whmind');
    await flushLive(t);
    expect(m.decodePackage(e.fa.get('사본.whmind')!).resources[name], png);
    other.dispose();
    await close(t, e);
  }, variant: mac);

  testWidgets('제목 입력 중 원격 삭제 + 클립보드 실패: 입력한 글을 루트 아래 새 토픽으로 남긴다', (t) async {
    final (e, _, room, _) = await openLive(t);
    await addChild(t, '지워질 것');
    await flushLive(t);
    final id = room.doc.root.children.single.id;
    final other = otherDevice(room, m.TreeSession(m.cloneDoc(room.doc), name: 'o')..selective = true);
    await flushLive(t);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') throw PlatformException(code: 'denied');
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await press(t, LogicalKeyboardKey.f2);
    await type(t, '살릴 글');
    other.t.remove(id);
    await flushLive(t);
    await press(t, LogicalKeyboardKey.enter);
    await flushLive(t);
    expect([for (final n in room.doc.root.children) n.title], contains('살릴 글'));
    expect(find.textContaining('새 토픽으로 남겼습니다'), findsOneWidget);
    other.dispose();
    await close(t, e);
  }, variant: mac);

  testWidgets('오프라인 편집 뒤 「홈」: 묻지 않고 떠나고, 다시 열면(온라인) 그 편집을 보낸다', (t) async {
    final (e, _, room, id) = await openLive(t);
    room.down = true;
    room.dropAll();
    await flushLive(t);
    await addChild(t, '떠나기 전');
    await flushLive(t);
    await menu(t, '홈');
    expect(find.textContaining('저장하지 않은 변경'), findsNothing);
    expect(e.c.screen, Screen.welcome);
    room.down = false;
    await t.tap(find.byKey(ValueKey('cloud-$id')));
    await settle(t);
    await flushLive(t);
    expect([for (final n in room.doc.root.children) n.title], contains('떠나기 전'));
    expect(find.text('클라우드와 맞춤'), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('다른 기기에서 맵 삭제(bye) → 안내, 실시간 끝, 화면 내용은 그대로', (t) async {
    final (e, _, room, _) = await openLive(t);
    room.bcast({'t': 'bye', 'reason': 'deleted'});
    await flushLive(t);
    expect(find.textContaining('다른 기기에서 이 맵을 지웠습니다'), findsOneWidget);
    expect(e.c.cloudLive, isNull);
    expect(e.c.screen, Screen.editor);
    await close(t, e);
  }, variant: mac);

  testWidgets('로그인 끝남(bye): 실시간 맵 그대로 닫힘, 편집은 모으고 ⌘S도 HTTP 아님, 칩을 누르면 로그인 → 이어서 보냄', (t) async {
    final (e, cloud, room, id) = await openLive(t);
    cloud.sessions.clear(); // 서버에서 세션이 끝남
    room.bcast({'t': 'bye', 'reason': 'signed-out'});
    await flushLive(t);
    expect(e.c.cloudLive?.state, LiveState.closed);
    expect(e.c.cloud!.signedIn, false);
    expect(find.text('실시간 연결 끝남'), findsOneWidget);
    cloud.log.clear();
    await addChild(t, '로그인 끝난 뒤');
    (e.c.s! as WhSession).toggleFold(room.doc.root.id);
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await flushLive(t);
    expect(cloud.log.where((x) => x.startsWith('PUT /api/maps/$id')), isEmpty);
    await t.tap(find.byKey(const ValueKey('btn-live-retry')));
    await settle(t);
    await pickLogin(t, cloud, 'me@ex.com');
    await flushLive(t);
    expect(find.text('클라우드와 맞춤'), findsOneWidget);
    expect([for (final n in room.doc.root.children) n.title], contains('로그인 끝난 뒤'));
    expect(room.doc.root.folded, true);
    await close(t, e);
  }, variant: mac);

  testWidgets('끊긴 동안 로그인이 끝남: 입장권 401 → 닫힘·로그아웃, 칩 → 로그인 → 이어서 보냄(재시도만 반복하지 않음)', (t) async {
    final (e, cloud, room, _) = await openLive(t);
    room.down = true;
    room.dropAll();
    await flushLive(t);
    await addChild(t, '끊긴 동안');
    cloud.sessions.clear();
    room.down = false;
    await t.tap(find.byKey(const ValueKey('btn-live-retry')));
    await flushLive(t);
    expect(e.c.cloudLive?.state, LiveState.closed);
    expect(e.c.cloud!.signedIn, false);
    await t.tap(find.byKey(const ValueKey('btn-live-retry')));
    await settle(t);
    await pickLogin(t, cloud, 'me@ex.com');
    await flushLive(t);
    expect(find.text('클라우드와 맞춤'), findsOneWidget);
    expect([for (final n in room.doc.root.children) n.title], contains('끊긴 동안'));
    await close(t, e);
  }, variant: mac);

  testWidgets('보낼 편집이 있는 동안만 문서 백업을 남긴다(다시 켰는데 오프라인·삭제·LIVE 끈 빌드의 1단계 복구 입구), 다 보내면 지운다', (t) async {
    final (e, _, room, _) = await openLive(t);
    final docId = e.c.s!.docId;
    room.down = true;
    room.dropAll();
    await flushLive(t);
    await addChild(t, '오프라인 편집');
    await flushLive(t);
    expect(e.st.backups[docId]?['content'] as String?, contains('오프라인 편집'));
    room.down = false;
    await t.tap(find.byKey(const ValueKey('btn-live-retry')));
    await flushLive(t);
    expect(find.text('클라우드와 맞춤'), findsOneWidget);
    expect(e.st.backups.containsKey(docId), false);
    await close(t, e);
  }, variant: mac);

  testWidgets('다시 켜기: 보낼 편집이 기록에 있으면 물음 없이 이어 보내고, 기록 없이 남은 백업(LIVE 끈 빌드 등)은 1단계 물음이 뜬다(지우지 않음)', (t) async {
    final (e, cloud, room, id) = await openLive(t);
    Future<AppEnv> reopen(AppEnv prev) async {
      final n = await pumpApp(t, whmind: true, st: prev.st, fa: prev.fa, cloud: await cloud.signedIn('me@ex.com'));
      await t.tap(find.byKey(ValueKey('cloud-$id')));
      await settle(t);
      await flushLive(t);
      return n;
    }

    room.down = true;
    room.dropAll();
    await flushLive(t);
    await addChild(t, '재시작 전');
    await flushLive(t);
    await close(t, e);
    room.down = false;
    final e2 = await reopen(e);
    expect(find.textContaining('저장하지 않은 편집'), findsNothing);
    expect(find.textContaining('백업한 편집이 있는데'), findsNothing);
    expect([for (final n in room.doc.root.children) n.title], contains('재시작 전'));

    room.down = true;
    room.dropAll();
    await flushLive(t);
    await addChild(t, '기록 없는 백업');
    await flushLive(t);
    await close(t, e2);
    e.st.backups.remove('live-$id'); // 기록은 없고 문서 백업만
    room.down = false;
    final e3 = await reopen(e2);
    expect(find.textContaining('백업한 편집'), findsWidgets);
    expect(e3.st.backups.values.any((b) => '${b['content']}'.contains('기록 없는 백업')), true);
    await close(t, e3);
  }, variant: mac);

  testWidgets('LIVE를 끈 빌드는 1단계 그대로(실시간 연결 없음)', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    await menu(t, '홈');
    await t.tap(find.byKey(ValueKey('cloud-$id')));
    await settle(t);
    expect(e.c.cloudLive, isNull);
    expect(cloud.log.where((x) => x.contains('/ticket')), isEmpty);
    await addChild(t, '접힐 것');
    final s = e.c.s! as WhSession;
    s.toggleFold(s.t.tree.id);
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await settle(t);
    expect(m.decodePackage(cloud.maps[id]!.bytes).doc.root.folded, true); // 접힘은 파일에 저장
    await close(t, e);
  }, variant: mac);

  testWidgets('「클라우드에 저장…」 하면 다시 열지 않아도 바로 실시간, 「다른 이름으로 저장」(이 기기)하면 실시간을 끄고 그 파일에 저장', (t) async {
    liveEnabled = true;
    final cloud = FakeCloud();
    FakeRoom? room;
    liveOpen = (_) => (room ??= FakeRoom(m.decodePackage(cloud.maps.values.single.bytes).doc)).connect('웹');
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    await savedToCloud(t, e, cloud);
    await flushLive(t);
    expect(e.c.cloudLive, isNotNull);
    expect(find.text('클라우드와 맞춤'), findsOneWidget);
    await menu(t, '다른 이름으로 저장…');
    await answer(t, '사본.whmind');
    await flushLive(t);
    expect(e.c.flow.handle, isNot(isA<CloudFile>()));
    expect(e.c.cloudLive, isNull);
    await addChild(t, '사본에만');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await settle(t);
    expect([for (final n in m.decodePackage(e.fa.get('사본.whmind')!).doc.root.children) n.title], contains('사본에만'));
    await close(t, e);
  }, variant: mac);
}
