// 모든 fixture × {LF, CRLF, BOM·CRLF} × 모든 노드 × 명령: 세션 경로(open → 명령 → snapshotForSave)의
// 실제 바이트가 core 경로(decode → 연산 → 안전망 → encode)와 정확히 같고, 실행 취소 → 원본 바이트, 다시 실행 → 결과 바이트.
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';
import 'support/helpers.dart' show apply, paths;

List<Op> ops(String text, List<int> path) {
  final s = open(text);
  return [
    RenameOp(path, '바뀐 제목 ✓'),
    SetNoteOp(path, '메모 문단\n\n| a | b |\n|---|---|\n| 1 | 2 |'),
    SetNoteOp(path, ''),
    SetNoteOp(path, '메모 머리\n\n- 메모 속 항목\n  - 그 하위'),
    SetNoteOp(path, '### 메모 헤딩\n\n본문\n\n# 메모 H1'),
    InsertChildOp(path, '새 자식'),
    InsertSiblingOp(path, '아래 형제', after: true),
    InsertSiblingOp(path, '위 형제', after: false),
    RemoveOp(path),
    MoveSiblingOp(path, -1),
    MoveSiblingOp(path, 1),
    IndentOp(path),
    OutdentOp(path),
    PasteOp(path, copySubtree(s.text, s.tree, [0])),
  ];
}

void main() {
  for (final (name, src) in VARIANTS) {
    test('명령 → 실행 취소 → 다시 실행 바이트: $name', () {
      final orig = bytes(src);
      final d = decode(orig);
      var ran = 0, rejected = 0;
      for (final path in [<int>[], ...paths(model(open(src).tree))]) {
        for (final o in ops(src, path)) {
          final s = open(src);
          final core = apply(d.text, o);
          final r = s.execute(o);
          final label = '${o.name} ${path.join('.')}';
          if (!core.r.ok || !core.v.ok) {
            // core가 거부하면 세션도 거부, 텍스트·이력 불변
            expect(r.ok, false, reason: label);
            expect(saved(s), str(orig), reason: label);
            expect(depth(s), [0, 0], reason: label);
            rejected++;
            continue;
          }
          expect(r, like({'ok': true}), reason: label);
          final want = encode(d, core.out);
          expect(saved(s), str(want), reason: label);
          expect(s.snapshotForSave().bytes, want, reason: label);
          if (core.out == d.text) {
            expect(depth(s), [0, 0], reason: label);
            continue;
          }
          ran++;
          expect(s.dirty, true, reason: label);
          expect(depth(s), [1, 0], reason: label);
          expect(cmd.undo(s), true, reason: label);
          expect(s.snapshotForSave().bytes, orig, reason: label);
          expect(s.dirty, false, reason: label);
          expect(cmd.redo(s), true, reason: label);
          expect(s.snapshotForSave().bytes, want, reason: label);
          invariants(s);
        }
      }
      expect(ran, greaterThan(50));
      print('$name: $ran 왕복, $rejected 거부');
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
