// 웹 DOM: 조합 키 기록(web/index.html이 엔진보다 먼저 window.__wmImeHeld에 쓴다 — ime_hold.dart가 읽고 놓는다),
// 붙여넣기·복사·잘라내기(router.dart — document paste·copy·cut, 엔진보다 먼저 window capture)
import 'dart:js_interop';

import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

import '../file/assets.dart' show ImageInput;

const _codes = {'Enter': PhysicalKeyboardKey.enter, 'NumpadEnter': PhysicalKeyboardKey.numpadEnter, 'Tab': PhysicalKeyboardKey.tab, 'Escape': PhysicalKeyboardKey.escape};

@JS('__wmImeHeld')
external JSString? get _held;
@JS('__wmImeHeld')
external set _held(JSString? code);

PhysicalKeyboardKey? domHeld() => _codes[_held?.toDart];

void setDomHeld(PhysicalKeyboardKey? key) =>
    _held = key == null ? null : _codes.entries.where((c) => c.value == key).firstOrNull?.key.toJS;

/// f가 true면(트리에 붙였으면) 브라우저 기본 붙여넣기(포커스된 입력란에 글자)를 막는다.
/// 그림 파일이 있으면 image로(바이트는 크기 확인 뒤에 읽는다 — 이벤트 안에서는 File만 잡는다)
void onPaste(bool Function(String text, ImageInput? image) f) {
  web.window.addEventListener(
    'paste',
    ((web.ClipboardEvent e) {
      final d = e.clipboardData;
      ImageInput? image;
      final files = d?.files;
      for (var i = 0; files != null && i < files.length; i++) {
        final file = files.item(i);
        if (file == null || !file.type.startsWith('image/')) continue;
        image = ImageInput(file.size, () async => (await file.arrayBuffer().toDart).toDart.asUint8List());
        break;
      }
      if (f(d?.getData('text/plain') ?? '', image)) e.preventDefault();
    }).toJS,
    true.toJS,
  );
}

/// 브라우저 메뉴 복사·잘라내기(document copy·cut). f가 true면 기본 동작을 막는다. setData는 clipboardData가 없으면 false
void onCopyCut(bool Function(bool cut, bool Function(String text) setData) f) {
  for (final type in const ['copy', 'cut']) {
    web.window.addEventListener(
      type,
      ((web.ClipboardEvent e) {
        bool setData(String t) {
          final d = e.clipboardData;
          if (d == null) return false;
          d.setData('text/plain', t);
          return true;
        }

        if (f(type == 'cut', setData)) e.preventDefault();
      }).toJS,
      true.toJS,
    );
  }
}
