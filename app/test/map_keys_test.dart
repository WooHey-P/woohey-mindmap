// 맵 키·마우스 흐름. 원문은 세션 텍스트로 확인한다. 실제 사용자 .md는 쓰지 않는다.
// TestHost는 앱 조정자의 맵 부분(sync·focusMap·canArm)을 줄인 것이다.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/mindmap_core.dart' hide Clip, Path, Range, titleLines;
import 'package:woohey_mindmap/file/assets.dart' show ImageInput;
import 'package:woohey_mindmap/input/router.dart';
import 'package:woohey_mindmap/map/edit_session.dart';
import 'package:woohey_mindmap/map/map_stage.dart';
import 'package:woohey_mindmap/map/map_view.dart';
import 'package:woohey_mindmap/map/layout.dart' show MapStructure;
import 'package:woohey_mindmap/map/motion.dart';
import 'package:woohey_mindmap/map/title_render.dart';
import 'package:woohey_mindmap/input/keymap.dart';
import 'package:woohey_mindmap/ui/help_table.dart';

const sample = '''# 여름 휴가 계획

- 장소 후보
  - 제주
  - 강릉
  - 교토 `KIX`

    벚꽃 시즌은 피하기. 숙소는
    교토역 근처가 이동이 편함.

- 예산
  - 항공 **40만**
  - 숙소 1박 15만 이하
- 할 일
  - [x] 연차 신청
  - [ ] 여권 만료일 확인
''';

class FakeClipboard implements MapClipboard {
  ImageInput? image;
  @override
  Future<ImageInput?> readImage() async => image;
  String? text;

  /// 있으면 응답을 이것이 끝날 때까지 미룬다(비동기 클립보드 경합). 오류로 끝내면 읽기·쓰기 실패
  Completer<void>? gate;
  @override
  Future<String?> read() async {
    await gate?.future;
    return text;
  }

  @override
  Future<void> write(String t) async {
    await gate?.future;
    text = t;
  }
}

class TestHost implements EditHost, RouterHost {
  late DocSession s;
  @override
  final view = MapController();
  @override
  late final EditSession edit = EditSession(this);
  late final InputRouter router;
  final clip = FakeClipboard();
  final toasts = <String>[];
  final marks = <String>[];
  final topBar = <TopBarEdge>[];
  final links = <String>[];
  int helps = 0, notes = 0;
  bool busyFlag = false;
  bool modalFlag = false;

  TestHost(String md, {String name = '여름 휴가 계획', bool apple = true, bool browserPaste = false}) {
    s = openSession(Uint8List.fromList(utf8.encode(md)), name: name);
    router = InputRouter(this, apple: apple, clipboard: clip, browserPaste: browserPaste);
    s.subscribe((_) => sync(true, true));
    view.init(s);
  }

  String get lastToast => toasts.isEmpty ? '' : toasts.last;

  // ---------- EditHost ----------
  @override
  DocSession session() => s;
  @override
  void render(bool scroll, [bool reproject = true]) => sync(scroll, reproject);
  @override
  void toast(String msg) => toasts.add(msg);
  @override
  void stateChanged() {}
  @override
  bool canArm() => !s.selectedNode.virtual || (s.untitled && s.text.trim().isEmpty);

  // ---------- RouterHost ----------
  @override
  bool pickKey(KeyEvent e) => false;
  @override
  void floatMoved(String id, Offset at) {}
  @override
  void freeMove(Map<String, Offset> offs) {}
  @override
  bool freeNudge(NavKey k) => false;
  @override
  void tidy() {}
  @override
  bool floatAllowed() => true;
  @override
  void touchMenu() {}
  @override
  void linkChooser(List<(String, String)> links) {}

  /// sync: (투영) → 선택 표시(포커스가 맵 밖이거나 pending이면 연동 표시) → 입력 대상 고르기
  @override
  void sync(bool scroll, [bool reproject = false]) {
    if (reproject) view.render(edit.pending);
    final pendingMode = edit.mode == EditMode.pending;
    view.showSelection(scroll && !pendingMode, linked: pendingMode || !router.mapFocus.hasFocus);
    if (pendingMode && scroll) view.scrollIntoView(pendingId);
    final f = FocusManager.instance.primaryFocus;
    if (!edit.editing && (f == edit.focusNode || f == router.mapFocus)) {
      if (canArm() && f != edit.focusNode) {
        edit.arm(true);
      } else if (!canArm() && f == edit.focusNode) {
        router.mapFocus.requestFocus();
      }
    }
  }

  /// focusMap
  @override
  void focusMap() {
    if (edit.editing) return edit.focus();
    if (canArm()) {
      edit.arm(true);
    } else {
      router.mapFocus.requestFocus();
    }
  }

  @override
  void toTopBar(TopBarEdge which) => topBar.add(which);
  @override
  void toggleLayout() {
    view.setStructure(view.structure.next, edit.pending);
    sync(true);
  }

  @override
  void help() => helps++;
  int decorates = 0;
  @override
  void decorate() => decorates++;
  @override
  void toggleGantt() {}
  @override
  void foldMulti() {}
  final keyCalls = <String>[];
  @override
  void toggleBoundary() => keyCalls.add('boundary');
  @override
  void editSummary() {}
  @override
  void editSummaryAt(String decoId) {}
  @override
  Future<void> relationMenu(String id, Offset global) async {}
  @override
  void relationKey() => keyCalls.add('relation');
  final floatsAt = <Offset>[];
  @override
  void floatAt(Offset local) => floatsAt.add(local);
  @override
  bool decoRelease() => true;
  @override
  bool isFloatRoot(String id) => false;
  @override
  void toggleCheck([String? id]) => keyCalls.add('check:$id');
  @override
  void contextMenu(MapPointer p, Offset global) => keyCalls.add('ctx:${p.nodeId}');
  @override
  bool relationPick(String id) => false;
  @override
  bool dragAllowed(String id) => false;
  @override
  void dropNode(String id, DropAt at) {}
  @override
  void detachNode(String id, Offset at) {}
  @override
  void selectMap() {}
  @override
  bool get mapSelected => false;
  @override
  void reselect() {}
  @override
  int get multiCount => 0;
  @override
  bool get multiActive => false;
  @override
  Set<String> get multiIds => const {};
  @override
  bool inMulti(String id) => false;
  @override
  void clearMulti() {}
  @override
  void deleteMulti() {}
  @override
  void selectScope(PickScope k) {}
  @override
  void editRelation(String id) {}
  @override
  void keyTip(String what, String key) {}
  @override
  void relationBend(String id, Offset bend) {}
  @override
  bool relationAllowed() => false;
  @override
  String? get relationSelected => null;
  @override
  void selectRelation(String? id) {}
  @override
  void deleteRelation(String id) {}
  @override
  bool marqueeAllowed() => false;
  @override
  void toggleMulti(String id) {}
  @override
  void marquee(Set<String> ids, {required bool add, required bool done}) {}
  final images = <ImageInput>[];
  @override
  void insertImage(ImageInput image) => images.add(image);
  @override
  void mark(String label) => marks.add(label);
  @override
  void toOutline() {}
  @override
  void openNote() => notes++;
  @override
  void toggleOutline() {}
  @override
  bool inPanel() => false;
  @override
  bool busy() => busyFlag;
  @override
  void flush() {}
  @override
  void save() {}
  @override
  void saveAs() {}
  @override
  void openFile() {}
  @override
  bool modalOpen() => modalFlag;
  @override
  void openLink(String url) => links.add(url);

