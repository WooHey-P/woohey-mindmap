// .whmind 패키지(zip) 읽기·쓰기.
// 쓰기: mimetype(stored, extra 없음) → manifest.json → content.json → resources/(stored, 이름 순). 시각 고정 → 같은 환경에서 같은 바이트.
// 읽기: 라이브러리에 넘기기 전에 원시 헤더를 직접 검사한다(archive는 같은 이름이면 뒤엣것이 이기고 심볼릭 타깃을 읽는다).
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'doc.dart';
import 'json.dart';
import 'media.dart';
import 'sha256.dart';

const whmindMime = 'application/vnd.woohey.whmind+zip';
const whmindExt = 'whmind';
const formatVersion = 2; // 형제 구간 요약·범위. 그것이 없는 문서는 1로 쓴다(옛 앱도 연다)
const readerVersion = 2; // 이 앱이 읽을 수 있는 가장 높은 minReaderVersion

// 읽기 상한(앱 정책, research F3)
const maxPackageBytes = 512 * 1024 * 1024;
const maxEntries = 10000;
const maxManifestBytes = 64 * 1024;
const maxContentBytes = 64 * 1024 * 1024;
const maxResourceBytes = 20 * 1024 * 1024;
const maxResourcesTotal = 500 * 1024 * 1024;

enum PackageFail { notPackage, damaged, tooLarge, newerVersion, unsafe }

class PackageError implements Exception {
  final PackageFail kind;
  final String message;
  const PackageError(this.kind, this.message);
  @override
  String toString() => 'PackageError(${kind.name}: $message)';
}

class Package {
  final TDoc doc;

  /// 'resources/…' 이름 → 바이트
  final Map<String, Uint8List> resources;

  /// 모르는 zip 엔트리(보존해서 다시 쓴다)
  final Map<String, Uint8List> unknownEntries;
  final Map<String, Object?> manifestExtra;
  const Package(this.doc, this.resources, {this.unknownEntries = const {}, this.manifestExtra = const {}});
}

final _resName = RegExp(r'^resources/([0-9a-f]{16}|[0-9a-f]{64})\.(png|jpg|gif|webp)$');

/// 자원 이름 규칙(16자·64자 해시 접두 + 확장자)에 맞고 내용 해시·실제 그림이 맞는가 — 패키지 읽기와 백업 복구 공통
bool resourceOk(String name, Uint8List b) {
  final m = _resName.firstMatch(name);
  return m != null && sha256Hex(b).startsWith(m[1]!) && imageOk(b, m[2]!);
}

/// 자원 이름 = 내용 SHA-256 접두 + 확장자
String resourceName(Uint8List bytes, String ext) => 'resources/${sha256Hex(bytes).substring(0, 16)}.$ext';

// ---------- 식별 ----------
int _u16(Uint8List b, int i) => b[i] | (b[i + 1] << 8);
int _u32(Uint8List b, int i) => b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24);

/// 첫 엔트리가 stored `mimetype`이고 그 내용이 정확히 whmind MIME인가(오프셋 30·38 — research N1)
bool looksLikeWhmind(Uint8List b) {
  if (b.length < 38 + whmindMime.length) return false;
  if (_u32(b, 0) != 0x04034b50) return false;
  if (_u16(b, 6) & 1 != 0 || _u16(b, 8) != 0) return false; // 암호화·압축이면 아님
  if (_u16(b, 26) != 8 || _u16(b, 28) != 0) return false; // 파일명 길이 8, extra 0
  if (ascii.decode(b.sublist(30, 38), allowInvalid: true) != 'mimetype') return false;
  if (_u32(b, 18) != whmindMime.length || _u32(b, 22) != whmindMime.length) return false;
  return ascii.decode(b.sublist(38, 38 + whmindMime.length), allowInvalid: true) == whmindMime;
}

/// zip 시그니처로 시작하는가(.whmind로 보이지 않는 zip은 md로 가져오지 않고 거부하기 위해)
bool looksLikeZip(Uint8List b) => b.length >= 4 && _u32(b, 0) == 0x04034b50;

// ---------- 원시 중앙 디렉터리 검사 ----------
typedef _Entry = ({String name, int method, int flags, int csize, int usize, int crc, int attrs, int local});

