// SHA-256(순수 Dart — 웹·네이티브 공용). 그림 자원 이름·지문(app/lib/file/store.dart에서 옮김)
import 'dart:typed_data';

const _k = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, //
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

/// SHA-256(FIPS 180-4). 외부 패키지 없이(허용 패키지에 crypto 없음). 32비트 연산은 웹(JS 수)에서도 맞게 & 0xffffffff
String sha256Hex(Uint8List msg) {
  const m32 = 0xffffffff;
  int rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & m32;
  final h = <int>[0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
  final bitLen = msg.length * 8;
  final padded = Uint8List(((msg.length + 9 + 63) ~/ 64) * 64)..setAll(0, msg);
  padded[msg.length] = 0x80;
  final n = padded.length;
  // 길이(비트)는 64비트 빅엔디언. 2^53 미만이라 웹에서도 나눗셈으로 상·하위를 나눈다
  final hi = bitLen ~/ 0x100000000, lo = bitLen % 0x100000000;
  for (var i = 0; i < 4; i++) {
    padded[n - 8 + i] = (hi >> (24 - 8 * i)) & 0xff;
    padded[n - 4 + i] = (lo >> (24 - 8 * i)) & 0xff;
  }
  final w = List<int>.filled(64, 0);
  for (var off = 0; off < n; off += 64) {
    for (var t = 0; t < 16; t++) {
      final j = off + t * 4;
      w[t] = (padded[j] << 24 | padded[j + 1] << 16 | padded[j + 2] << 8 | padded[j + 3]) & m32;
    }
    for (var t = 16; t < 64; t++) {
      final s0 = rotr(w[t - 15], 7) ^ rotr(w[t - 15], 18) ^ (w[t - 15] >> 3);
      final s1 = rotr(w[t - 2], 17) ^ rotr(w[t - 2], 19) ^ (w[t - 2] >> 10);
      w[t] = (w[t - 16] + s0 + w[t - 7] + s1) & m32;
    }
    var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
    for (var t = 0; t < 64; t++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e & m32) & g);
      final t1 = (hh + s1 + ch + _k[t] + w[t]) & m32;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = (s0 + maj) & m32;
      hh = g;
      g = f;
      f = e;
      e = (d + t1) & m32;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & m32;
    }
    h[0] = (h[0] + a) & m32;
    h[1] = (h[1] + b) & m32;
    h[2] = (h[2] + c) & m32;
    h[3] = (h[3] + d) & m32;
    h[4] = (h[4] + e) & m32;
    h[5] = (h[5] + f) & m32;
    h[6] = (h[6] + g) & m32;
    h[7] = (h[7] + hh) & m32;
  }
  return [for (final x in h) x.toRadixString(16).padLeft(8, '0')].join();
}
