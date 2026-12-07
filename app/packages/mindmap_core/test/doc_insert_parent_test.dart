// 부모 삽입 명령(⌘Enter): 실행 취소 1회 왕복, 대상 id·접힘 유지, 새 부모는 새 id·선택, 루트 거부, 범위.
// ignore_for_file: constant_identifier_names
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

const SRC = '# R\n\n- a\n- b\n  - b1\n- c\n';
String idOf(Session s, String title) {
  var id = '';
  void walk(MNode n) {
    if (n.title == title) id = s.idOf(n)!;
    n.children.forEach(walk);
  }

  walk(s.tree);
  return id;
}

void main() {
  for (final (eol, conv) in [('LF', (String x) => x), ('CRLF', crlf)]) {
    test('$eol: 노드 하나 → 새 부모(선택), 대상 id·접힘 유지, ⌘Z 1회로 원본 바이트, 다시 실행 같은 결과', () {
      final s = open(conv(SRC));
      final b = idOf(s, 'b');
      final b1 = idOf(s, 'b1');
      s.toggleFold(b);
      s.select(b);
      final before = saved(s);
      final r = cmd.addParent(s, b, '새 부모');
      expect(r.ok, true);
      expect(s.text, '# R\n\n- a\n- 새 부모\n  - b\n    - b1\n- c\n');
      final p = idOf(s, '새 부모');
      expect((r as cmd.CmdOk).focusId, p);
      expect(s.selection, p);
      expect(
        [s.pathOf(b), s.pathOf(b1)],
        [
          [1, 0],
          [1, 0, 0],
        ],
      );
      expect(s.folded.contains(b), true);
      expect(depth(s), [1, 0]);
      invariants(s);
      final after = saved(s);
      expect(cmd.undo(s), true);
      expect(saved(s), before);
      expect(s.selection, b);
      expect(cmd.redo(s), true);
      expect(saved(s), after);
      expect(s.pathOf(b), [1, 0]);
      invariants(s);
    });
  }

  test('범위(a~b) → 한 부모 아래로, 실행 취소 1회', () {
    final s = open(SRC);
    final a = idOf(s, 'a');
    final b = idOf(s, 'b');
    final r = cmd.addParent(s, b, 'P', RangeSel(anchor: a, focus: b));
    expect(r.ok, true);
    expect(s.text, '# R\n\n- P\n  - a\n  - b\n    - b1\n- c\n');
    expect(
      [s.pathOf(a), s.pathOf(b)],
      [
        [0, 0],
        [0, 1],
      ],
    );
    expect(s.range, isNull);
    expect(cmd.undo(s), true);
    expect(s.text, SRC);
  });

  test('루트(실제 H1·가상 루트)·범위에 루트가 들어가면 거부(원문·rev 불변), 빈 제목도 거부', () {
    for (final src in [SRC, '- a\n\n# B\n']) {
      final s = open(src);
      final r = cmd.addParent(s, s.idOf(s.tree)!, 'P');
      expect(r.ok, false);
      expect((r as cmd.CmdFail).userMessage, cmd.MSG.rootParent);
      expect(s.text, src);
      expect(s.rev, 0);
    }
    final s = open(SRC);
    expect(cmd.addParent(s, idOf(s, 'a'), '  ').ok, false);
    expect(s.rev, 0);
  });

  test('거부 사유별 문구: 빈 항목·부모와 같은 줄의 항목(알려진 한계, 원문 불변)', () {
    final a = open('# R\n\n-\n- b\n');
    final r1 = cmd.addParent(a, a.idOf(a.tree.children[0])!, 'P');
    expect((r1 as cmd.CmdFail).userMessage, cmd.MSG.parentBare);
    expect(a.rev, 0);
    final b = open('# R\n\n- - A\n  - B\n');
    final r2 = cmd.addParent(b, b.idOf(b.tree.children[0].children[0])!, 'P');
    expect((r2 as cmd.CmdFail).userMessage, cmd.MSG.parentShared);
    expect(b.rev, 0);
  });
}
