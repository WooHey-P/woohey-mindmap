// 데이터 손실 가장자리: 제자리 쓰기 실패·되돌리기 실패의 정직한 안내, 제자리 쓰기 사본
// (write-guard)과 다음 실행 기록, 모바일 쓰기 되돌리기, Android 권한 재요청 URI, 예전·모르는 핸들 기록 관용.
// 실제 파일은 이 테스트가 만든 임시 폴더에서만. 네이티브는 가짜 채널(FakeNative).
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/mindmap_core.dart';
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/flow.dart';
import 'package:woohey_mindmap/file/io/io_access.dart';
import 'package:woohey_mindmap/file/io/io_store.dart';
import 'package:woohey_mindmap/file/mobile/mobile_access.dart';
import 'package:woohey_mindmap/file/store.dart';

import 'file_channel_test.dart' show FakeNative, b;
import 'file_flow_test.dart' show Env, FakeHost, sha;

Matcher _err(String name) => throwsA(isA<AccessError>().having((e) => e.name, 'name', name));

/// 임시 파일을 못 만드는 폴더(제자리 쓰기로 떨어진다) + 대상 파일의 처음 [failures]번 쓰기는 1바이트만 쓰고 실패
final class _Faults extends IOOverrides {
  _Faults(this.target, this.failures);
  final String target;
  int failures;
  int writes = 0;

  @override
  File createFile(String path) {
    final f = super.createFile(path);
    if (path.endsWith('.tmp')) return _NoTmp(f);
    return path == target ? _Partial(f, this) : f;
  }
}

