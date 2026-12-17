// .whmind 기본 모드의 파일·백업 흐름(회귀): 백업 자원 독립성, 복구 실패 시 백업 보존, 옛 md 백업 복구,
// 패키지가 아닌 파일 덮어쓰기 거부, 투영 안전·꾸밈 꼴·JSON 깊이. 메모리 파일만.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' show RenameOp, ExecOk;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/access.dart' show AccessError, damagedError, FileHandle, Perm;
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/flow.dart';
import 'package:woohey_mindmap/map/deco.dart' show decoKnownOnly;

import 'file_flow_test.dart' show Env, bytes;

final png = Uint8List.fromList(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));

Uint8List withImage() {
  final rn = m.resourceName(png, 'png');
  final d = m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: '그림', note: '![]($rn)')]));
  return m.encodePackage(m.Package(d, {rn: png}));
}

void whmind(bool on) {
  final old = FileFlow.whmindDefault;
  FileFlow.whmindDefault = on;
  addTearDown(() => FileFlow.whmindDefault = old);
}

void main() {
  autosaveTests();
  test('2차 1: 백업은 저장된 그림까지 담아 원본 없이도 새 문서로 되살린다', () {
    final s = WhSession.open(withImage(), name: 'map');
    expect(s.execute(const RenameOp([0], '바꿈')), isA<ExecOk>());
    final b = {'text': s.text, ...s.backupExtra()};
    final rn = m.resourceName(png, 'png');
    expect((b['res'] as Map).keys, [rn]);
    final fresh = WhSession.blank();
    expect(fresh.restore(b), true);
    expect(fresh.resources[rn], png);
    expect(fresh.t.tree.children.single.title, '바꿈');
  });

  test('2차 2: 그림 이름·형식이 틀린 백업은 통째로 거부(문서·자원 그대로)', () {
    final s = WhSession.open(withImage(), name: 'map');
    final good = {'text': s.text, ...s.backupExtra()};
    final fresh = WhSession.blank();
    final before = m.encodeContent(fresh.t.doc);
    final rn = m.resourceName(png, 'png');
    for (final res in [
      {rn: base64Encode(png), 'resources/${'0' * 16}.png': base64Encode(png)}, // 이름 ≠ 해시
      {rn: base64Encode(utf8.encode('그림 아님'))},
      <String, String>{}, // 참조하는 그림이 없음
      {rn: '!!'}, // base64 아님
    ]) {
      expect(fresh.restore({...good, 'res': res}), false);
      expect(m.encodeContent(fresh.t.doc), before);
      expect(fresh.resources, isEmpty);
    }
  });

  test('2차 2: 되살리지 못한 백업은 지우지 않고 「복구할 수 있는 새 맵」으로 남는다', () async {
    whmind(true);
    final e = Env();
    e.fa.set('map.whmind', withImage());
    await e.open('map.whmind');
    expect(e.s.execute(const RenameOp([0], '바꿈')), isA<ExecOk>());
    e.flow.backup();
    final docId = e.s.docId;
    await e.flow.backupIdle();
    e.st.backups[docId] = {...e.st.backups[docId]!, 'content': '{깨짐'};
    final e2 = await e.restart();
    e2.fa.queue.add('map.whmind');
    final opened = e2.flow.open();
    (await e2.dlg('저장하지 않은 편집이 있습니다')).choose('복구');
    expect(await opened, isTrue);
    await e2.flow.backupIdle();
    final kept = e2.st.backups.values.where((b) => b['content'] == '{깨짐').toList();
    expect(kept, hasLength(1));
    expect(kept.single['untitled'], true);
    expect(e2.host.toasts.last, contains('되살리지 못했습니다'));
    expect((e2.s as WhSession).t.tree.children.single.title, '그림'); // 문서는 파일 그대로
  });

  test('2차 3: 기본 모드에서 옛 md 백업 「복구」 = 백업 글을 가져온다', () async {
    whmind(false);
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- 하나\n'));
    await e.open('a.md');
    e.edit('하나', '둘');
    await e.flow.backupIdle();
    FileFlow.whmindDefault = true;
    final e2 = await e.restart();
    e2.fa.queue.add('a.md');
    final opened = e2.flow.open();
    (await e2.dlg('저장하지 않은 편집이 있습니다')).choose('복구');
    expect(await opened, isTrue);
    final s = e2.s as WhSession;
    expect(s.t.tree.children.single.title, '둘');
    expect(e2.fa.get('a.md'), bytes('# A\n\n- 하나\n')); // 원본 그대로
  });

  test('옛 md 백업 초안(미확정 입력)도 트리 위치로 옮겨 되살린다 — 가져오기', () async {
    whmind(false);
    final e = Env();
    const md = '# A\n\n- 하나\n- 둘 <!-- mm: fill=red -->\n';
    e.fa.set('a.md', bytes(md));
    await e.open('a.md');
    e.edit('하나', '하나!');
    final two = e.s.text.indexOf('- 둘'); // 「둘」 노드 시작(편집한 옛 글의 위치)
    expect(e.s.tree.children[1].start, two);
    e.setDrafts([
      {'kind': 'title', 'pos': two, 'check': '둘 <!-- mm: fill=red -->', 'text': '둘 고치는 중'},
    ]);
    await e.flow.backupIdle();
    FileFlow.whmindDefault = true;
    final e2 = await e.restart();
    e2.fa.queue.add('a.md');
    final opened = e2.flow.open();
    (await e2.dlg('저장하지 않은 편집이 있습니다')).choose('복구');
    expect(await opened, isTrue);
    final s = e2.s as WhSession;
    expect(s.t.tree.children.map((n) => n.title), ['하나!', '둘']);
    final r = e2.host.restored.single.single;
    final target = s.t.tree.children[1].id;
    expect(r['pos'], s.nodeOf(target)!.start);
    expect(r['check'], s.nodeOf(target)!.title);
    expect(r['text'], '둘 고치는 중');
  });

  test('옛 md 새 맵 백업 복구(v1 → 트리)의 초안 위치 변환, 범위 양 끝까지', () {
    const md = '# 새 맵\n\n- 가\n- 나\n- 다\n';
    final s = WhSession.blank();
    expect(s.restore({'text': md}), true);
    final drafts = draftsToTree(md, s.name, s, [
      {'kind': 'pending', 'pos': md.indexOf('- 가'), 'check': '가', 'how': 'parent', 'text': '묶음',
        'range': {'anchor': {'pos': md.indexOf('- 가'), 'check': '가'}, 'focus': {'pos': md.indexOf('- 나'), 'check': '나'}}},
      {'kind': 'title', 'pos': 999, 'check': '없음', 'text': '남는 초안'},
    ]);
    final ka = s.t.tree.children[0].id, kb = s.t.tree.children[1].id;
    expect(drafts[0]['pos'], s.nodeOf(ka)!.start);
    expect((drafts[0]['range'] as Map)['focus'], {'pos': s.nodeOf(kb)!.start, 'check': '나'});
    expect(drafts[1], {'kind': 'orphan', 'text': '남는 초안'}); // 못 찾으면 보존 목록으로(새 좌표로 다시 해석하지 않는다)
  });

  test('2차 7: .whmind 저장은 패키지가 아닌 기존 파일(.md 바이트)을 덮지 않는다', () async {
    whmind(true);
    final e = Env();
    final md = bytes('# 원본\n');
    e.fa.set('note.whmind', md);
    expect(await e.flow.newMap(), isTrue);
    final saving = e.flow.saveAs();
    (await e.dlg('저장할 파일 이름')).input('note');
    (await e.dlg('같은 이름의 파일이 이미 있습니다')).choose('덮어쓰기…');
    (await e.dlg('이 파일에는 쓸 수 없습니다')).choose('확인');
    (await e.dlg('저장할 파일 이름')).cancel();
    expect(await saving, isFalse);
    expect(e.fa.get('note.whmind'), md);
  });

  test('2차 4: setext 헤딩 꼴 메모도 보호 인용 → 투영 좌표가 맞고 잘라내기 글이 정확', () {
    final d = m.TDoc(root: m.TNode(title: 'R', note: '메모\n---', children: [m.TNode(title: 'a', note: '설명\n===')]));
    final s = WhSession.open(m.encodePackage(m.Package(d, const {})), name: 'map');
    expect(s.exact, true);
    expect(s.tree.children.single.children, isEmpty);
    final a = d.root.children.single.id;
    expect(cmd.copy(s, a), contains('- a\n'));
    expect(s.noteOf(s.tree.children.single), '설명\n===');
  });

  test('2차 5: 아는 키라도 앱이 쓸 수 없는 값·빈 주석은 꾸밈이 아니다(제목 글자로 보존)', () {
    expect(decoKnownOnly('<!-- mm: fill=red -->'), true);
    expect(decoKnownOnly('<!-- mm: boundary -->'), true);
    for (final x in ['<!-- mm: fill=chartreuse -->', '<!-- mm: shape=unknown -->', '<!-- mm: shape=rect -->', '<!-- mm: summary -->', '<!-- mm: -->', '<!-- mm: fill=red fill=red -->']) {
      expect(decoKnownOnly(x), false, reason: x);
    }
    final s = WhSession.blank(rootTitle: 'R');
    expect(s.execute(const RenameOp([], '설명 <!-- mm: fill=chartreuse -->')), isA<ExecOk>());
    expect(s.t.tree.title, '설명 <!-- mm: fill=chartreuse -->');
    expect(s.t.tree.style, isNull);
  });

  test('2차 권장 8: 옛 md 백업 복구도 frontmatter를 루트 메모 앞에', () {
    final d = docFromMarkdown('---\na: 1\n---\n# R\n\n- x\n', 'f');
    expect(d.root.note, '---\na: 1\n---');
    expect(d.root.children.single.title, 'x');
  });

  // ---------- 회귀 ----------
  test('3차 1·3: 64자 자원 이름도 복구, 바뀜 알림 순간에 그림이 이미 있다', () {
    final full = 'resources/${m.sha256Hex(png)}.png';
    final d = m.TDoc(root: m.TNode(title: 'R', note: '![]($full)'));
    final src = WhSession.open(m.encodePackage(m.Package(d, {full: png})), name: 'map');
    final b = {'text': src.text, ...src.backupExtra()};
    final fresh = WhSession.blank();
    Uint8List? seen;
    fresh.subscribe((_) => seen = fresh.resources[full]);
    expect(fresh.restore(b), true);
    expect(seen, png);
  });

  test('3차 2: 되살리지 못한 백업을 옮기지도 못하면 저장해도 그 백업을 지우지 않는다', () async {
    whmind(true);
    final e = Env();
    e.fa.set('map.whmind', withImage());
    await e.open('map.whmind');
    e.s.execute(const RenameOp([0], '바꿈'));
    e.flow.backup();
    final docId = e.s.docId;
    await e.flow.backupIdle();
    e.st.backups[docId] = {...e.st.backups[docId]!, 'content': '{깨짐'};
    final e2 = await e.restart();
    e2.st.failBackup = true;
    e2.fa.queue.add('map.whmind');
    final opened = e2.flow.open();
    (await e2.dlg('저장하지 않은 편집이 있습니다')).choose('복구');
    expect(await opened, isTrue);
    e2.s.execute(const RenameOp([0], '새 편집'));
    expect(await e2.flow.save(), isTrue);
    await e2.flow.backupIdle();
    expect(e2.st.backups[docId]?['content'], '{깨짐');
  });

  test('3차 4: 빈 기존 파일도 .whmind로 덮지 않는다', () async {
    whmind(true);
    final e = Env();
    e.fa.set('empty.whmind', <int>[]);
    expect(await e.flow.newMap(), isTrue);
    final saving = e.flow.saveAs();
    (await e.dlg('저장할 파일 이름')).input('empty');
    (await e.dlg('같은 이름의 파일이 이미 있습니다')).choose('덮어쓰기…');
    (await e.dlg('이 파일에는 쓸 수 없습니다')).choose('확인');
    (await e.dlg('저장할 파일 이름')).cancel();
    expect(await saving, isFalse);
    expect(e.fa.get('empty.whmind'), isEmpty);
  });

  test('3차 4: 다른 앱이 md로 바꾼 지금 파일도 .whmind로 덮지 않는다', () async {
    whmind(true);
    final e = Env();
    e.fa.set('map.whmind', withImage());
    await e.open('map.whmind');
    e.s.execute(const RenameOp([0], '바꿈'));
    final md = bytes('# 다른 앱\n');
    e.fa.set('map.whmind', md);
    final saving2 = e.flow.save();
    (await e.dlg('다른 앱에서 파일이 바뀌었습니다')).choose('덮어쓰기…');
    (await e.dlg()).choose('덮어쓰기');
    (await e.dlg('이 파일에는 쓸 수 없습니다')).choose('취소');
    expect(await saving2, isFalse);
    expect(e.fa.get('map.whmind'), md);
  });

  test('3차 권장 5: 시작·끝 구분자가 다르면 frontmatter가 아니다', () {
    final note = docFromMarkdown('---\na\n+++\n# R\n', 'f').root.note;
    expect('\n$note\n'.split('\na\n').length, lessThanOrEqualTo(2), reason: note); // 같은 글을 두 번 붙이지 않음
  });

  test('4차 권장: 쓰다 만 파일이 패키지 꼴이 아니면 「다시 시도」 없이 다른 이름 저장만', () async {
    whmind(true);
    final fa = _Tearing();
    final e = Env(fa);
    fa.set('map.whmind', withImage());
    await e.open('map.whmind');
    e.s.execute(const RenameOp([0], '바꿈'));
    fa.tear = true;
    final saving = e.flow.save();
    final d = await e.dlg('파일에 저장하지 못했습니다');
    expect(d.labels, ['취소', '다른 이름으로 저장']);
    expect(d.start, '다른 이름으로 저장');
    d.choose('취소');
    expect(await saving, isFalse);
  });
}

