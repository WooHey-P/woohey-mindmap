// 문서 세션 단위 테스트.
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

List<String> idsAt(Session s, List<List<int>> paths) => [for (final p in paths) s.idAt(p)!];
List<Path?> pathsOf(Session s, List<String> ids) => [for (final id in ids) s.pathOf(id)];

void main() {
  // ---------- CRLF·BOM 좌표 ----------
  test('CRLF 파일: 열기 → 명령 → 저장 바이트가 손으로 쓴 기대와 정확히 같다', () {
    final s = open('# R\r\n\r\n## A\r\n\r\n메모 ✓\r\n\r\n## B\r\n\r\n- x\r\n- y\r\n');
    final b = s.idAt([1])!;
    expect(cmd.rename(s, b, '비'), like({'ok': true, 'focusId': b}));
    expect(saved(s), '# R\r\n\r\n## A\r\n\r\n메모 ✓\r\n\r\n## 비\r\n\r\n- x\r\n- y\r\n');
    expect(cmd.addChild(s, b, 'z'), like({'ok': true}));
    expect(saved(s), '# R\r\n\r\n## A\r\n\r\n메모 ✓\r\n\r\n## 비\r\n\r\n- x\r\n- y\r\n- z\r\n');
    expect(cmd.moveUp(s, b), like({'ok': true, 'focusId': b}));
    expect(saved(s), '# R\r\n\r\n## 비\r\n\r\n- x\r\n- y\r\n- z\r\n\r\n## A\r\n\r\n메모 ✓\r\n');
    cmd.undo(s);
    cmd.undo(s);
    cmd.undo(s);
    expect(saved(s), '# R\r\n\r\n## A\r\n\r\n메모 ✓\r\n\r\n## B\r\n\r\n- x\r\n- y\r\n');
    expect(s.dirty, false);
  });

  test('BOM + CRLF: BOM 한 번, 줄바꿈 CRLF 유지', () {
    final s = open('﻿- a\r\n- b\r\n');
    cmd.addSibling(s, s.idAt([0])!, 'n');
    expect(s.snapshotForSave().bytes.sublist(0, 3), [0xef, 0xbb, 0xbf]);
    expect(str(s.snapshotForSave().bytes), '﻿- a\r\n- n\r\n- b\r\n');
  });

  // ---------- stale 트리 ----------
  test('아웃라인 타이핑 직후 명령은 최신 트리로 실행된다', () {
    final s = open('# R\n\n## A\n\n## B\n');
    final b = s.idAt([1])!;
    s.applyTextChange(const ChangeSpec(from: 5, insert: '## 새로 친 헤딩\n\n')); // A 앞에
    expect(s.treeRev, lessThan(s.rev)); // 아직 파싱 안 함(맵 렌더 디바운스 자리)
    expect(cmd.rename(s, b, 'B2'), like({'ok': true, 'focusId': b}));
    expect(s.text, '# R\n\n## 새로 친 헤딩\n\n## A\n\n## B2\n');
    expect(s.treeRev, s.rev);
    expect(s.pathOf(b), [2]);
    invariants(s);
  });

  test('타이핑 여러 번이 쌓인 뒤에도 id는 위치로 이어진다', () {
    final s = open('- a\n- b\n- c\n');
    final ids = idsAt(s, [
      [0],
      [1],
      [2],
    ]);
    s.applyTextChange(const ChangeSpec(from: 3, insert: '가')); // a 제목 끝
    s.applyTextChange(const ChangeSpec(from: 0, insert: '- 맨 앞\n'));
    final c = s.text.indexOf('- c');
    s.applyTextChange(ChangeSpec(from: c + 2, to: c + 3, insert: 'c2')); // 제목만(줄 전체를 다시 치면 새 노드)
    expect(s.text, '- 맨 앞\n- a가\n- b\n- c2\n');
    expect(pathsOf(s, ids), [
      [1],
      [2],
      [3],
    ]);
  });

  // ---------- id 승계 ----------
  test('중복 제목: 앞 항목 삽입·삭제 뒤에도 각 항목 id와 선택이 그대로', () {
    final s = open('- a\n- a\n- a\n');
    final ids = idsAt(s, [
      [0],
      [1],
      [2],
    ]);
    s.select(ids[2]);
    cmd.addSibling(s, ids[0], '앞', false);
    expect(s.text, '- 앞\n- a\n- a\n- a\n');
    expect(pathsOf(s, ids), [
      [1],
      [2],
      [3],
    ]);
    s.select(ids[2]);
    cmd.remove(s, ids[1]);
    expect(pathsOf(s, ids), [
      [1],
      null,
      [2],
    ]);
    expect(s.selection, ids[2]); // remove의 포커스(다음 형제)가 선택
    cmd.undo(s);
    expect(pathsOf(s, ids), [
      [1],
      [2],
      [3],
    ]); // 되돌린 삭제 노드도 원래 id
  });

  test('이동한 하위 트리는 id·접힘 유지, 실행 취소 뒤에도 같은 id', () {
    final s = open('# R\n\n## A\n\n### a1\n\n#### a2\n\n## B\n');
    final ids = idsAt(s, [
      [0],
      [0, 0],
      [0, 0, 0],
    ]);
    final [a, a1, _] = ids;
    s.toggleFold(a1);
    s.select(a);
    expect(cmd.moveDown(s, a), like({'ok': true, 'focusId': a}));
    expect(pathsOf(s, ids), [
      [1],
      [1, 0],
      [1, 0, 0],
    ]);
    expect(s.folded.contains(a1), true);
    cmd.indent(s, a); // B 아래로: 깊이 변환(헤딩 깊이 +1)
    expect(s.text, '# R\n\n## B\n\n### A\n\n#### a1\n\n##### a2\n');
    expect(pathsOf(s, ids), [
      [0, 0],
      [0, 0, 0],
      [0, 0, 0, 0],
    ]);
    cmd.undo(s);
    cmd.undo(s);
    expect(pathsOf(s, ids), [
      [0],
      [0, 0],
      [0, 0, 0],
    ]);
    expect(s.selection, a);
    expect(s.folded.contains(a1), true);
    cmd.redo(s);
    expect(s.pathOf(a1), [1, 0]);
    invariants(s);
  });

  test('타이핑으로 선택 노드가 사라지면 가장 가까운 살아남은 조상', () {
    final s = open('# R\n\n## A\n\n- x\n  - y\n');
    final [a, x, y] = idsAt(s, [
      [0],
      [0, 0],
      [0, 0, 0],
    ]);
    s.select(y);
    final from = s.text.indexOf('- x');
    s.applyTextChange(ChangeSpec(from: from, to: s.text.length, insert: ''));
    expect(s.tree.children[0].children.length, 0);
    expect(s.selection, a);
    expect(s.nodeOf(x), isNull);
  });

  // ---------- 루트 승격·강등 ----------
  test('H1 둘 → 하나(승격): 선택·접힘 유지, 되돌리면 강등돼도 유지', () {
    final s = open('# A\n\n## x\n\n### y\n\n# B\n');
    expect(s.tree.virtual, true);
    final [a, x, y, b] = idsAt(s, [
      [0],
      [0, 0],
      [0, 0, 0],
      [1],
    ]);
    s.select(x);
    s.toggleFold(x);
    expect(cmd.remove(s, b), like({'ok': true}));
    expect(s.tree.virtual, false);
    expect(s.idOf(s.tree)!, a);
    expect(s.selection, a); // remove 포커스: 이전 형제 A(승격 보정으로 새 루트)
    s.select(x);
    expect(pathsOf(s, [a, x, y]), [
      <int>[],
      [0],
      [0, 0],
    ]);
    expect(s.folded.contains(x), true);
    cmd.undo(s);
    expect(s.tree.virtual, true);
    expect(pathsOf(s, [a, x, y, b]), [
      [0],
      [0, 0],
      [0, 0, 0],
      [1],
    ]);
    expect(s.folded.contains(x), true);
    invariants(s);
  });

  test('명령이 일으키는 승격: 포커스·moved 경로를 새 루트 기준으로 보정', () {
    final s = open('# A\n\n# B\n\n## z\n');
    final [a, b, z] = idsAt(s, [
      [0],
      [1],
      [1, 0],
    ]);
    s.select(b);
    s.toggleFold(b);
    expect(cmd.indent(s, b), like({'ok': true, 'focusId': b}));
    expect(s.text, '# A\n\n## B\n\n### z\n');
    expect(s.tree.virtual, false);
    expect(pathsOf(s, [a, b, z]), [
      <int>[],
      [0],
      [0, 0],
    ]);
    expect(s.selection, b);
    expect(s.folded.contains(b), true);
    cmd.undo(s);
    expect(pathsOf(s, [a, b, z]), [
      [0],
      [1],
      [1, 0],
    ]);
    expect(s.selection, b);
  });

  test('아웃라인에서 H1 추가(강등): 선택·접힘 유지', () {
    final s = open('# A\n\n## x\n\n### y\n');
    final [a, x] = idsAt(s, [
      [],
      [0],
    ]);
    s.select(x);
    s.toggleFold(x);
    s.applyTextChange(ChangeSpec(from: s.text.length, insert: '\n# B\n'));
    expect(s.tree.virtual, true);
    expect(pathsOf(s, [a, x]), [
      [0],
      [0, 0],
    ]);
    expect(s.selection, x);
    expect(s.folded.contains(x), true);
    invariants(s);
  });

  // ---------- dirty·저장 ----------
  test('dirty: 실행 취소로 파일과 같아지면 해제, 저장 뒤에는 새 기준선', () {
    final s = open('# R\n\n- a\n');
    expect(s.dirty, false);
    cmd.rename(s, s.idAt([0])!, 'b');
    expect(s.dirty, true);
    cmd.undo(s);
    expect(s.dirty, false);
    cmd.redo(s);
    final snap = s.snapshotForSave();
    s.markSaved(snap.bytes, snap.rev);
    expect(s.dirty, false);
    expect(s.baseline.rev, snap.rev);
    cmd.undo(s);
    expect(s.dirty, true); // 저장한 파일과 다르다
  });

  test('저장 중 편집: 캡처한 rev 이후 변경은 dirty로 남는다', () {
    final s = open('- a\n');
    cmd.rename(s, s.idAt([0])!, 'b');
    final snap = s.snapshotForSave();
    s.applyTextChange(ChangeSpec(from: s.text.length, insert: '- c\n'));
    s.markSaved(snap.bytes, snap.rev);
    expect(s.dirty, true);
    expect(s.rev, greaterThan(s.baseline.rev));
  });

  // ---------- 거부 ----------
  test('거부: 텍스트·이력·rev 불변, 알림 문구', () {
    final s = open('# R\n\n- a\n- b\n');
    final before = [saved(s), s.rev, ...depth(s)];
    final root = s.idOf(s.tree)!;
    final a = s.idAt([0])!;
    final r = cmd.rename(s, a, '<div>');
    expect(r.toJson().keys, unorderedEquals(['ok', 'reason', 'userMessage']));
    expect(r, like({'ok': false, 'reason': isA<String>(), 'userMessage': '이 변경을 적용하지 못했습니다. 입력한 제목은 그대로입니다.'}));
    expect(cmd.remove(s, root), like({'ok': false, 'userMessage': '루트는 삭제할 수 없습니다.'}));
    expect(cmd.moveUp(s, root), like({'ok': false}));
    expect(cmd.paste(s, a, '---\nx: 1\n---\n# H\n'), like({'ok': false, 'reason': 'frontmatter'}));
    expect(cmd.paste(s, a, '- [l][r]\n\n  [r]: https://a.com\n'), like({'ok': false, 'reason': 'link reference definition'}));
    expect(cmd.paste(s, a, '```\ncode\n```\n'), like({'ok': false}));
    expect(cmd.setNote(s, a, '```\n코드'), like({'ok': false, 'userMessage': '이 메모를 적용하지 못했습니다. 입력한 메모는 그대로입니다.'}));
    expect(cmd.addChild(s, 'nope', 'x'), like({'ok': false, 'reason': 'unknown-node'}));
    expect([saved(s), s.rev, ...depth(s)], before);
  });

  test('가상 루트 rename 거부, 빈 새 맵의 루트 입력은 H1', () {
    final f = open('- a\n');
    expect(cmd.rename(f, f.idOf(f.tree)!, 'x'), like({'ok': false, 'userMessage': '루트 이름은 파일 이름입니다. 바꾸려면 다른 이름으로 저장하세요.'}));
    final s = newSession();
    expect(s.text, '');
    expect(s.dirty, false);
    final r = cmd.rename(s, s.selection, '아이디어');
    expect(r, like({'ok': true}));
    expect(s.text, '# 아이디어\n');
    expect(s.tree.virtual, false);
    expect(s.selection, s.idOf(s.tree)!);
    expect(s.dirty, true);
    cmd.undo(s);
    expect(s.text, '');
    expect(newSession('제목').text, '# 제목\n');
  });

  test('루트에서 addSibling = addChild', () {
    final s = open('# R\n\n- a\n');
    expect(cmd.addSibling(s, s.idOf(s.tree)!, 'n'), like({'ok': true}));
    expect(s.text, '# R\n\n- a\n- n\n');
    expect(s.pathOf(s.selection), [1]);
  });

  test('remove 다음 선택: 다음 형제 → 이전 형제 → 부모', () {
    final s = open('# R\n\n- a\n- b\n- c\n');
    final [a, b, c] = idsAt(s, [
      [0],
      [1],
      [2],
    ]);
    expect(cmd.remove(s, b), like({'focusId': c}));
    expect(cmd.remove(s, c), like({'focusId': a}));
    expect(cmd.remove(s, a), like({'focusId': s.idOf(s.tree)!}));
  });

  // ---------- 이력 ----------
  test('명령 하나 = 실행 취소 한 번(isolateHistory), 이웃 타이핑과 합쳐지지 않는다', () {
    final s = open('- a\n- b\n');
    final a = s.idAt([0])!;
    s.applyTextChange(const ChangeSpec(from: 3, insert: '1'));
    cmd.rename(s, a, 'x');
    cmd.rename(s, a, 'y');
    s.applyTextChange(const ChangeSpec(from: 3, insert: '2')); // 명령 직후(같은 시각) 인접 타이핑
    expect(s.text, '- y2\n- b\n');
    expect(undoDepth(s.state), 4);
    cmd.undo(s);
    expect(s.text, '- y\n- b\n');
    cmd.undo(s);
    expect(s.text, '- x\n- b\n');
    cmd.undo(s);
    expect(s.text, '- a1\n- b\n');
    cmd.undo(s);
    expect(s.text, '- a\n- b\n');
    expect(cmd.undo(s), false);
  });

  test('아웃라인 타이핑과 맵 명령은 같은 이력: 맵에서 아웃라인 변경을 취소', () {
    final s = open('# R\n\n## A\n\n- x\n');
    final a = s.idAt([0])!;
    s.applyTextChange(ChangeSpec(from: s.text.length, insert: '- 아웃라인에서\n'));
    cmd.addChild(s, a, '맵에서');
    expect(s.text, '# R\n\n## A\n\n- x\n- 아웃라인에서\n- 맵에서\n');
    cmd.undo(s);
    cmd.undo(s);
    expect(s.text, '# R\n\n## A\n\n- x\n');
    cmd.redo(s);
    expect(s.text, '# R\n\n## A\n\n- x\n- 아웃라인에서\n');
    cmd.redo(s);
    expect(s.text, '# R\n\n## A\n\n- x\n- 아웃라인에서\n- 맵에서\n');
  });

  test('실행 취소는 명령 전 선택, 다시 실행은 명령 뒤 선택', () {
    final s = open('# R\n\n- a\n');
    final a = s.idAt([0])!;
    s.select(a);
    final r = cmd.addChild(s, a, 'c') as cmd.CmdOk;
    expect(s.selection, r.focusId);
    s.select(s.idOf(s.tree)!); // 다른 곳을 보다가
    cmd.undo(s);
    expect(s.selection, a);
    cmd.redo(s);
    expect(s.selection, r.focusId);
  });

  test('subscribe: 이유·rev·포커스', () {
    final s = open('- a\n');
    final got = <Change>[];
    final off = s.subscribe(got.add);
    final r = cmd.rename(s, s.idAt([0])!, 'b') as cmd.CmdOk;
    s.applyTextChange(const ChangeSpec(from: 0, insert: '- 0\n'));
    cmd.undo(s);
    cmd.redo(s);
    off();
    cmd.undo(s);
    expect(got.map((c) => c.reason), [Reason.cmd, Reason.outline, Reason.undo, Reason.redo]);
    expect(got.map((c) => c.rev), [1, 2, 3, 4]);
    expect(got[0].focusId, r.focusId);
    expect(got[1].focusId, isNull);
  });

  test('다른 state에서 만든 트랜잭션은 받지 않는다', () {
    final s = open('- a\n');
    final tr = s.state.update(changes: const ChangeSpec(from: 0, insert: 'x'));
    s.applyTextChange(const ChangeSpec(from: 0, insert: 'y'));
    expect(() => s.dispatch(tr), throwsA(anything));
  });

  // ---------- 복사·붙여넣기 ----------
  test('copy → paste 왕복: 마지막 자식으로, 실행 취소 한 번에 사라짐', () {
    const src = '# R\n\n## A\n\n메모 **굵게**\n\n- [x] 할 일\n  - 하위 `코드`\n\n## B\n\n- b1\n';
    final s = open(src);
    final [a, b] = idsAt(s, [
      [0],
      [1],
    ]);
    final md = cmd.copy(s, a)!;
    expect(md, '## A\n\n메모 **굵게**\n\n- [x] 할 일\n  - 하위 `코드`\n');
    final r = cmd.paste(s, b, md);
    expect(r, like({'ok': true}));
    final t = s.tree;
    expect(modelJson(t.children[1].children[1]), modelJson(parse(src, '').children[0]));
    expect(s.pathOf((r as cmd.CmdOk).focusId), [1, 1]);
    expect(depth(s), [1, 0]);
    // 다시 연 트리 = 지금 트리
    expect(modelJson(parse(saved(s), s.name)), modelJson(t));
    cmd.undo(s);
    expect(s.text, src);
    expect(cmd.paste(s, b, '한 줄'), like({'ok': true}));
    expect(s.text, src.replaceFirst('- b1\n', '- b1\n- 한 줄\n'));
  });

  // ---------- 메모에 헤딩·리스트 ----------
  test('메모의 헤딩·리스트는 새 노드: 적용 직후 트리 = 저장 후 다시 연 트리', () {
    final s = open('# R\n\n## A\n\n### a1\n\n## B\n');
    final [a, a1, b] = idsAt(s, [
      [0],
      [0, 0],
      [1],
    ]);
    expect(cmd.setNote(s, a, '메모\n\n- 리스트 자식\n\n### 메모 헤딩'), like({'ok': true, 'focusId': a}));
    expect(s.text, '# R\n\n## A\n\n메모\n\n- 리스트 자식\n\n### 메모 헤딩\n\n### a1\n\n## B\n');
    final t = s.tree;
    expect(t.children[0].children.map((c) => c.title), ['리스트 자식', '메모 헤딩', 'a1']);
    expect(modelJson(parse(saved(s), s.name)), modelJson(t));
    expect(pathsOf(s, [a, a1, b]), [
      [0],
      [0, 2],
      [1],
    ]);
    // 같은 깊이 헤딩은 뒤 형제 노드를 가져간다(파일 순서 그대로)
    expect(cmd.setNote(s, a, '## 끼운 형제'), like({'ok': true}));
    expect(s.tree.children.map((c) => c.title), ['A', '끼운 형제', 'B']);
    expect(s.pathOf(a1), [1, 2]); // 리스트 자식·메모 헤딩·a1 모두 새 형제 아래로
    cmd.undo(s);
    cmd.undo(s);
    expect(s.text, '# R\n\n## A\n\n### a1\n\n## B\n');
  });

  test('리스트 항목 메모의 리스트는 하위 항목, 헤딩은 메모로 남는다', () {
    final s = open('- a\n  - c\n- b\n');
    final a = s.idAt([0])!;
    expect(cmd.setNote(s, a, '문단\n\n- 새 하위\n\n## 항목 안 헤딩'), like({'ok': true}));
    final n = s.tree.children[0];
    expect(n.children.map((c) => c.title), ['새 하위', 'c']);
    expect(n.notes.map((x) => x.block['type']), ['paragraph', 'heading']);
    expect(modelJson(parse(saved(s), s.name)), modelJson(s.tree));
  });

  test('메모로 루트 승격·강등: 선택 유지', () {
    final v = open('앞 문단\n');
    expect(cmd.setNote(v, v.idOf(v.tree)!, '# 제목\n\n본문'), like({'ok': true}));
    expect(v.tree.virtual, false);
    expect(v.selection, v.idOf(v.tree)!);
    final s = open('# A\n\n## x\n');
    final [a, x] = idsAt(s, [
      [],
      [0],
    ]);
    expect(cmd.setNote(s, a, '# 두 번째 H1'), like({'ok': true, 'focusId': a}));
    expect(s.tree.virtual, true);
    expect(pathsOf(s, [a, x]), [
      [0],
      [1, 0],
    ]);
  });

  test('메모 거부: frontmatter·문서를 삼키는 펜스', () {
    final s = open('# R\n\n## A\n\n## B\n');
    final a = s.idAt([0])!;
    expect(cmd.setNote(s, a, '---\nx: 1\n---\n\n## H'), like({'ok': false}));
    expect(cmd.setNote(s, a, '## H\n\n```\n안 닫힌 펜스'), like({'ok': false}));
    expect(s.text, '# R\n\n## A\n\n## B\n');
  });

  // ---------- 접기 ----------
  test('접기: 텍스트·이력 밖, 조상을 접으면 선택이 접힌 노드로, 보이는 노드만', () {
    final s = open('# R\n\n## A\n\n- x\n  - y\n\n## B\n');
    final [a, x, y, b] = idsAt(s, [
      [0],
      [0, 0],
      [0, 0, 0],
      [1],
    ]);
    final before = [saved(s), s.rev, ...depth(s)];
    expect(s.toggleFold(y), false); // 자식 없음
    s.select(y);
    expect(s.toggleFold(a), true);
    expect(s.selection, a);
    expect([saved(s), s.rev, ...depth(s)], before);
    expect(visibleNodes(s.tree, s.isFolded).map((n) => n.title), ['R', 'A', 'B']);
    // 편집 뒤에도 유지
    cmd.rename(s, b, 'B2');
    cmd.addSibling(s, a, '앞', false);
    expect(s.folded.contains(a), true);
    // 숨은 노드를 고르면(아웃라인) 조상만 펼친다
    s.toggleFold(x);
    expect(s.select(y), true);
    expect(s.folded.contains(a) || s.folded.contains(x), false);
    s.toggleFold(x);
    expect(s.revealPath(x), false); // x 자신은 접힌 채(조상만)
    expect(s.folded.contains(x), true);
    // 다시 열면 모두 펼침
    expect(open(saved(s)).folded.length, 0);
  });

  test('접힌 노드에 자식을 만들면 펼쳐 보인다, 자식이 모두 사라지면 접힘 해제', () {
    final s = open('- a\n  - b\n');
    final [a, b] = idsAt(s, [
      [0],
      [0, 0],
    ]);
    s.toggleFold(a);
    cmd.addChild(s, a, 'c');
    expect(s.folded.contains(a), false);
    s.toggleFold(a);
    cmd.remove(s, b);
    cmd.remove(s, s.idAt([0, 0])!);
    expect(s.folded.contains(a), false);
  });

  test('bytes 헬퍼 확인용: 원본 그대로 저장', () {
    const src = '﻿# R\r\n\r\n- a\r\n';
    expect(open(src).snapshotForSave().bytes, bytes(src));
  });
}