class _NoTmp implements File {
  _NoTmp(this.file);
  final File file;
  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async => throw const FileSystemException('임시 파일 생성 실패');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Partial implements File {
  _Partial(this.file, this.faults);
  final File file;
  final _Faults faults;
  @override
  String get path => file.path;
  @override
  Future<String> resolveSymbolicLinks() => file.resolveSymbolicLinks();
  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) async {
    faults.writes++;
    if (faults.failures > 0) {
      faults.failures--;
      await file.writeAsBytes(bytes.take(1).toList(), flush: true);
      throw const FileSystemException('부분 쓰기 실패');
    }
    return file.writeAsBytes(bytes, mode: mode, flush: flush);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// 다음 [damage]번 쓰기는 1바이트만 남기고 damagedError(앱 플랫폼 제자리 쓰기 + 되돌리기 실패)
class _DamagingAccess extends FakeAccess {
  int damage = 0;
  @override
  Wording get wording => appWording;
  @override
  Future<void> writeBytes(FileHandle h, Uint8List bytes) async {
    if (damage > 0) {
      damage--;
      files[h.name] = Uint8List.fromList(bytes.take(1).toList());
      throw const AccessError(damagedError);
    }
    return super.writeBytes(h, bytes);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('woohey_recovery_test_'));
  tearDown(() async {
    messenger.setMockMethodCallHandler(fileChannel, null);
    await tmp.delete(recursive: true);
  });

  group('데스크톱 제자리 쓰기(IoAccess)', () {
    late String target;
    late Directory support;
    final original = b('# 기존 내용\r\n', true);
    setUp(() async {
      target = await (await File('${tmp.path}/original.md').writeAsBytes(original)).resolveSymbolicLinks();
      support = Directory('${tmp.path}/support');
    });
    List<FileSystemEntity> guards() {
      final d = Directory('${support.path}/$writeGuardDir');
      return d.existsSync() ? d.listSync() : [];
    }

    Future<void> write(int failures, List<int> bytes) =>
        IOOverrides.runWithIOOverrides(() => IoAccess(guardRoot: () async => support).writeBytes(IoFile(target), Uint8List.fromList(bytes)), _Faults(target, failures));

    test('성공: 정확한 바이트(짧아져도 꼬리 없음)를 쓰고 확인한 뒤 사본을 지운다', () async {
      await write(0, b('짧게\n'));
      expect(File(target).readAsBytesSync(), b('짧게\n'));
      expect(guards(), isEmpty);
    });

    test('쓰기 실패 → 원래 바이트로 되돌림: 원래 오류, 원본 그대로, 사본 지움', () async {
      await expectLater(write(1, b('# 새 내용\n')), _err('NotReadableError'));
      expect(File(target).readAsBytesSync(), original);
      expect(guards(), isEmpty);
    });

    test('쓰기 실패 + 되돌리기도 실패: OriginalDamagedError, 사본(원래 바이트)은 남고 다음 실행의 저장소에 기록된다', () async {
      final sameRun = IoStore(() async => support);
      await expectLater(write(99, b('# 새 내용\n')), _err(damagedError));
      expect(File(target).readAsBytesSync(), original.take(1).toList()); // 잘린 원본
      final bak = guards().whereType<File>().singleWhere((f) => f.path.endsWith('.bak'));
      expect(bak.readAsBytesSync(), original);
      final meta = jsonDecode(File(bak.path.replaceFirst(RegExp(r'\.bak$'), '.json')).readAsStringSync()) as Map;
      expect(meta['path'], target);
      expect(await sameRun.writeGuards(), isEmpty); // 이번 실행이 만든 사본은 지난 실행의 것이 아니다

      await Future<void>.delayed(const Duration(milliseconds: 2));
      final next = await IoStore(() async => support).writeGuards();
      expect(meta['name'], 'original.md');
      expect([for (final g in next) (g.id, g.name, g.path, g.at)], [(bak.path, 'original.md', target, meta['at'])]);
      expect(await IoStore(() async => support).writeGuards(), hasLength(1)); // 두 번 기록하지 않는다
      expect(bak.existsSync(), isTrue); // 지우지 않는다
    });
  });

  group('흐름: 손상됐을 수 있음을 정직하게', () {
    test('저장: 「손상됐을 수 있습니다」 안내, 다시 시도는 쓰다 만 내용을 충돌 없이 덮어쓴다', () async {
      final e = Env(_DamagingAccess());
      final fa = e.fa as _DamagingAccess;
      e.fa.set('a.md', b('# A\n\n- x\n'));
      await e.open('a.md');
      e.edit('- x', '- xy');
      fa.damage = 1;
      final f = e.flow.save();
      final d = await e.dlg('파일에 저장하지 못했습니다');
      expect(d.body, '편집 내용은 그대로 있습니다. 「a.md」에 쓰다가 실패했고 원래 내용으로 되돌리지 못해 그 파일이 손상됐을 수 있습니다. 다른 이름으로 저장해 편집을 먼저 지키세요.');
      expect(d.labels, ['취소', '다른 이름으로 저장', '다시 시도']);
      d.choose('다시 시도');
      expect(await f, isTrue);
      await e.noDialog();
      expect(e.fa.get('a.md'), b('# A\n\n- xy\n'));
    });

    test('다른 이름으로 기존 파일 덮어쓰기: 「바뀌지 않았습니다」라고 하지 않고, 다시 시도는 그 파일에 쓴다', () async {
      final e = Env(_DamagingAccess());
      final fa = e.fa as _DamagingAccess;
      e.fa.set('a.md', b('# A\n'));
      e.fa.set('b.md', b('B\n'));
      await e.open('a.md');
      e.edit('A', 'AX');
      fa.damage = 1;
      final f = e.flow.saveAs();
      await e.saveName('b.md');
      (await e.dlg('같은 이름의 파일이 이미 있습니다')).choose('덮어쓰기…');
      (await e.dlg()).choose('덮어쓰기');
      final d = await e.dlg('파일에 저장하지 못했습니다');
      expect(d.body, contains('「b.md」에 쓰다가 실패했고 원래 내용으로 되돌리지 못해 그 파일이 손상됐을 수 있습니다'));
      expect(d.body, isNot(contains('바뀌지 않았습니다')));
      d.choose('다시 시도');
      expect(await f, isTrue);
      expect(e.fa.get('b.md'), b('# AX\n'));
      expect(e.handleName, 'b.md');
      expect(e.fa.get('a.md'), b('# A\n'));
    });
  });

  group('모바일 쓰기 되돌리기(MobileAccess)', () {
    late FakeNative native;
    var failWrites = 0;
    const id = 'content://p/document/a.md';
    final original = b('긴 원래 내용입니다\r\n', true);
    setUp(() {
      native = FakeNative()..files[id] = Uint8List.fromList(original);
      failWrites = 0;
      // "wt"·FileHandle 제자리 쓰기 도중 실패: 1바이트만 남기고 오류
      messenger.setMockMethodCallHandler(fileChannel, (c) async {
        if (c.method == 'write' && failWrites > 0) {
          failWrites--;
          native.files[id] = Uint8List.fromList((c.arguments as Map)['bytes'].take(1).toList() as List<int>);
          throw PlatformException(code: 'NotReadableError');
        }
        return native.handle(c);
      });
    });

    test('쓰기 실패 → 원래 바이트를 다시 써서 확인: 원래 오류, 원본 그대로', () async {
      failWrites = 1;
      await expectLater(MobileAccess().writeBytes(MobileFile(id, 'a.md'), b('짧게\n')), _err('NotReadableError'));
      expect(native.files[id], original);
    });

    test('되돌리기도 실패: OriginalDamagedError', () async {
      failWrites = 99;
      await expectLater(MobileAccess().writeBytes(MobileFile(id, 'a.md'), b('짧게\n')), _err(damagedError));
    });

    test('뒤를 자르지 않는 제공자: 불일치 → 원래 바이트로 되돌리고 InvalidModificationError', () async {
      native.noTruncate = true;
      await expectLater(MobileAccess().writeBytes(MobileFile(id, 'a.md'), b('짧게\n')), _err('InvalidModificationError'));
      expect(native.files[id], original);
    });

    test('원래 바이트를 읽지 못하면 쓰지 않는다', () async {
      native.revoked.add(id);
      await expectLater(MobileAccess().writeBytes(MobileFile(id, 'a.md'), b('짧게\n')), _err('NotAllowedError'));
      expect(native.calls.where((c) => c.method == 'write'), isEmpty);
    });
  });

  test('Android 권한 재요청: 다시 고른 단일 문서 URI에만 권한이 생기면 핸들이 그 URI로 바뀌고 저장도 그 URI에', () async {
    const tree = 'content://p/tree/docs/document/docs%2Fa.md', doc = 'content://p/document/docs%2Fa.md';
    final native = FakeNative()
      ..files[tree] = b('# A\n')
      ..nextPick = tree;
    messenger.setMockMethodCallHandler(fileChannel, (c) async {
      final a = c.arguments as Map?;
      if (c.method == 'permission' && a?['id'] == tree && native.revoked.contains(tree) && a?['request'] == true) {
        native.calls.add(c);
        native.files[doc] = native.files[tree]!; // 같은 문서
        return {'perm': 'granted', 'id': doc};
      }
      return native.handle(c);
    });
    final host = FakeHost();
    final flow = FileFlow(host, MobileAccess(), FakeStore()..allowWrites())..active = true;
    expect(await flow.open(), isTrue);
    host.s!.applyTextChange(const ChangeSpec(from: 2, insert: 'X'));
    native.revoked.add(tree); // 트리 권한이 사라짐(Kotlin has(tree) = false)
    final saving = flow.save();
    for (var i = 0; i < 1000 && host.pending.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    final d = host.pending.removeAt(0);
    expect(d.title, '파일 저장 권한이 필요합니다');
    d.choose('권한 다시 요청');
    expect(await saving, isTrue);
    expect((flow.handle! as MobileFile).id, doc);
    final w = native.calls.lastWhere((c) => c.method == 'write');
    expect((w.arguments as Map)['id'], doc);
    expect(native.files[doc], b('# XA\n'));
  });

  group('저장소 기록 관용(IoStore)', () {
    test('모르는·예전 핸들 모양과 깨진 레코드는 전체 읽기를 막지 않고, 모르는 핸들은 그대로 다시 쓴다', () async {
      final d = Directory('${tmp.path}/store')..createSync(recursive: true);
      File('${d.path}/docs.json').writeAsStringSync(jsonEncode([
        {'docId': 'old', 'handle': {'path': '/x/a.md'}, 'lastOpenedAt': 1},
        {'docId': 'u', 'handle': {'weird': true}, 'lastOpenedAt': 'x'},
        {'docId': 7},
        'junk',
      ]));
      File('${d.path}/recent.json').writeAsStringSync(jsonEncode([
        {'docId': 'u', 'name': 'u.md', 'handle': {'weird': true}, 'openedAt': 2},
        {'docId': 'n', 'handle': {'id': 3}},
      ]));
      final st = IoStore(() async => tmp)..allowWrites();
      final docs = {for (final r in await st.allDocs()) r.docId: r};
      expect(docs.keys, ['old', 'u']);
      expect(docs['old']!.handle, isA<IoFile>());
      expect(docs['u']!.handle, isA<UnknownFile>());
      expect(docs['u']!.lastOpenedAt, 0);
      final recent = await st.recent();
      expect([for (final r in recent) (r.docId, r.name, r.handle is UnknownFile)], [('u', 'u.md', true), ('n', '', true)]);
      await st.putDoc(const DocRec(docId: 'new', lastOpenedAt: 3));
      final raw = jsonDecode(File('${d.path}/docs.json').readAsStringSync()) as List;
      expect(raw.firstWhere((o) => o is Map && o['docId'] == 'u')['handle'], {'weird': true});
      // 모르는 핸들 = 없는 파일
      final fa = MobileAccess();
      expect(await fa.sameEntry(docs['u']!.handle, MobileFile('x', 'x')), isFalse);
      expect(await fa.permission(docs['u']!.handle!, write: false, request: true), Perm.granted);
      await expectLater(fa.readBytes(docs['u']!.handle!), _err('NotFoundError'));
      await expectLater(IoAccess().readBytes(docs['u']!.handle!), _err('NotFoundError'));
      expect(await IoAccess().sameEntry(MobileFile('x', 'x'), IoFile('/x/a.md')), isFalse);
    });

    for (final legacy in [false, true]) {
      test('모바일 다시 열기: 백업이 이어지고, 예전 데스크톱 모양 기록=$legacy이어도 「백업을 확인하지 못했습니다」 없이 열며 그 백업은 사라진 최근 파일로 첫 화면에 남는다', () async {
        final native = FakeNative();
        messenger.setMockMethodCallHandler(fileChannel, native.handle);
        const id = 'content://p/document/a.md';
        final baseline = b('# 기준선\n');
        native.files[id] = Uint8List.fromList(baseline);
        native.nextPick = id;
        final store = IoStore(() async => tmp)..allowWrites();
        String docId;
        if (legacy) {
          docId = 'legacy';
          final oldPath = IoFile('${tmp.path}/old-cache/a.md');
          await store.putDoc(DocRec(docId: docId, handle: oldPath, lastOpenedAt: 1));
          await store.putRecent(Recent(docId: docId, name: 'a.md', handle: oldPath, openedAt: 1));
          await store.putBackup({'docId': docId, 'rev': 1, 'text': '# 편집\n', 'baseHash': await sha(baseline), 'name': 'a', 'untitled': false, 'savedAt': 1});
        } else {
          final host = FakeHost();
          final flow = FileFlow(host, MobileAccess(), store)..active = true;
          expect(await flow.open(), isTrue);
          docId = host.s!.docId;
          host.s!.applyTextChange(const ChangeSpec(from: 2, to: 5, insert: '편집'));
          flow.backup();
          await flow.backupIdle();
        }
        final st2 = IoStore(() async => tmp)..allowWrites();
        final host2 = FakeHost();
        final flow2 = FileFlow(host2, MobileAccess(), st2)..active = true;
        native.nextPick = id;
        final opening = flow2.open();
        if (!legacy) {
          for (var i = 0; i < 1000 && host2.pending.isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          final d = host2.pending.removeAt(0);
          expect(d.title, '저장하지 않은 편집이 있습니다');
          d.choose('복구');
          expect(await opening, isTrue);
          expect((host2.s!.docId, host2.s!.text), (docId, '# 편집\n'));
          await flow2.backupIdle();
          return;
        }
        expect(await opening, isTrue);
        expect(host2.pending, isEmpty);
        expect(host2.s!.text, '# 기준선\n');
        await flow2.backupIdle();
        final rec = (await st2.recent()).singleWhere((r) => r.docId == docId);
        final host3 = FakeHost();
        final flow3 = FileFlow(host3, MobileAccess(), st2)..active = true;
        expect(await flow3.openRecent(rec), RecentOpen.missing);
        final untitled = (await st2.allBackups()).where((x) => x['untitled'] == true).single;
        expect((untitled['name'], untitled['text']), ('a 백업', '# 편집\n'));
      });
    }
  });
}
