// 바이트 ↔ LF 텍스트. 앱 안의 모든 좌표는 LF 텍스트 기준이고, 줄바꿈·BOM 복원은 파일 경계에서만 한다.
import 'dart:convert';
import 'dart:typed_data';

import 'errors.dart';

/// '\n' | '\r\n' | 'mixed'
typedef Eol = String;

class MixedCounts {
  final int lf;
  final int crlf;
  const MixedCounts({required this.lf, required this.crlf});
  Map<String, Object?> toJson() => {'lf': lf, 'crlf': crlf};
}

class Decoded {
  final String text;
  final Eol eol;
  final bool bom;
  final MixedCounts? mixedCounts;
  const Decoded({required this.text, required this.eol, required this.bom, this.mixedCounts});
  Map<String, Object?> toJson() => {'text': text, 'eol': eol, 'bom': bom, if (mixedCounts != null) 'mixedCounts': mixedCounts!.toJson()};
}

class DecodeError implements Exception {
  /// 'not-utf8' | 'lone-cr'
  final String code;
  final String message;
  const DecodeError(this.code, this.message);
  @override
  String toString() => 'DecodeError: $message';
}

const _bom = [0xef, 0xbb, 0xbf];

bool _startsBom(List<int> b) => b.length >= 3 && b[0] == _bom[0] && b[1] == _bom[1] && b[2] == _bom[2];

/// 고립 surrogate가 없는가(있으면 UTF-8로 저장할 수 없어 `�`로 바뀐다)
bool wellFormed(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c >= 0xD800 && c <= 0xDBFF) {
      if (i + 1 < s.length && (s.codeUnitAt(i + 1) & 0xFC00) == 0xDC00) {
        i++;
        continue;
      }
      return false;
    }
    if (c >= 0xDC00 && c <= 0xDFFF) return false;
  }
  return true;
}

Decoded decode(Uint8List bytes) {
  final bom = _startsBom(bytes);
  final body = bom ? Uint8List.sublistView(bytes, 3) : bytes;
  String raw;
  try {
    // BOM은 위에서 한 번만 직접 뗀다(TextDecoder ignoreBOM과 같은 뜻). Dart 디코더는 맨 앞 BOM을 스스로 지우므로 그 글자를 되살린다(두 번째 U+FEFF는 본문)
    raw = (_startsBom(body) ? '﻿' : '') + const Utf8Decoder(allowMalformed: false).convert(body);
  } on FormatException {
    throw const DecodeError('not-utf8', 'UTF-8 파일이 아닙니다');
  }
  var crlf = 0, nl = 0, cr = 0;
  for (var i = 0; i < raw.length; i++) {
    final c = raw.codeUnitAt(i);
    if (c == 0x0A) nl++;
    if (c != 0x0D) continue;
    cr++;
    if (i + 1 < raw.length && raw.codeUnitAt(i + 1) == 0x0A) crlf++;
  }
  final lf = nl - crlf;
  if (cr != crlf) throw const DecodeError('lone-cr', 'CR 단독 줄바꿈은 지원하지 않습니다');
  final text = crlf > 0 ? raw.replaceAll('\r\n', '\n') : raw;
  if (crlf > 0 && lf > 0) return Decoded(text: text, eol: 'mixed', bom: bom, mixedCounts: MixedCounts(lf: lf, crlf: crlf));
  return Decoded(text: text, eol: crlf > 0 ? '\r\n' : '\n', bom: bom);
}

/// text는 LF 텍스트. 혼합 파일은 많이 쓰인 쪽으로 통일(동수면 LF). d.text는 쓰지 않는다
Uint8List encode(Decoded d, String text) {
  if (text.contains('\r')) throw CoreError('encode expects LF text');
  if (!wellFormed(text)) throw CoreError('ill-formed text');
  final m = d.mixedCounts;
  final eol = d.eol == 'mixed' ? (m != null && m.crlf > m.lf ? '\r\n' : '\n') : d.eol;
  final body = utf8.encode(eol == '\r\n' ? text.replaceAll('\n', '\r\n') : text);
  // 본문 첫 글자가 U+FEFF면 BOM을 하나 더 쓴다: decode가 맨 앞 하나를 BOM으로 떼므로 그래야 본문 글자가 남는다
  if (!d.bom && !text.startsWith('﻿')) return body;
  return Uint8List(body.length + 3)
    ..setAll(0, _bom)
    ..setAll(3, body);
}
