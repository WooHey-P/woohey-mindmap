// 플랫폼 채널 파일 접근: 모바일(MobileAccess, `woohey_mindmap/file`)·macOS 북마크(IoAccess, `woohey_mindmap/bookmarks`)를
// 가짜 네이티브(TestDefaultBinaryMessengerBinding)로 검증하고, 플랫폼 문구(Wording)가 웹은 웹 문구·앱은 앱 문구인지 본다.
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

import 'file_flow_test.dart' show Dlg, Env, FakeHost;

Uint8List b(String s, [bool bom = false]) => Uint8List.fromList([if (bom) ...[0xef, 0xbb, 0xbf], ...utf8.encode(s)]);

/// 가짜 네이티브(iOS·Android 공통 계약): 문서 id → 바이트, 폴더는 'tree:docs' 하나
class FakeNative {
  final files = <String, Uint8List>{};
  final revoked = <String>{};
  final calls = <MethodCall>[];
  String? nextPick; // pickOpen이 고를 id(null = 취소)
  bool repickSame = true;
  bool noTruncate = false; // 덮어쓸 때 뒤를 자르지 않는 제공자

  static String nameOf(String id) => id.split('/').last;
  Map<String, Object?> info(String id) => {'id': id, 'name': nameOf(id), 'bookmark': 'bm:$id'};

  Future<Object?> handle(MethodCall c) async {
    calls.add(c);
    final a = (c.arguments as Map?) ?? const {};
    final id = a['id'] as String?;
    switch (c.method) {
      case 'pickOpen':
        return nextPick == null ? null : info(nextPick!);
      case 'pickDir':
        return {'id': 'tree:docs', 'name': 'docs'};
      case 'existing':
      case 'create':
        final child = '${a['dir']}/${a['name']}';
        if (a['name'] == 'sub.md') throw PlatformException(code: 'TypeMismatchError');
        if (c.method == 'create') files.putIfAbsent(child, () => Uint8List(0));
        return files.containsKey(child) ? info(child) : null;
      case 'read':
        if (revoked.contains(id)) throw PlatformException(code: 'NotAllowedError');
        final bytes = files[id];
        if (bytes == null) throw PlatformException(code: 'NotFoundError', message: 'gone');
        return bytes;
      case 'write':
        final bytes = a['bytes'] as Uint8List;
        final old = files[id];
        files[id!] = noTruncate && old != null && old.length > bytes.length ? Uint8List.fromList([...bytes, ...old.sublist(bytes.length)]) : Uint8List.fromList(bytes);
        return null;
      case 'permission':
        if (!revoked.contains(id)) return {'perm': 'granted'};
        if (a['request'] != true) return {'perm': 'prompt'};
        if (!repickSame) return {'perm': 'denied'};
        revoked.remove(id);
        return {'perm': 'granted', 'bookmark': 'bm2:$id'};
      case 'sameEntry':
        if (a['a'] == 'boom') throw PlatformException(code: 'NotReadableError');
        return a['a'] == a['b'];
    }
    throw MissingPluginException();
  }
}

class _AppAccess extends FakeAccess {
  @override
  Wording get wording => appWording;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FakeNative native;
  setUp(() {
    native = FakeNative();
    messenger.setMockMethodCallHandler(fileChannel, native.handle);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(fileChannel, null);
    messenger.setMockMethodCallHandler(bookmarkChannel, null);
  });

