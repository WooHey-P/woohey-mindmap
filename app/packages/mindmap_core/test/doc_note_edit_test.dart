// 메모 편집 회귀(세션 + 메모 드로어 원문): 들여쓴 코드 첫 줄의 탭 보존, 흩어진 메모 합치기의 참조 해석. 기대 바이트는 직접 적는다.
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:mindmap_core/src/core/parse.dart' show kids;
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

List<String> codeValues(String md) {
  final out = <String>[];
  void walk(MdNode n) {
    if (n['type'] == 'code') out.add(n['value'] as String);
    kids(n).forEach(walk);
  }

  walk(mdast(md));
  return out;
}

void main() {
  test('메모의 다른 부분만 편집해도 들여쓴 코드 첫 줄의 탭은 그대로', () {
    const md = '- A\n\n      \tfoo\n      \tmore\n';
    expect(codeValues(md), ['\tfoo\n\tmore']);
    final s = open(md);
    final a = s.idAt([0])!;
    final draft = noteText(s.text, s.nodeOf(a)!);
    expect(draft, '    \tfoo\n    \tmore'); // 드로어 원문: 본문 열(2)만 내어 쓰고 탭은 그대로
    final r = cmd.setNote(s, a, '$draft\n\nextra');
    expect(r.ok, true);
    expect(saved(s), '- A\n\n      \tfoo\n      \tmore\n\n  extra\n');
    expect(codeValues(saved(s)), ['\tfoo\n\tmore']);
  });

  test('흩어진 메모를 합치면 손대지 않은 참조의 해석이 바뀌는 경우는 거부(원문·이력 불변)', () {
    const md = '- A\n\n  first note\n\n  - Child\n\n    [ref]: /child\n\n  [ref]: /after\n\n  see [ref]\n';
    final s = open(md);
    final a = s.idAt([0])!;
    final draft = noteText(s.text, s.nodeOf(a)!);
    expect(draft, 'first note\n\n[ref]: /after\n\nsee [ref]');
    final r = cmd.setNote(s, a, '$draft\n\nplain');
    expect(r.ok, false);
    expect(saved(s), md);
    expect(depth(s), [0, 0]);
  });

  test('대조: 같은 이름 정의가 사이에 없으면 흩어진 메모 합치기는 그대로 된다', () {
    const md = '- A\n\n  first note\n\n  - Child\n\n  [ref]: /after\n\n  see [ref]\n';
    final s = open(md);
    final a = s.idAt([0])!;
    final r = cmd.setNote(s, a, '${noteText(s.text, s.nodeOf(a)!)}\n\nplain');
    expect(r.ok, true);
    expect(saved(s), '- A\n\n  first note\n\n  [ref]: /after\n\n  see [ref]\n\n  plain\n\n  - Child\n');
  });
}
