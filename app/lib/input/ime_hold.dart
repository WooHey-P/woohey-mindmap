// 조합을 끝낸 키(Enter·Tab·Esc): 그 키를 뗄 때까지 같은 키의 keydown·반복은 명령이 아니다.
// 제목 입력란·아웃라인·메모가 각자 하나씩 갖고 같은 규칙을 쓴다.
//
// 웹(Flutter 3.50.1): 엔진은 window capture keydown으로 키를 받아 앱에 보낸다. 조합 중 Tab은 레거시 raw keydown을 버려 KeyData down이
// 큐에 남았다가 다음 raw 메시지(반복·keyup)와 함께 늦게 오고(HardwareKeyboard가 down·up을 다 처리한 뒤 포커스에 둘 다),
// compositionend 뒤 isComposing인 Enter·Esc keydown은 그대로 앱에 온다. 어느 쪽이든 포커스는 조합이 끝난 down을 받는다.
// 그래서 엔진보다 먼저 등록되는 web/index.html 스크립트가 그 물리 키를 기록하고(domHeld) 여기서 읽는다.
// 놓기는 KeyUp을 받은 메시지의 포커스 처리가 끝난 뒤(마이크로태스크). 네이티브는 조합 중 도착한 down에서 잡는다(hold).
import 'dart:async';

import 'package:flutter/services.dart';

import 'web_events_stub.dart' if (dart.library.js_interop) 'web_events_web.dart' as web;

final imeKeys = {LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, LogicalKeyboardKey.tab, LogicalKeyboardKey.escape};

class ImeHold {
  /// 브라우저가 조합 중으로 보낸 keydown 기록(웹은 index.html이 한다). 테스트가 그 기록을 흉내 낸다
  static void composingKeyDown(PhysicalKeyboardKey key) => web.setDomHeld(key);

  ImeHold() {
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  PhysicalKeyboardKey? _key;

  void hold(PhysicalKeyboardKey key) => _key = key;

  void release() {
    _key = null;
    web.setDomHeld(null);
  }

  bool _mine(KeyEvent e) => e.physicalKey == _key || e.physicalKey == web.domHeld();

  /// 잡아 둔 키의 down·반복인가
  bool held(KeyEvent e) => e is! KeyUpEvent && _mine(e);

  bool _onKey(KeyEvent e) {
    if (e is KeyUpEvent && _mine(e)) scheduleMicrotask(release);
    return false;
  }

  void dispose() => HardwareKeyboard.instance.removeHandler(_onKey);
}
