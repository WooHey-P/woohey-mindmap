// 앱 저장소: recent(최근 파일) · docs(문서 id ↔ 파일) · backups(작업 중 초안).
// 백업 수명은 최근 목록(10개)과 별개다: 최근 목록에서 밀려나도 docs·backups는 남는다.
// 레코드 모양(Backup 키·normBackup)은 mindmap_core/backup.dart. 플랫폼 구현: web(IndexedDB)·io(앱 지원 폴더 JSON)
import 'dart:typed_data';

import 'package:mindmap_core/mindmap_core.dart';

import 'access.dart';

export 'package:mindmap_core/mindmap_core.dart' show Backup, normBackup;

/// 미확정 입력(JSON 그대로): {kind: 'title'|'note', pos, check, text} | {kind: 'pending', …, how, range?} | {kind: 'orphan', text}
typedef Editing = Map<String, Object?>;

class Recent {
  final String docId;
  final String name;
  final FileHandle handle;
  final int openedAt;
  const Recent({required this.docId, required this.name, required this.handle, required this.openedAt});
}

class DocRec {
  final String docId;
  final FileHandle? handle;
  final int lastOpenedAt;
  const DocRec({required this.docId, this.handle, required this.lastOpenedAt});
}

/// 기록(.json)이 깨졌거나 없는 사본의 이름(원래 위치를 모른다 — path는 빈 글)
const unnamedGuardName = '이름 없는 사본';

/// 지난 실행이 남긴 제자리 쓰기 사본(write-guard: 쓰기 직전 원래 바이트). 앱 플랫폼(데스크톱·모바일)만 만든다 — 웹은 통째 교체
class WriteGuard {
  /// 저장소 안의 사본 위치(io: .bak 경로)
  final String id;

  /// 원래 파일 이름
  final String name;

  /// 원래 파일 위치(데스크톱 경로 · iOS 경로 · Android content URI). 이름 없는 사본이면 빈 글
  final String path;

  /// 사본을 만든 시각(ms)
  final int at;
  const WriteGuard({required this.id, required this.name, required this.path, required this.at});
}

const recentMax = 10;

/// 앱 단일 실행 잠금(instance.dart)을 쥔 인스턴스만 쓴다. [allowWrites] 전에는 모든 쓰기를 거부(읽기는 허용)
abstract class Store {
  bool _writable = false;
  void allowWrites() => _writable = true;
  bool get writable => _writable;

  /// 구현의 쓰기 전 확인
  void checkWrite() {
    if (!_writable) throw StateError('다른 탭이 앱을 쓰는 중이라 브라우저 저장소에 쓰지 않습니다');
  }

  // ---------- 백업 ----------
  Future<void> putBackup(Backup b);

  /// normBackup을 거친 값(초기 v1의 단일 객체 editing → 배열)
  Future<Backup?> getBackup(String docId);
  Future<void> deleteBackup(String docId);
  Future<List<Backup>> allBackups();

  // ---------- 문서·최근 ----------
  Future<List<DocRec>> allDocs();
  Future<void> putDoc(DocRec d);
  Future<void> deleteDoc(String docId);

  /// 최근 연 순서(openedAt 내림차순)
  Future<List<Recent>> recent();
  Future<void> putRecent(Recent r);
  Future<void> removeRecent(String docId);

  // ---------- 제자리 쓰기 사본(첫 화면 「손상됐을 수 있는 파일의 원본 사본」) ----------
  /// 지난 실행이 남긴 사본(순서 없음). 웹은 만들지 않으므로 기본은 빈 목록
  Future<List<WriteGuard>> writeGuards() async => const [];

  /// 사본의 바이트 그대로
  Future<Uint8List> guardBytes(WriteGuard g) => throw UnsupportedError('write-guard 없음');

  /// 사본과 그 기록을 지운다(사용자가 [버리기…]를 확인했을 때만 — 자동 삭제 없음)
  Future<void> deleteGuard(WriteGuard g) => throw UnsupportedError('write-guard 없음');

  Future<void> touchRecent(Recent r) async {
    await putRecent(r);
    final all = await recent();
    for (final old in all.skip(recentMax)) {
      await removeRecent(old.docId);
    }
  }
}

/// 이 파일(같은 항목)을 가리키는 문서 id 전부. 비교가 실패한 오래된 핸들은 건너뛴다
Future<List<String>> docIdsFor(Store store, FileAccess fa, FileHandle h) async {
  final out = <String>[];
  for (final d in await store.allDocs()) {
    if (d.handle != null && await fa.sameEntry(d.handle, h) == true) out.add(d.docId);
  }
  return out;
}

/// 바이트의 SHA-256(16진) — 백업 기준선 비교용
Future<String> hashBytes(Uint8List b) async => sha256Hex(b);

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