/// 쓰기 도중 파일이 짧게 잘린 채 되돌리지도 못한 상태(damaged)를 흉내 낸다
class _Tearing extends FakeAccess {
  bool tear = false;
  @override
  Future<void> writeBytes(FileHandle h, Uint8List bytes) async {
    if (!tear) return super.writeBytes(h, bytes);
    files[h.name] = Uint8List.fromList(bytes.sublist(0, 10));
    throw const AccessError(damagedError, 'torn');
  }
}

// ---------- 자동 저장 ----------
Future<Env> openedWh(String name) async {
  final e = Env();
  e.fa.set(name, m.encodePackage(m.Package(m.TDoc(root: m.TNode(title: 'R', children: [m.TNode(title: 'a')])), const {})));
  e.fa.queue.add(name);
  expect(await e.flow.open(), isTrue);
  return e;
}

void edit(Env e, String title) {
  final s = e.s as WhSession;
  expect(s.execute(RenameOp(const [0], title)), isA<ExecOk>());
}

void autosaveTests() {
  test('자동 저장이 권한 확인을 기다리는 동안 다른 이름 저장이 시작되면 원본에 쓰지 않는다', () async {
    whmind(true);
    final e = await openedWh('a.whmind');
    final orig = e.fa.get('a.whmind');
    edit(e, '바꿈');
    e.fa.permDelay = const Duration(milliseconds: 30);
    final auto = e.flow.autoSave();
    final saving = e.flow.saveAs(); // 피커·이름 묻기(진행 중 = working)
    expect(await auto, isFalse);
    expect(e.fa.get('a.whmind'), orig);
    (await e.dlg('저장할 파일 이름')).input('b');
    expect(await saving, isTrue);
    expect(e.handleName, 'b.whmind');
  });

  test('외부 변경으로 멈춘 자동 저장은 다른 이름 저장에 성공하면 다시 켜진다', () async {
    whmind(true);
    final e = await openedWh('a.whmind');
    edit(e, '하나');
    final ext = m.encodePackage(m.Package(m.TDoc(root: m.TNode(title: '남의 것')), const {}));
    e.fa.set('a.whmind', ext);
    expect(await e.flow.autoSave(), isFalse);
    expect(e.host.toasts.last, contains('자동 저장을 멈췄습니다'));
    expect(e.fa.get('a.whmind'), ext);
    await e.noDialog(); // 충돌 대화상자로 조르지 않는다
    edit(e, '둘');
    expect(await e.flow.autoSave(), isFalse); // 멈춘 채
    final saving = e.flow.saveAs();
    (await e.dlg('저장할 파일 이름')).input('b');
    expect(await saving, isTrue);
    edit(e, '셋');
    expect(await e.flow.autoSave(), isTrue);
    expect(m.decodePackage(e.fa.get('b.whmind')!).doc.root.children.single.title, '셋');
    expect(e.fa.get('a.whmind'), ext);
  });

  test('자동 저장: 권한이 없으면(웹 다시 열기) 묻지 않고 멈춤, 직접 저장이 권한을 받으면 다시 켜짐', () async {
    whmind(true);
    final e = await openedWh('a.whmind');
    edit(e, '하나');
    e.fa.perm['a.whmind'] = Perm.prompt;
    expect(await e.flow.autoSave(), isFalse);
    expect(e.fa.requests, 0);
    await e.noDialog();
    final saving = e.flow.save();
    (await e.dlg('파일 저장 권한이 필요합니다')).choose('권한 다시 요청');
    expect(await saving, isTrue);
    edit(e, '둘');
    expect(await e.flow.autoSave(), isTrue);
    expect(m.decodePackage(e.fa.get('a.whmind')!).doc.root.children.single.title, '둘');
  });

  test('자동 저장 안전 취소 뒤 다른 이름 저장도 취소하면, 다음 편집은 다시 자동 저장', () async {
    whmind(true);
    final e = await openedWh('a.whmind');
    edit(e, '하나');
    e.fa.permDelay = const Duration(milliseconds: 30);
    final auto = e.flow.autoSave();
    final saving = e.flow.saveAs();
    expect(await auto, isFalse); // 안전 취소
    (await e.dlg('저장할 파일 이름')).cancel();
    expect(await saving, isFalse);
    e.fa.permDelay = Duration.zero;
    edit(e, '둘');
    expect(await e.flow.autoSave(), isTrue);
    expect(m.decodePackage(e.fa.get('a.whmind')!).doc.root.children.single.title, '둘');
  });

  test('.md로 내보내기: 마크다운 + assets/ 그림, 지금 파일·저장 상태 그대로', () async {
    whmind(true);
    final e = Env();
    e.fa.set('map.whmind', withImage());
    e.fa.queue.add('map.whmind');
    expect(await e.flow.open(), isTrue);
    final before = e.fa.get('map.whmind');
    final f = e.flow.exportMarkdown();
    (await e.dlg('내보낼 마크다운 파일 이름')).input('out');
    expect(await f, isTrue);
    final rn = m.resourceName(png, 'png').split('/').last;
    expect(utf8.decode(e.fa.get('out.md')!), contains('![](assets/$rn)'));
    expect(e.fa.get('assets/$rn'), png);
    expect(e.fa.get('map.whmind'), before);
    expect(e.handleName, 'map.whmind');
    expect(e.s.dirty, false);
    expect(e.host.toasts.last, contains('그림 1개'));
  });

  test('쓰다 만 그림 파일이 남아 있으면 다시 내보낼 때 바른 바이트로 다시 쓴다', () async {
    whmind(true);
    final e = Env();
    e.fa.set('map.whmind', withImage());
    e.fa.queue.add('map.whmind');
    expect(await e.flow.open(), isTrue);
    final rn = m.resourceName(png, 'png').split('/').last;
    e.fa.set('assets/$rn', const []); // 지난번 실패로 남은 빈 파일
    final f = e.flow.exportMarkdown();
    (await e.dlg('내보낼 마크다운 파일 이름')).input('out');
    expect(await f, isTrue);
    expect(e.fa.get('assets/$rn'), png);
  });

  test('assets/에 같은 이름의 다른 그림(사용자 파일)이 있으면 덮지 않고 알린다', () async {
    whmind(true);
    final e = Env();
    e.fa.set('map.whmind', withImage());
    e.fa.queue.add('map.whmind');
    expect(await e.flow.open(), isTrue);
    final rn = m.resourceName(png, 'png').split('/').last;
    e.fa.set('assets/$rn', utf8.encode('사용자가 고친 그림'));
    final f = e.flow.exportMarkdown();
    (await e.dlg('내보낼 마크다운 파일 이름')).input('out');
    expect(await f, isTrue);
    expect(utf8.decode(e.fa.get('assets/$rn')!), '사용자가 고친 그림');
    expect(e.host.toasts.last, contains('덮어쓰지 않았습니다'));
  });
}
