// 그림 경로·형식 검사(app/lib/file/assets.dart에서 옮김 — md 가져오기와 앱이 함께 쓴다). 원격 그림은 다루지 않는다
import 'dart:typed_data';

/// 맵에 그릴 수 있는 상대 경로 조각들. 원격·절대·탈출·scheme·query·위험 문자면 null(C1)
List<String>? safeRelPath(String url) {
  if (url.isEmpty || url.startsWith('/') || url.contains('\\')) return null;
  final Uri u;
  try {
    u = Uri.parse(url);
  } catch (_) {
    return null;
  }
  if (u.hasScheme || u.hasAuthority || u.hasQuery || u.hasFragment) return null;
  final out = <String>[];
  // u.path는 쓰지 않는다 — Uri.parse가 'a/../b'를 'b'로 정리해 탈출을 숨긴다. scheme·query 없음을 확인했으니 원문이 곧 경로
  for (final raw in url.split('/')) {
    final String s;
    try {
      // 한 번만. 날 글자 한글(`사진.png` — CommonMark가 허용)은 decodeComponent가 거부하므로 먼저 인코딩해 둔다
      s = Uri.decodeComponent(raw.replaceAllMapped(RegExp(r'[^\x00-\x7F]+'), (m) => Uri.encodeComponent(m[0]!)));
    } catch (_) {
      return null; // 잘못된 UTF-8
    }
    if (s.isEmpty || s == '.' || s == '..' || s.contains(RegExp(r'[/\\:\x00]'))) return null;
    out.add(s);
  }
  return out;
}

/// 실제 형식(헤더 바이트) → 확장자. 지원 형식이 아니면 null(확장자·MIME은 믿지 않는다)
String? sniffImage(Uint8List b) {
  bool at(int i, List<int> sig) {
    if (b.length < i + sig.length) return false;
    for (var k = 0; k < sig.length; k++) {
      if (b[i + k] != sig[k]) return false;
    }
    return true;
  }

  if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) return 'png';
  if (at(0, const [0xFF, 0xD8, 0xFF])) return 'jpg';
  if (at(0, 'GIF87a'.codeUnits) || at(0, 'GIF89a'.codeUnits)) return 'gif';
  if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) return 'webp';
  return null;
}

/// 헤더에서 원본 크기(가로, 세로). 읽지 못하면 null. 웹은 ui.ImageDescriptor.encoded가 없어 직접 읽는다
(int, int)? imageDims(Uint8List b) {
  int be16(int i) => (b[i] << 8) | b[i + 1];
  int be32(int i) => (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
  int le16(int i) => b[i] | (b[i + 1] << 8);
  int le24(int i) => b[i] | (b[i + 1] << 8) | (b[i + 2] << 16);
  switch (sniffImage(b)) {
    case 'png':
      return b.length >= 24 ? (be32(16), be32(20)) : null;
    case 'gif':
      return b.length >= 10 ? (le16(6), le16(8)) : null;
    case 'jpg':
      var i = 2;
      while (i + 9 < b.length) {
        if (b[i] != 0xFF) return null;
        final m = b[i + 1];
        if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7)) {
          i += 2;
          continue;
        }
        // SOF0~SOF15(DHT C4·JPG C8·DAC CC 제외)
        if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) return (be16(i + 7), be16(i + 5));
        i += 2 + be16(i + 2);
      }
      return null;
    case 'webp':
      if (b.length < 30) return null;
      final kind = String.fromCharCodes(b.sublist(12, 16));
      return switch (kind) {
        'VP8 ' => (le16(26) & 0x3FFF, le16(28) & 0x3FFF),
        'VP8L' => (1 + (((b[22] & 0x3F) << 8) | b[21]), 1 + (((b[24] & 0x0F) << 10) | (b[23] << 2) | ((b[22] & 0xC0) >> 6))),
        'VP8X' => (1 + le24(24), 1 + le24(27)),
        _ => null,
      };
    default:
      return null;
  }
}
