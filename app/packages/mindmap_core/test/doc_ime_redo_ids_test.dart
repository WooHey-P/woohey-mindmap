// 조합 입력이 맵 명령 이력에 합쳐진 뒤 다시 실행해도 폐기된 id를 새 노드에 붙이지 않는다. 입력·id·결과 텍스트를 직접 지정한다.
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

void main() {
  // 필터·확장이 맵 명령 트랜잭션을 바꾸는 경우는 시험하지 않는다: Dart DocState에는 transactionFilter·transactionExtender·appendConfig가 없어 맵 명령 트랜잭션이 바뀌는 상황을 만들 수 없다.

  test('조합 입력이 맵 명령 이력에 합쳐진 뒤 다시 실행: 폐기된 id를 새 노드에 붙이지 않는다', () {
    final s = open('- A\n- B\n- C\n');
    final b = s.idAt([1])!, c = s.idAt([2])!;
    expect(cmd.rename(s, c, 'D'), like({'ok': true}));
    s.applyTextChange(const ChangeSpec(from: 4, to: 8, insert: '- 나\n'), 'input.type.compose');
    expect(s.nodeOf(b), isNull);
    expect(depth(s), [1, 0]); // CodeMirror가 조합을 직전 이력에 합친다
    cmd.undo(s);
    expect(s.text, '- A\n- B\n- C\n');
    expect(s.nodeOf(b)?.title, 'B'); // 명령 전 원문과 같으므로 그때 id 표
    cmd.redo(s);
    expect(s.text, '- A\n- 나\n- D\n');
    expect(s.nodeOf(b), isNull); // 명령 직후 원문과 달라 id 표를 쓰지 않음
    expect(s.pathOf(c), [2]);
    expect(cmd.rename(s, b, 'Z'), like({'ok': false, 'reason': 'unknown-node'}));
    expect(s.text, '- A\n- 나\n- D\n');
  });
}
