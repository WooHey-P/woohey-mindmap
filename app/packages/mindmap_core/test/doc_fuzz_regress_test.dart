// 긴 퍼즈가 찾은 결함 회귀(삭제 뒤 빈 줄, 접기와 범위). 기대값은 문자열을 직접 적는다.
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';
import 'support/helpers.dart' show apply;

void main() {
  test('삭제: 앞 간격에만 빈 줄이 있으면 그 빈 줄을 남긴다(HTML 블록이 다음 헤딩을 삼키지 않게)', () {
    const md = '## H\n\n<div>html</div>\n\n- 항목\n\n  메모 문단\n### 아래\n';
    for (final o in [
      const RemoveOp([0, 0]),
      const OutdentOp([0, 0]),
    ]) {
      final x = apply(md, o);
      expect(x.v.toJson(), {'ok': true});
      if (o is RemoveOp) expect(x.out, '## H\n\n<div>html</div>\n\n### 아래\n');
    }
  });

  test('접기: 범위 노드의 조상을 접어 선택이 접힌 노드로 가면 범위를 해제', () {
    final s = open('# R\n\n- p\n  - a\n  - b\n');
    final p = s.idAt([0])!;
    expect(s.setRange(RangeSel(anchor: s.idAt([0, 0])!, focus: s.idAt([0, 1])!)), true);
    s.toggleFold(p);
    expect(s.selection, p);
    expect(s.range, isNull);
  });
}
