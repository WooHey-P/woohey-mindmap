// 그림 폴더 2단계(macOS·Windows·Linux, dart:io): 실제 임시 폴더 + 가짜 북마크 채널. 사용자 파일 없음.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/assets.dart';
import 'package:woohey_mindmap/file/io/io_access.dart';

final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('woohey_img_io_'));
  tearDown(() async => tmp.delete(recursive: true));

  group('채널 없음(Windows·Linux)', () {
    test('문서 폴더는 경로의 부모 — 묻지 않는다, 권한 granted', () async {
      final fa = IoAccess();
      final d = fa.knownParent(IoFile('${tmp.path}/a.md'))!;
      expect((d as IoDir).path, tmp.path);
      expect(await fa.dirPermission(d, write: true, request: false), Perm.granted);
    });

    test('Assets.save·read: assets/ 생성, 같은 그림 재사용, 기록 왕복', () async {
      final fa = IoAccess();
      final a = Assets(fa);
      final root = IoDir(tmp.path);
      final rel = await a.save(root, png, 'png');
      expect(File('${tmp.path}/$rel').readAsBytesSync(), png);
      expect(await a.save(root, png, 'png'), rel);
      expect(await a.read(root, rel.split('/')), png);
      final back = fa.dirFromRecord(fa.dirToRecord(root)) as IoDir;
      expect(back.path, tmp.path);
    });

    test('링크(심볼릭)인 assets 폴더·그림 파일은 거부(C2)', () async {
      final fa = IoAccess();
      final out = await Directory.systemTemp.createTemp('woohey_img_out_');
      addTearDown(() => out.delete(recursive: true));
      await Link('${tmp.path}/assets').create(out.path);
      await expectLater(Assets(fa).save(IoDir(tmp.path), png, 'png'), throwsA(isA<AccessError>()));
      expect(out.listSync(), isEmpty);
      await Link('${tmp.path}/assets').delete();
      await Directory('${tmp.path}/img').create();
      File('${out.path}/secret.png').writeAsBytesSync(png);
      await Link('${tmp.path}/img/x.png').create('${out.path}/secret.png');
      await expectLater(Assets(fa).read(IoDir(tmp.path), ['img', 'x.png']), throwsA(isA<AccessError>()));
    });

    test('문서 폴더 바로 아래 그림 링크도 거부', () async {
      final out = await Directory.systemTemp.createTemp('woohey_img_out_');
      addTearDown(() => out.delete(recursive: true));
      File('${out.path}/secret.png').writeAsBytesSync(png);
      await Link('${tmp.path}/x.png').create('${out.path}/secret.png');
      await expectLater(Assets(IoAccess()).read(IoDir(tmp.path), ['x.png']), throwsA(isA<AccessError>()));
    });

    test('20MB 넘는 그림은 읽기 전에 거부', () async {
      final f = File('${tmp.path}/big.png');
      final r = await f.open(mode: FileMode.write);
      await r.setPosition(maxImageBytes + 1);
      await r.writeByte(0);
      await r.close();
      await expectLater(Assets(IoAccess()).read(IoDir(tmp.path), ['big.png']), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'QuotaExceededError')));
    });

    test('하위 폴더 이름 검증: 구분자·콜론·점', () async {
      final fa = IoAccess();
      for (final n in ['..', '.', 'a/b', r'a\b', 'c:', '']) {
        await expectLater(fa.subdir(IoDir(tmp.path), n, create: true), throwsA(isA<AccessError>()), reason: n);
      }
    });
  });

  group('macOS 북마크 채널(가짜)', () {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;
    bool moved = false;
    setUp(() {
      calls = [];
      moved = false;
      messenger.setMockMethodCallHandler(bookmarkChannel, (c) async {
        calls.add(c);
        final a = c.arguments as Map;
        if (c.method == 'bookmark') return 'bm:${a['path']}';
        return moved ? {'moved': true} : <String, Object?>{};
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(bookmarkChannel, null));

    test('샌드박스: 부모를 묻지 않고 알 수 없다(null) — 폴더 고르기 필요', () {
      expect(IoAccess(bookmarks: bookmarkChannel).knownParent(IoFile('${tmp.path}/a.md')), isNull);
    });

    test('기록된 폴더 북마크를 재실행 뒤 한 번 해석해 접근, 옮겨졌으면 denied(다시 고르기)', () async {
      final rec = {'path': tmp.path, 'bookmark': 'bm:${tmp.path}'};
      final fa = IoAccess(bookmarks: bookmarkChannel);
      final d = fa.dirFromRecord(rec)!;
      expect(await fa.dirPermission(d, write: true, request: false), Perm.granted);
      expect(await fa.dirPermission(d, write: true, request: false), Perm.granted);
      expect(calls.where((c) => c.method == 'resolve'), hasLength(1));
      moved = true;
      final fa2 = IoAccess(bookmarks: bookmarkChannel);
      expect(await fa2.dirPermission(fa2.dirFromRecord(rec)!, write: false, request: false), Perm.denied);
    });

    test('기록에 북마크가 없으면 denied(이번 실행에서 고른 폴더가 아니면)', () async {
      final fa = IoAccess(bookmarks: bookmarkChannel);
      expect(await fa.dirPermission(IoDir(tmp.path), write: false, request: false), Perm.denied);
    });

    test('그림 파일에는 파일 북마크를 만들지 않는다(폴더 범위로 접근)', () async {
      final fa = IoAccess(bookmarks: bookmarkChannel);
      await Assets(fa).save(IoDir(tmp.path, bookmark: 'bm'), png, 'png');
      expect(calls.where((c) => c.method == 'bookmark'), isEmpty);
    });
  });
}