  /// 새 문서로
  void load(String md, String name) {
    s = openSession(Uint8List.fromList(utf8.encode(md)), name: name);
    s.subscribe((_) => sync(true, true));
    view.reset(s);
    sync(true);
    focusMap();
  }

  // ---------- 확인 도우미 ----------
  String get text => s.text;
  String get selTitle => s.selectedNode.title;
  int get rev => s.rev;
  int get nodeCount => count(s.tree);
  String idOf(String title) {
    String? hit;
    void walk(MNode n) {
      if (hit == null && n.title == title) hit = s.idOf(n);
      n.children.forEach(walk);
    }

    walk(s.tree);
    return hit!;
  }
}

Future<TestHost> pumpMap(WidgetTester t, {String md = sample, String name = '여름 휴가 계획', bool apple = true, bool browserPaste = false}) async {
  final h = TestHost(md, name: name, apple: apple, browserPaste: browserPaste);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Focus(
        onKeyEvent: (_, e) => h.router.onGlobalKey(e),
        child: MapStage(view: h.view, edit: h.edit, router: h.router),
      ),
    ),
  ));
  h.sync(true);
  h.focusMap();
  await t.pump();
  return h;
}

var _clock = const Duration(seconds: 10);

/// 노드 클릭(타임스탬프를 1초씩 띄워 더블클릭으로 보지 않게)
Future<void> clickAt(WidgetTester t, Offset pos, {bool double = false}) async {
  for (var i = 0; i < (double ? 2 : 1); i++) {
    _clock += double && i == 1 ? const Duration(milliseconds: 100) : const Duration(seconds: 1);
    final g = await t.createGesture(kind: PointerDeviceKind.mouse);
    await g.down(pos, timeStamp: _clock);
    await g.up(timeStamp: _clock + const Duration(milliseconds: 10));
    await t.pump();
  }
}

/// 노드의 화면에 보이는 부분 가운데(일부가 화면 밖이어도 클릭할 수 있게)
Offset nodeCenter(WidgetTester t, TestHost h, String id) =>
    t.getTopLeft(find.byType(MapView)) + h.view.screenRectOf(id)!.intersect(Offset.zero & t.getSize(find.byType(MapView))).center;

Future<void> select(WidgetTester t, TestHost h, String title, {bool shift = false}) async {
  // 화면 밖이면 먼저 보이게(Playwright click처럼)
  final id = h.idOf(title);
  if (!(Offset.zero & t.getSize(find.byType(MapView))).contains(h.view.screenRectOf(id)!.center)) {
    h.view.scrollIntoView(id);
    await t.pump();
  }
  if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await clickAt(t, nodeCenter(t, h, h.idOf(title)));
  if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
}

Future<void> press(WidgetTester t, LogicalKeyboardKey k, {bool meta = false, bool ctrl = false, bool shift = false, bool alt = false}) async {
  final mods = [
    if (meta) LogicalKeyboardKey.metaLeft,
    if (ctrl) LogicalKeyboardKey.controlLeft,
    if (shift) LogicalKeyboardKey.shiftLeft,
    if (alt) LogicalKeyboardKey.altLeft,
  ];
  for (final m in mods) {
    await t.sendKeyDownEvent(m);
  }
  await t.sendKeyEvent(k);
  for (final m in mods.reversed) {
    await t.sendKeyUpEvent(m);
  }
  await t.pump();
}

/// 입력란 글자 전체를 바꾼다(키보드 입력 대신 — 테스트엔 플랫폼 입력기가 없다)
Future<void> type(WidgetTester t, String text) async {
  t.testTextInput.updateEditingValue(TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length)));
  await t.pump();
}

String squash(String s) => s.replaceAll(RegExp(r'\n{2,}'), '\n');

