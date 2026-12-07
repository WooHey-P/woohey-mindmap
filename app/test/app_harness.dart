// 앱 위젯 테스트 도우미: 메모리 파일·저장소(FakeAccess·FakeStore)와 가짜 단일 실행 잠금으로 앱 전체를 띄운다. 실제 사용자 파일 없음.
import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/app/app.dart';
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/app/host_platform.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/instance.dart';
import 'package:woohey_mindmap/file/platform.dart';
import 'package:woohey_mindmap/input/router.dart';

class FakeInstance implements AppInstance {
  bool free;
  final _wait = Completer<void>();
  FakeInstance({this.free = true});
  void release() => _wait.complete();
  @override
  Future<bool> acquireApp() async => free;
  @override
  Future<void> waitApp() => _wait.future;
  @override
  String get busyTitle => webBusyTitle;
  @override
  String get busyBody => webBusyBody;
}

class MemClipboard implements MapClipboard {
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
Future<AppEnv> pumpApp(WidgetTester t, {FakeAccess? fa, FakeStore? st, FakeInstance? inst, Size size = const Size(1400, 900), bool touch = false, bool? hint}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final a = fa ?? FakeAccess();
  final s = st ?? FakeStore();
  final i = inst ?? FakeInstance();
  final p = MemoryHostPlatform(hint: hint);
  final c = AppController(files: FileServices(access: a, store: s, instance: i), platform: p, apple: true, clipboard: MemClipboard(), browserPaste: false, touch: touch);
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