/// EOCD는 파일 끝 정확히 22바이트(주석 없음 — 이 형식은 zip 주석을 쓰지 않는다). 위장한 EOCD 후보로 검사를 우회하지 못하게
/// 하나로 확정한다. 중앙 디렉터리는 [cdOff, cdOff+cdSize)를 정확히 채워야 한다
List<_Entry> _centralDirectory(Uint8List b) {
  final e = b.length - 22;
  if (e < 0 || _u32(b, e) != 0x06054b50) throw const PackageError(PackageFail.damaged, '파일 끝(zip 목록)이 맞지 않습니다');
  if (_u16(b, e + 20) != 0) throw const PackageError(PackageFail.unsafe, 'zip 주석은 허용하지 않습니다');
  if (_u16(b, e + 4) != 0 || _u16(b, e + 6) != 0) throw const PackageError(PackageFail.unsafe, '여러 디스크 zip은 열지 않습니다');
  final count = _u16(b, e + 10), cdSize = _u32(b, e + 12), cdOff = _u32(b, e + 16);
  if (_u16(b, e + 8) != count) throw const PackageError(PackageFail.damaged, 'zip 목록 수가 맞지 않습니다');
  if (count == 0xffff || cdSize == 0xffffffff || cdOff == 0xffffffff) throw const PackageError(PackageFail.unsafe, 'ZIP64는 지원하지 않습니다');
  if (e >= 20 && _u32(b, e - 20) == 0x07064b50) throw const PackageError(PackageFail.unsafe, 'ZIP64는 지원하지 않습니다');
  if (count > maxEntries) throw const PackageError(PackageFail.tooLarge, '항목이 너무 많습니다');
  final end = cdOff + cdSize;
  if (end != e) throw const PackageError(PackageFail.damaged, 'zip 목록 위치가 맞지 않습니다');
  final out = <_Entry>[];
  var p = cdOff;
  for (var k = 0; k < count; k++) {
    if (p + 46 > end || _u32(b, p) != 0x02014b50) throw const PackageError(PackageFail.damaged, 'zip 목록이 깨졌습니다');
    final nlen = _u16(b, p + 28), xlen = _u16(b, p + 30), clen = _u16(b, p + 32);
    if (p + 46 + nlen + xlen + clen > end) throw const PackageError(PackageFail.damaged, 'zip 목록이 깨졌습니다');
    final String name;
    try {
      name = utf8.decode(b.sublist(p + 46, p + 46 + nlen));
    } on FormatException {
      throw const PackageError(PackageFail.unsafe, '항목 이름을 읽을 수 없습니다');
    }
    // 항목별 ZIP64 extra(0x0001)도 거부
    for (var x = p + 46 + nlen; x + 4 <= p + 46 + nlen + xlen;) {
      if (_u16(b, x) == 0x0001) throw const PackageError(PackageFail.unsafe, 'ZIP64는 지원하지 않습니다');
      x += 4 + _u16(b, x + 2);
    }
    out.add((
      name: name,
      method: _u16(b, p + 10),
      flags: _u16(b, p + 8),
      crc: _u32(b, p + 16),
      csize: _u32(b, p + 20),
      usize: _u32(b, p + 24),
      attrs: _u32(b, p + 38),
      local: _u32(b, p + 42),
    ));
    p += 46 + nlen + xlen + clen;
  }
  if (p != end) throw const PackageError(PackageFail.damaged, 'zip 목록 끝이 맞지 않습니다');
  return out;
}

/// 로컬 헤더가 중앙 디렉터리와 같은가(이름·방식·플래그·크기·CRC) — 라이브러리는 로컬 값으로 해제한다
void _checkLocal(Uint8List b, _Entry x) {
  final p = x.local;
  if (p + 30 > b.length || _u32(b, p) != 0x04034b50) throw PackageError(PackageFail.damaged, '항목 머리가 깨졌습니다(${x.name})');
  final nlen = _u16(b, p + 26);
  final String name;
  try {
    name = utf8.decode(b.sublist(p + 30, p + 30 + nlen));
  } catch (_) {
    throw PackageError(PackageFail.damaged, '항목 머리가 깨졌습니다(${x.name})');
  }
  if (name != x.name || _u16(b, p + 8) != x.method || _u16(b, p + 6) != x.flags) {
    throw PackageError(PackageFail.unsafe, '항목 머리와 목록이 다릅니다(${x.name})');
  }
  if (_u32(b, p + 14) != x.crc || _u32(b, p + 18) != x.csize || _u32(b, p + 22) != x.usize) {
    throw PackageError(PackageFail.unsafe, '항목 크기·CRC가 목록과 다릅니다(${x.name})');
  }
  if (x.csize > 0 && p + 30 + nlen + _u16(b, p + 28) + x.csize > b.length) throw PackageError(PackageFail.damaged, '항목이 잘렸습니다(${x.name})');
}

