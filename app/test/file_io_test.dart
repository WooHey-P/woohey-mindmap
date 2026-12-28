// io 구현(데스크톱): 시스템 임시 폴더 아래 이 테스트가 만든 폴더에서만 실제 읽기·쓰기·잠금. 사용자 파일은 건드리지 않는다.
// 피커(file_selector)는 띄우지 않는다 — 핸들(경로)을 직접 만든다.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/mindmap_core.dart';
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/flow.dart';
import 'package:woohey_mindmap/file/instance.dart';
import 'package:woohey_mindmap/file/io/io_access.dart';
import 'package:woohey_mindmap/file/io/io_instance.dart';
import 'package:woohey_mindmap/file/io/io_store.dart';
import 'package:woohey_mindmap/file/store.dart';

Uint8List b(String s, [bool bom = false]) => Uint8List.fromList([if (bom) ...[0xef, 0xbb, 0xbf], ...utf8.encode(s)]);

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('woohey_file_io_test_'));
  tearDown(() async => tmp.delete(recursive: true));

  test('IoAccess: 존재 확인·생성·읽기·쓰기(바이트 그대로, 남는 바이트·임시 파일 없음)·같은 파일 비교', () async {
    final fa = IoAccess();
    final dir = IoDir(tmp.path);
    expect(dir.name, tmp.path.split(Platform.pathSeparator).last);
    expect(await fa.existing(dir, 'a.md'), isNull);
    expect(await File('${tmp.path}/a.md').exists(), isFalse); // 존재 확인은 만들지 않는다
    final h = await fa.create(dir, 'a.md');
    expect(h.name, 'a.md');
    expect(await fa.readBytes(h), isEmpty);
    final orig = b('# 제목\r\n\r\n- a long title here\r\n', true);
    await fa.writeBytes(h, orig);
    expect(await fa.readBytes(h), orig);
    expect(await fa.create(dir, 'a.md').then(fa.readBytes), orig); // create는 기존 내용을 지우지 않는다
    await fa.writeBytes(h, b('# 제목\r\n'));
    expect(await File('${tmp.path}/a.md').readAsBytes(), b('# 제목\r\n'));
    expect(tmp.listSync().map((e) => e.path.split(Platform.pathSeparator).last), ['a.md']);
    final ex = await fa.existing(dir, 'a.md');
    expect(await fa.sameEntry(ex, h), isTrue);
    expect(await fa.sameEntry(IoFile('${tmp.path}/./a.md'), h), isTrue);
    expect(await fa.sameEntry(IoFile('${tmp.path}/b.md'), h), isFalse);
    expect(await fa.permission(h, write: true, request: false), Perm.granted);
    await Directory('${tmp.path}/sub.md').create();
    await expectLater(fa.existing(dir, 'sub.md'), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'TypeMismatchError')));
    await expectLater(fa.readBytes(IoFile('${tmp.path}/none.md')), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'NotFoundError')));
  });

  test('IoAccess: 심볼릭 링크는 링크를 유지하고 대상 파일에 쓴다', () async {
    if (Platform.isWindows) return;
    final fa = IoAccess();
    final real = File('${tmp.path}/real.md')..writeAsBytesSync(b('x\n'));
    await Link('${tmp.path}/link.md').create(real.path);
    await fa.writeBytes(IoFile('${tmp.path}/link.md'), b('y\n'));
    expect(FileSystemEntity.isLinkSync('${tmp.path}/link.md'), isTrue);
    expect(real.readAsBytesSync(), b('y\n'));
  });

  test('IoAccess: 원본을 가리키는 심볼릭 링크는 같은 파일(사본 위치로 원본을 덮어쓰지 않는다)', () async {
    if (Platform.isWindows) return;
    final fa = IoAccess();
    final orig = File('${tmp.path}/original.md')..writeAsBytesSync(b('# 원본\n'));
    await Link('${tmp.path}/alias.md').create(orig.path);
    expect(await fa.sameEntry(IoFile(orig.path), IoFile('${tmp.path}/alias.md')), isTrue);
    expect(await fa.sameEntry(IoFile('${tmp.path}/none.md'), IoFile(orig.path)), isFalse);

    // 「백업을 다른 이름으로 저장」에서 링크를 고르면 거부하고 다시 이름을 묻는다(원본·백업 그대로)
    final pa = _PickAccess(tmp)..next = IoFile(orig.path);
    final st = IoStore(() async => Directory('${tmp.path}/support'))..allowWrites();
    await st.putDoc(DocRec(docId: 'o', handle: IoFile(orig.path), lastOpenedAt: 1));
    await st.putBackup({'docId': 'o', 'rev': 1, 'text': '# 내 편집\n', 'baseHash': await hashBytes(b('# 기준선\n')), 'name': 'original', 'untitled': false, 'savedAt': 1});
    final host = _Host();
    final flow = FileFlow(host, pa, st)..active = true;
    final opening = flow.open();
    final d = await host.next();
    expect(d.$1, '백업한 편집이 있는데, 그 뒤 파일도 바뀌었습니다');
    d.$2('saveas');
    (await host.next()).$2('alias.md');
    final no = await host.next();
    expect(no.$1, '이 파일에는 쓸 수 없습니다');
    no.$2('ok');
    (await host.next()).$2(null); // 이름 입력 취소
    expect(await opening, isFalse);
    expect(orig.readAsBytesSync(), b('# 원본\n'));
    expect((await st.getBackup('o'))?['text'], '# 내 편집\n');
  });

  test('IoAccess: 이름이 길어도 임시 파일 + rename(하드 링크는 이전 내용 — 제자리 쓰기가 아님)', () async {
    if (Platform.isWindows) return;
    final file = File('${tmp.path}/${'a' * 250}.md')..writeAsBytesSync(b('원본'));
    final alias = '${tmp.path}/hardlink.md';
    expect((await Process.run('ln', [file.path, alias])).exitCode, 0);
    await IoAccess().writeBytes(IoFile(file.path), b('# 새 내용\n'));
    expect(file.readAsBytesSync(), b('# 새 내용\n'));
    expect(File(alias).readAsBytesSync(), b('원본'));
    expect(tmp.listSync().length, 2); // 임시 파일이 남지 않는다
  });

  test('IoAccess: 임시 파일을 못 만드는 폴더에서는 제자리에 정확한 바이트를 쓴다(짧아져도 꼬리 없음)', () async {
    if (Platform.isWindows) return;
    final sub = Directory('${tmp.path}/ro')..createSync();
    final file = File('${sub.path}/a.md')..writeAsBytesSync(b('긴 원래 내용입니다\r\n'));
    await Process.run('chmod', ['555', sub.path]);
    addTearDown(() => Process.run('chmod', ['755', sub.path]));
    if (await File('${sub.path}/probe').create().then((_) => true, onError: (_) => false)) return; // root 등 권한 검사가 없는 환경
    await IoAccess().writeBytes(IoFile(file.path), b('짧게\r\n', true));
    expect(file.readAsBytesSync(), b('짧게\r\n', true));
  });

  test('IoStore: 쓰기 허용 전 거부, 백업·문서·최근(10개) 왕복, v1 단일 editing 정규화, 재시작 뒤에도 남음', () async {
    Future<Directory> root() async => tmp;
    final st = IoStore(root);
    await expectLater(st.putBackup({'docId': 'd1'}), throwsStateError);
    st.allowWrites();
    final bk = <String, Object?>{
      'docId': 'd1',
      'rev': 3,
      'text': '# A\n',
      'baseHash': 'h',
      'name': 'a',
      'untitled': false,
      'meta': {'eol': '\r\n', 'bom': true},
      'editing': {'kind': 'title', 'pos': 0, 'check': 'A', 'text': 'AX'}, // 초기 v1 모양
      'savedAt': 1,
    };
    await st.putBackup(bk);
    final got = (await st.getBackup('d1'))!;
    expect(got['editing'], [
      {'kind': 'title', 'pos': 0, 'check': 'A', 'text': 'AX'},
    ]);
    expect(got['meta'], {'eol': '\r\n', 'bom': true});
    expect(await st.getBackup('none'), isNull);
    final h = IoFile('${tmp.path}/a.md');
    await st.putDoc(DocRec(docId: 'd1', handle: h, lastOpenedAt: 5));
    for (var i = 0; i < 12; i++) {
      await st.touchRecent(Recent(docId: 'r$i', name: 'f$i.md', handle: IoFile('${tmp.path}/f$i.md'), openedAt: 100 + i));
    }
    final st2 = IoStore(root); // 재시작
    expect((await st2.allBackups()).single['text'], '# A\n');
    expect((await st2.allDocs()).single.handle!.name, 'a.md');
    final rec = await st2.recent();
    expect(rec.length, 10);
    expect(rec.first.name, 'f11.md');
    expect(await docIdsFor(st2, IoAccess(), IoFile('${tmp.path}/a.md')), ['d1']);
    st2.allowWrites();
    await st2.deleteBackup('d1');
    expect(await st2.allBackups(), isEmpty);
    await expectLater(st2.getBackup('../x'), throwsArgumentError); // 저장소 밖 경로 금지
  });

  test('io 흐름: 실제 파일 열기 → 편집 저장(그 줄만·CRLF·BOM 유지) → 외부 변경 감지 → 다른 이름 저장', () async {
    final fa = _PickAccess(tmp);
    final st = IoStore(() async => Directory('${tmp.path}/support'))..allowWrites();
    final host = _Host();
    final flow = FileFlow(host, fa, st)..active = true;
    final file = File('${tmp.path}/a.md')..writeAsBytesSync(b('# 제목\r\n\r\n- 하나\r\n', true));
    fa.next = IoFile(file.path);
    expect(await flow.open(), isTrue);
    final s = host.s!;
    expect(await flow.save(), isTrue);
    expect(file.readAsBytesSync(), b('# 제목\r\n\r\n- 하나\r\n', true));
    final i = s.text.indexOf('하나');
    s.applyTextChange(ChangeSpec(from: i + 2, insert: '!'));
    expect(await flow.save(), isTrue);
    expect(file.readAsBytesSync(), b('# 제목\r\n\r\n- 하나!\r\n', true));
    file.writeAsBytesSync(b('외부\n'));
    s.applyTextChange(ChangeSpec(from: 0, insert: 'x'));
    final f = flow.save();
    final d = await host.next();
    expect(d.$1, '다른 앱에서 파일이 바뀌었습니다');
    d.$2('saveas');
    final n = await host.next(); // 이름 입력
    expect(n.$1, '저장할 파일 이름');
    n.$2('b.md');
    expect(await f, isTrue);
    expect(file.readAsBytesSync(), b('외부\n'));
    expect(File('${tmp.path}/b.md').readAsBytesSync(), b('x# 제목\r\n\r\n- 하나!\r\n', true));
    expect(flow.handle!.name, 'b.md');
    await flow.backupIdle();
    expect([for (final r in await st.recent()) r.name], ['b.md']); // 최근 목록은 문서 id 단위(문서가 b.md로 옮겨감)
  });

  test('IoInstance: 다른 프로세스가 쥐면 못 얻고(둘째 인스턴스 안내), 그 프로세스가 끝나면 waitApp으로 이어받는다 · 쥐면 다른 프로세스가 못 얻는다', () async {
    final support = Directory('${tmp.path}/support')..createSync();
    final lock = '${support.path}/app.lock';
    final probe = File('${tmp.path}/probe.dart')
      ..writeAsStringSync('''
import 'dart:io';
Future<void> main(List<String> a) async {
  final raf = await File(a[0]).open(mode: FileMode.append);
  try { await raf.lock(FileLock.exclusive); } on FileSystemException { stdout.writeln('busy'); return; }
  stdout.writeln('got');
  await stdout.flush();
  if (a.length > 1) await Future<void>.delayed(Duration(milliseconds: int.parse(a[1])));
}
''');
    final root = Platform.environment['FLUTTER_ROOT'];
    final dart = root != null ? '$root/bin/dart' : 'dart';

    // 1) 다른 프로세스가 잠금을 쥔 동안
    final holder = await Process.start(dart, [probe.path, lock, '1500']);
    final lines = holder.stdout.transform(utf8.decoder).transform(const LineSplitter()).asBroadcastStream();
    expect(await lines.first.timeout(const Duration(seconds: 60)), 'got');
    final inst = IoInstance(() async => support);
    expect(inst.busyTitle, appBusyTitle);
    expect(inst.busyTitle, '이미 다른 창에서 열려 있습니다. 그 창을 닫으면 여기서 이어집니다.');
    expect(await inst.acquireApp(), isFalse);
    final sw = Stopwatch()..start();
    await inst.waitApp().timeout(const Duration(seconds: 30)); // 그 프로세스가 끝나면 OS가 잠금을 푼다
    expect(await holder.exitCode, 0);
    expect(sw.elapsedMilliseconds, greaterThan(200));
    expect(await inst.acquireApp(), isTrue);

    // 2) 이 프로세스가 쥐고 있으면 다른 프로세스는 못 얻는다
    final r = await Process.run(dart, [probe.path, lock]);
    expect((r.stdout as String).trim(), 'busy');
  }, timeout: const Timeout(Duration(minutes: 2)));
}

