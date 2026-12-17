// .whmind 패키지: 왕복, 식별, 결정적 바이트, 거부 사유 전부.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:mindmap_core/model.dart';
import 'package:test/test.dart';

final png = Uint8List.fromList(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));

Package sample() {
  final rn = resourceName(png, 'png');
  final doc = TDoc(root: TNode(title: '루트', children: [TNode(title: 'a', image: {'src': rn, 'w': 1, 'h': 1})]));
  return Package(doc, {rn: png});
}

Uint8List zipOf(List<ArchiveFile> files) {
  final a = Archive();
  files.forEach(a.add);
  return ZipEncoder().encodeBytes(a);
}

ArchiveFile mime() => ArchiveFile.noCompress('mimetype', whmindMime.length, ascii.encode(whmindMime));
ArchiveFile manifest([Map<String, Object?>? m]) =>
    ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(m ?? {'format': 'whmind', 'formatVersion': 1, 'minReaderVersion': 1})));

PackageFail? failOf(Uint8List b) {
  try {
    decodePackage(b);
    return null;
  } on PackageError catch (e) {
    return e.kind;
  }
}

void main() {
  test('왕복: 문서·자원·모르는 엔트리·manifest 추가 필드 보존, 첫 엔트리 식별', () {
    final p = sample();
    final b = encodePackage(Package(p.doc, p.resources, unknownEntries: {'future/x.bin': Uint8List.fromList([9])}, manifestExtra: {'theme': 'x'}));
    expect(looksLikeWhmind(b), true);
    final q = decodePackage(b);
    expect(encodeContent(q.doc), encodeContent(p.doc));
    expect(q.resources.keys, p.resources.keys);
    expect(q.resources.values.single, png);
    expect(q.unknownEntries['future/x.bin'], [9]);
    expect(q.manifestExtra['theme'], 'x');
    expect(referencedResources(q.doc), {p.resources.keys.single});
  });

  test('같은 문서는 같은 바이트(같은 환경)', () {
    final p = sample();
    expect(encodePackage(p), encodePackage(Package(decodeContent(encodeContent(p.doc)), p.resources)));
  });

  test('식별: md·빈 파일은 notPackage, 다른 zip은 damaged(md로 가져오지 않게)', () {
    expect(failOf(Uint8List.fromList(utf8.encode('# 제목\n'))), PackageFail.notPackage);
    expect(failOf(Uint8List(0)), PackageFail.notPackage);
    expect(failOf(zipOf([ArchiveFile.bytes('a.txt', [1])])), PackageFail.damaged);
    // mimetype이 있지만 다른 MIME
    expect(failOf(zipOf([ArchiveFile.noCompress('mimetype', 15, ascii.encode('application/zip')), manifest()])), PackageFail.damaged);
  });

  test('거부: 잘림·CRC 손상·필수 항목 없음·새 버전·경로 탈출·자원 내용과 이름 불일치', () {
    final good = encodePackage(sample());
    expect(failOf(Uint8List.sublistView(good, 0, good.length - 30)), PackageFail.damaged);
    // content.json 압축 데이터 중간 한 바이트 변조 → CRC/압축 오류
    final bad = Uint8List.fromList(good);
    final i = utf8.encode('content.json').length; // 두 번째 이후 엔트리 데이터 근처를 건드린다
    bad[120 + i] ^= 0xff;
    expect(failOf(bad), isNotNull);
    expect(failOf(zipOf([mime(), manifest()])), PackageFail.damaged); // content.json 없음
    final content = ArchiveFile.bytes('content.json', utf8.encode(encodeContent(sample().doc)));
    expect(failOf(zipOf([mime(), manifest({'format': 'whmind', 'formatVersion': 3, 'minReaderVersion': 3}), content])), PackageFail.newerVersion);
    expect(failOf(zipOf([mime(), manifest(), content, ArchiveFile.bytes('../evil', [1])])), PackageFail.unsafe);
    expect(failOf(zipOf([mime(), manifest(), content, ArchiveFile.bytes('resources/0000000000000000.png', png)])), PackageFail.damaged);
  });

  test('거부: 같은 이름 두 항목(라이브러리는 뒤엣것을 쓴다)', () {
    final content = ArchiveFile.bytes('content.json', utf8.encode(encodeContent(sample().doc)));
    // 인코더(Archive.add)가 같은 이름을 합치므로, 다른 이름으로 만든 뒤 바이트에서 이름을 바꿔 중복을 만든다
    final dup = ArchiveFile.bytes('content.jsoX', utf8.encode('{}'));
    final b = zipOf([mime(), manifest(), content, dup]);
    final from = utf8.encode('content.jsoX'), to = utf8.encode('content.json');
    for (var i = 0; i + from.length <= b.length; i++) {
      var hit = true;
      for (var k = 0; k < from.length && hit; k++) {
        hit = b[i + k] == from[k];
      }
      if (hit) b.setRange(i, i + to.length, to);
    }
    expect(failOf(b), PackageFail.unsafe);
  });

  test('거부: 링크 항목', () {
    final content = ArchiveFile.bytes('content.json', utf8.encode(encodeContent(sample().doc)));
    final link = ArchiveFile.bytes('resources/x', utf8.encode('/etc/passwd'))..mode = 0xA1FF;
    expect(failOf(zipOf([mime(), manifest(), content, link])), PackageFail.unsafe);
  });

  int u16(Uint8List b, int i) => b[i] | (b[i + 1] << 8);
  void put16(Uint8List b, int i, int v) => b..[i] = v & 0xff..[i + 1] = (v >> 8) & 0xff;
  void put32(Uint8List b, int i, int v) => b..[i] = v & 0xff..[i + 1] = (v >> 8) & 0xff..[i + 2] = (v >> 16) & 0xff..[i + 3] = (v >> 24) & 0xff;

  /// 이름의 (로컬 헤더, 중앙 헤더) 위치
  (int, int) where(Uint8List b, String name) {
    final n = utf8.encode(name);
    int find(int sig, int nameAt) {
      for (var i = 0; i + 46 < b.length; i++) {
        if (b[i] == (sig & 0xff) && b[i + 1] == ((sig >> 8) & 0xff) && b[i + 2] == ((sig >> 16) & 0xff) && b[i + 3] == ((sig >> 24) & 0xff)) {
          var ok = true;
          for (var k = 0; k < n.length && ok; k++) {
            ok = b[i + nameAt + k] == n[k];
          }
          if (ok) return i;
        }
      }
      return -1;
    }

    return (find(0x04034b50, 30), find(0x02014b50, 46));
  }

  test('zip 주석(위장 EOCD 자리)은 거부', () {
    final good = encodePackage(sample());
    final b = Uint8List(good.length + 30)..setAll(0, good);
    put16(b, good.length - 22 + 20, 30); // 주석 길이 30
    expect(failOf(b), isNotNull);
  });

  test('데이터 기술자 비트·로컬/중앙 불일치는 거부', () {
    final b = encodePackage(sample());
    final (l, c) = where(b, 'content.json');
    put16(b, l + 6, u16(b, l + 6) | 8);
    put16(b, c + 8, u16(b, c + 8) | 8);
    expect(failOf(b), PackageFail.unsafe);
    final b2 = encodePackage(sample());
    final (l2, _) = where(b2, 'content.json');
    put32(b2, l2 + 22, 999999999); // 로컬 크기만 다르게
    expect(failOf(b2), PackageFail.unsafe);
  });

  test('mimetype CRC 손상은 거부', () {
    final b = encodePackage(sample());
    final (l, c) = where(b, 'mimetype');
    put32(b, l + 14, 0);
    put32(b, c + 16, 0);
    expect(failOf(b), PackageFail.damaged);
  });

  test('그림이 아닌 자원은 이름 해시가 맞아도 거부', () {
    final junk = Uint8List.fromList([1, 2, 3]);
    final p = Package(TDoc(root: TNode(title: 'R')), {resourceName(junk, 'png'): junk});
    expect(failOf(encodePackage(p)), PackageFail.damaged);
  });

  test('형식 경계: 구간 장식이 있으면 manifest 2/2, 구조 연산으로 깨져 정리되면 1/1, 실행 취소면 다시 2', () {
    Map manifestOf(Uint8List b) => jsonDecode(utf8.decode(ZipDecoder().decodeBytes(b).findFile('manifest.json')!.content as List<int>)) as Map;
    final d = TDoc(root: TNode(title: 'R', children: [TNode(title: 'a'), TNode(title: 'b')]));
    final s = TreeSession(d, name: 'x');
    final r = s.doc.root;
    expect(manifestOf(encodePackage(Package(s.doc, const {}))), containsPair('formatVersion', 1));
    s.setRangeDeco(r.id, r.children[0].id, r.children[1].id, summary: () => '둘');
    final m2 = manifestOf(encodePackage(Package(s.doc, const {})));
    expect([m2['formatVersion'], m2['minReaderVersion']], [2, 2]);
    s.indent(r.children[1].id); // b가 a 밑으로 — 구간이 깨져 정리
    expect(s.doc.summaries, isEmpty);
    final m1 = manifestOf(encodePackage(Package(s.doc, const {})));
    expect([m1['formatVersion'], m1['minReaderVersion']], [1, 1]);
    s.undo();
    expect(s.doc.summaries.single['label'], '둘');
    expect(manifestOf(encodePackage(Package(s.doc, const {})))['minReaderVersion'], 2);
  });
}