void _checkEntries(Uint8List b, List<_Entry> es) {
  final names = <String>{};
  var content = 0, res = 0;
  for (final x in es) {
    if (!names.add(x.name)) throw PackageError(PackageFail.unsafe, '같은 이름의 항목이 둘입니다(${x.name})');
    if (x.name.startsWith('/') || x.name.contains('\\') || x.name.split('/').any((s) => s == '..' || s == '.') || x.name.contains(':')) {
      throw PackageError(PackageFail.unsafe, '항목 경로가 안전하지 않습니다(${x.name})');
    }
    if ((x.attrs >> 16) & 0xF000 == 0xA000) throw PackageError(PackageFail.unsafe, '링크 항목은 열지 않습니다(${x.name})');
    if (x.flags & 1 != 0) throw PackageError(PackageFail.unsafe, '암호화된 항목은 열지 않습니다(${x.name})');
    if (x.flags & 8 != 0) throw PackageError(PackageFail.unsafe, '데이터 기술자(bit 3) 항목은 열지 않습니다(${x.name})');
    if (x.method != 0 && x.method != 8) throw PackageError(PackageFail.unsafe, '지원하지 않는 압축입니다(${x.name})');
    if (x.method == 0 && x.csize != x.usize) throw PackageError(PackageFail.damaged, '무압축 항목 크기가 맞지 않습니다(${x.name})');
    final limit = switch (x.name) {
      'mimetype' => 256,
      'manifest.json' => maxManifestBytes,
      'content.json' => maxContentBytes,
      _ => maxResourceBytes,
    };
    if (x.usize > limit) throw PackageError(PackageFail.tooLarge, '항목이 너무 큽니다(${x.name})');
    if (x.name.startsWith('resources/')) {
      res += x.usize;
    } else {
      content += x.usize;
    }
    _checkLocal(b, x);
  }
  if (res > maxResourcesTotal || content > maxContentBytes + maxManifestBytes * 4) throw const PackageError(PackageFail.tooLarge, '내용이 너무 큽니다');
  for (final need in const ['mimetype', 'manifest.json', 'content.json']) {
    if (!names.contains(need)) throw PackageError(PackageFail.damaged, '$need가 없습니다');
  }
}

Uint8List _read(Archive a, String name, int limit) {
  final f = a.findFile(name);
  if (f == null) throw PackageError(PackageFail.damaged, '$name이 없습니다');
  final Uint8List? b;
  try {
    b = f.readBytes(); // verify: true로 연 아카이브 — 여기서 CRC 확인
  } catch (e) {
    throw PackageError(PackageFail.damaged, '$name이 깨졌습니다');
  }
  if (b == null || b.length > limit) throw PackageError(PackageFail.damaged, '$name 크기가 맞지 않습니다');
  return b;
}

