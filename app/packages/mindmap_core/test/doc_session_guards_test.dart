// 세션 입력 검사 회귀: 메모 코드 값, 교체된 노드 id, 선두 U+FEFF, 이력 밖 편집, 삭제 실행 취소의 접힘, 제목·원문 검사. 입력·저장 바이트·이력 깊이·노드 id를 직접 지정한다.
import 'dart:convert';

import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

void main() {
  // ---------- 리스트 노드 메모의 코드 값 ----------
  test('리스트 메모 속 하위 항목의 탭 코드: 값이 바뀌면 거부, 원문·이력 불변', () {
    final s = open('- A\n- B\n');
    final a = s.idAt([0])!;
    expect(cmd.setNote(s, a, '- child\n\n  ```\n\t\trecipe\n  ```'), like({'ok': false}));
    expect(cmd.setNote(s, a, '- child\n\n\t\tcode\n\t\tmore'), like({'ok': false}));
    expect(saved(s), '- A\n- B\n');
    expect(depth(s), [0, 0]);
    expect(s.rev, 0);
  });

  test('대조: 공백 들여쓰기 코드는 값 그대로 적용', () {
    final s = open('- A\n- B\n');
    final a = s.idAt([0])!;
    expect(cmd.setNote(s, a, '- child\n\n  ```\n  recipe\n  ```'), like({'ok': true, 'changed': true, 'focusId': a}));
    expect(saved(s), '- A\n\n  - child\n\n    ```\n    recipe\n    ```\n\n- B\n');
    expect(depth(s), [1, 0]);
  });

  // ---------- 통째로 교체된 노드의 id ----------
  test('아웃라인에서 항목 줄 전체를 교체: 옛 id 폐기, 선택은 살아남은 조상, 옛 id 명령은 거부', () {
    final s = open('- A\n- B\n- C\n');
    final root = s.idOf(s.tree)!, a = s.idAt([0])!, b = s.idAt([1])!, c = s.idAt([2])!;
    s.select(b);
    s.applyTextChange(const ChangeSpec(from: 4, to: 8, insert: '- X\n- Y\n'));
    expect(s.text, '- A\n- X\n- Y\n- C\n');
    expect(s.nodeOf(b), isNull);
    expect([s.pathOf(a), s.pathOf(c)], [
      [0],
      [3],
    ]);
    expect(s.selection, root);
    expect(cmd.rename(s, b, 'Z'), like({'ok': false, 'reason': 'unknown-node'}));
    expect(saved(s), '- A\n- X\n- Y\n- C\n');
    expect(depth(s), [1, 0]);
  });

  test('전체 선택 후 다른 md 붙여넣기: 옛 id 모두 폐기', () {
    final s = open('# R\n\n- A\n- B\n');
    final old = [s.idOf(s.tree)!, s.idAt([0])!, s.idAt([1])!];
    s.select(old[1]);
    s.applyTextChange(ChangeSpec(from: 0, to: s.text.length, insert: '# 다른\n\n- 가\n- 나\n'));
    expect(old.map(s.nodeOf), [null, null, null]);
    expect(s.selection, s.idOf(s.tree));
  });

  test('대조: 기호나 제목만 바뀌면(줄 시작이 살아남음) id 유지', () {
    final s = open('- A\n- B\n');
    final b = s.idAt([1])!;
    s.select(b);
    s.applyTextChange(const ChangeSpec(from: 6, to: 7, insert: 'BB')); // 제목만
    s.applyTextChange(const ChangeSpec(from: 4, to: 5, insert: '*')); // 기호만
    expect(s.text, '- A\n* BB\n');
    expect(s.pathOf(b), [1]);
    expect(s.selection, b);
    final h = open('# R\n\n## A\n\n## B\n');
    final hb = h.idAt([1])!;
    h.applyTextChange(const ChangeSpec(from: 12, insert: '#')); // `## B` → `### B`
    expect(h.text, '# R\n\n## A\n\n### B\n');
    expect(h.pathOf(hb), [0, 0]);
  });

  // ---------- CodeMirror 필터가 명령을 바꾸면 거부 ----------
  // Dart DocState(cm/history.dart)에는 changeFilter·appendConfig가 없어 필터가 맵 명령을 바꾸는 상황을 만들 수 없다
  // (session.dart prepare의 kept 검사는 늘 통과).

  // ---------- 본문 선두 U+FEFF ----------
  test('원문 편집으로 선두가 U+FEFF: 저장 바이트에 BOM을 하나 더 써서 다시 열어도 같다', () {
    final s = open('X﻿# A\n');
    s.applyTextChange(const ChangeSpec(from: 0, to: 1, insert: ''));
    expect(s.text, '﻿# A\n');
    final snap = s.snapshotForSave();
    expect(snap.bytes, [0xef, 0xbb, 0xbf, 0xef, 0xbb, 0xbf, ...utf8.encode('# A\n')]);
    expect(decode(snap.bytes).text, '﻿# A\n');
    s.markSaved(snap.bytes, snap.rev);
    expect(s.dirty, false);
  });

  test('불변식: 선두 U+FEFF 0~3개 × BOM × 줄바꿈에서 decode(encode(x)).text = x', () {
    const bodies = ['', '# A\n', '- a\n\n본문﻿\n', 'x', '\n\n'];
    for (final k in [0, 1, 2, 3]) {
      for (final bom in [false, true]) {
        for (final eol in ['\n', '\r\n']) {
          for (final b in bodies) {
            final x = '﻿' * k + b;
            expect(decode(encode(Decoded(text: '', eol: eol, bom: bom), x)).text, x, reason: jsonEncode([k, bom, eol, b]));
          }
        }
      }
    }
    // 원래 파일 바이트는 그대로(encode(decode(b)) = b)
    for (final src in ['﻿﻿# A\r\n', '﻿# A\n', '# A\n']) {
      expect(str(encode(decode(utf8.encode(src)), decode(utf8.encode(src)).text)), src);
    }
  });

  // ---------- 이력 밖 텍스트 편집 ----------
  test('addToHistory:false 텍스트 편집은 받지 않는다 → 실행 취소가 id 표를 잘못 덮지 않는다', () {
    final s = open('- A\n- B\n- C\n');
    final ids = [for (final i in [0, 1, 2]) s.idAt([i])!];
    final [_, b, c] = ids;
    cmd.rename(s, c, 'D');
    final tr = s.state.update(
      changes: [const ChangeSpec(from: 0, to: 4), const ChangeSpec(from: 8, insert: '- A\n')],
      annotations: [Transaction.addToHistory.of(false)],
    );
    expect(() => s.dispatch(tr), throwsA(anything));
    expect(saved(s), '- A\n- B\n- D\n');
    cmd.undo(s);
    expect(saved(s), '- A\n- B\n- C\n');
    expect(ids.map(s.pathOf), [
      [0],
      [1],
      [2],
    ]);
    expect(s.nodeOf(b)!.title, 'B');
  });

  // ---------- 삭제 실행 취소의 접힘 ----------
  test('접힌 가지를 삭제 → 실행 취소: 같은 id로 다시 접힌 채', () {
    final s = open('- A\n  - a1\n- B\n');
    final a = s.idAt([0])!, a1 = s.idAt([0, 0])!;
    s.toggleFold(a);
    s.select(a);
    cmd.remove(s, a);
    expect(saved(s), '- B\n');
    expect(s.folded.length, 0);
    cmd.undo(s);
    expect(saved(s), '- A\n  - a1\n- B\n');
    expect([s.pathOf(a), s.pathOf(a1)], [
      [0],
      [0, 0],
    ]);
    expect(s.selection, a);
    expect(s.folded.contains(a), true);
    // 계속 살아 있던 노드의 접힘은 실행 취소가 건드리지 않는다
    final t = open('- A\n  - a1\n- B\n  - b1\n');
    final ta = t.idAt([0])!, tb = t.idAt([1])!;
    t.toggleFold(tb);
    cmd.rename(t, ta, 'A2');
    t.toggleFold(tb); // 명령 뒤 펼침
    cmd.undo(t);
    expect(t.folded.contains(tb), false);
  });

  // ---------- 입력 불변식 ----------
  test('새 맵 제목은 제목 명령과 같은 검사', () {
    final s = newSession('A\r\n# B');
    expect(s.text, '# A<br># B\n'); // 제목 안 줄바꿈 = 헤딩 `<br>`(뒤 줄의 `#`은 인라인이라 글자)
    expect(s.tree.virtual, false);
    expect(s.tree.children.length, 0);
    expect(depth(s), [0, 0]);
    expect(() => newSession('A\uD800'), throwsA(anything));
  });

  test('원문 편집: CR·고립 surrogate가 생기면 받지 않는다(텍스트·rev 불변)', () {
    final s = open('- 😀\n');
    expect(s.applyTextChange(const ChangeSpec(from: 3, to: 4, insert: '')), false); // 이모지 반쪽 삭제
    // ChangeSpec 문자열은 CR을 '\n'으로 정규화하므로 ChangeSet을 직접 만들어 우회한다(앞에 '\r' 삽입)
    expect(s.applyTextChange(ChangeSet([0, 1, s.text.length, -1], ['\r'])), false);
    expect(s.applyTextChange(const ChangeSpec(from: 2, insert: '\uDC00')), false);
    expect([saved(s), s.rev, ...depth(s)], ['- 😀\n', 0, 0, 0]);
    expect(s.applyTextChange(const ChangeSpec(from: 5, insert: '- 👍\n')), true);
    expect(saved(s), '- 😀\n- 👍\n');
  });

  // ---------- 제목·상태 ----------
  test('공백뿐인 제목은 명령 거부(rename·추가)', () {
    final s = open('- A\n- B\n');
    final a = s.idAt([0])!;
    expect(cmd.rename(s, a, ' \t '), like({'ok': false, 'reason': 'empty-title'}));
    expect(cmd.addChild(s, a, ''), like({'ok': false, 'reason': 'empty-title'}));
    expect(cmd.addSibling(s, a, '  '), like({'ok': false, 'reason': 'empty-title'}));
    expect([saved(s), ...depth(s)], ['- A\n- B\n', 0, 0]);
  });

  test('state는 읽기 전용, 알림에 원본 트랜잭션', () {
    final s = open('- A\n');
    // state에는 setter가 없어 읽기 전용은 컴파일 시점에 보장된다
    final got = <Change>[];
    s.subscribe(got.add);
    cmd.rename(s, s.idAt([0])!, 'B');
    expect(got[0].tr, isA<Transaction>());
    expect(got[0].tr.newDoc, '- B\n');
    expect(identical(got[0].tr.state, s.state), true);
  });

  // ---------- 거부 문구 ----------
  test('제목 입력이 없는 명령의 거부 문구, 빈 클립보드', () {
    final s = open('- - a\n');
    expect(cmd.remove(s, s.idAt([0, 0])!), like({'ok': false, 'userMessage': '이 변경을 적용하지 못했습니다. 원문은 그대로입니다.'}));
    expect(cmd.paste(s, s.idAt([0])!, ''), like({'ok': false, 'userMessage': '붙여넣을 내용이 없습니다.'}));
    expect(cmd.paste(s, s.idAt([0])!, ' \n\n'), like({'ok': false, 'userMessage': '붙여넣을 내용이 없습니다.'}));
    expect(saved(s), '- - a\n');
  });
}
