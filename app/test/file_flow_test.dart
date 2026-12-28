// 파일 흐름(열기·저장·다른 이름·백업·복구) 테스트.
// 메모리 FakeAccess·FakeStore(lib/file/fake.dart)만 쓴다 — 실제 파일 없음.
// 대화상자는 FakeHost가 기록하고 테스트가 버튼 이름으로 답한다(버튼 순서·시작 포커스도 단언).
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/flow.dart';
import 'package:woohey_mindmap/file/store.dart';

List<int> bytes(String s, [bool bom = false]) => [if (bom) ...[0xef, 0xbb, 0xbf], ...utf8.encode(s)];

class Dlg {
  final String title;
  final String body;
  final List<Btn>? buttons; // null = askText
  final String? value;
  final Completer<String?> _c = Completer();
  Dlg(this.title, this.body, this.buttons, [this.value]);
  List<String> get labels => [for (final b in buttons!) b.label];
  String? get start => buttons!.where((b) => b.start).map((b) => b.label).firstOrNull;
  void choose(String label) => _c.complete(buttons!.firstWhere((b) => b.label == label).value);
  void input(String v) => _c.complete(v);
  void cancel() => _c.complete(null);
}

class FakeHost implements FlowHost {
  DocSession? s;
  List<Editing> draftList = [];
  final restored = <List<Editing>>[];
  final toasts = <String>[];
  final announces = <String>[];
  final pending = <Dlg>[];
  bool locked = false;
  bool Function() applyNoteFn = () => true;
  ({SaveStatus st, String? warn, String name, BackupState? bs})? last;
  int welcomes = 0;
  int rootTitles = 0;

  @override
  DocSession? session() => s;
  @override
  Future<void> load(DocSession x) async {
    s = x;
    draftList = []; // 이전 세션의 입력란·드로어는 닫는다
  }
  @override
  List<Editing> drafts() => [...draftList];
  @override
  void restoreDrafts(List<Editing> e) {
    restored.add(e);
    draftList = [...e];
  }

  @override
  bool commitTitle() => true;
  @override
  bool applyNote() => applyNoteFn();
  @override
  bool hasDraft() => draftList.isNotEmpty;
  @override
  void toast(String msg) => toasts.add(msg);
  @override
  void announce(String msg) => announces.add(msg);
  @override
  void status(SaveStatus st, String? warn, String fileName, BackupState? backup) => last = (st: st, warn: warn, name: fileName, bs: backup);
  @override
  void focusMap() {}
  @override
  Map<String, Object?> newMapLayout() => {'rainbow': true};
  @override
  void beginRootTitle() => rootTitles++;
  @override
  void welcomeChanged() => welcomes++;
  @override
  void lock(bool on) => locked = on;
  @override
  Future<String?> ask(String title, String body, List<Btn> buttons) {
    final d = Dlg(title, body, buttons);
    pending.add(d);
    return d._c.future;
  }

  @override
  Future<String?> askText(String title, String body, String value, String okLabel) {
    final d = Dlg(title, body, null, value);
    pending.add(d);
    return d._c.future;
  }
}

int _clock = DateTime.now().millisecondsSinceEpoch;

class Env {
  final FakeAccess fa;
  final FakeStore st;
  final host = FakeHost();
  late final FileFlow flow;
  Env([FakeAccess? fa, FakeStore? st]) : fa = fa ?? FakeAccess(), st = st ?? FakeStore() {
    flow = FileFlow(host, this.fa, this.st, now: () => ++_clock); // 같은 밀리초에 열어도 순서가 갈리게
    flow.active = true;
    this.st.allowWrites();
  }

  /// 「탭을 닫고 새로 연다」: 같은 파일·저장소, 새 흐름·화면
  Future<Env> restart() async {
    await flow.backupIdle();
    return Env(fa, st);
  }

  DocSession get s => host.s!;
  String? get text => host.s?.text;
  SaveStatus? get status => host.last?.st;
  BackupState? get bstate => host.last?.bs;
  String? get handleName => flow.handle?.name;
  Backup? backupOf(String id) => st.backups[id];

