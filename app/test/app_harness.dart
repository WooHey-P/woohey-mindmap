// 앱 위젯 테스트 도우미: 메모리 파일·저장소(FakeAccess·FakeStore)와 가짜 단일 실행 잠금으로 앱 전체를 띄운다. 실제 사용자 파일 없음.
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/file/assets.dart' show ImageInput;
import 'package:woohey_mindmap/app/app.dart';
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/app/host_platform.dart';
import 'package:woohey_mindmap/cloud/cloud_account.dart';
import 'package:woohey_mindmap/cloud/push.dart';
import 'package:woohey_mindmap/file/cloud_access.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/flow.dart';
import 'package:woohey_mindmap/file/instance.dart';
import 'package:woohey_mindmap/file/platform.dart';
import 'package:woohey_mindmap/input/router.dart';

class FakeInstance implements AppInstance {
  bool free;
  final _wait = Completer<void>();
  FakeInstance({this.free = true, this.canHandOver = true});
  void release() {
    if (!_wait.isCompleted) _wait.complete();
  }

  @override
  Future<bool> acquireApp() async => free;
  @override
  Future<void> waitApp() => _wait.future;
  @override
  String get busyTitle => webBusyTitle;
  @override
  String get busyBody => webBusyBody;

  // 넘겨받기: 묻는 쪽은 [answer]로 답을 정하고(ok면 넘겨받음), 쥔 쪽은 [ask]로 요청을 흉내 낸다
  @override
  final bool canHandOver;
  Completer<({HandOver answer, String? why})>? asked;
  @override
  Future<({HandOver answer, String? why})> askHandOver() => (asked = Completer()).future;
  void answer(HandOver a, [String? why]) {
    if (a == HandOver.ok) release();
    asked!.complete((answer: a, why: why));
  }

  Future<String?> Function()? prepare;
  void Function()? resume;
  void Function()? lost;
  @override
  void serveHandOver(Future<String?> Function() prepare, void Function() resume) {
    this.prepare = prepare;
    this.resume = resume;
  }

  @override
  void onLost(void Function() f) => lost = f;
}

class MemClipboard implements MapClipboard {
  ImageInput? image;
  @override
  Future<ImageInput?> readImage() async => image;
  String? text;
  Completer<void>? hold; // 있으면 쓰기 응답을 이 완료까지 미룬다(비동기 클립보드 경계)
  @override
  Future<String?> read() async => text;
  @override
  Future<void> write(String t) async {
    text = t;
    await hold?.future;
  }
}

class AppEnv {
  final AppController c;
  final FakeAccess fa;
  final FakeStore st;
  final FakeInstance inst;
  final MemoryHostPlatform platform;
  AppEnv(this.c, this.fa, this.st, this.inst, this.platform);
  String get text => c.s!.text;
}

/// macOS 키(⌘)로 앱을 띄운다. touch = 터치 도구줄·메뉴. 테스트 끝에 [close]
/// cloud: 클라우드를 켠 빌드처럼(로컬 파일은 그대로 fa)
Future<AppEnv> pumpApp(WidgetTester t, {FakeAccess? fa, FakeStore? st, FakeInstance? inst, Size size = const Size(1400, 900), bool touch = false, bool? hint, bool whmind = false, bool apple = true, CloudAccount? cloud, CloudPush? push, String? designs}) async {
  FileFlow.whmindDefault = whmind;
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final a = fa ?? FakeAccess();
  final s = st ?? FakeStore();
  final i = inst ?? FakeInstance();
  final p = MemoryHostPlatform(hint: hint)..designs = designs;
  final files = FileServices(access: cloud == null ? a : RoutedAccess(a, CloudAccess(cloud)), store: s, instance: i, cloud: cloud, push: push);
  final c = AppController(files: files, platform: p, apple: apple, clipboard: MemClipboard(), browserPaste: false, touch: touch);
  await t.pumpWidget(MindmapApp(controller: c));
  await t.pumpAndSettle();
  return AppEnv(c, a, s, i, p);
}

Future<void> close(WidgetTester t, AppEnv e) async {
  await e.c.flow.backupIdle();
  await t.pumpWidget(const SizedBox());
  e.c.dispose();
}

Future<void> press(WidgetTester t, LogicalKeyboardKey k, {bool meta = false, bool shift = false, bool alt = false}) async {
  final mods = [if (meta) LogicalKeyboardKey.metaLeft, if (shift) LogicalKeyboardKey.shiftLeft, if (alt) LogicalKeyboardKey.altLeft];
  for (final m in mods) {
    await t.sendKeyDownEvent(m);
  }
  await t.sendKeyEvent(k);
  for (final m in mods.reversed) {
    await t.sendKeyUpEvent(m);
  }
  await t.pumpAndSettle();
}

/// 포커스된 입력란 글자 전체를 바꾼다(테스트엔 플랫폼 입력기가 없다)
Future<void> type(WidgetTester t, String text) async {
  t.testTextInput.updateEditingValue(TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length)));
  await t.pump();
}

/// 지금 키보드 포커스가 이 키를 가진 위젯 안에 있는가
bool focusIn(Key k) {
  var found = false;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    if (e.widget.key == k) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

List<int> utf(String s) => utf8.encode(s);

/// 글자 칸에서 Enter(완료) — 꾸밈 패널 경계 제목·요약 반영
Future<void> submit(WidgetTester t) async {
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pumpAndSettle();
}