void main() {
  testWidgets('움직임: 새 노드는 부모에서 자라 나오고, 삭제한 노드는 줄어들며 사라지고, 확대는 미끄러지며, 끝나면 새 배치 그대로', (t) async {
    mapMotion = true;
    addTearDown(() => mapMotion = false);
    final h = await pumpMap(t);
    await select(t, h, '제주');
    await t.pump(motionMove);
    final parent = h.view.rectOf(h.s.selection)!;
    await press(t, LogicalKeyboardKey.tab);
    expect(h.view.moving, true);
    final target = h.view.rectOf(pendingId)!;
    expect(h.view.shownRectOf(pendingId)!.center, parent.center); // 첫 장면은 부모 가운데
    expect(h.view.has(pendingId), true); // 탐색·편집은 도착할 자리로
    await t.pump(motionMove ~/ 2);
    final mid = h.view.shownRectOf(pendingId)!.center;
    expect(mid, isNot(parent.center));
    expect(mid, isNot(target.center));
    await t.pump(motionMove);
    expect(h.view.moving, false);
    expect(h.view.shownRectOf(pendingId), target);
    await type(t, '한라산');
    await press(t, LogicalKeyboardKey.enter);
    await t.pump(motionMove);
    final id = h.s.selection;
    await press(t, LogicalKeyboardKey.delete);
    expect(h.view.has(id), false);
    expect(h.view.shownRectOf(id), isNotNull); // 사라지는 중에도 그린다
    await t.pump(motionMove ~/ 2);
    expect(h.view.shownRectOf(id), isNotNull);
    await t.pump(motionMove);
    expect(h.view.shownRectOf(id), isNull);
    expect(h.text, sample);
    final s0 = h.view.scale;
    h.view.zoom(-0.3);
    expect(h.view.scale, s0); // 바로 바뀌지 않고
    await t.pump(); // 시계는 첫 프레임부터
    await t.pump(motionMove ~/ 2);
    expect(h.view.scale, inExclusiveRange(s0 - 0.3, s0));
    await t.pump(motionMove);
    expect(h.view.scale, closeTo(s0 - 0.3, 1e-9));
    expect(h.view.moving, false);
  });

  testWidgets('움직임: 하위가 많은 가지를 접고 펴도 흐려지는 노드는 층 하나에 모인다(노드마다 Opacity 층이면 웹에서 느려진다), 크기는 그대로', (t) async {
    mapMotion = true;
    addTearDown(() => mapMotion = false);
    final h = await pumpMap(t, md: '# 큰 맵\n\n- 큰 가지\n${[for (var i = 1; i <= 30; i++) '  - 항목 $i\n'].join()}- 다른 가지\n', name: '큰 맵');
    await select(t, h, '큰 가지');
    await t.pump(motionMove);
    int layers() => t.widgetList<Opacity>(find.byType(Opacity)).where((o) => o.opacity > 0 && o.opacity < 1).length;
    for (final step in ['접기', '펼치기']) {
      await press(t, LogicalKeyboardKey.period, alt: true);
      await t.pump();
      await t.pump(motionMove ~/ 2);
      expect(h.view.moving, true, reason: step);
      final item = h.idOf('항목 1');
      expect(h.view.motionOf(item).a, inExclusiveRange(0, 1), reason: step);
      expect(h.view.motionOf(item).s, 1, reason: '$step: 30개는 크기를 바꾸지 않는다');
      expect(layers(), lessThanOrEqualTo(2), reason: step);
      await t.pump(motionMove);
    }
  });

  testWidgets('움직임: 구조를 바꾸면 선은 옛 모양(왼쪽 가지)에서 넘어간다 — 같은 프레임에 두 번 다시 배치해도', (t) async {
    mapMotion = true;
    addTearDown(() => mapMotion = false);
    final h = await pumpMap(t);
    h.view.setStructure(MapStructure.radial, null);
    await t.pump();
    await t.pump(motionMove);
    final left = [for (final p in h.view.layout!.nodes.values) if (p.left) p.id];
    expect(left, isNotEmpty);
    h.view.setStructure(MapStructure.right, null);
    h.view.render(null); // 앱(.whmind)은 명령 반영 + 가운데 맞추기로 두 번 다시 배치한다
    for (final id in left) {
      expect(h.view.oldEdges!.nodes[id]!.left, isTrue, reason: id);
      expect(h.view.layout!.nodes[id]!.left, isFalse);
    }
    await t.pump();
    await t.pump(motionMove);
    expect(h.view.oldEdges, isNull);
  });

  testWidgets('움직임: 시스템 「동작 줄이기」면 바로 새 자리', (t) async {
    mapMotion = true;
    addTearDown(() => mapMotion = false);
    t.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final h = await pumpMap(t);
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.tab);
    expect(h.view.moving, false);
    expect(h.view.shownRectOf(pendingId), h.view.rectOf(pendingId));
  });

  testWidgets('Tab → 자식 입력 → Enter 확정, ⌘Z 한 번에 사라짐, ⇧⌘Z 다시', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '제주');
    expect(h.edit.focusNode.hasFocus, true);
    await press(t, LogicalKeyboardKey.tab);
    expect(h.edit.mode, EditMode.pending);
    expect(h.view.has(pendingId), true);
    expect(h.text, sample); // pending은 원문을 바꾸지 않는다
    await type(t, '한라산');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.edit.mode, EditMode.armed);
    expect(h.selTitle, '한라산');
    expect(h.text, contains('  - 제주\n    - 한라산\n'));
    expect(h.view.has(pendingId), false);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    expect(h.selTitle, '제주');
    await press(t, LogicalKeyboardKey.keyZ, meta: true, shift: true);
    expect(h.text, contains('    - 한라산\n'));
  });

  testWidgets('Enter 아래 형제, ⇧Enter 위 형제, 루트에서 Enter는 자식', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '강릉');
    await press(t, LogicalKeyboardKey.enter);
    await type(t, '속초');
    await press(t, LogicalKeyboardKey.enter);
    await press(t, LogicalKeyboardKey.enter, shift: true);
    await type(t, '양양');
    await press(t, LogicalKeyboardKey.enter);
    expect(squash(h.text), contains('  - 강릉\n  - 양양\n  - 속초\n'));
    await select(t, h, '여름 휴가 계획');
    await press(t, LogicalKeyboardKey.enter);
    await type(t, '준비물');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, matches(RegExp(r'- 할 일\n[\s\S]*\n- 준비물\n$')));
  });

  testWidgets('Space = 끝 커서 편집, 글자 = 새로 쓰기, Esc 원복, F2도 이어 쓰기', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.space);
    expect(h.edit.mode, EditMode.append);
    expect(h.edit.controller.text, '제주');
    await type(t, '제주도');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.selTitle, '제주도');
    await type(t, 'Jeju');
    expect(h.edit.mode, EditMode.replace);
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, contains('  - Jeju\n'));
    await type(t, 'xyz');
    await press(t, LogicalKeyboardKey.escape);
    expect(h.selTitle, 'Jeju');
    expect(h.edit.mode, EditMode.armed);
    await press(t, LogicalKeyboardKey.f2);
    expect(h.edit.mode, EditMode.append);
    // 그대로 확정하면 무변경(이력 없음)
    final rev = h.rev;
    await press(t, LogicalKeyboardKey.enter);
    expect(h.rev, rev);
  });

  testWidgets('Esc: 빈 새 노드는 만들지 않고 직전 선택으로, 빈 제목 Enter도 같음', (t) async {
    final h = await pumpMap(t);
    final n = h.nodeCount;
    await select(t, h, '예산');
    await press(t, LogicalKeyboardKey.tab);
    await press(t, LogicalKeyboardKey.escape);
    expect(h.nodeCount, n);
    expect(h.selTitle, '예산');
    expect(h.view.has(pendingId), false);
    await press(t, LogicalKeyboardKey.enter);
    await press(t, LogicalKeyboardKey.enter);
    expect(h.nodeCount, n);
    expect(h.text, sample);
    expect(h.edit.mode, EditMode.armed);
  });

  testWidgets('Delete: 하위·메모째 삭제 → 다음 형제, ⌘Z 복원 / 루트는 삭제 안 함 / 길게 눌러도 1회', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '장소 후보');
    await press(t, LogicalKeyboardKey.delete);
    expect(h.text, isNot(contains('교토')));
    expect(h.selTitle, '예산');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    await select(t, h, '여름 휴가 계획');
    await press(t, LogicalKeyboardKey.backspace);
    expect(h.text, sample);
    expect(h.lastToast, '루트는 삭제할 수 없습니다.');
    await select(t, h, '제주');
    await t.sendKeyDownEvent(LogicalKeyboardKey.delete);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.delete);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.delete);
    await t.sendKeyUpEvent(LogicalKeyboardKey.delete);
    await t.pump();
    expect(h.rev, 3); // 삭제·실행 취소(되돌림 rev)·삭제 1회
    expect(h.text, isNot(contains('제주')));
    expect(h.text, contains('강릉'));
  });

  testWidgets('⌥방향: 순서·들여쓰기·내어쓰기, 방향키 탐색', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '강릉');
    await press(t, LogicalKeyboardKey.arrowUp, alt: true);
    expect(squash(h.text), contains('  - 강릉\n  - 제주\n'));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    await press(t, LogicalKeyboardKey.arrowRight, alt: true); // 위 형제(제주) 안으로
    expect(h.text, contains('  - 제주\n    - 강릉\n'));
    await press(t, LogicalKeyboardKey.arrowLeft, alt: true); // 부모(제주)의 다음 형제로
    expect(squash(h.text), contains('  - 제주\n  - 강릉\n  - 교토'));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    expect(h.selTitle, '강릉');
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(h.selTitle, '교토 `KIX`');
    await press(t, LogicalKeyboardKey.arrowLeft);
    expect(h.selTitle, '장소 후보');
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(h.selTitle, '제주');
    await press(t, LogicalKeyboardKey.arrowLeft);
    await press(t, LogicalKeyboardKey.arrowLeft);
    expect(h.selTitle, '여름 휴가 계획');
  });

  testWidgets('편집 중 ⇧Enter는 입력란 몫(줄바꿈) → 여러 줄 제목 확정 `- 첫줄\\` + `  둘째줄`, 맵에 여러 줄', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '제주');
    await type(t, '첫줄');
    await press(t, LogicalKeyboardKey.enter, shift: true);
    expect(h.edit.mode, EditMode.replace); // 확정하지 않는다
    await type(t, '첫줄\n둘째줄');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, contains('  - 첫줄\\\n    둘째줄\n'));
    expect(h.selTitle, '첫줄\n둘째줄');
    final two = h.view.rectOf(h.s.selection)!;
    final one = h.view.rectOf(h.idOf('강릉'))!;
    expect(two.height, greaterThan(one.height * 1.5)); // 두 줄로 보인다
    await press(t, LogicalKeyboardKey.space);
    expect(h.edit.controller.text, '첫줄\n둘째줄');
    await press(t, LogicalKeyboardKey.escape);
    await select(t, h, '강릉');
    await type(t, '가\n\n나\n');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.selTitle, '가\n\n나'); // 안쪽 빈 줄은 보존·맨 끝 빈 줄은 버림
  });

  testWidgets('범위: ⇧↓ 두 번 → Delete 한 번에, ⌘Z 1회 / ⇧클릭은 같은 부모만 / 범위 ⌥↓', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    expect(h.s.rangeNodes()!.length, 3);
    await press(t, LogicalKeyboardKey.arrowDown, shift: true); // 형제 끝: 그대로
    expect(h.s.rangeNodes()!.length, 3);
    await press(t, LogicalKeyboardKey.delete);
    expect(h.text, isNot(matches(RegExp('제주|강릉|교토'))));
    expect(squash(h.text), contains('- 장소 후보\n- 예산'));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    await select(t, h, '항공 **40만**');
    await select(t, h, '숙소 1박 15만 이하', shift: true);
    expect(h.s.rangeNodes()!.length, 2);
    await select(t, h, '제주', shift: true);
    expect(h.s.range, isNull);
    expect(h.selTitle, '제주');
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    await press(t, LogicalKeyboardKey.arrowDown, alt: true);
    expect(h.text, contains('  - 교토 `KIX`\n\n    벚꽃'));
    expect(h.s.rangeNodes()!.length, 2);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    // Esc는 범위부터 해제, 다음 Esc는 상단 바로
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    await press(t, LogicalKeyboardKey.escape);
    expect(h.s.range, isNull);
    expect(h.topBar, isEmpty);
    await press(t, LogicalKeyboardKey.escape);
    expect(h.topBar, [TopBarEdge.first]);
    await press(t, LogicalKeyboardKey.tab, shift: true);
    expect(h.topBar, [TopBarEdge.first, TopBarEdge.last]);
  });

  testWidgets('⌘C·⌘V·⌘X(맵 선택 상태): 하위 트리 원문, 마지막 자식으로, 각각 ⌘Z 한 번 / 범위 복사', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '예산');
    await press(t, LogicalKeyboardKey.keyC, meta: true);
    expect(h.clip.text, '- 예산\n  - 항공 **40만**\n  - 숙소 1박 15만 이하\n');
    await select(t, h, '할 일');
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    expect(h.text, matches(RegExp(r'여권 만료일 확인\n {2}- 예산\n {4}- 항공 \*\*40만\*\*\n {4}- 숙소 1박 15만 이하\n$')));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    await select(t, h, '예산');
    await press(t, LogicalKeyboardKey.keyX, meta: true);
    expect(h.text, isNot(contains('예산')));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    await press(t, LogicalKeyboardKey.keyC, meta: true);
    expect(h.clip.text, '- 제주\n- 강릉\n');
    // 편집 중 ⌘C·⌘V는 입력란 몫(원문·클립보드 명령 없음)
    await press(t, LogicalKeyboardKey.escape);
    await press(t, LogicalKeyboardKey.space);
    final r = h.rev;
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    expect(h.rev, r);
    expect(h.edit.mode, EditMode.append);
  });

  testWidgets('비동기 클립보드: 응답 전에 문서·선택·입력 상태가 바뀌면 잘라내기 삭제·붙여넣기를 하지 않는다, 쓰기 실패면 알림만', (t) async {
    final h = await pumpMap(t);
    // 잘라내기 → 응답 전에 제목 변경 확정: 클립보드에 없는 새 제목을 지우지 않는다
    await select(t, h, '제주');
    h.clip.gate = Completer();
    await press(t, LogicalKeyboardKey.keyX, meta: true);
    await press(t, LogicalKeyboardKey.space);
    await type(t, '제주도');
    await press(t, LogicalKeyboardKey.enter);
    h.clip.gate!.complete();
    await t.pumpAndSettle();
    expect(h.clip.text, '- 제주\n');
    expect(h.text, sample.replaceFirst('  - 제주\n', '  - 제주도\n'));
    expect(h.toasts, isEmpty);
    // 쓰기 실패: 지우지 않고 알림
    h.clip.gate = Completer();
    await press(t, LogicalKeyboardKey.keyX, meta: true);
    h.clip.gate!.completeError(StateError('denied'));
    await t.pumpAndSettle();
    expect(h.text, contains('  - 제주도\n'));
    expect(h.lastToast, '이 노드를 복사하지 못했습니다.');
    // 붙여넣기 → 응답 전에 한글 조합 시작·다른 노드 선택·잠금(busy): 붙이지 않는다
    h.clip
      ..gate = null
      ..text = '- 새것\n';
    final before = h.text;
    for (final change in <Future<void> Function()>[
      () async {
        t.testTextInput.updateEditingValue(const TextEditingValue(text: 'ㄱ', composing: TextRange(start: 0, end: 1)));
        await t.pump();
      },
      () => select(t, h, '강릉'),
      () async => h.busyFlag = true,
    ]) {
      await select(t, h, '예산');
      h.clip.gate = Completer();
      await press(t, LogicalKeyboardKey.keyV, meta: true);
      await change();
      h.clip.gate!.complete();
      await t.pumpAndSettle();
      expect(h.text, before);
      h.busyFlag = false;
      await type(t, ''); // 조합 끝
      if (h.edit.editing) await press(t, LogicalKeyboardKey.escape);
    }
    // 그대로면 붙인다
    await select(t, h, '예산');
    h.clip.gate = Completer();
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    h.clip.gate!.complete();
    await t.pumpAndSettle();
    expect(h.text, contains('  - 숙소 1박 15만 이하\n  - 새것\n'));
  });

  testWidgets('탭 계층과 보통 여러 줄을 한 번에 붙이고(⌘Z 1회) 금지된 조각은 알림으로 거절한다', (t) async {
    final h = await pumpMap(t, md: '# R\n\n- 기준\n');
    await select(t, h, '기준');
    h.clip.text = '첫째\n\t자식\n둘째\n\n셋째';
    await press(t, LogicalKeyboardKey.keyV, meta: true);
    expect(h.text, '# R\n\n- 기준\n  - 첫째\n    - 자식\n  - 둘째\n  - 셋째\n');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    final original = h.text;
    expect(original, '# R\n\n- 기준\n');
    for (final (clip, message) in [
      ('---\na: 1\n---\n# H\n', 'frontmatter'),
      ('- [x][r]\n\n  [r]: https://a.com\n', '링크 참조 정의'),
    ]) {
      h.clip.text = clip;
      await press(t, LogicalKeyboardKey.keyV, meta: true);
      expect(h.lastToast, contains(message));
      expect(h.text, original);
    }
  });

  testWidgets('⌘Enter 부모 삽입: Enter 확정·선택은 새 부모·⌘Z 1회 / Esc·빈 Enter는 그대로 / 범위 + Tab / 루트는 알림', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '강릉');
    await press(t, LogicalKeyboardKey.enter, meta: true);
    expect(h.edit.mode, EditMode.pending);
    expect(h.notes, 0); // 메모를 열지 않는다
    expect(h.text, sample);
    // 투영: 대상이 임시 노드의 자식으로
    expect(h.view.layout!.nodes[h.idOf('강릉')]!.parent, pendingId);
    await type(t, '동해안');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, sample.replaceFirst('  - 강릉\n', '  - 동해안\n    - 강릉\n'));
    expect(h.selTitle, '동해안');
    expect(h.rev, 1);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    expect(h.selTitle, '강릉');
    await press(t, LogicalKeyboardKey.enter, meta: true);
    await type(t, 'x');
    await press(t, LogicalKeyboardKey.escape);
    expect(h.text, sample);
    expect(h.selTitle, '강릉');
    expect(h.view.has(pendingId), false);
    await press(t, LogicalKeyboardKey.enter, meta: true);
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, sample);
    expect(h.selTitle, '강릉');
    // 범위 → Esc면 범위 그대로, Tab 확정이면 새 부모의 자식 입력
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    final range = h.s.range;
    await press(t, LogicalKeyboardKey.enter, meta: true);
    await press(t, LogicalKeyboardKey.escape);
    expect(h.s.range, range);
    await press(t, LogicalKeyboardKey.enter, meta: true);
    await type(t, '국내');
    await press(t, LogicalKeyboardKey.tab);
    expect(h.text, sample.replaceFirst('  - 제주\n  - 강릉\n', '  - 국내\n    - 제주\n    - 강릉\n'));
    expect(h.edit.mode, EditMode.pending);
    await press(t, LogicalKeyboardKey.escape);
    expect(h.selTitle, '국내');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    expect(h.s.range, range); // 범위 부모 삽입을 되돌리면 범위도
    await select(t, h, '여름 휴가 계획');
    await press(t, LogicalKeyboardKey.enter, meta: true);
    expect(h.edit.mode, EditMode.armed);
    expect(h.lastToast, '루트 위에는 부모를 넣을 수 없습니다.');
    // ⌥Enter는 메모
    await select(t, h, '예산');
    await press(t, LogicalKeyboardKey.enter, alt: true);
    expect(h.notes, 1);
  });

  testWidgets('접기 ⌥.: 원문 불변·배지 +3·방향키는 숨은 노드로 가지 않음·레이아웃 전환 뒤 유지 / 접힌 노드 Tab 취소면 다시 접힘', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '장소 후보');
    final jeju = h.idOf('제주');
    await press(t, LogicalKeyboardKey.period, alt: true);
    expect(h.view.has(jeju), false);
    expect(h.view.viewOf(h.s.selection)!.fold, 3);
    expect(find.text('+3', findRichText: true), findsWidgets);
    expect(h.text, sample);
    await press(t, LogicalKeyboardKey.keyZ, meta: true); // 접힘은 이력 밖
    expect(h.view.has(jeju), false);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(h.selTitle, '장소 후보');
    for (var i = 0; i < 4; i++) {
      await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true); // 왼쪽 → 방사형 → 아래 → 위
      expect(h.view.has(jeju), false);
    }
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true); // 오른쪽 트리로 돌아옴
    await press(t, LogicalKeyboardKey.tab);
    expect(h.view.has(jeju), true);
    await press(t, LogicalKeyboardKey.escape);
    expect(h.view.has(jeju), false);
    // 확장 버튼 클릭으로 펼치기
    final p = h.view.layout!.nodes[h.s.selection]!;
    final ex = Rect.fromLTWH(p.rect.right - 8, p.rect.center.dy - 9, 18, 18).center * h.view.scale + h.view.pan;
    await clickAt(t, t.getTopLeft(find.byType(MapView)) + ex);
    expect(h.view.has(jeju), true);
    expect(h.text, sample);
    // 선택 노드의 조상을 접으면 선택은 접힌 노드로
    await select(t, h, '강릉');
    final p2 = h.view.layout!.nodes[h.idOf('장소 후보')]!;
    final ex2 = Rect.fromLTWH(p2.rect.right - 8, p2.rect.center.dy - 9, 18, 18).center * h.view.scale + h.view.pan;
    await clickAt(t, t.getTopLeft(find.byType(MapView)) + ex2);
    expect(h.selTitle, '장소 후보');
  });

  testWidgets('레이아웃 전환(⇧⌘L): 같은 노드 선택·화면 안·원문 불변, 양쪽에서 명령해도 쪽 유지, 이력 밖', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '강릉');
    final id = h.s.selection;
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true); // 왼쪽 트리
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true); // 양쪽 방사형
    expect(h.view.side, true);
    expect(h.view.layout!.nodes.values.any((p) => p.left), true);
    expect(h.s.selection, id);
    final size = t.getSize(find.byType(MapView));
    expect((Offset.zero & size).contains(h.view.screenRectOf(id)!.center), true);
    expect(h.text, sample);
    final left = h.view.isLeft(h.idOf('장소 후보'));
    await press(t, LogicalKeyboardKey.enter);
    await type(t, '속초');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.selTitle, '속초');
    expect(h.view.isLeft(h.idOf('장소 후보')), left);
    await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true);
    expect(h.view.side, false);
    expect(h.selTitle, '속초');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    expect(h.selTitle, '강릉');
    // 왼쪽 가지에서 ⌥→ = 내어쓰기(조직도 → 위로 → 오른쪽 → 왼쪽 → 양쪽 방사형)
    for (var i = 0; i < 4; i++) {
      await press(t, LogicalKeyboardKey.keyL, meta: true, shift: true);
    }
    await select(t, h, '제주');
    expect(h.view.isLeft(h.s.selection), true);
    await press(t, LogicalKeyboardKey.arrowRight, alt: true);
    expect(h.text, matches(RegExp(r'\n- 제주\n')));
  });

  testWidgets('줌·맞춤(⌘=·⌘-·⌘0): 배율, 맵 전체가 보임, 원문 불변 / 확대 상태 방향키 → 배율 유지한 채 보이게', (t) async {
    final big = StringBuffer('# 큰 맵\n');
    for (var i = 1; i <= 12; i++) {
      big.write('\n## 가지 $i\n\n');
      for (var j = 1; j <= 6; j++) {
        big.write('- 항목 $i.$j\n');
      }
    }
    final h = await pumpMap(t, md: big.toString(), name: '큰 맵');
    await press(t, LogicalKeyboardKey.equal, meta: true);
    expect(h.view.scale, closeTo(1.1, 1e-9));
    await press(t, LogicalKeyboardKey.minus, meta: true);
    await press(t, LogicalKeyboardKey.minus, meta: true);
    expect(h.view.scale, closeTo(0.9, 1e-9));
    await press(t, LogicalKeyboardKey.digit0, meta: true);
    expect(h.view.scale, lessThan(0.9));
    final size = t.getSize(find.byType(MapView));
    final b = h.view.layout!.bounds;
    final tl = b.topLeft * h.view.scale + h.view.pan, br = b.bottomRight * h.view.scale + h.view.pan;
    expect(tl.dx >= -1 && tl.dy >= -1 && br.dx <= size.width + 1 && br.dy <= size.height + 1, true);
    await press(t, LogicalKeyboardKey.equal, meta: true);
    final s1 = h.view.scale;
    await press(t, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 6; i++) {
      await press(t, LogicalKeyboardKey.arrowDown);
    }
    expect(h.view.scale, s1);
    final r = h.view.screenRectOf(h.s.selection)!;
    expect((Offset.zero & size).contains(r.topLeft) && (Offset.zero & size).contains(r.bottomRight), true);
    expect(h.text, big.toString());
    expect(find.text('큰 맵', findRichText: true), findsWidgets);
  });

  testWidgets('+ 버튼: 자식·아래 형제 입력란, 비운 채 Esc면 안 만듦, 루트는 자식만, 편집 중 숨김', (t) async {
    final sem = t.ensureSemantics();
    final h = await pumpMap(t);
    final n = h.nodeCount;
    expect(find.byKey(const ValueKey('addh-child')), findsOneWidget);
    expect(find.byKey(const ValueKey('addh-sibling')), findsNothing); // 루트
    await select(t, h, '예산');
    expect(find.bySemanticsLabel('자식 추가'), findsOneWidget);
    expect(find.bySemanticsLabel('아래에 형제 추가'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('addh-child')));
    await t.pump();
    expect(h.edit.mode, EditMode.pending);
    expect(find.byKey(const ValueKey('addh-child')), findsNothing);
    await press(t, LogicalKeyboardKey.escape);
    expect(h.nodeCount, n);
    await t.tap(find.byKey(const ValueKey('addh-sibling')));
    await t.pump();
    await type(t, '교통');
    await press(t, LogicalKeyboardKey.enter);
    expect(squash(h.text), matches(RegExp(r'- 숙소 1박 15만 이하\n- 교통\n- 할 일')));
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, sample);
    sem.dispose();
  });

  testWidgets('마우스: 더블클릭 = 끝 커서 편집, 노드 드래그는 아무 일 없음, 빈 곳 드래그 = 화면 이동, 빈 곳 클릭 뒤 armed', (t) async {
    final h = await pumpMap(t);
    await clickAt(t, nodeCenter(t, h, h.idOf('강릉')), double: true);
    expect(h.edit.mode, EditMode.append);
    await type(t, '강릉역');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.selTitle, '강릉역');
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    final pan = h.view.pan;
    await t.dragFrom(nodeCenter(t, h, h.idOf('제주')), const Offset(100, 80));
    await t.pump();
    expect(h.text, sample);
    expect(h.view.pan, pan); // 노드에서 시작한 드래그는 화면도 옮기지 않는다
    final before = h.view.screenRectOf(h.idOf('예산'))!;
    await t.dragFrom(t.getTopLeft(find.byType(MapView)) + const Offset(30, 30), const Offset(100, 60));
    await t.pump();
    final after = h.view.screenRectOf(h.idOf('예산'))!;
    expect((after.left - before.left).round(), 100);
    expect(h.text, sample);
    expect(h.edit.focusNode.hasFocus, true);
    expect(h.edit.mode, EditMode.armed);
  });

  testWidgets('편집 중 다른 노드 클릭 = blur 규칙으로 확정 후 선택 / 거부되면 입력·대상 유지', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '강릉');
    final gang = h.s.selection;
    await type(t, '가');
    await select(t, h, '예산');
    expect(h.text, sample.replaceFirst('  - 강릉\n', '  - 가\n'));
    expect(h.selTitle, '예산');
    // pending 거부(`<div>`는 리스트 첫머리에서 HTML 블록)
    await select(t, h, '가');
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '<div>');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.lastToast, '이 변경을 적용하지 못했습니다. 입력한 제목은 그대로입니다.');
    expect(h.edit.mode, EditMode.pending);
    await clickAt(t, nodeCenter(t, h, h.idOf('예산')), double: true);
    expect(h.edit.mode, EditMode.pending);
    expect(h.edit.controller.text, '<div>');
    expect(h.s.selection, gang);
    await press(t, LogicalKeyboardKey.escape);
    expect(h.view.has(pendingId), false);
    expect(h.s.selection, gang);
  });

  testWidgets('미편집 확정은 NBSP 등 원문 그대로(rev 0), 덧붙인 글자만', (t) async {
    const md = '- A B\n- C  \n';
    final h = await pumpMap(t, md: md, name: 'nbsp');
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(h.selTitle, 'A B');
    await press(t, LogicalKeyboardKey.space);
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, md);
    expect(h.rev, 0);
    await press(t, LogicalKeyboardKey.space);
    await type(t, 'A B!');
    await press(t, LogicalKeyboardKey.enter);
    expect(h.text, '- A B!\n- C  \n');
  });

  testWidgets('가상 루트(파일명)는 제목 입력 불가 → 알림, 포커스는 맵 / → 로 첫 항목 가면 armed', (t) async {
    final h = await pumpMap(t, md: '- 하나\n- 둘\n', name: 'multi');
    expect(h.router.mapFocus.hasPrimaryFocus, true);
    await press(t, LogicalKeyboardKey.keyA);
    expect(h.lastToast, '루트 이름은 파일 이름입니다. 바꾸려면 다른 이름으로 저장하세요.');
    await press(t, LogicalKeyboardKey.space);
    expect(h.edit.mode, EditMode.armed);
    expect(h.text, '- 하나\n- 둘\n');
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(h.selTitle, '하나');
    expect(h.edit.focusNode.hasFocus, true);
  });

  testWidgets('맥이 아니면 Ctrl: Ctrl+Z 실행 취소, Meta+Z는 아무것도', (t) async {
    final h = await pumpMap(t, apple: false);
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.delete);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(h.text, isNot(contains('제주')));
    await press(t, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(h.text, sample);
    await press(t, LogicalKeyboardKey.enter, ctrl: true);
    expect(h.edit.mode, EditMode.pending);
  });

  testWidgets('확정 한 번 = 투영 한 번(중복 다시 그리기 없음), 성능 기록 라벨', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '제주');
    await press(t, LogicalKeyboardKey.tab);
    await type(t, '새');
    final r = h.view.renders;
    await press(t, LogicalKeyboardKey.enter);
    expect(h.view.renders, r + 1);
    expect(h.marks, containsAll(['click', 'add', 'commit']));
  });

  testWidgets('편집 중 ⌘/ = 도움말(확정 안 함), 일시 정지 중 포커스를 잃어도 확정하지 않고 resume에서 이어 씀', (t) async {
    final h = await pumpMap(t);
    await select(t, h, '제주');
    await type(t, '초안');
    await press(t, LogicalKeyboardKey.slash, meta: true);
    expect(h.helps, 1);
    expect(h.edit.mode, EditMode.replace);
    h.edit.pause();
    final other = FocusNode();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          Focus(focusNode: other, child: const SizedBox(width: 10, height: 10)),
          Expanded(child: MapStage(view: h.view, edit: h.edit, router: h.router)),
        ]),
      ),
    ));
    other.requestFocus();
    await t.pump();
    expect(h.edit.mode, EditMode.replace);
    expect(h.text, sample);
    h.edit.resume();
    await t.pump();
    expect(h.edit.focusNode.hasFocus, true);
    expect(h.edit.controller.text, '초안');
    other.dispose();
  });

  test('제목 서식: XSS fixture는 글자로만, 링크는 정의 주소, safeHref는 http·https·mailto만', () {
    final s = openSession(
      Uint8List.fromList(utf8.encode(
        '# 서식과 XSS\n\n- **굵게** _기울임_ `코드` ~~취소~~ [링크](https://a.com)\n- 그림 <img src=x onerror="window.__xss=1"> 끝\n'
        '- [x](javascript:window.__xss=3)\n- ![대체 글자](https://example.invalid/a.png)\n- [글][r] 끝\n- A<br> B\n\n[r]: https://ref.example/\n',
      )),
      name: 'xss',
    );
    final kids = s.tree.children;
    final runs = titleRuns(kids[0]);
    expect(runs.firstWhere((r) => r.text == '굵게').strong, true);
    expect(runs.firstWhere((r) => r.text == '기울임').em, true);
    expect(runs.firstWhere((r) => r.text == '코드').code, true);
    expect(runs.firstWhere((r) => r.text == '취소').strike, true);
    expect(runs.firstWhere((r) => r.text == '링크').href, 'https://a.com');
    expect(titleRuns(kids[1]).map((r) => r.text).join(), '그림 <img src=x onerror="window.__xss=1"> 끝');
    expect(plainTitle(kids[3]), '대체 글자');
    expect(titleRuns(kids[4]).firstWhere((r) => r.text == '글').href, 'https://ref.example/');
    expect(titleRuns(kids[5]).map((r) => r.text).join(), 'A\nB');
    expect(safeHref('javascript:window.__xss=3'), isNull);
    expect(safeHref('https://a.com'), isNotNull);
    expect(safeHref('mailto:a@b.c'), isNotNull);
    expect(safeHref('/relative'), isNull);
  });

  test('titleLinks: 서식이 섞인 한 링크는 하나로, 같은 주소는 한 번, 참조 링크는 정의 주소, 없으면 빈 목록', () {
    final s = openSession(
      Uint8List.fromList(utf8.encode(
        '# 링크\n\n- [**굵은** 글](https://a.com) 과 [다시](https://a.com) [메일](mailto:me@b.c) [참조][r]\n- 없음\n\n[r]: https://ref.example/\n',
      )),
      name: 'links',
    );
    expect(titleLinks(s.tree.children[0]), [('굵은 글', 'https://a.com'), ('메일', 'mailto:me@b.c'), ('참조', 'https://ref.example/')]);
    expect(titleLinks(s.tree.children[1]), isEmpty);
  });

  testWidgets('링크: 클릭은 선택, ⌘클릭은 http(s)만 열고 javascript:는 알림', (t) async {
    final h = await pumpMap(t, md: '# 링크\n\n- 앞 [링크](https://a.com)\n- [x](javascript:alert(1))\n', name: 'links');
    String? linkAt(String id) {
      final r = h.view.screenRectOf(id)!;
      for (var x = r.left; x < r.right; x += 2) {
        final p = h.view.hitTest(Offset(x, r.center.dy), kPrimaryButton);
        if (p.link != null) return p.link;
      }
      return null;
    }

    final a = h.idOf('앞 [링크](https://a.com)');
    final js = h.idOf('[x](javascript:alert(1))');
    expect(linkAt(a), 'https://a.com');
    h.router.onClick(MapPointer(nodeId: a, link: 'https://a.com', buttons: kPrimaryButton, position: Offset.zero));
    expect(h.links, isEmpty); // 일반 클릭은 열지 않음
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    h.router.onClick(MapPointer(nodeId: a, link: linkAt(a), buttons: kPrimaryButton, position: Offset.zero));
    h.router.onClick(MapPointer(nodeId: js, link: linkAt(js), buttons: kPrimaryButton, position: Offset.zero));
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    expect(h.links.single, startsWith('https://a.com'));
    expect(h.lastToast, contains('열 수 없습니다'));
  });

  test('도움말 표: 맥은 기호 그대로, 그 밖은 Ctrl·Alt·Shift', () {
    expect(help.first.$1, '자주 쓰는 키');
    HelpRow row(List<HelpGroup> t, String group, String what) => t.firstWhere((g) => g.$1 == group).$2.firstWhere((r) => r.what == what);
    final mac = helpTable(apple: true), pc = helpTable(apple: false);
    expect(row(mac, '구조 바꾸기', '부모 삽입').keys, '⌘Enter');
    expect(row(pc, '구조 바꾸기', '부모 삽입').keys, 'Ctrl+Enter');
    expect(row(pc, '구조 바꾸기', '순서 위 · 아래').keys, 'Alt+↑ · Alt+↓');
    expect(row(pc, '자주 쓰는 키', '다시 실행').keys, 'Ctrl+Shift+Z');
    expect(row(pc, '마우스 · 터치', '확대 · 축소').keys, '핀치 · Ctrl+휠');
    expect(row(pc, '고르기', '자식 모두 선택').keys, 'Shift+Alt+Ctrl+A');
    expect(row(pc, '꾸미기', '꾸밈 패널').detail, '색·모양·마커·경계·요약·일정 — Esc는 맵으로');
    // 바꿀 수 있는 명령은 모두 표에 한 줄씩
    expect({for (final g in help) for (final r in g.$2) if (r.cmd != null) r.cmd}, Cmd.values.toSet());
  });

  // 휴대폰(전체 화면 아웃라인)은 Esc·F6가 「닫고 맵으로」. 데스크톱·태블릿은 기본 문구
  test('도움말 표: 아웃라인 Esc · F6 — 휴대폰이면 닫고 맵으로', () {
    (String, String) row(List<HelpGroup> table) {
      final r = table.firstWhere((g) => g.$1 == '아웃라인').$2.firstWhere((r) => r.keys == 'Esc · F6');
      return (r.keys, r.what);
    }
    expect(row(helpTable(apple: true)), ('Esc · F6', '맵으로 (패널은 열린 채)'));
    expect(row(helpTable(apple: true, phone: false)), ('Esc · F6', '맵으로 (패널은 열린 채)'));
    expect(row(helpTable(apple: true, phone: true)), ('Esc · F6', '닫고 맵으로'));
  });
}