  /// 다음 대화상자(없으면 실패)
  Future<Dlg> dlg([String? title]) async {
    for (var i = 0; i < 3000; i++) {
      if (host.pending.isNotEmpty) {
        final d = host.pending.removeAt(0);
        if (title != null) expect(d.title, title);
        return d;
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    throw StateError('대화상자가 뜨지 않았습니다');
  }

  Future<void> noDialog() async {
    await pumpEventQueue();
    expect(host.pending.map((d) => d.title), isEmpty);
  }

  /// 맵 편집 한 번(앱처럼 트랜잭션마다 백업·상태)
  void edit(String from, String to) {
    final i = s.text.indexOf(from);
    expect(i, greaterThanOrEqualTo(0), reason: '「$from」 없음');
    s.applyTextChange(ChangeSpec(from: i, to: i + from.length, insert: to));
    flow.backup();
    flow.refresh();
  }

  void setDrafts(List<Editing> d) {
    host.draftList = d;
    flow.backup();
    flow.refresh();
  }

  /// ⌘O로 파일 열기(대화상자 없이 열리는 경우)
  Future<void> open(String name) async {
    fa.queue.add(name);
    expect(await flow.open(), isTrue);
    expect(handleName, name);
  }

  /// 저장 위치 이름 입력에 이름을 넣는다(폴더 선택은 가짜 피커가 바로 돌려준다)
  Future<void> saveName(String name) async => (await dlg('저장할 파일 이름')).input(name);
}

Future<String> sha(List<int> b) => hashBytes(Uint8List.fromList(b));

void main() {
  test('SHA-256 기준값', () {
    expect(sha256Hex(Uint8List(0)), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    expect(sha256Hex(Uint8List.fromList(utf8.encode('abc'))), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    expect(sha256Hex(Uint8List.fromList(List.filled(1000, 0x61))), '41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3');
  });

  test('koWhen = ko-KR 월·일·시(2자리)·분', () {
    expect(koWhen(DateTime(2026, 11, 28, 21, 4).millisecondsSinceEpoch), '11. 28. 오후 09:04');
    expect(koWhen(DateTime(2026, 1, 2, 0, 5).millisecondsSinceEpoch), '1. 2. 오전 12:05');
  });

  test('무변경 저장은 바이트 그대로(CRLF·BOM), 편집 저장은 그 줄만·형식 유지, 실행 취소로 원래대로면 「저장 안 됨」 해제', () async {
    final e = Env();
    final orig = bytes('# 제목\r\n\r\n- 하나\r\n- 둘\r\n', true);
    e.fa.set('a.md', orig);
    await e.open('a.md');
    expect(e.status, SaveStatus.saved);
    expect(e.flow.fileName, 'a.md');
    expect(await e.flow.save(), isTrue);
    expect(e.fa.get('a.md'), orig);
    expect(e.fa.writes, 1);
    e.edit('하나', '하나!');
    expect(e.status, SaveStatus.dirty);
    expect(await e.flow.save(), isTrue);
    expect(e.status, SaveStatus.saved);
    expect(e.fa.get('a.md'), bytes('# 제목\r\n\r\n- 하나!\r\n- 둘\r\n', true));
    cmd.undo(e.s);
    e.flow.refresh();
    expect(e.status, SaveStatus.dirty);
    cmd.redo(e.s);
    e.flow.refresh();
    expect(e.status, SaveStatus.saved);
  });

  test('외부 변경: 4선택지(순서·시작 포커스) — 취소는 아무것도 안 씀, 다른 이름으로 저장은 원본 그대로', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    e.edit('- x', '- xy');
    final ext = bytes('# A\n\n- x\n- 외부\n');
    e.fa.set('a.md', ext);
    var f = e.flow.save();
    var d = await e.dlg('다른 앱에서 파일이 바뀌었습니다');
    expect(d.labels, ['취소', '덮어쓰기…', '파일 다시 열기…', '다른 이름으로 저장']);
    expect(d.start, '다른 이름으로 저장');
    expect(e.host.announces.last, '다른 앱에서 파일이 바뀌었습니다.');
    d.choose('취소');
    expect(await f, isFalse);
    expect(e.fa.get('a.md'), ext);
    expect(e.status, SaveStatus.dirty);
    f = e.flow.save();
    (await e.dlg('다른 앱에서 파일이 바뀌었습니다')).choose('다른 이름으로 저장');
    await e.saveName('b.md');
    expect(await f, isTrue);
    expect(e.status, SaveStatus.saved);
    expect(e.fa.get('b.md'), bytes('# A\n\n- xy\n'));
    expect(e.fa.get('a.md'), ext);
    expect(e.flow.fileName, 'b.md');
  });

  test('덮어쓰기는 재확인(시작 포커스 취소)하고, 확인한 그 외부 버전에만 유효(그 사이 또 바뀌면 처음부터)', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    e.edit('- x', '- xy');
    e.fa.set('a.md', bytes('v1\n'));
    final f = e.flow.save();
    (await e.dlg()).choose('덮어쓰기…');
    final c = await e.dlg('다른 앱의 변경을 덮어쓸까요?');
    expect(c.labels, ['취소', '덮어쓰기']);
    expect(c.start, '취소');
    e.fa.set('a.md', bytes('v2\n')); // 확인하는 사이 또 바뀜
    c.choose('덮어쓰기');
    (await e.dlg('다른 앱에서 파일이 바뀌었습니다')).choose('덮어쓰기…');
    expect(e.fa.get('a.md'), bytes('v2\n'));
    (await e.dlg('다른 앱의 변경을 덮어쓸까요?')).choose('덮어쓰기');
    expect(await f, isTrue);
    expect(e.status, SaveStatus.saved);
    expect(e.fa.get('a.md'), bytes('# A\n\n- xy\n'));
  });

  test('외부 변경 → 파일 다시 열기…(재확인) → 디스크 내용, 내 편집·백업은 버림', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    final id = e.s.docId;
    e.edit('- x', '- xy');
    await e.flow.backupIdle();
    expect(e.backupOf(id)?['text'], '# A\n\n- xy\n');
    e.fa.set('a.md', bytes('# A\n\n- 외부\n'));
    final f = e.flow.save();
    (await e.dlg()).choose('파일 다시 열기…');
    (await e.dlg('내 편집을 버리고 파일을 다시 열까요?')).choose('버리고 다시 열기');
    expect(await f, isTrue);
    expect(e.text, '# A\n\n- 외부\n');
    expect(e.status, SaveStatus.saved);
    await e.flow.backupIdle();
    expect(e.backupOf(id), isNull);
    expect(e.s.docId, id);
  });

  test('저장 중 편집하면 저장 뒤에도 「저장 안 됨」, 파일은 시작 시점 원문, 백업은 남음', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    final id = e.s.docId;
    e.fa.delay = const Duration(milliseconds: 60);
    e.edit('- x', '- x1');
    final f = e.flow.save();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(e.status, SaveStatus.saving);
    e.edit('- x1', '- x12');
    expect(await f, isTrue);
    expect(e.status, SaveStatus.dirty);
    expect(e.fa.get('a.md'), bytes('# A\n\n- x1\n'));
    expect(e.text, '# A\n\n- x12\n');
    await e.flow.backupIdle();
    expect(e.backupOf(id)?['text'], '# A\n\n- x12\n');
  });

