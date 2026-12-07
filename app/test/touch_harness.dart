// 터치 편집 테스트 도우미: 메모리 파일을 열고 노드를 손가락으로 누른다. 실제 사용자 파일 없음.
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/mindmap_core.dart' hide Clip, Path, Range, titleLines;
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/map/map_view.dart';

import 'app_harness.dart';

const touchFixture = '# 메모\n\n- 하나\n- 둘\n  - 셋\n- 넷\n';
const tablet = Size(1024, 768);
const phone = Size(390, 844);

Future<AppEnv> openTouch(WidgetTester t, {Size size = tablet, bool touch = true, String text = touchFixture, bool? hint}) async {
  final fa = FakeAccess()..set('memo.md', utf(text));
  final e = await pumpApp(t, fa: fa, size: size, touch: touch, hint: hint);
  fa.queue.add('memo.md');
  await e.c.flow.open();
  await t.pumpAndSettle();
  expect(e.c.fileName, 'memo.md');
  return e;
}

String idOf(AppEnv e, String title) {
  final s = e.c.s!;
  String? hit;
  void walk(MNode n) {
    if (hit == null && n.title == title) hit = s.idOf(n);
    n.children.forEach(walk);
  }

  walk(s.tree);
  return hit!;
}

Offset nodeAt(WidgetTester t, AppEnv e, String title) => t.getTopLeft(find.byType(MapView)) + e.c.view.screenRectOf(idOf(e, title))!.center;

var _clock = Duration.zero;

/// 노드를 손가락으로 탭(선택). 사건 시각을 1초씩 늘려 두 번 탭으로 보지 않게(테스트 포인터 시각은 기본 0)
Future<void> tapNode(WidgetTester t, AppEnv e, String title) async {
  _clock += const Duration(seconds: 1);
  final g = await t.createGesture(kind: PointerDeviceKind.touch);
  await g.down(nodeAt(t, e, title), timeStamp: _clock);
  await g.up(timeStamp: _clock + const Duration(milliseconds: 10));
  await t.pumpAndSettle();
}

/// 노드를 길게 누름 → 메뉴
Future<void> longPressNode(WidgetTester t, AppEnv e, String title) async {
  await t.longPressAt(nodeAt(t, e, title));
  await t.pumpAndSettle();
}

Future<void> tapKey(WidgetTester t, String key) async {
  await t.tap(find.byKey(ValueKey(key)));
  await t.pumpAndSettle();
}

/// 상단 바 「아웃라인」(휴대폰 상단 바는 가로로 밀어 보이게 한 뒤)
Future<void> openOutline(WidgetTester t) async {
  final button = find.byKey(const ValueKey('btn-outline'));
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await t.pumpAndSettle();
}

/// 지금 입력 연결의 화면 키보드 종류·리턴 동작
String? inputType(WidgetTester t) => (t.testTextInput.setClientArgs?['inputType'] as Map?)?['name'] as String?;
String? inputAction(WidgetTester t) => t.testTextInput.setClientArgs?['inputAction'] as String?;
