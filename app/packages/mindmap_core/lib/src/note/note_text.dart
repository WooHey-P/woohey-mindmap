// 메모 드로어의 편집 원문(UI 없음 — 단위 테스트 가능).
library;

import '../core/js.dart';
import '../core/ops.dart';
import '../core/tree.dart';

class _Run {
  final int start;
  int end;
  final List<Note> blocks;
  _Run(this.start, this.end, this.blocks);
}

/// 노드 메모의 편집 원문: 연속된 메모 묶음(사이에 하위 노드가 없는 메모들)마다 원문 그대로 이어 붙이고 본문 열만큼 내어 쓴다.
/// 묶음 사이는 빈 줄 하나. setNote(core ops)는 첫 묶음 자리에 이 글을 쓰고 나머지 묶음은 지운다
String noteText(String text, MNode n) {
  if (n.notes.isEmpty) return '';
  final runs = <_Run>[];
  for (final s in n.notes) {
    final last = runs.isEmpty ? null : runs.last;
    final between = last != null &&
        allWs(sl(text, last.end, s.start)) &&
        !n.children.any((c) => c.start >= last.end && c.start < s.start);
    if (between) {
      last.end = s.end;
      last.blocks.add(s);
    } else {
      runs.add(_Run(s.start, s.end, [s]));
    }
  }
  return runs
      .map((r) => shiftLines(sl(text, r.start, r.end), n.contentCol, 0, false, r.start, verbatim([for (final b in r.blocks) b.block])))
      .join('\n\n');
}
