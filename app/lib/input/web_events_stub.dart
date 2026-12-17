// 웹 밖(네이티브·테스트): DOM 이벤트가 없다. 조합 키 기록은 메모리 값(테스트가 ImeHold.composingKeyDown으로 흉내 낸다)
import 'package:flutter/services.dart';

import '../file/assets.dart' show ImageInput;

PhysicalKeyboardKey? _held;

PhysicalKeyboardKey? domHeld() => _held;

void setDomHeld(PhysicalKeyboardKey? key) => _held = key;

void onPaste(bool Function(String text, ImageInput? image) f) {}

void onCopyCut(bool Function(bool cut, bool Function(String text) setData) f) {}
