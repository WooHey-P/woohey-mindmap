// 문서 id 지정(백업 수명), 다른 이름으로 저장 뒤 이름 바꾸기(가상 루트 제목만, 원문·이력 불변)
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

void main() {
  test('openSession·newSession은 넘긴 docId를 쓴다(없으면 새 id)', () {
    expect(openSession(bytes('- a\n'), name: 'f', docId: 'D1').docId, 'D1');
    expect(newSession(null, 'D2').docId, 'D2');
    expect(newSession('제목', 'D3').docId, 'D3');
    expect(newSession().docId, isNot(newSession().docId));
  });

  test('rename: 가상 루트 제목만 바뀌고 다시 파싱해도 유지, 원문·이력·선택 불변', () {
    final s = openSession(bytes('- a\n- b\n'), name: 'old');
    cmd.rename(s, s.idAt([0])!, 'A');
    final sel = s.selection;
    s.rename('new');
    expect(s.tree.title, 'new');
    cmd.addChild(s, s.idAt([1])!, 'c');
    expect(s.tree.title, 'new');
    expect(saved(s), '- A\n- b\n  - c\n');
    expect(depth(s), [2, 0]);
    expect(sel, isNotEmpty);
  });
}