/// .whmind 바이트 → 패키지. 하나라도 틀리면 PackageError(세션을 바꾸기 전에 전부 확인)
Package decodePackage(Uint8List bytes) {
  if (bytes.length > maxPackageBytes) throw const PackageError(PackageFail.tooLarge, '파일이 너무 큽니다');
  if (!looksLikeWhmind(bytes)) {
    throw PackageError(looksLikeZip(bytes) ? PackageFail.damaged : PackageFail.notPackage, '.whmind 파일이 아닙니다');
  }
  final entries = _centralDirectory(bytes);
  _checkEntries(bytes, entries);
  final Archive a;
  try {
    a = ZipDecoder().decodeBytes(bytes, verify: true, throwOnError: true);
  } catch (e) {
    throw const PackageError(PackageFail.damaged, 'zip을 읽지 못했습니다');
  }
  // 라이브러리가 본 목록이 우리가 검사한 목록과 같아야 한다
  final seen = {for (final f in a) f.name};
  if (seen.length != entries.length || !entries.every((x) => seen.contains(x.name))) {
    throw const PackageError(PackageFail.unsafe, 'zip 목록이 일관되지 않습니다');
  }
  // mimetype도 실제로 읽어 CRC·내용 확인
  if (ascii.decode(_read(a, 'mimetype', 256), allowInvalid: true) != whmindMime) throw const PackageError(PackageFail.damaged, 'mimetype이 맞지 않습니다');
  // manifest 먼저(작은 상한) — 버전
  final Map manifest;
  try {
    manifest = jsonDecode(utf8.decode(_read(a, 'manifest.json', maxManifestBytes))) as Map;
  } catch (e) {
    if (e is PackageError) rethrow;
    throw const PackageError(PackageFail.damaged, 'manifest.json을 읽을 수 없습니다');
  }
  final fv = manifest['formatVersion'], mr = manifest['minReaderVersion'];
  if (manifest['format'] != 'whmind' || fv is! int || mr is! int || fv < 1 || mr < 1) {
    throw const PackageError(PackageFail.damaged, 'manifest.json 형식이 맞지 않습니다');
  }
  if (mr > readerVersion) throw const PackageError(PackageFail.newerVersion, '더 새로운 버전의 앱이 필요합니다');
  final TDoc doc;
  try {
    doc = decodeContent(utf8.decode(_read(a, 'content.json', maxContentBytes)));
  } on ContentError catch (e) {
    throw PackageError(PackageFail.damaged, e.message);
  } on FormatException {
    throw const PackageError(PackageFail.damaged, 'content.json 글자를 읽을 수 없습니다');
  }
  final res = <String, Uint8List>{}, unknown = <String, Uint8List>{};
  for (final x in entries) {
    if (const ['mimetype', 'manifest.json', 'content.json'].contains(x.name) || x.name.endsWith('/')) continue;
    final b = _read(a, x.name, maxResourceBytes);
    final m = _resName.firstMatch(x.name);
    if (m == null) {
      unknown[x.name] = b;
      continue;
    }
    if (!sha256Hex(b).startsWith(m[1]!)) throw PackageError(PackageFail.damaged, '자원 내용이 이름과 다릅니다(${x.name})');
    // 실제 그림인가(형식·양수 크기·화소 상한)
    if (!imageOk(b, m[2]!)) throw PackageError(PackageFail.damaged, '그림이 아니거나 너무 큽니다(${x.name})');
    res[x.name] = b;
  }
  return Package(doc, res, unknownEntries: unknown, manifestExtra: {
    for (final e in manifest.entries)
      if (!const ['format', 'formatVersion', 'minReaderVersion', 'generator'].contains(e.key)) '${e.key}': e.value,
  });
}

/// 문서 + 자원 → .whmind 바이트. 시각 고정(epoch 0 UTC → DOS 1980으로 clamp), 엔트리 순서·압축 고정
Uint8List encodePackage(Package p, {String generator = 'woohey-mindmap'}) {
  final a = Archive();
  final mime = ArchiveFile.noCompress('mimetype', whmindMime.length, ascii.encode(whmindMime));
  a.add(mime);
  final manifest = {
    'format': 'whmind',
    'formatVersion': p.doc.needsV2 ? 2 : 1,
    'minReaderVersion': p.doc.needsV2 ? 2 : 1,
    'generator': generator,
    ...canon(p.manifestExtra) as Map<String, Object?>,
  };
  a.add(ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(manifest))));
  a.add(ArchiveFile.bytes('content.json', utf8.encode(encodeContent(p.doc))));
  for (final name in (p.resources.keys.toList()..sort())) {
    final b = p.resources[name]!;
    a.add(ArchiveFile.noCompress(name, b.length, b));
  }
  for (final name in (p.unknownEntries.keys.toList()..sort())) {
    final b = p.unknownEntries[name]!;
    a.add(ArchiveFile.noCompress(name, b.length, b));
  }
  for (final f in a) {
    f.lastModTime = 0;
  }
  return ZipEncoder().encodeBytes(a, level: 6, modified: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
}

/// 문서가 참조하는 자원 이름(노드 image.src·메모 안 resources/ 링크·모르는 필드 안 문자열)
Set<String> referencedResources(TDoc d) {
  final out = <String>{};
  final re = RegExp(r'resources/[0-9a-f]{16,64}\.(?:png|jpg|gif|webp)');
  for (final m in re.allMatches(encodeContent(d))) {
    out.add(m[0]!);
  }
  return out;
}

/// 그림 바이트가 실제 형식(확장자와 같은 헤더)·양수 크기·4천만 화소 이하인가
bool imageOk(Uint8List b, String ext) {
  final k = sniffImage(b);
  if (k == null || (ext.isNotEmpty && k != ext)) return false;
  final wh = imageDims(b);
  return wh != null && wh.$1 > 0 && wh.$2 > 0 && wh.$1 * wh.$2 <= 40000000;
}