  group('MobileAccess(iOS·Android 채널)', () {
    test('열기·읽기·쓰기(바이트 그대로)·같은 파일', () async {
      final fa = MobileAccess();
      expect(await fa.pickOpen(), isNull); // 취소
      native.files['content://p/document/a.md'] = b('# 제목\r\n', true);
      native.nextPick = 'content://p/document/a.md';
      final h = (await fa.pickOpen())! as MobileFile;
      expect((h.id, h.name, h.bookmark), ('content://p/document/a.md', 'a.md', 'bm:content://p/document/a.md'));
      expect(await fa.readBytes(h), b('# 제목\r\n', true));
      final out = b('# 제목\r\n\r\n- 한글 ✓\r\n', true);
      await fa.writeBytes(h, out);
      final w = native.calls.lastWhere((c) => c.method == 'write');
      expect((w.arguments as Map)['bytes'], out); // 채널로 넘긴 바이트가 정확히 그 바이트
      expect((w.arguments as Map)['bookmark'], h.bookmark);
      expect(native.files[h.id], out);
      expect(await fa.sameEntry(h, MobileFile(h.id, 'x')), isTrue); // 같은 id는 채널을 부르지 않는다
      expect(await fa.sameEntry(h, MobileFile('content://p/document/b.md', 'b.md')), isFalse);
      expect(await fa.sameEntry(MobileFile('boom', 'x'), h), isNull); // 비교 실패 = 모름
      expect(await fa.sameEntry(h, null), isFalse);
      expect(fa.wording, same(appWording));
    });

    test('뒤를 자르지 않는 제공자: 다시 읽어 다르면 쓰기 실패로 알린다', () async {
      final fa = MobileAccess();
      native.files['u/a.md'] = b('긴 원래 내용입니다\n');
      native.noTruncate = true;
      await expectLater(fa.writeBytes(MobileFile('u/a.md', 'a.md'), b('짧게\n')), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'InvalidModificationError')));
    });

