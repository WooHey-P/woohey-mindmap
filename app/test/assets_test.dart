import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/assets.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/map/map_images.dart';

final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3]);

void main() {
  group('safeRelPath(C1)', () {
    test('허용: 상대 경로, 인코딩된 공백·한글', () {
      expect(safeRelPath('assets/a.png'), ['assets', 'a.png']);
      expect(safeRelPath('img/%EC%82%AC%EC%A7%84%201.png'), ['img', '사진 1.png']);
      expect(safeRelPath('a.png'), ['a.png']);
      expect(safeRelPath('img/없음.png'), ['img', '없음.png']); // 날 글자 한글(인코딩 안 된 md 링크)
      expect(safeRelPath('img/사진%201.png'), ['img', '사진 1.png']);
    });
    test('거부: 원격·scheme·절대·탈출·디코딩 뒤 역슬래시·콜론·NUL·query·fragment·잘못된 UTF-8', () {
      for (final u in [
        'https://x.com/a.png', '//x.com/a.png', 'data:image/png;base64,AA', 'file:///etc/a.png', '/abs/a.png', 'C:/a.png',
        '../a.png', 'a/../b.png', './a.png', 'a//b.png', r'a\b.png', 'img/%2e%2e%5c%2e%2e%5csecret.png', 'img/%2E%2E/x.png',
        'a%2Fb.png', 'a%3Ab.png', 'a%00.png', 'a.png?x=1', 'a.png#f', 'a%FF.png', '',
      ]) {
        expect(safeRelPath(u), isNull, reason: u);
      }
    });
  });

  test('sniffImage: 헤더로 판정, 확장자 무시', () {
    expect(sniffImage(png), 'png');
    expect(sniffImage(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])), 'jpg');
    expect(sniffImage(Uint8List.fromList('GIF89a..'.codeUnits)), 'gif');
    expect(sniffImage(Uint8List.fromList('RIFF\x00\x00\x00\x00WEBPVP8 '.codeUnits)), 'webp');
    expect(sniffImage(Uint8List.fromList('<svg>'.codeUnits)), isNull);
  });

  test('imageDims: PNG·GIF·JPEG·WebP 헤더 크기', () {
    final p = Uint8List.fromList([...png.sublist(0, 8), 0, 0, 0, 13, ...'IHDR'.codeUnits, 0, 0, 1, 64, 0, 0, 0, 200]);
    expect(imageDims(p), (320, 200));
    expect(imageDims(Uint8List.fromList([...'GIF89a'.codeUnits, 160, 0, 240, 0])), (160, 240));
    // SOI, APP0(len 4), SOF0(len 11: precision, h=480, w=640)
    expect(imageDims(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, 0xFF, 0xC0, 0, 11, 8, 1, 224, 2, 128, 3, 0, 0, 0])), (640, 480));
    final vp8x = Uint8List(30)..setAll(0, 'RIFF'.codeUnits)..setAll(8, 'WEBPVP8X'.codeUnits)..setAll(24, [99, 0, 0, 49, 0, 0]);
    expect(imageDims(vp8x), (100, 50));
    expect(imageDims(Uint8List.fromList('<svg>'.codeUnits)), isNull);
  });

  test('imageMarkdown·joinNote', () {
    expect(imageMarkdown('assets/a.png'), '![](assets/a.png)');
    expect(imageMarkdown('img/a b.png'), '![](<img/a b.png>)');
    expect(joinNote('', 'X'), 'X');
    expect(joinNote('메모\n\n', 'X'), '메모\n\nX');
  });

  group('Assets.save(C3)', () {
    late FakeAccess fa;
    late Assets a;
    final root = FakeDir();
    setUp(() {
      fa = FakeAccess();
      a = Assets(fa);
    });

    test('처음: assets/ 만들고 해시 16자 이름으로 쓴다, 같은 그림은 다시 쓰지 않는다', () async {
      final rel = await a.save(root, png, 'png');
      expect(rel, matches(RegExp(r'^assets/[0-9a-f]{16}\.png$')));
      expect(fa.get(rel), png);
      final w = fa.writes;
      expect(await a.save(root, png, 'png'), rel);
      expect(fa.writes, w);
    });

    test('같은 이름의 다른 그림은 덮어쓰지 않고 전체 해시 이름으로', () async {
      final rel = await a.save(root, png, 'png');
      final other = Uint8List.fromList([9, 9, 9]);
      fa.set(rel, other);
      final rel2 = await a.save(root, png, 'png');
      expect(rel2, matches(RegExp(r'^assets/[0-9a-f]{64}\.png$')));
      expect(fa.get(rel), other);
      expect(fa.get(rel2), png);
    });

    test('빈 파일(이전 실패 잔재)도 다른 내용 — 건드리지 않고 전체 해시 이름으로', () async {
      final rel = await a.save(root, png, 'png');
      fa.set(rel, []);
      final rel2 = await a.save(root, png, 'png');
      expect(rel2, matches(RegExp(r'^assets/[0-9a-f]{64}\.png$')));
      expect(fa.get(rel), isEmpty);
    });

    test('LRU: 이번 투영이 쓰는 그림은 64장이 넘어도 내보내지 않는다', () async {
      var loads = 0;
      final m = MapImages(onChange: () {}, scope: () => 's', loader: (_) async {
        loads++;
        return const ImageMissing();
      });
      for (var round = 0; round < 3; round++) {
        m.beginFrame();
        for (var i = 0; i < 70; i++) {
          m.get('assets/$i.png');
        }
        await Future<void>.delayed(Duration.zero);
      }
      expect(loads, 70); // 처음 한 번씩만
      m.dispose();
    });

    test('LRU: 앞에 그림 하나가 늘어도 기존 그림을 다시 읽지 않는다', () async {
      var loads = 0;
      final m = MapImages(onChange: () {}, scope: () => 's', loader: (_) async {
        loads++;
        return const ImageMissing();
      });
      void frame(List<String> paths) {
        m.beginFrame();
        paths.forEach(m.get);
      }

      final base = [for (var i = 0; i < 70; i++) 'assets/$i.png'];
      frame(base);
      await Future<void>.delayed(Duration.zero);
      frame(['assets/new.png', ...base]);
      await Future<void>.delayed(Duration.zero);
      frame(['assets/new.png', ...base]);
      await Future<void>.delayed(Duration.zero);
      expect(loads, 71);
      m.dispose();
    });

    test('두 이름 모두 다른 내용이면 실패(아무것도 덮어쓰지 않음)', () async {
      final short = await a.save(root, png, 'png');
      final long = short.replaceFirst(RegExp(r'[0-9a-f]{16}'), '') ;
      expect(long, isNotEmpty);
      fa.set(short, [1]);
      final full = (await a.save(root, png, 'png'));
      fa.set(full, [2]);
      await expectLater(a.save(root, png, 'png'), throwsA(isA<AccessError>()));
      expect(fa.get(short), [1]);
      expect(fa.get(full), [2]);
    });

    test('폴더를 못 만들면 오류, 쓰기 실패면 오류', () async {
      fa.fail = 'mkdir';
      await expectLater(a.save(root, png, 'png'), throwsA(isA<AccessError>()));
      fa.fail = 'write';
      await expectLater(a.save(root, png, 'png'), throwsA(isA<AccessError>()));
    });

    test('read: 20MB 넘는 그림은 읽지 않고 거부(readBytes 0회)', () async {
      fa.set('assets/big.png', Uint8List(maxImageBytes + 1));
      fa.dirs.add('assets/');
      final before = fa.reads;
      await expectLater(a.read(root, ['assets', 'big.png']), throwsA(isA<AccessError>()));
      expect(fa.reads, before);
    });

    test('save: 같은 이름의 크기 다른 파일은 읽지 않고 다음 이름으로', () async {
      final rel = await a.save(root, png, 'png');
      fa.set(rel, Uint8List(png.length + 5));
      final before = fa.reads;
      await a.save(root, png, 'png');
      expect(fa.reads - before, 2); // 새 파일 생성 직후 확인 + 쓴 뒤 확인만(기존 파일은 안 읽음)
    });

    test('read: 조각을 따라 읽고, 없으면 null', () async {
      final rel = await a.save(root, png, 'png');
      expect(await a.read(root, rel.split('/')), png);
      expect(await a.read(root, ['assets', 'nope.png']), isNull);
      expect(await a.read(root, ['nodir', 'x.png']), isNull);
    });
  });
}