  for (final fail in ['write', 'close']) {
    test('$fail 실패: abort·편집 유지·백업 유지·「저장 실패 · 다시 시도」', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.fa.fail = fail;
      e.edit('- x', '- xy');
      var f = e.flow.save();
      final d = await e.dlg('파일에 저장하지 못했습니다');
      expect(d.labels, ['취소', '다른 이름으로 저장', '다시 시도']);
      expect(d.start, '다시 시도');
      expect(e.fa.aborts, 1);
      d.choose('취소');
      expect(await f, isFalse);
      expect(e.status, SaveStatus.failed);
      expect(e.host.announces.last, '저장 실패. 편집 내용이 남아 있습니다.');
      expect(e.fa.get('a.md'), bytes('# A\n\n- x\n'));
      expect(e.text, '# A\n\n- xy\n');
      await e.flow.backupIdle();
      expect(e.backupOf(id)?['text'], '# A\n\n- xy\n');
      e.fa.fail = null;
      f = e.flow.save(); // 상단 바 「다시 시도」
      expect(await f, isTrue);
      expect(e.status, SaveStatus.saved);
      expect(e.fa.get('a.md'), bytes('# A\n\n- xy\n'));
      await e.flow.backupIdle();
      expect(e.backupOf(id), isNull);
    });
  }

  test('권한 없음 → 권한 다시 요청 → 거부면 저장 실패(파일 불변), 허용되면 저장', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    e.fa.perm['a.md'] = Perm.prompt;
    e.fa.requestResult = Perm.denied;
    e.edit('- x', '- xy');
    var f = e.flow.save();
    var d = await e.dlg('파일 저장 권한이 필요합니다');
    expect(d.body, '브라우저에서 저장 권한을 허용하면 바로 저장합니다.');
    expect(d.labels, ['취소', '다른 이름으로 저장', '권한 다시 요청']);
    expect(d.start, '권한 다시 요청');
    d.choose('권한 다시 요청');
    expect(await f, isFalse);
    expect(e.status, SaveStatus.failed);
    expect(e.fa.requests, 1);
    expect(e.fa.get('a.md'), bytes('# A\n\n- x\n'));
    e.fa.requestResult = Perm.granted;
    e.fa.perm['a.md'] = Perm.prompt;
    f = e.flow.save();
    (await e.dlg('파일 저장 권한이 필요합니다')).choose('권한 다시 요청');
    expect(await f, isTrue);
    expect(e.status, SaveStatus.saved);
    expect(e.fa.get('a.md'), bytes('# A\n\n- xy\n'));
  });

  test('새 맵 → 루트 제목 입력, 첫 저장은 루트 제목 이름(금지 문자 제거)·이름 입력 취소해도 그대로', () async {
    final e = Env();
    expect(await e.flow.newMap(), isTrue);
    expect(e.host.rootTitles, 1);
    expect(e.flow.fileName, '제목 없음');
    // 화면이 루트 제목 입력을 확정한 것처럼(새 맵에 # 제목)
    e.s.applyTextChange(const ChangeSpec(from: 0, insert: '# 주말 브런치/아이디어\n'));
    e.flow.backup();
    e.flow.refresh();
    expect(e.status, SaveStatus.dirty);
    var f = e.flow.save();
    var d = await e.dlg('저장할 파일 이름');
    expect(d.value, '주말 브런치아이디어.md');
    expect(d.body, '「docs」 폴더에 저장합니다. 같은 이름의 파일이 있으면 덮어쓰지 않고 먼저 묻습니다.');
    d.cancel();
    expect(await f, isFalse);
    expect(e.status, SaveStatus.dirty);
    expect(e.text, '# 주말 브런치/아이디어\n');
    f = e.flow.save();
    await e.saveName('brunch.md');
    expect(await f, isTrue);
    expect(e.status, SaveStatus.saved);
    expect(e.flow.fileName, 'brunch.md');
    expect(e.fa.get('brunch.md'), bytes('# 주말 브런치/아이디어\n'));
  });

  test('다른 이름으로 저장에서 지금 파일 이름: 「같은 이름」 먼저, 덮어쓰기 = 일반 저장(충돌 검사), 외부 변경 없으면 그냥 저장', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    e.edit('- x', '- xy');
    e.fa.set('a.md', bytes('외부\n'));
    var f = e.flow.saveAs();
    expect((await e.dlg('저장할 파일 이름')).value, 'a.md');
    e.host.pending.clear();
    // 다시: 이름 그대로 확정
    f = e.flow.saveAs();
    await e.saveName('a.md');
    var d = await e.dlg('같은 이름의 파일이 이미 있습니다');
    expect(d.labels, ['취소', '덮어쓰기', '다른 이름']);
    expect(d.body, '「a.md」은(는) 지금 열려 있는 파일입니다. 덮어쓰면 그냥 저장과 같습니다(다른 앱이 바꿨으면 먼저 묻습니다).');
    d.choose('덮어쓰기');
    (await e.dlg('다른 앱에서 파일이 바뀌었습니다')).choose('취소');
    expect(await f, isFalse);
    expect(e.fa.get('a.md'), bytes('외부\n'));
    // 외부 변경이 없으면 거짓 충돌 없이
    e.fa.set('b.md', bytes('# B\n\n- x\n'));
    e.fa.queue.add('b.md');
    final o = e.flow.open();
    (await e.dlg('저장하지 않은 변경이 있습니다')).choose('변경 버리기…');
    (await e.dlg('저장하지 않은 변경을 버릴까요?')).choose('버리기');
    expect(await o, isTrue);
    e.edit('- x', '- xz');
    f = e.flow.saveAs();
    await e.saveName('b.md');
    (await e.dlg('같은 이름의 파일이 이미 있습니다')).choose('덮어쓰기');
    expect(await f, isTrue);
    expect(e.status, SaveStatus.saved);
    expect(e.fa.get('b.md'), bytes('# B\n\n- xz\n'));
  });

  test('미저장 상태에서 열기: 저장·변경 버리기…·취소 — 취소·버리기 뒤 피커 취소는 현재 문서 그대로(백업 유지), 저장 → 다음 파일', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    e.fa.set('b.md', bytes('# B\n'));
    await e.open('a.md');
    final id = e.s.docId;
    e.edit('- x', '- xy');
    var o = e.flow.open();
    var d = await e.dlg('저장하지 않은 변경이 있습니다');
    expect(d.labels, ['취소', '변경 버리기…', '저장']);
    expect(d.body, '「a.md」의 변경을 저장할까요? 저장하지 않으면 변경이 사라집니다.');
    expect(e.host.locked, isTrue);
    d.choose('취소');
    expect(await o, isFalse);
    expect(e.host.locked, isFalse);
    expect(e.text, '# A\n\n- xy\n');
    o = e.flow.open();
    (await e.dlg()).choose('변경 버리기…');
    final c = await e.dlg('저장하지 않은 변경을 버릴까요?');
    expect(c.start, '취소');
    expect(c.body, '브라우저 백업은 남아 있어 다음에 이 파일을 열 때 복구할 수 있습니다.');
    e.fa.queue.add('cancel');
    c.choose('버리기');
    expect(await o, isFalse);
    expect(e.fa.queue, isEmpty);
    expect(e.text, '# A\n\n- xy\n');
    expect(e.status, SaveStatus.dirty);
    expect(e.backupOf(id)?['text'], '# A\n\n- xy\n');
    // 저장 → 다음 파일
    e.fa.queue.add('b.md');
    o = e.flow.open();
    (await e.dlg()).choose('저장');
    expect(await o, isTrue);
    expect(e.handleName, 'b.md');
    expect(e.fa.get('a.md'), bytes('# A\n\n- xy\n'));
    expect(e.text, '# B\n');
    // 새 맵도 같은 확인
    e.edit('# B\n', '# B\n\n- c\n');
    final n = e.flow.newMap();
    (await e.dlg('저장하지 않은 변경이 있습니다')).choose('취소');
    expect(await n, isFalse);
    expect(e.text, '# B\n\n- c\n');
  });

  test('백업 복구(파일 그대로): 다시 열면 복구 제안 → 마지막 편집, 실행 취소면 디스크 내용', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    final id = e.s.docId;
    e.edit('- x', '- xy');
    final e2 = await e.restart();
    e2.fa.queue.add('a.md');
    final o = e2.flow.open();
    final d = await e2.dlg('저장하지 않은 편집이 있습니다');
    expect(d.body, endsWith('에 브라우저에 백업한 편집을 엽니다. 백업 이후 마지막 몇 글자는 없을 수 있습니다.'));
    expect(d.labels, ['백업 버리기…', '복구']);
    expect(d.start, '복구');
    d.choose('복구');
    expect(await o, isTrue);
    expect(e2.text, '# A\n\n- xy\n');
    expect(e2.status, SaveStatus.dirty);
    expect(e2.s.docId, id);
    cmd.undo(e2.s);
    expect(e2.text, '# A\n\n- x\n');
  });

  test('백업 복구(파일도 바뀜): 파일 열기(백업 유지)는 백업을 새 맵 복구 목록으로, 다른 이름으로 저장은 백업을 새 파일로', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    final id = e.s.docId;
    e.edit('- x', '- xy');
    final e2 = await e.restart();
    e2.fa.set('a.md', bytes('# A\n\n- 외부\n'));
    e2.fa.queue.add('a.md');
    var o = e2.flow.open();
    final d = await e2.dlg('백업한 편집이 있는데, 그 뒤 파일도 바뀌었습니다');
    expect(d.labels, ['백업 버리기…', '파일 열기 (백업 유지)', '백업을 다른 이름으로 저장']);
    d.choose('파일 열기 (백업 유지)');
    expect(await o, isTrue);
    expect(e2.text, '# A\n\n- 외부\n');
    final kept = e2.st.backups.values.firstWhere((b) => b['untitled'] == true && b['text'] == '# A\n\n- xy\n');
    expect(kept['name'], 'a 백업');
    expect(e2.backupOf(id), isNull);
    e2.edit('- 외부', '- 외부z');
    final e3 = await e2.restart();
    expect(e3.backupOf(id)?['text'], '# A\n\n- 외부z\n');
    e3.fa.set('a.md', bytes('# A\n\n- 또 외부\n'));
    e3.fa.queue.add('a.md');
    o = e3.flow.open();
    (await e3.dlg()).choose('백업을 다른 이름으로 저장');
    final n = await e3.dlg('저장할 파일 이름');
    expect(n.value, 'a (백업).md');
    n.input('a (백업).md');
    expect(await o, isTrue);
    expect(e3.handleName, 'a (백업).md');
    expect(e3.fa.get('a (백업).md'), bytes('# A\n\n- 외부z\n'));
    expect(e3.fa.get('a.md'), bytes('# A\n\n- 또 외부\n'));
    expect(e3.text, '# A\n\n- 외부z\n');
  });

  test('새 맵끼리 백업을 덮지 않고, 「복구할 수 있는 새 맵」에서 각각 복구 · 버리기', () async {
    final e = Env();
    await e.flow.newMap();
    e.edit('', '# A맵\n');
    await e.flow.backupIdle();
    expect(e.st.backups.length, 1);
    final first = e.s.docId;
    final n = e.flow.newMap();
    (await e.dlg('저장하지 않은 변경이 있습니다')).choose('변경 버리기…');
    (await e.dlg()).choose('버리기');
    expect(await n, isTrue);
    expect(e.s.docId, isNot(first));
    e.edit('', '# B맵\n');
    await e.flow.backupIdle();
    expect([for (final b in e.st.backups.values) b['text']]..sort(), ['# A맵\n', '# B맵\n']);
    final e2 = await e.restart();
    final untitled = (await e2.st.allBackups()).where((b) => b['untitled'] == true).toList();
    expect(untitled, hasLength(2));
    expect(await e2.flow.restoreUntitled(untitled.firstWhere((b) => b['text'] == '# A맵\n')), isTrue);
    expect(e2.text, '# A맵\n');
    expect(e2.status, SaveStatus.dirty);
    final dd = e2.flow.discardUntitled(untitled.firstWhere((b) => b['text'] == '# B맵\n'));
    final c = await e2.dlg('백업한 편집을 버릴까요?');
    expect(c.body, '버리면 되돌릴 수 없습니다.');
    c.choose('백업 버리기');
    await dd;
    expect([for (final b in e2.st.backups.values) b['text']], ['# A맵\n']);
  });

  test('미확정 제목 입력도 백업되어 복구 때 다시 열림(restoreDrafts)', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n- w\n'));
    await e.open('a.md');
    final id = e.s.docId;
    final draft = <String, Object?>{'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'x미확정'};
    e.setDrafts([draft]);
    expect(e.status, SaveStatus.dirty);
    await e.flow.backupIdle();
    expect(e.backupOf(id)?['editing'], [draft]);
    final e2 = await e.restart();
    e2.fa.queue.add('a.md');
    final o = e2.flow.open();
    (await e2.dlg('저장하지 않은 편집이 있습니다')).choose('복구');
    expect(await o, isTrue);
    expect(e2.host.restored, [
      [draft],
    ]);
  });

  test('줄바꿈이 섞인 파일: 안내(취소면 안 열림) → 열고 저장하면 많이 쓰인 쪽으로 통일', () async {
    final e = Env();
    e.fa.set('m.md', bytes('a\r\nb\nc\n'));
    e.fa.queue.add('m.md');
    var o = e.flow.open();
    var d = await e.dlg('이 파일은 줄바꿈 형식이 섞여 있습니다');
    expect(d.body, 'LF 2줄 · CRLF 1줄. 저장하면 많이 쓰인 LF로 통일됩니다. 저장하기 전에는 파일이 바뀌지 않습니다.');
    expect(d.labels, ['취소', '파일 열기']);
    d.choose('취소');
    expect(await o, isFalse);
    expect(e.host.s, isNull);
    e.fa.queue.add('m.md');
    o = e.flow.open();
    (await e.dlg()).choose('파일 열기');
    expect(await o, isTrue);
    expect(e.fa.get('m.md'), bytes('a\r\nb\nc\n'));
    expect(await e.flow.save(), isTrue);
    expect(e.fa.get('m.md'), bytes('a\nb\nc\n'));
  });

  test('브라우저 백업 실패는 상단 바 경고(편집은 계속), 다음 백업이 되면 사라짐', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    e.st.failBackup = true;
    e.edit('- x', '- xy');
    await e.flow.backupIdle();
    expect(e.host.last?.warn, '브라우저 백업 실패 · 파일에 저장하세요');
    expect(e.bstate, BackupState.failed);
    e.st.failBackup = false;
    e.edit('- xy', '- xyz');
    await e.flow.backupIdle();
    expect(e.host.last?.warn, isNull);
  });

  test('최근 파일: 다시 열기, 사라진 파일은 missing, 권한 거부는 안내', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n'));
    e.fa.set('gone.md', bytes('# G\n'));
    e.fa.set('r.md', bytes('# R\n'));
    await e.open('a.md');
    await e.open('gone.md');
    await e.open('r.md');
    var e2 = await e.restart();
    final rec = await e2.st.recent();
    expect([for (final r in rec) r.name], ['r.md', 'gone.md', 'a.md']);
    expect(await e2.flow.openRecent(rec.firstWhere((r) => r.name == 'a.md')), RecentOpen.opened);
    expect(e2.text, '# A\n');
    e2.fa.remove('gone.md');
    e2 = await e2.restart();
    expect(await e2.flow.openRecent(rec.firstWhere((r) => r.name == 'gone.md')), RecentOpen.missing);
    expect(e2.host.s, isNull);
    await e2.st.removeRecent(rec.firstWhere((r) => r.name == 'gone.md').docId); // 「목록에서 지우기」
    expect([for (final r in await e2.st.recent()) r.name], ['a.md', 'r.md']);
    e2.fa.perm['r.md'] = Perm.prompt;
    e2.fa.requestResult = Perm.denied;
    expect(await e2.flow.openRecent(rec.firstWhere((r) => r.name == 'r.md')), RecentOpen.notOpened);
    expect(e2.host.toasts.last, '「r.md」을(를) 읽을 권한이 없습니다. 다시 눌러 권한을 허용하세요.');
  });

  test('최근 목록은 10개까지(백업·문서 기록은 남음)', () async {
    final e = Env();
    for (var i = 0; i < 12; i++) {
      e.fa.set('f$i.md', bytes('# $i\n'));
      await e.open('f$i.md');
    }
    expect((await e.st.recent()).length, 10);
    expect(e.st.docs.length, 12);
  });

  test('미지원 플랫폼: ⌘O는 아무것도 안 함', () async {
    final e = Env();
    e.fa.isSupported = false;
    e.fa.queue.add('a.md');
    expect(await e.flow.open(), isFalse);
    await e.noDialog();
    expect(e.fa.queue, ['a.md']);
  });

  test('둘째 인스턴스(잠금 없음): 파일 기능·저장소 쓰기 없음, 피커를 부르지 않는다', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n'));
    final second = FileFlow(FakeHost(), e.fa, FakeStore()); // active = false, allowWrites 안 함
    e.fa.queue.add('a.md');
    expect(await second.open(), isFalse);
    expect(await second.newMap(), isFalse);
    expect(await second.save(), isFalse);
    expect(await second.saveAs(), isFalse);
    expect(e.fa.queue, ['a.md']);
    expect(e.fa.dirPicks, 0);
    final st = FakeStore();
    expect(() => st.putBackup({'docId': 'x'}), throwsStateError);
  });

  group('저장·백업·전환 경계', () {
    test('백업 사본 위치로 원본을 고르면 거부(원본·백업 그대로), 다른 이름은 저장', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.edit('- x', '- xy');
      final e2 = await e.restart();
      e2.fa.set('a.md', bytes('EXT\n'));
      e2.fa.queue.add('a.md');
      final o = e2.flow.open();
      (await e2.dlg()).choose('백업을 다른 이름으로 저장');
      await e2.saveName('a.md');
      final d = await e2.dlg('이 파일에는 쓸 수 없습니다');
      expect(d.body, '「a.md」은(는) 백업과 다른 원본입니다. 원본은 사본 위치로 고를 수 없습니다. 원본과 백업은 그대로입니다.');
      d.choose('확인');
      expect(e2.fa.get('a.md'), bytes('EXT\n'));
      expect(e2.backupOf(id)?['text'], '# A\n\n- xy\n');
      await e2.saveName('copy.md');
      expect(await o, isTrue);
      expect(e2.handleName, 'copy.md');
      expect(e2.fa.get('copy.md'), bytes('# A\n\n- xy\n'));
      expect(e2.fa.get('a.md'), bytes('EXT\n'));
    });

    test('밀린 ⌘S는 요청한 문서·파일·원문에만 쓴다(문서를 바꿔도 다른 파일로 안 감)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      e.fa.set('b.md', bytes('# A\n\n- x1\n')); // B의 기준선 = A의 첫 저장 결과
      await e.open('a.md');
      e.fa.delay = const Duration(milliseconds: 80);
      e.edit('- x', '- x1');
      final s1 = e.flow.save();
      final s2 = e.flow.save();
      e.fa.queue.add('b.md');
      final o = e.flow.open();
      (await e.dlg('저장하지 않은 변경이 있습니다')).choose('변경 버리기…');
      (await e.dlg()).choose('버리기');
      expect(await o, isTrue);
      expect(e.handleName, 'b.md');
      e.edit('- x1', '- x1B');
      await Future.wait([s1, s2]);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(e.fa.get('a.md'), bytes('# A\n\n- x1\n'));
      expect(e.fa.get('b.md'), bytes('# A\n\n- x1\n'));
      expect(e.text, '# A\n\n- x1B\n');
      expect(e.status, SaveStatus.dirty);
    });

    test('권한 확인을 기다리는 사이 편집해도 ⌘S를 누른 시점의 원문을 쓴다', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      e.fa.permDelay = const Duration(milliseconds: 40);
      e.edit('- x', '- x1');
      final f = e.flow.save();
      e.edit('- x1', '- x12');
      expect(await f, isTrue);
      expect(e.status, SaveStatus.dirty);
      expect(e.fa.get('a.md'), bytes('# A\n\n- x1\n'));
    });

    test('느린 백업 중 문서를 바꿔도 이전 문서의 마지막 원문이 백업에 남음', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.st.backupDelay = const Duration(milliseconds: 50);
      e.edit('- x', '- x1');
      e.edit('- x1', '- x12');
      final n = e.flow.newMap();
      (await e.dlg()).choose('변경 버리기…');
      (await e.dlg()).choose('버리기');
      expect(await n, isTrue);
      expect(e.s.untitled, isTrue);
      e.st.backupDelay = Duration.zero;
      await e.flow.backupIdle();
      expect(e.backupOf(id)?['text'], '# A\n\n- x12\n');
      expect(e.backupOf(id)?['editing'], isNull);
    });

    test('백업 사본에도 미확정 입력을 넘기고, 사본은 백업 당시 형식(CRLF)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\r\n\r\n- x\r\n'));
      await e.open('a.md');
      final id = e.s.docId;
      final draft = <String, Object?>{'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'xDRAFT'};
      e.setDrafts([draft]);
      final e2 = await e.restart();
      e2.fa.set('a.md', bytes('EXT\n'));
      e2.fa.queue.add('a.md');
      final o = e2.flow.open();
      (await e2.dlg('백업한 편집이 있는데, 그 뒤 파일도 바뀌었습니다')).choose('백업을 다른 이름으로 저장');
      await e2.saveName('copy.md');
      expect(await o, isTrue);
      expect(e2.fa.get('copy.md'), bytes('# A\r\n\r\n- x\r\n'));
      expect(e2.fa.get('a.md'), bytes('EXT\n'));
      expect(e2.host.restored, [
        [draft],
      ]);
      final nid = e2.s.docId;
      await e2.flow.backupIdle();
      expect(e2.backupOf(nid)?['editing'], [draft]);
      expect(e2.backupOf(id), isNull);
    });

    test('「저장」하고 다른 파일로 갈 때 적용 전 메모를 먼저 적용(백업이 실패해도 유실 없음)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      e.fa.set('b.md', bytes('# B\n'));
      await e.open('a.md');
      e.st.failBackup = true;
      e.setDrafts([
        {'kind': 'note', 'pos': 5, 'check': 'x', 'text': 'MEMO'},
      ]);
      e.host.applyNoteFn = () {
        e.host.draftList = [];
        e.edit('- x\n', '- x\n\n  MEMO\n');
        return true;
      };
      e.fa.queue.add('b.md');
      final o = e.flow.open();
      (await e.dlg('저장하지 않은 변경이 있습니다')).choose('저장');
      expect(await o, isTrue);
      expect(e.handleName, 'b.md');
      expect(e.fa.get('a.md'), bytes('# A\n\n- x\n\n  MEMO\n'));
    });

    test('메모 적용이 거부되면 전환하지 않는다', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      e.setDrafts([
        {'kind': 'note', 'pos': 5, 'check': 'x', 'text': 'MEMO'},
      ]);
      e.host.applyNoteFn = () => false;
      e.fa.queue.add('b.md');
      final o = e.flow.open();
      (await e.dlg()).choose('저장');
      expect(await o, isFalse);
      expect(e.handleName, 'a.md');
      expect(e.fa.queue, ['b.md']);
    });

    test('「파일 다시 열기」가 실패하면(열 수 없는 바이트) 편집과 백업이 그대로', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.edit('- x', '- xy');
      await e.flow.backupIdle();
      e.fa.set('a.md', bytes('a\rb\n')); // CR 단독 줄바꿈: 열 수 없음
      final f = e.flow.save();
      (await e.dlg()).choose('파일 다시 열기…');
      (await e.dlg()).choose('버리고 다시 열기');
      final d = await e.dlg('이 파일을 열 수 없습니다');
      expect(d.body, '「a.md」: CR 단독 줄바꿈은 지원하지 않습니다. 파일은 바뀌지 않았습니다.');
      d.choose('확인');
      expect(await f, isFalse);
      expect(e.text, '# A\n\n- xy\n');
      await e.flow.backupIdle();
      expect(e.backupOf(id)?['text'], '# A\n\n- xy\n');
    });

    test('이미 연 파일을 다른 이름 저장 목적지로 쓰면 파일 ↔ 문서 연결은 하나, 그 파일의 이전 백업은 새 맵 복구로 보존', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      e.fa.set('b.md', bytes('# B\n\n- b\n'));
      await e.open('b.md');
      final idB = e.s.docId;
      e.edit('- b', '- b1');
      e.fa.queue.add('a.md');
      final o = e.flow.open();
      (await e.dlg()).choose('변경 버리기…');
      (await e.dlg()).choose('버리기');
      expect(await o, isTrue);
      final idA = e.s.docId;
      final f = e.flow.saveAs();
      await e.saveName('b.md');
      final d = await e.dlg('같은 이름의 파일이 이미 있습니다');
      expect(d.labels, ['취소', '덮어쓰기…', '다른 이름']);
      d.choose('덮어쓰기…');
      final c = await e.dlg('「b.md」을(를) 덮어쓸까요?');
      expect(c.start, '취소');
      c.choose('덮어쓰기');
      expect(await f, isTrue);
      expect(e.handleName, 'b.md');
      expect(e.fa.get('b.md'), bytes('# A\n\n- x\n'));
      await e.flow.backupIdle();
      expect([for (final d in e.st.docs.values) if (d.handle?.name == 'b.md') d.docId], [idA]);
      final kept = e.st.backups.values.firstWhere((b) => b['untitled'] == true && b['text'] == '# B\n\n- b1\n');
      expect(kept['name'], 'b 이전 백업');
      expect(e.backupOf(idB), isNull);
    });

    test('복구는 입력보다 먼저 끝난다(느린 기록 중에도 잠금), 실행 취소로 단계별 복귀', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.edit('- x', '- xy');
      final e2 = await e.restart();
      e2.st.docDelay = const Duration(milliseconds: 40);
      e2.fa.queue.add('a.md');
      final o = e2.flow.open();
      (await e2.dlg()).choose('복구');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(e2.text, '# A\n\n- xy\n'); // 이미 복구됨
      expect(e2.host.locked, isTrue); // 기록이 끝날 때까지 입력 잠금
      expect(await o, isTrue);
      expect(e2.host.locked, isFalse);
      // 복구는 실행 취소 한 단계(디스크 내용으로)
      cmd.undo(e2.s);
      expect(e2.text, '# A\n\n- x\n');
      cmd.redo(e2.s);
      expect(e2.text, '# A\n\n- xy\n');
      e2.edit('- xy', '- xyN');
      await e2.flow.backupIdle();
      expect(e2.backupOf(id)?['text'], '# A\n\n- xyN\n');
    });

    test('피커 오류·첫 저장 실패(취소 · 다른 이름으로 저장 · 다시 시도)를 안내', () async {
      final e = Env();
      e.fa.pickerFail = 'SecurityError';
      final o = e.flow.open();
      final d = await e.dlg('파일 창을 열지 못했습니다');
      expect(d.body, '브라우저가 파일 창을 막았습니다(SecurityError). 앞선 작업이 길어져 클릭이 만료됐을 수 있습니다. 다시 눌러 주세요.');
      d.choose('확인');
      expect(await o, isFalse);
      e.fa.pickerFail = '';
      await e.flow.newMap();
      e.edit('', '# 제목\n');
      e.fa.fail = 'write';
      final f = e.flow.save();
      await e.saveName('n.md');
      final fd = await e.dlg('파일에 저장하지 못했습니다');
      expect(fd.labels, ['취소', '다른 이름으로 저장', '다시 시도']);
      fd.choose('취소');
      expect(await f, isFalse);
    });

    test('저장소를 못 읽어도 새 맵은 쓸 수 있고 백업 실패를 알림', () async {
      final e = Env();
      e.st.failStore = true;
      expect(await e.flow.newMap(), isTrue);
      e.edit('', '# 맵\n');
      await e.flow.backupIdle();
      expect(e.text, '# 맵\n');
      expect(e.host.last?.warn, '브라우저 백업 실패 · 파일에 저장하세요');
    });

    test('미확정 입력을 취소하면 백업의 초안도 지운다', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.setDrafts([
        {'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'xDRAFT'},
      ]);
      await e.flow.backupIdle();
      expect(e.backupOf(id), isNotNull);
      e.setDrafts([]);
      await e.flow.backupIdle();
      expect(e.backupOf(id), isNull);
    });

    test('빈 새 맵·적용 전 메모만 있어도 「저장 안 됨」', () async {
      final e = Env();
      await e.flow.newMap();
      expect(e.status, SaveStatus.dirty);
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md'); // 빈 새 맵은 떠나기 확인 없음
      expect(e.status, SaveStatus.saved);
      e.setDrafts([
        {'kind': 'note', 'pos': 5, 'check': 'x', 'text': 'memo'},
      ]);
      expect(e.status, SaveStatus.dirty);
    });
  });

  group('다른 이름 저장·전환 잠금·백업 사본', () {
    test('다른 이름 저장 = 폴더 + 이름 입력. 같은 이름은 기본 거부(기존 바이트 불변), 새 이름은 만들어 쓴다, 폴더 취소는 아무것도 안 함', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      e.fa.set('b.md', bytes('B\n'));
      await e.open('a.md');
      e.edit('- x', '- xy');
      var f = e.flow.saveAs();
      await e.saveName('b'); // .md를 붙인다
      final d = await e.dlg('같은 이름의 파일이 이미 있습니다');
      expect(d.labels, ['취소', '덮어쓰기…', '다른 이름']);
      expect(d.start, '다른 이름');
      expect(d.body, '「b.md」이(가) 이미 있습니다. 다른 이름을 쓰거나, 확인한 뒤 덮어쓸 수 있습니다.');
      expect(e.fa.get('b.md'), bytes('B\n'));
      d.choose('다른 이름');
      final n = await e.dlg('저장할 파일 이름');
      expect(n.value, 'b.md');
      n.input('c.md');
      expect(await f, isTrue);
      expect(e.status, SaveStatus.saved);
      expect(e.handleName, 'c.md');
      expect(e.fa.get('c.md'), bytes('# A\n\n- xy\n'));
      expect(e.fa.get('b.md'), bytes('B\n'));
      expect(e.fa.get('a.md'), bytes('# A\n\n- x\n'));
      e.edit('- xy', '- xyz');
      e.fa.dirCancel = true;
      f = e.flow.saveAs();
      expect(await f, isFalse);
      expect(e.fa.dirPicks, 2);
      await e.noDialog();
      expect(e.status, SaveStatus.dirty);
    });

    test('빈 이름은 안내 후 다시 묻는다', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n'));
      await e.open('a.md');
      final f = e.flow.saveAs();
      await e.saveName('  ..  ');
      final again = await e.dlg('저장할 파일 이름');
      expect(e.host.toasts.last, '파일 이름을 입력하세요.');
      again.cancel();
      expect(await f, isFalse);
    });

    test('덮어쓰기는 명시적 확인 뒤, 쓰기 직전 바이트가 확인 때와 다르면 중단(외부 내용 보존)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      e.fa.set('b.md', bytes('B\n'));
      await e.open('a.md');
      e.edit('- x', '- xy');
      var f = e.flow.saveAs();
      await e.saveName('b.md');
      (await e.dlg()).choose('덮어쓰기…');
      final c = await e.dlg('「b.md」을(를) 덮어쓸까요?');
      e.fa.set('b.md', bytes('B2\n')); // 확인하는 사이 외부 변경
      c.choose('덮어쓰기');
      final p = await e.dlg('그 사이 파일이 바뀌었습니다');
      expect(p.body, '「b.md」의 내용이 확인한 뒤 바뀌어 덮어쓰지 않았습니다. 편집 내용은 그대로입니다.');
      p.choose('확인');
      expect(await f, isFalse);
      expect(e.fa.get('b.md'), bytes('B2\n'));
      expect(e.handleName, 'a.md');
      f = e.flow.saveAs();
      await e.saveName('b.md');
      (await e.dlg()).choose('덮어쓰기…');
      (await e.dlg()).choose('덮어쓰기');
      expect(await f, isTrue);
      expect(e.fa.get('b.md'), bytes('# A\n\n- xy\n'));
      expect(e.handleName, 'b.md');
    });

    test('쓰기 실패 — 아무것도 지우지 않고(빈 파일이 남을 수 있음), 덮어쓰려던 기존 파일은 그대로', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      e.fa.set('b.md', bytes('B\n'));
      await e.open('a.md');
      e.edit('- x', '- xy');
      e.fa.fail = 'write';
      var f = e.flow.saveAs();
      await e.saveName('n.md');
      final d = await e.dlg('파일에 저장하지 못했습니다');
      expect(d.body, contains('빈 파일이 남아 있을 수 있습니다'));
      expect(e.fa.get('n.md'), isEmpty);
      d.choose('취소');
      expect(await f, isFalse);
      f = e.flow.saveAs();
      await e.saveName('b.md');
      (await e.dlg()).choose('덮어쓰기…');
      (await e.dlg()).choose('덮어쓰기');
      (await e.dlg('파일에 저장하지 못했습니다')).choose('취소');
      expect(await f, isFalse);
      expect(e.fa.get('b.md'), bytes('B\n'));
      expect(e.text, '# A\n\n- xy\n');
    });

    test('파일 전환 중 편집 입력 잠금, 겹친 전환은 거부 — 지연 저장 중에도 문서가 안 바뀜', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      e.fa.set('b.md', bytes('# B\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.fa.delay = const Duration(milliseconds: 60);
      e.edit('- x', '- x1');
      final sv = e.flow.save();
      e.fa.queue.add('b.md');
      final o = e.flow.open();
      (await e.dlg()).choose('변경 버리기…');
      (await e.dlg()).choose('버리기');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(e.host.locked, isTrue);
      expect(await e.flow.newMap(), isFalse); // 겹친 전환 거부
      expect(e.host.toasts.last, '다른 파일 작업이 끝날 때까지 기다려 주세요.');
      expect(await o, isTrue);
      expect(await sv, isTrue);
      expect(e.host.locked, isFalse);
      expect(e.handleName, 'b.md');
      expect(e.fa.get('a.md'), bytes('# A\n\n- x1\n'));
      await e.flow.backupIdle();
      expect(e.backupOf(id), isNull); // 저장한 그대로(잃은 편집 없음)
    });

    test('전환이 취소되면(피커 취소) 잠금도 풀린다', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      e.fa.queue.add('cancel');
      expect(await e.flow.open(), isFalse);
      expect(e.fa.queue, isEmpty);
      expect(e.host.locked, isFalse);
    });

    test('사본 문서의 초안 백업이 들어간 것을 확인하기 전에는 원래 백업을 지우지 않는다', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.setDrafts([
        {'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'xDRAFT'},
      ]);
      final e2 = await e.restart();
      e2.fa.set('a.md', bytes('EXT\n'));
      e2.fa.queue.add('a.md');
      final o = e2.flow.open();
      (await e2.dlg()).choose('백업을 다른 이름으로 저장');
      e2.st.failBackup = true;
      await e2.saveName('copy.md');
      expect(await o, isTrue);
      expect(e2.handleName, 'copy.md');
      expect(e2.host.toasts.last, '사본 문서의 백업을 확인하지 못해 원래 백업도 남겨 두었습니다.');
      expect(e2.st.backups.keys, [id]);
      expect(e2.backupOf(id)?['editing'], [
        {'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'xDRAFT'},
      ]);
    });

    test('읽지 못한 백업은 「그래도 열기」로 열어도 그 키로 지우거나 덮지 않는다(새 문서 id, 첫 화면 복구 목록)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.edit('- x', '- xy');
      final e2 = await e.restart();
      e2.st.failGetBackup = 1;
      e2.fa.queue.add('a.md');
      final o = e2.flow.open();
      final d = await e2.dlg('브라우저 백업을 확인하지 못했습니다');
      expect(d.labels, ['취소', '그래도 열기']);
      expect(d.start, '취소');
      expect(d.body, startsWith('백업을 읽지 못했습니다. 복구할 편집이 있는지'));
      d.choose('그래도 열기');
      expect(await o, isTrue);
      final nid = e2.s.docId;
      expect(nid, isNot(id));
      expect(e2.host.last?.warn, '브라우저 백업 연결 실패 · 파일에 저장하세요');
      e2.edit('- x', '- xz');
      await e2.flow.backupIdle();
      expect(e2.backupOf(nid)?['text'], '# A\n\n- xz\n');
      expect(e2.backupOf(nid)?['untitled'], isTrue);
      expect(e2.backupOf(nid)?['name'], 'a (백업 확인 실패 뒤 편집)');
      expect(e2.backupOf(id)?['text'], '# A\n\n- xy\n');
    });

    test('초기 v1 백업(editing이 단일 객체)도 복구 창이 뜨고 미확정 입력이 열린다', () async {
      final e = Env();
      final disk = bytes('# A\n\n- x\n');
      e.fa.set('a.md', disk);
      await e.open('a.md');
      final id = e.s.docId;
      final e2 = await e.restart();
      e2.st.backups[id] = {
        'docId': id,
        'rev': 0,
        'text': '# A\n\n- x\n',
        'baseHash': await sha(disk),
        'name': 'a',
        'untitled': false,
        'editing': {'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'xOLD'},
        'savedAt': DateTime.now().millisecondsSinceEpoch,
      };
      e2.fa.queue.add('a.md');
      final o = e2.flow.open();
      (await e2.dlg('저장하지 않은 편집이 있습니다')).choose('복구');
      expect(await o, isTrue);
      expect(e2.host.restored, [
        [
          {'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'xOLD'},
        ],
      ]);
      expect(e2.s.docId, id);
    });
  });

  group('다른 이름 저장: 고른 뒤 생긴 파일·연결 정보', () {
    test('새 이름으로 고른 뒤 그 이름에 파일이 생겼으면 덮어쓰지 않고 「같은 이름」 흐름(빈 파일은 지우지 않음)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      e.edit('- x', '- xy');
      e.fa.fail = 'write';
      final f = e.flow.saveAs();
      await e.saveName('n.md');
      final d = await e.dlg('파일에 저장하지 못했습니다');
      expect(e.fa.get('n.md'), isEmpty); // 앱이 지우지 않는다
      e.fa.fail = null;
      e.fa.set('n.md', bytes('외부\n'));
      d.choose('다시 시도');
      (await e.dlg('같은 이름의 파일이 이미 있습니다')).choose('다른 이름');
      expect(e.fa.get('n.md'), bytes('외부\n'));
      await e.saveName('m.md');
      expect(await f, isTrue);
      expect(e.status, SaveStatus.saved);
      expect(e.fa.get('m.md'), bytes('# A\n\n- xy\n'));
      expect(e.fa.get('n.md'), bytes('외부\n'));
    });

    test('이름 확인 뒤 쓰기 전에 그 이름에 외부 내용이 생겨도 덮어쓰지 않음(이름을 정할 때는 만들지 않는다)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      e.edit('- x', '- xy');
      e.fa.delay = const Duration(milliseconds: 60);
      final s1 = e.flow.save();
      final f = e.flow.saveAs();
      await e.saveName('late.md');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(e.fa.get('late.md'), isNull);
      e.fa.set('late.md', bytes('외부\n'));
      e.fa.delay = Duration.zero;
      (await e.dlg('같은 이름의 파일이 이미 있습니다')).choose('취소');
      expect(await f, isFalse);
      expect(await s1, isTrue);
      expect(e.fa.get('late.md'), bytes('외부\n'));
      expect(e.handleName, 'a.md');
    });

    test('백업 사본을 기존 파일 B에 덮어써도 A의 초안은 B 문서 백업에 들어간 뒤에만 지우고, B의 기존 백업은 새 맵 복구로 보존', () async {
      var e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      e.fa.set('b.md', bytes('# B\n\n- x\n'));
      String? idA;
      for (final (f, d) in [('a.md', 'DRAFTA'), ('b.md', 'DRAFTB')]) {
        if (f == 'b.md') e = await e.restart();
        await e.open(f);
        idA ??= e.s.docId;
        e.setDrafts([
          {'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'x$d'},
        ]);
      }
      final p2 = await e.restart();
      p2.fa.set('a.md', bytes('# A\n\n- 외부\n'));
      p2.fa.queue.add('a.md');
      final o = p2.flow.open();
      (await p2.dlg()).choose('백업을 다른 이름으로 저장');
      await p2.saveName('b.md');
      (await p2.dlg('같은 이름의 파일이 이미 있습니다')).choose('덮어쓰기…');
      (await p2.dlg()).choose('덮어쓰기');
      expect(await o, isTrue);
      await p2.noDialog(); // B를 열면서 B의 백업 충돌 창이 이어지지 않는다
      expect(p2.handleName, 'b.md');
      expect(p2.fa.get('b.md'), bytes('# A\n\n- x\n'));
      expect((p2.host.restored.single.single)['text'], 'xDRAFTA');
      await p2.flow.backupIdle();
      expect((p2.backupOf(p2.s.docId)?['editing'] as List).single, containsPair('text', 'xDRAFTA'));
      expect(p2.backupOf(idA!), isNull);
      final keptB = p2.st.backups.values.firstWhere((b) => b['untitled'] == true && (b['editing'] as List?)?.first['text'] == 'xDRAFTB');
      expect(keptB['name'], 'b 이전 백업');
    });

    test('문서 연결 정보를 읽지 못하면 알리고 고르게 한다(취소면 안 열림)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n'));
      e.st.failDocs = 1;
      e.fa.queue.add('a.md');
      final o = e.flow.open();
      final d = await e.dlg('브라우저 백업을 확인하지 못했습니다');
      expect(d.body, contains('연결 정보를 읽거나 기록하지 못했습니다'));
      d.choose('취소');
      expect(await o, isFalse);
      expect(e.host.s, isNull);
    });

    test('작은 수정: 이름 앞뒤 공백은 먼저 정리(target.md.md 안 됨)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      e.edit('- x', '- xy');
      final f = e.flow.saveAs();
      await e.saveName('  target.md  ');
      expect(await f, isTrue);
      expect(e.handleName, 'target.md');
      expect(e.fa.get('target.md.md'), isNull);
    });
  });

  group('백업 사본: 목적지 외부 변경', () {
    test('백업 사본이 목적지 백업을 보존하는 동안 외부 앱이 목적지를 바꾸면 쓰지 않는다(외부 바이트·원래 백업 보존)', () async {
      var e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      e.fa.set('b.md', bytes('# B\n\n- x\n'));
      String? idA;
      for (final (f, d) in [('a.md', 'DRAFTA'), ('b.md', 'DRAFTB')]) {
        if (f == 'b.md') e = await e.restart();
        await e.open(f);
        idA ??= e.s.docId;
        e.setDrafts([
          {'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'x$d'},
        ]);
      }
      final p2 = await e.restart();
      p2.fa.set('a.md', bytes('# A\n\n- 외부\n'));
      p2.fa.queue.add('a.md');
      final o = p2.flow.open();
      (await p2.dlg()).choose('백업을 다른 이름으로 저장');
      await p2.saveName('b.md');
      (await p2.dlg()).choose('덮어쓰기…');
      p2.st.backupDelay = const Duration(milliseconds: 60); // 목적지 백업 보존(putBackup)을 늦춘다
      (await p2.dlg()).choose('덮어쓰기');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      p2.fa.set('b.md', bytes('EXTERNAL_NEW_B\n'));
      p2.st.backupDelay = Duration.zero;
      (await p2.dlg('그 사이 파일이 바뀌었습니다')).choose('확인');
      expect(await o, isFalse);
      expect(p2.fa.get('b.md'), bytes('EXTERNAL_NEW_B\n'));
      expect((p2.backupOf(idA!)?['editing'] as List).first['text'], 'xDRAFTA');
      expect(p2.st.backups.values.any((b) => (b['editing'] as List?)?.first['text'] == 'xDRAFTB'), isTrue);
    });
  });

  group('백업 상태 표시와 복구 보장 경계', () {
    test('「백업 중…」 → 「백업됨」, 저장됨이면 숨김, 실패면 「백업 실패」', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      expect(e.bstate, isNull); // 저장됨
      e.st.backupDelay = const Duration(milliseconds: 30);
      e.edit('- x', '- xy');
      expect(e.bstate, BackupState.pending);
      await e.flow.backupIdle();
      expect(e.bstate, BackupState.done);
      e.st.backupDelay = Duration.zero;
      e.st.failBackup = true;
      e.edit('- xy', '- xyz');
      await e.flow.backupIdle();
      expect(e.bstate, BackupState.failed);
      e.st.failBackup = false;
      expect(await e.flow.save(), isTrue);
      expect(e.status, SaveStatus.saved);
      expect(e.bstate, isNull);
    });

    test('「백업 중…」에 닫으면 이전에 백업이 끝난 편집까지만 복구된다(보장 경계)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      final id = e.s.docId;
      e.edit('- x', '- x1');
      await e.flow.backupIdle();
      expect(e.bstate, BackupState.done);
      e.st.backupDelay = const Duration(milliseconds: 200);
      e.edit('- x1', '- x12');
      expect(e.bstate, BackupState.pending);
      expect(e.backupOf(id)?['text'], '# A\n\n- x1\n');
    });

    test('미저장 확인의 「변경 버리기…」: 초안을 백업에 남기고 전환(파일은 그대로)', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# R\n\n- A\n'));
      e.fa.set('b.md', bytes('# B\n'));
      await e.open('a.md');
      final id = e.s.docId;
      final pending = <String, Object?>{'kind': 'pending', 'pos': 5, 'check': 'A', 'text': '새', 'how': 'child'};
      e.host.draftList = [pending]; // 화면만(백업 호출 전) — 떠날 때 마지막 스냅샷에 들어가야 한다
      e.fa.queue.add('b.md');
      final o = e.flow.open();
      (await e.dlg()).choose('변경 버리기…');
      (await e.dlg()).choose('버리기');
      expect(await o, isTrue);
      expect(e.fa.get('a.md'), bytes('# R\n\n- A\n'));
      expect(e.backupOf(id)?['editing'], [pending]);
    });

    test('백업이 실패한 상태의 「변경 버리기」 확인 문구', () async {
      final e = Env();
      e.fa.set('a.md', bytes('# A\n\n- x\n'));
      await e.open('a.md');
      e.st.failBackup = true;
      e.edit('- x', '- xy');
      final n = e.flow.newMap();
      (await e.dlg()).choose('변경 버리기…');
      final c = await e.dlg('저장하지 않은 변경을 버릴까요?');
      expect(c.body, '브라우저 백업이 실패한 상태라 버리면 이 변경(적용 전 입력 포함)은 되돌릴 수 없습니다.');
      c.choose('취소');
      expect(await n, isFalse);
    });
  });

  group('첫 저장의 파일 연결 기록 전후', () {
    test('연결 기록이 끝나기 전 백업은 untitled(첫 화면 복구 목록), 끝난 뒤에는 파일 문서 백업', () async {
      final e = Env();
      await e.flow.newMap();
      e.edit('', '# Root\n');
      e.st.docDelay = const Duration(milliseconds: 80);
      final f = e.flow.save();
      await e.saveName('fresh.md');
      for (var i = 0; i < 100 && e.handleName != 'fresh.md'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(e.handleName, 'fresh.md');
      e.edit('# Root', '# RootZ');
      final id = e.s.docId;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(e.st.docs.containsKey(id), isFalse); // 아직 연결 전
      expect(e.backupOf(id)?['untitled'], isTrue);
      expect(e.backupOf(id)?['name'], 'fresh (파일 연결 전 편집)');
      expect(e.bstate, BackupState.done);
      expect(await f, isTrue);
      await e.flow.backupIdle();
      expect(e.st.docs.containsKey(id), isTrue);
      expect(e.backupOf(id)?['untitled'], isFalse);
      // 다시 열면 그 파일의 복구 제안(첫 화면 목록에는 없음)
      final e2 = await e.restart();
      expect((await e2.st.allBackups()).where((b) => b['untitled'] == true), isEmpty);
      e2.fa.queue.add('fresh.md');
      final o = e2.flow.open();
      (await e2.dlg('저장하지 않은 편집이 있습니다')).choose('복구');
      expect(await o, isTrue);
      expect(e2.text, '# RootZ\n');
    });
  });
}