    test('권한 취소: 확인은 prompt, 요청해서 같은 파일을 다시 고르면 granted + 새 북마크, 다른 파일이면 denied', () async {
      final fa = MobileAccess();
      final h = MobileFile('u/a.md', 'a.md', bookmark: 'old');
      native.files['u/a.md'] = b('x');
      native.revoked.add('u/a.md');
      expect(await fa.permission(h, write: true, request: false), Perm.prompt);
      await expectLater(fa.readBytes(h), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'NotAllowedError')));
      native.repickSame = false;
      expect(await fa.permission(h, write: true, request: true), Perm.denied);
      native.repickSame = true;
      expect(await fa.permission(h, write: true, request: true), Perm.granted);
      expect(h.bookmark, 'bm2:u/a.md');
      expect((native.calls.last.arguments as Map)['write'], isTrue);
    });

    test('없는 파일: NotFoundError, 채널 없음: NotSupportedError', () async {
      final fa = MobileAccess();
      await expectLater(fa.readBytes(MobileFile('u/none.md', 'none.md')), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'NotFoundError')));
      messenger.setMockMethodCallHandler(fileChannel, null);
      await expectLater(fa.pickOpen(), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'NotSupportedError')));
    });

    test('폴더: 존재 확인은 만들지 않고, 만들기는 기존 내용을 지우지 않으며, 같은 이름의 폴더는 TypeMismatchError', () async {
      final fa = MobileAccess();
      final dir = (await fa.pickDir())!;
      expect(dir.name, 'docs');
      expect(await fa.existing(dir, 'a.md'), isNull);
      expect(native.files, isEmpty);
      final h = await fa.create(dir, 'a.md');
      expect(h.name, 'a.md');
      expect(await fa.readBytes(h), isEmpty);
      await fa.writeBytes(h, b('# A\n'));
      expect(await fa.create(dir, 'a.md').then(fa.readBytes), b('# A\n'));
      expect(await fa.sameEntry(await fa.existing(dir, 'a.md'), h), isTrue);
      await expectLater(fa.existing(dir, 'sub.md'), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'TypeMismatchError')));
    });

    test('흐름: 열기 → 저장(CRLF·BOM 유지) → 같은 이름이 있는 폴더에 다른 이름 저장은 먼저 묻는다 → 재시작 뒤 최근 파일·없는 파일', () async {
      final fa = MobileAccess();
      final st = FakeStore()..allowWrites();
      final host = FakeHost();
      final flow = FileFlow(host, fa, st)..active = true;
      native.files['u/a.md'] = b('# 제목\r\n\r\n- 하나\r\n', true);
      native.files['tree:docs/b.md'] = b('# 다른 파일\n');
      native.nextPick = 'u/a.md';
      expect(await flow.open(), isTrue);
      final s = host.s!;
      s.applyTextChange(ChangeSpec(from: s.text.indexOf('하나') + 2, insert: '!'));
      expect(await flow.save(), isTrue);
      expect(native.files['u/a.md'], b('# 제목\r\n\r\n- 하나!\r\n', true));
      final saving = flow.saveAs();
      Future<Dlg> next() async {
        for (var i = 0; i < 3000; i++) {
          if (host.pending.isNotEmpty) return host.pending.removeAt(0);
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        throw StateError('대화상자 없음');
      }

      (await next()).input('b.md');
      final same = await next();
      expect(same.title, '같은 이름의 파일이 이미 있습니다');
      same.choose('다른 이름');
      (await next()).input('c.md');
      expect(await saving, isTrue);
      expect(native.files['tree:docs/c.md'], b('# 제목\r\n\r\n- 하나!\r\n', true));
      expect(native.files['tree:docs/b.md'], b('# 다른 파일\n'));
      expect(flow.handle!.name, 'c.md');
      await flow.backupIdle();
      final recent = (await st.recent()).single;
      expect((recent.handle as MobileFile).bookmark, 'bm:tree:docs/c.md');

      native.files.remove('tree:docs/c.md');
      final host2 = FakeHost();
      final flow2 = FileFlow(host2, fa, st)..active = true;
      expect(await flow2.openRecent(recent), RecentOpen.missing);
    });
  });

  group('연결이 끊긴 백업', () {
    test('모바일: 같은 원본을 다시 고르면 같은 id → 같은 문서(백업 복구가 이어진다)', () async {
      final fa = MobileAccess();
      final st = FakeStore()..allowWrites();
      final host = FakeHost();
      native.files['content://p/document/a.md'] = b('# 기준선\n');
      native.nextPick = 'content://p/document/a.md';
      final flow = FileFlow(host, fa, st)..active = true;
      expect(await flow.open(), isTrue);
      final old = host.s!;
      old.applyTextChange(const ChangeSpec(from: 2, to: 5, insert: '편집'));
      flow.backup();
      await flow.backupIdle();
      final host2 = FakeHost();
      final flow2 = FileFlow(host2, fa, st)..active = true;
      final opening = flow2.open();
      for (var i = 0; i < 1000 && host2.pending.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final d = host2.pending.removeAt(0);
      expect(d.title, '저장하지 않은 편집이 있습니다');
      d.choose('복구');
      expect(await opening, isTrue);
      expect(host2.s!.docId, old.docId);
      expect(host2.s!.text, '# 편집\n');
    });

    test('최근 파일이 사라지면 그 문서의 백업은 첫 화면 「복구할 수 있는 새 맵」으로 옮긴다', () async {
      final e = Env();
      e.fa.set('a.md', b('# A\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.edit('A', 'AX');
      await e.flow.backupIdle();
      final e2 = await e.restart();
      final rec = (await e2.st.recent()).single;
      e2.fa.remove('a.md');
      expect(await e2.flow.openRecent(rec), RecentOpen.missing);
      expect(e2.backupOf(id), isNull);
      final moved = e2.st.backups.values.single;
      expect((moved['untitled'], moved['name'], moved['text']), (true, 'a 백업', '# AX\n'));
      expect(e2.host.welcomes, greaterThan(0));
    });
  });

  group('IoStore 핸들 기록', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp('woohey_channel_test_'));
    tearDown(() async => tmp.delete(recursive: true));

    test('모바일 {id, name, bookmark}·macOS {path, bookmark} 왕복', () async {
      final st = IoStore(() async => tmp)..allowWrites();
      await st.putDoc(DocRec(docId: 'm', handle: MobileFile('content://p/document/a.md', 'a.md', bookmark: 'bm'), lastOpenedAt: 1));
      await st.putDoc(DocRec(docId: 'd', handle: IoFile('/x/b.md', bookmark: 'mac'), lastOpenedAt: 2));
      await st.touchRecent(Recent(docId: 'm', name: 'a.md', handle: MobileFile('content://p/document/a.md', 'a.md'), openedAt: 3));
      final st2 = IoStore(() async => tmp);
      final docs = {for (final d in await st2.allDocs()) d.docId: d.handle};
      final m = docs['m']! as MobileFile, d = docs['d']! as IoFile;
      expect((m.id, m.name, m.bookmark), ('content://p/document/a.md', 'a.md', 'bm'));
      expect((d.path, d.bookmark), ('/x/b.md', 'mac'));
      final r = (await st2.recent()).single.handle as MobileFile;
      expect((r.name, r.bookmark), ('a.md', null));
    });
  });

  group('macOS 북마크(IoAccess)', () {
    late Directory tmp;
    late List<MethodCall> calls;
    String? stale; // resolve가 돌려줄 새 북마크
    bool moved = false;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('woohey_bookmark_test_');
      calls = [];
      stale = null;
      moved = false;
      messenger.setMockMethodCallHandler(bookmarkChannel, (c) async {
        calls.add(c);
        final a = c.arguments as Map;
        if (c.method == 'bookmark') return 'bm:${a['path']}';
        if (moved) return {'moved': true};
        return {'bookmark': ?stale};
      });
    });
    tearDown(() async => tmp.delete(recursive: true));

    test('만든 파일은 북마크를 갖고 저장소에 남는다 → 재시작 뒤 첫 파일 작업 전에 한 번 해석(오래되면 새 북마크로)', () async {
      final fa = IoAccess(bookmarks: bookmarkChannel);
      final h = await fa.create(IoDir(tmp.path), 'a.md') as IoFile;
      expect(h.bookmark, 'bm:${h.path}');
      expect((await fa.existing(IoDir(tmp.path), 'a.md') as IoFile).bookmark, 'bm:${h.path}');
      await fa.writeBytes(h, b('x\r\n'));
      expect(calls.where((c) => c.method == 'resolve'), hasLength(1)); // 같은 실행에서 만든 파일도 기록된 북마크로 한 번
      final st = IoStore(() async => Directory('${tmp.path}/support'))..allowWrites();
      await st.putDoc(DocRec(docId: 'd', handle: h, lastOpenedAt: 1));

      // 재시작
      calls.clear();
      stale = 'fresh';
      final fa2 = IoAccess(bookmarks: bookmarkChannel);
      final h2 = (await IoStore(() async => Directory('${tmp.path}/support')).allDocs()).single.handle! as IoFile;
      expect(h2.bookmark, 'bm:${h.path}');
      expect(await fa2.permission(h2, write: true, request: false), Perm.granted);
      expect(await fa2.readBytes(h2), b('x\r\n'));
      final resolves = calls.where((c) => c.method == 'resolve').toList();
      expect(resolves, hasLength(1)); // 실행마다 한 번
      expect(resolves.single.arguments, {'bookmark': 'bm:${h.path}', 'path': h.path});
      expect(h2.bookmark, 'fresh');
      expect(h2.toJson(), {'path': h.path, 'bookmark': 'fresh'});
    });

    test('옮겨진 파일은 접근을 열지 않는다(다음 작업에서 다시 해석) · 채널 없음(Windows·Linux)은 경로만', () async {
      final f = File('${tmp.path}/a.md')..writeAsBytesSync(b('a'));
      moved = true;
      final fa = IoAccess(bookmarks: bookmarkChannel);
      final h = IoFile(f.path, bookmark: 'bm');
      await fa.readBytes(h);
      await fa.readBytes(h);
      expect(calls.where((c) => c.method == 'resolve'), hasLength(2));
      calls.clear();
      final plain = IoAccess();
      final h2 = await plain.create(IoDir(tmp.path), 'b.md') as IoFile;
      expect(h2.bookmark, isNull);
      expect(h2.toJson(), {'path': h2.path});
      await plain.readBytes(IoFile(f.path, bookmark: 'bm'));
      expect(calls, isEmpty);
    });

    test('북마크를 만들지 못해도 파일은 쓸 수 있다', () async {
      messenger.setMockMethodCallHandler(bookmarkChannel, (c) async => throw PlatformException(code: 'NotAllowedError'));
      final fa = IoAccess(bookmarks: bookmarkChannel);
      final h = await fa.create(IoDir(tmp.path), 'a.md') as IoFile;
      expect(h.bookmark, isNull);
      await fa.writeBytes(h, b('y'));
      expect(File(h.path).readAsBytesSync(), b('y'));
    });
  });

  group('문구(Wording)', () {
    test('웹 문구는 고정값과 바이트 단위로 같다', () {
      // 문구가 의도치 않게 바뀌지 않게 고정값으로 대조한다
      expect(webWording.backupFailed, '브라우저 백업 실패 · 파일에 저장하세요');
      expect(webWording.linkFailed, '브라우저 백업 연결 실패 · 파일에 저장하세요');
      expect(webWording.discardLost, '브라우저 백업이 실패한 상태라 버리면 이 변경(적용 전 입력 포함)은 되돌릴 수 없습니다.');
      expect(webWording.discardKept, '브라우저 백업은 남아 있어 다음에 이 파일을 열 때 복구할 수 있습니다.');
      expect(webWording.storeTroubleTitle, '브라우저 백업을 확인하지 못했습니다');
      expect(webWording.restoreAfterWhen, '에 브라우저에 백업한 편집을 엽니다. 백업 이후 마지막 몇 글자는 없을 수 있습니다.');
      expect(webWording.permissionBody, '브라우저에서 저장 권한을 허용하면 바로 저장합니다.');
      expect(webWording.pickerError(const AccessError('SecurityError')), '브라우저가 파일 창을 막았습니다(SecurityError). 앞선 작업이 길어져 클릭이 만료됐을 수 있습니다. 다시 눌러 주세요.');
      expect(pickerError(const AccessError('AbortX')), '파일 창을 열지 못했습니다(AbortX). 다시 시도해 주세요.');
      expect(FakeAccess().wording, same(webWording));
    });

    test('앱 문구에는 「브라우저」·「탭」이 없고, io·모바일 접근은 앱 문구를 쓴다', () {
      for (final s in [
        appWording.backupFailed,
        appWording.linkFailed,
        appWording.discardLost,
        appWording.discardKept,
        appWording.storeTroubleTitle,
        appWording.restoreAfterWhen,
        appWording.permissionBody,
        appWording.pickerError(const AccessError('NotAllowedError')),
      ]) {
        expect(s.contains('브라우저') || s.contains('탭'), isFalse, reason: s);
      }
      expect(appWording.pickerError(const AccessError('NotAllowedError')), '파일 창을 열지 못했습니다(NotAllowedError). 다시 시도해 주세요.');
      expect(IoAccess().wording, same(appWording));
      expect(IoAccess().permissionBody, appWording.permissionBody);
      expect(MobileAccess().wording, same(appWording));
    });

    test('흐름은 접근의 문구를 쓴다: 앱에서 백업 실패 경고·복구 대화상자·피커 오류', () async {
      final e = Env(_AppAccess());
      e.fa.set('a.md', b('# A\n'));
      e.fa.queue.add('a.md');
      expect(await e.flow.open(), isTrue);
      e.st.failBackup = true;
      e.s.applyTextChange(const ChangeSpec(from: 2, insert: 'x'));
      e.flow.backup();
      await e.flow.backupIdle();
      expect(e.host.last?.warn, '앱 저장소 백업 실패 · 파일에 저장하세요');
      e.st.failBackup = false;
      e.flow.backup();
      await e.flow.backupIdle();
      final e2 = await e.restart();
      e2.fa.queue.add('a.md');
      final opening = e2.flow.open();
      final d = await e2.dlg('저장하지 않은 편집이 있습니다');
      expect(d.body, endsWith('에 앱 저장소에 백업한 편집을 엽니다. 백업 이후 마지막 몇 글자는 없을 수 있습니다.'));
      d.choose('복구');
      expect(await opening, isTrue);
      e2.fa.pickerFail = 'NotAllowedError';
      final saving = e2.flow.saveAs();
      final p = await e2.dlg('파일 창을 열지 못했습니다');
      expect(p.body, '파일 창을 열지 못했습니다(NotAllowedError). 다시 시도해 주세요.');
      p.choose('확인');
      expect(await saving, isFalse);
    });
  });
}
