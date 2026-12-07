// 웹 DOM: 조합 키 기록(web/index.html이 엔진보다 먼저 window.__wmImeHeld에 쓴다 — ime_hold.dart가 읽고 놓는다),
// 붙여넣기·복사·잘라내기(router.dart — document paste·copy·cut, 엔진보다 먼저 window capture)
import 'dart:js_interop';

import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

const _codes = {'Enter': PhysicalKeyboardKey.enter, 'NumpadEnter': PhysicalKeyboardKey.numpadEnter, 'Tab': PhysicalKeyboardKey.tab, 'Escape': PhysicalKeyboardKey.escape};

@JS('__wmImeHeld')
external JSString? get _held;
@JS('__wmImeHeld')
external set _held(JSString? code);

PhysicalKeyboardKey? domHeld() => _codes[_held?.toDart];

void setDomHeld(PhysicalKeyboardKey? key) =>
    _held = key == null ? null : _codes.entries.where((c) => c.value == key).firstOrNull?.key.toJS;

/// f가 true면(트리에 붙였으면) 브라우저 기본 붙여넣기(포커스된 입력란에 글자)를 막는다
void onPaste(bool Function(String text) f) {
  web.window.addEventListener(
    'paste',
    ((web.ClipboardEvent e) {
      if (f(e.clipboardData?.getData('text/plain') ?? '')) e.preventDefault();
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