class _PickAccess extends IoAccess {
  final Directory dir;
  IoFile? next;
  _PickAccess(this.dir);
  @override
  Future<FileHandle?> pickOpen() async => next;
  @override
  Future<DirHandle?> pickDir() async => IoDir(dir.path);
}

class _Host implements FlowHost {
  DocSession? s;
  final _q = <(String, void Function(String?))>[];
  Future<(String, void Function(String?))> next() async {
    for (var i = 0; i < 2000 && _q.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    return _q.removeAt(0);
  }

  Future<String?> _push(String title) {
    final c = Completer<String?>();
    _q.add((title, c.complete));
    return c.future;
  }

  @override
  Future<String?> ask(String title, String body, List<Btn> buttons) => _push(title);
  @override
  Future<String?> askText(String title, String body, String value, String okLabel) => _push(title);
  @override
  DocSession? session() => s;
  @override
  Future<void> load(DocSession x) async => s = x;
  @override
  List<Editing> drafts() => const [];
  @override
  void restoreDrafts(List<Editing> e) {}
  @override
  bool commitTitle() => true;
  @override
  bool applyNote() => true;
  @override
  bool hasDraft() => false;
  @override
  void toast(String msg) {}
  @override
  void announce(String msg) {}
  @override
  void status(SaveStatus st, String? warn, String fileName, BackupState? backup) {}
  @override
  void focusMap() {}
  @override
  Map<String, Object?> newMapLayout() => {'rainbow': true};
  @override
  void beginRootTitle() {}
  @override
  void welcomeChanged() {}
  @override
  void lock(bool on) {}
}
