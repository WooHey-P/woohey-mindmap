// 제자리 쓰기 사본(write-guard)의 모바일 수명, 저장소 목록·바이트·버리기 API, 첫 화면 흐름
// (원본 사본 다른 이름으로 저장 · 버리기…). 실제 파일은 이 테스트가 만든 임시 폴더에서만, 네이티브는 가짜 채널(FakeNative).
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/flow.dart' show BtnKind;
import 'package:woohey_mindmap/file/io/io_access.dart';
import 'package:woohey_mindmap/file/io/io_store.dart';
import 'package:woohey_mindmap/file/mobile/mobile_access.dart';
import 'package:woohey_mindmap/file/store.dart';

import 'file_channel_test.dart' show FakeNative, b;
import 'file_flow_test.dart' show Env;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp, support;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('woohey_guard_test_');
    support = Directory('${tmp.path}/support');
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(fileChannel, null);
    await tmp.delete(recursive: true);
  });

  List<File> guardFiles() {
    final d = Directory('${support.path}/$writeGuardDir');
    return d.existsSync() ? d.listSync().whereType<File>().toList() : [];
  }

  group('모바일 제자리 쓰기 사본(MobileAccess guardRoot)', () {
    late FakeNative native;
    var failWrites = 0;
    const id = 'content://p/document/a.md';
    final original = b('긴 원래 내용입니다\r\n', true);
    final writes = <int>[]; // 쓰기 호출 때 사본 파일 수
    setUp(() {
      native = FakeNative()..files[id] = Uint8List.fromList(original);
      failWrites = 0;
      writes.clear();
      messenger.setMockMethodCallHandler(fileChannel, (c) async {
        if (c.method == 'write') {
          writes.add(guardFiles().length);
          if (failWrites > 0) {
            failWrites--;
            native.files[id] = Uint8List.fromList((c.arguments as Map)['bytes'].take(1).toList() as List<int>);
            throw PlatformException(code: 'NotReadableError');
          }
        }
        return native.handle(c);
      });
    });
    MobileAccess fa() => MobileAccess(guardRoot: () async => support);

    test('쓰기 전에 사본을 만들고, 확인된 쓰기 뒤 지운다', () async {
      await fa().writeBytes(MobileFile(id, 'a.md'), b('짧게\n'));
      expect(native.files[id], b('짧게\n'));
      expect(writes, [2]); // 첫 쓰기 때 .bak + .json이 이미 있다
      expect(guardFiles(), isEmpty);
    });

    test('쓰기 실패 → 되돌림: 원래 오류, 사본 지움', () async {
      failWrites = 1;
      await expectLater(fa().writeBytes(MobileFile(id, 'a.md'), b('짧게\n')), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'NotReadableError')));
      expect(native.files[id], original);
      expect(guardFiles(), isEmpty);
    });

    test('되돌리기도 실패: 사본(원래 바이트·이름)은 남고, 다음 실행의 저장소가 기록 → 바이트 그대로 → 버리면 사본·기록 모두 지움', () async {
      failWrites = 99;
      final sameRun = IoStore(() async => support)..allowWrites();
      await expectLater(fa().writeBytes(MobileFile(id, 'a.md'), b('짧게\n')), throwsA(isA<AccessError>().having((e) => e.name, 'name', damagedError)));
      final bak = guardFiles().singleWhere((f) => f.path.endsWith('.bak'));
      expect(bak.readAsBytesSync(), original);
      final meta = jsonDecode(File(bak.path.replaceFirst(RegExp(r'\.bak$'), '.json')).readAsStringSync()) as Map;
      expect((meta['path'], meta['name']), (id, 'a.md'));
      expect(await sameRun.writeGuards(), isEmpty); // 이번 실행이 만든 사본은 다음 실행에서

      await Future<void>.delayed(const Duration(milliseconds: 2));
      final next = IoStore(() async => support)..allowWrites();
      final g = (await next.writeGuards()).single;
      expect((g.id, g.name, g.path, g.at), (bak.path, 'a.md', id, meta['at']));
      expect(await next.guardBytes(g), original);
      expect(bak.existsSync(), isTrue); // 목록에 올려도 자동으로 지우지 않는다

      await next.deleteGuard(g);
      expect(guardFiles(), isEmpty);
      expect(await next.writeGuards(), isEmpty);
      expect(await IoStore(() async => support).writeGuards(), isEmpty); // 다시 기록되지 않는다
    });

    test('guardRoot 없음(테스트·지원 폴더 없음): 사본 없이 쓴다', () async {
      await MobileAccess().writeBytes(MobileFile(id, 'a.md'), b('짧게\n'));
      expect(native.files[id], b('짧게\n'));
      expect(Directory('${support.path}/$writeGuardDir').existsSync(), isFalse);
    });
  });

  group('IoStore 사본 API', () {
    test('사본 폴더 밖을 가리키는 기록은 읽지도 지우지도 않는다, 쓰기 허용 전에는 지우지 않는다', () async {
      final user = File('${tmp.path}/user.md')..writeAsStringSync('# 내 파일\n');
      Directory('${support.path}/store').createSync(recursive: true);
      Directory('${support.path}/$writeGuardDir').createSync(); // `../..`가 실제로 사용자 파일을 가리키게
      File('${support.path}/store/write-guards.json').writeAsStringSync(jsonEncode([
        {'path': user.path, 'bak': user.path, 'at': 1},
        {'path': '/x/old.md', 'bak': '${support.path}/$writeGuardDir/../../user.md', 'at': 2},
        {'bak': 'junk'},
      ]));
      final st = IoStore(() async => support);
      final gs = await st.writeGuards();
      expect([for (final g in gs) (g.name, g.at)], [('user.md', 1), ('old.md', 2)]); // 이름 없는 예전 기록은 경로의 끝
      await expectLater(st.deleteGuard(gs[0]), throwsStateError);
      st.allowWrites();
      for (final g in gs) {
        await expectLater(st.guardBytes(g), throwsArgumentError);
        await expectLater(st.deleteGuard(g), throwsArgumentError);
      }
      expect(user.readAsStringSync(), '# 내 파일\n');
      expect(await st.writeGuards(), hasLength(2));
    });

    // 사본 폴더에 놓인 링크는 따라가지 않는다: 읽기는 거부, 버리기는 링크만 지운다
    void log(List<Map<String, Object?>> l) {
      Directory('${support.path}/store').createSync(recursive: true);
      File('${support.path}/store/write-guards.json').writeAsStringSync(jsonEncode(l));
    }

    test('사본 폴더 안의 파일 링크: 밖의 파일을 읽지 않고, 버리면 링크만 지운다', () async {
      final user = File('${tmp.path}/user.md')..writeAsStringSync('# 내 파일\n');
      final gd = Directory('${support.path}/$writeGuardDir')..createSync(recursive: true);
      Link('${gd.path}/x.bak').createSync(user.path);
      log([{'path': '/x/a.md', 'bak': '${gd.path}/x.bak', 'at': 1}]);
      final st = IoStore(() async => support)..allowWrites();
      final g = (await st.writeGuards()).single;
      await expectLater(st.guardBytes(g), throwsArgumentError);
      await st.deleteGuard(g);
      expect(FileSystemEntity.typeSync('${gd.path}/x.bak', followLinks: false), FileSystemEntityType.notFound);
      expect(user.readAsStringSync(), '# 내 파일\n');
      expect(await st.writeGuards(), isEmpty);
    });

    test('폴더 링크: 사본 폴더 안의 폴더 링크는 링크만, 사본 폴더 자체가 링크면 읽지도 지우지도 않는다', () async {
      final out = Directory('${tmp.path}/out')..createSync();
      final victim = File('${out.path}/x.bak')..writeAsStringSync('밖');
      File('${out.path}/x.json').writeAsStringSync('{}');
      final gd = Directory('${support.path}/$writeGuardDir')..createSync(recursive: true);
      Link('${gd.path}/d.bak').createSync(out.path);
      log([{'path': '/x/d.md', 'bak': '${gd.path}/d.bak', 'at': 1}]);
      var st = IoStore(() async => support)..allowWrites();
      await st.deleteGuard((await st.writeGuards()).single);
      expect(FileSystemEntity.typeSync('${gd.path}/d.bak', followLinks: false), FileSystemEntityType.notFound);
      expect(out.listSync(), hasLength(2));

      gd.deleteSync();
      Link(gd.path).createSync(out.path); // write-guard → 밖의 폴더
      log([{'path': '/x/a.md', 'bak': '${gd.path}/x.bak', 'at': 1}]);
      st = IoStore(() async => support)..allowWrites();
      final g = (await st.writeGuards()).single;
      await expectLater(st.guardBytes(g), throwsArgumentError);
      await expectLater(st.deleteGuard(g), throwsArgumentError);
      expect(victim.readAsStringSync(), '밖');
      expect(File('${out.path}/x.json').existsSync(), isTrue);
    });

    test('사본을 지운 뒤 저장소 기록을 고치지 못해도 지운 것으로(목록에서도 빠진다)', () async {
      final gd = Directory('${support.path}/$writeGuardDir')..createSync(recursive: true);
      File('${gd.path}/x.bak').writeAsStringSync('원래');
      log([{'path': '/x/a.md', 'bak': '${gd.path}/x.bak', 'at': 1}]);
      final st = IoStore(() async => support)..allowWrites();
      final g = (await st.writeGuards()).single;
      final store = '${support.path}/store';
      Process.runSync('chmod', ['555', store]); // write-guards.json 교체(임시 파일 쓰기) 실패
      try {
        await st.deleteGuard(g);
        expect(File('${gd.path}/x.bak').existsSync(), isFalse);
        expect(await st.writeGuards(), isEmpty);
      } finally {
        Process.runSync('chmod', ['755', store]);
      }
    });

    test('깨진 기록(.json) 하나는 「이름 없는 사본」으로, 나머지 사본은 이름 그대로 — 아무것도 지우지 않는다', () async {
      final gd = Directory('${support.path}/$writeGuardDir')..createSync(recursive: true);
      final past = DateTime(2026, 12, 1, 9);
      for (final n in ['a', 'b', 'c']) {
        File('${gd.path}/$n.bak')
          ..writeAsStringSync(n)
          ..setLastModifiedSync(past);
      }
      File('${gd.path}/a.json').writeAsStringSync(jsonEncode({'path': '/x/a.md', 'name': 'a.md', 'at': 1}));
      File('${gd.path}/b.json').writeAsStringSync('{"path": "/x/b.m'); // 쓰다 잘림
      File('${gd.path}/c.json').writeAsStringSync(jsonEncode({'path': '/x/c.md', 'name': 'c.md', 'at': 2}));
      final gs = await IoStore(() async => support).writeGuards();
      expect([for (final g in gs) g.name]..sort(), ['a.md', 'c.md', unnamedGuardName]);
      expect(File('${gd.path}/b.json').existsSync(), isTrue);
      expect(File('${gd.path}/b.bak').existsSync(), isTrue);
    });

    test('이름 없는 사본: 기록이 깨졌거나·모양이 다르거나·없는 일반 파일 .bak — 시각은 .bak 수정 시각, 바이트 그대로, '
        '버리면 사본·기록 모두. 링크·폴더·이번 실행이 만든 사본은 목록에 없다', () async {
      final user = File('${tmp.path}/user.md')..writeAsStringSync('# 내 파일\n');
      final gd = Directory('${support.path}/$writeGuardDir')..createSync(recursive: true);
      final t1 = DateTime(2026, 12, 1, 9), t2 = DateTime(2026, 12, 2, 9);
      File('${gd.path}/b.bak')
        ..writeAsBytesSync([0xef, 0xbb, 0xbf, 0xff, 0x00, 0x0d])
        ..setLastModifiedSync(t1);
      File('${gd.path}/b.json').writeAsStringSync('{"path": "/x/b.m'); // 쓰다 잘림
      File('${gd.path}/m.bak')
        ..writeAsStringSync('모양 다름')
        ..setLastModifiedSync(t2);
      File('${gd.path}/m.json').writeAsStringSync(jsonEncode({'name': 'm.md'})); // path·at 없음
      File('${gd.path}/n.bak')
        ..writeAsStringSync('기록 없음')
        ..setLastModifiedSync(t2);
      Link('${gd.path}/l.bak').createSync(user.path); // 밖의 파일 링크
      Link('${gd.path}/k.json').createSync(user.path);
      File('${gd.path}/k.bak')
        ..writeAsStringSync('기록이 링크')
        ..setLastModifiedSync(t2); // 기록이 링크면 읽지 않고 이름 없는 사본으로
      Directory('${gd.path}/d.bak').createSync();
      File('${gd.path}/now.bak')
        ..writeAsStringSync('이번 실행')
        ..setLastModifiedSync(DateTime.now().add(const Duration(hours: 1)));
      final st = IoStore(() async => support)..allowWrites();
      String base(String p) => p.split(Platform.pathSeparator).last;
      final gs = (await st.writeGuards())..sort((a, b) => base(a.id).compareTo(base(b.id)));
      expect([for (final g in gs) (base(g.id), g.name, g.path, g.at)], [
        ('b.bak', unnamedGuardName, '', t1.millisecondsSinceEpoch),
        ('k.bak', unnamedGuardName, '', t2.millisecondsSinceEpoch),
        ('m.bak', unnamedGuardName, '', t2.millisecondsSinceEpoch),
        ('n.bak', unnamedGuardName, '', t2.millisecondsSinceEpoch),
      ]);
      expect(await st.guardBytes(gs[0]), [0xef, 0xbb, 0xbf, 0xff, 0x00, 0x0d]);
      await st.deleteGuard(gs[0]);
      expect(File('${gd.path}/b.bak').existsSync(), isFalse);
      expect(File('${gd.path}/b.json').existsSync(), isFalse);
      await st.deleteGuard(gs[1]); // 기록 링크는 링크만 지운다
      expect(FileSystemEntity.typeSync('${gd.path}/k.json', followLinks: false), FileSystemEntityType.notFound);
      expect(user.readAsStringSync(), '# 내 파일\n');
      expect(await st.writeGuards(), hasLength(2));
      expect(await IoStore(() async => support).writeGuards(), hasLength(2)); // 다음 실행에 다시 기록되지 않는다(중복 없음)
      expect(FileSystemEntity.typeSync('${gd.path}/l.bak', followLinks: false), FileSystemEntityType.link);
      expect(File('${gd.path}/now.bak').existsSync(), isTrue);
    });

    // 반례 두 개
    test('기록(.json) 자리가 폴더면: 이름 없는 사본으로 보이고, 버리면 .bak만 지운다(폴더는 없는 기록으로 — 건드리지 않음)', () async {
      final gd = Directory('${support.path}/$writeGuardDir')..createSync(recursive: true);
      File('${gd.path}/u.bak')
        ..writeAsStringSync('원래')
        ..setLastModifiedSync(DateTime(2026, 12, 1, 9));
      Directory('${gd.path}/u.json').createSync();
      final st = IoStore(() async => support)..allowWrites();
      final g = (await st.writeGuards()).single;
      expect((g.id, g.name), ('${gd.path}/u.bak', unnamedGuardName));
      await st.deleteGuard(g);
      expect(File('${gd.path}/u.bak').existsSync(), isFalse);
      expect(Directory('${gd.path}/u.json').existsSync(), isTrue);
      expect(await st.writeGuards(), isEmpty);
      expect(await IoStore(() async => support).writeGuards(), isEmpty);
    });

    test('올바른 기록(.json)이 있어도 .bak이 링크면 목록에 올리지 않는다(읽지도 않음)', () async {
      final user = File('${tmp.path}/user.md')..writeAsStringSync('# 내 파일\n');
      final gd = Directory('${support.path}/$writeGuardDir')..createSync(recursive: true);
      Link('${gd.path}/s.bak').createSync(user.path);
      File('${gd.path}/s.json').writeAsStringSync(jsonEncode({'path': '/x/s.md', 'name': 's.md', 'at': 1}));
      expect(await IoStore(() async => support).writeGuards(), isEmpty);
      expect(user.readAsStringSync(), '# 내 파일\n');
      expect(FileSystemEntity.typeSync('${gd.path}/s.bak', followLinks: false), FileSystemEntityType.link);
    });

    test('기본 Store(웹)는 사본이 없다', () async {
      expect(await _Plain().writeGuards(), isEmpty);
    });
  });

  group('흐름: 원본 사본 다른 이름으로 저장 · 버리기…', () {
    final raw = [0xef, 0xbb, 0xbf, ...utf8.encode('# 원래\r\n- 가\n'), 0xff, 0x00]; // BOM·혼합 줄바꿈·UTF-8 아닌 바이트

    test('보관한 바이트 그대로 고른 이름에 쓰고, 같은 이름이면 먼저 묻는다. 사본은 남긴다', () async {
      final e = Env();
      e.st.addGuard('g1', 'a.md', '/x/a.md', 1, raw);
      e.fa.set('a (원본 사본).md', b('있던 파일\n'));
      final g = (await e.st.writeGuards()).single;
      final f = e.flow.saveGuardCopy(g);
      final n = await e.dlg('저장할 파일 이름');
      expect(n.value, 'a (원본 사본).md');
      n.input('a (원본 사본).md');
      final same = await e.dlg('같은 이름의 파일이 이미 있습니다');
      expect(same.start, '다른 이름');
      same.choose('다른 이름');
      await e.saveName('복원.md');
      expect(await f, isTrue);
      expect(e.fa.get('복원.md'), raw);
      expect(e.fa.get('a (원본 사본).md'), b('있던 파일\n'));
      expect(e.host.toasts.last, '「복원.md」에 원본 사본을 저장했습니다.');
      expect(e.st.guards.keys, ['g1']); // 자동 삭제 없음
      expect(e.st.docs, isEmpty); // 문서·최근 기록을 만들지 않는다
      expect(e.st.recents, isEmpty);
    });

    test('폴더 취소는 아무것도 쓰지 않고, 사본을 읽지 못하면 알린다', () async {
      final e = Env();
      e.st.addGuard('g1', 'a.md', '/x/a.md', 1, raw);
      final g = (await e.st.writeGuards()).single;
      e.fa.dirCancel = true;
      expect(await e.flow.saveGuardCopy(g), isFalse);
      expect(e.fa.files, isEmpty);
      e.st.guards.clear();
      final f = e.flow.saveGuardCopy(g);
      final d = await e.dlg('원본 사본을 읽지 못했습니다');
      expect(d.body, '「a.md」의 원본 사본을 앱 저장소에서 읽지 못해 아무것도 쓰지 않았습니다(오류). 사본은 그대로 두었습니다.');
      d.choose('확인');
      expect(await f, isFalse);
      expect(e.fa.dirPicks, 1);
    });

    test('버리기…: 취소가 시작 포커스, 취소하면 남고 확인하면 지운다', () async {
      final e = Env();
      e.st.addGuard('g1', 'a.md', '/x/a.md', 1, raw);
      final g = (await e.st.writeGuards()).single;
      var f = e.flow.discardGuard(g);
      var d = await e.dlg('원본 사본을 버릴까요?');
      expect(d.body, '「a.md」의 저장 전 내용 사본입니다. 버리면 되돌릴 수 없습니다. 파일은 바뀌지 않습니다.');
      expect(d.labels, ['취소', '원본 사본 버리기']);
      expect(d.start, '취소');
      expect(d.buttons!.last.kind, BtnKind.danger);
      d.choose('취소');
      expect(await f, isFalse);
      expect(e.st.guards, hasLength(1));
      f = e.flow.discardGuard(g);
      (await e.dlg('원본 사본을 버릴까요?')).choose('원본 사본 버리기');
      expect(await f, isTrue);
      expect(e.st.guards, isEmpty);
    });

    test('버리기 실패: 사본은 그대로라고 알린다', () async {
      final e = Env();
      e.st.addGuard('g1', 'a.md', '/x/a.md', 1, raw);
      final g = (await e.st.writeGuards()).single;
      e.st.failStore = true;
      final f = e.flow.discardGuard(g);
      (await e.dlg('원본 사본을 버릴까요?')).choose('원본 사본 버리기');
      final info = await e.dlg('원본 사본을 버리지 못했습니다');
      expect(info.body, '사본은 그대로 두었습니다(오류).');
      info.choose('확인');
      e.st.failStore = false;
      expect(await f, isFalse);
      expect(e.st.guards, hasLength(1));
    });
  });
}

class _Plain extends Store {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
