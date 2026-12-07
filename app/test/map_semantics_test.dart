// 화면 읽기(웹의 treeitem·aria-level·aria-selected·aria-expanded에 해당): 선택 노드에만 단계·선택·펼침,
// 범위 노드는 선택됨, 나머지는 제목만 — 노드마다 의미 노드 하나(덮개 층이 겹쳐 그려도 두 번 읽지 않는다). 메모리 파일만.
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/mindmap_core.dart' show RangeSel;

import 'app_harness.dart';
import 'touch_harness.dart';

void main() {
  testWidgets('선택 노드: 단계(depth+1)·선택·펼침(자식 있을 때만), 범위는 선택됨, 나머지는 제목만', (t) async {
    final sem = t.ensureSemantics();
    final e = await openTouch(t, touch: false);
    final c = e.c;
    SemanticsNode node(String label) => find.semantics.byLabel(label).evaluate().single;
    Future<void> select(String title) async {
      c.s!.select(idOf(e, title));
      c.sync(true);
      await t.pumpAndSettle();
    }

    await select('둘');
    expect(node('둘'), isSemantics(label: '둘', value: '2단계', hasSelectedState: true, isSelected: true, hasExpandedState: true, isExpanded: true));
    expect(node('셋'), isSemantics(label: '셋', value: '', hasSelectedState: false, hasExpandedState: false));
    expect(node('하나'), isSemantics(label: '하나', value: '', hasSelectedState: false, hasExpandedState: false));
    expect(node('메모'), isSemantics(label: '메모', value: '', hasSelectedState: false, hasExpandedState: false));

    // 접으면 펼침 = false
    c.s!.toggleFold(idOf(e, '둘'));
    c.sync(true, true);
    await t.pumpAndSettle();
    expect(node('둘'), isSemantics(label: '둘', value: '2단계', isSelected: true, hasExpandedState: true, isExpanded: false));
    expect(find.semantics.byLabel('셋'), findsNothing); // 숨은 노드

    // 자식 없는 노드: 펼침 상태 없음. 루트: 1단계
    await select('넷');
    expect(node('넷'), isSemantics(label: '넷', value: '2단계', isSelected: true, hasExpandedState: false));
    expect(node('둘'), isSemantics(label: '둘', value: '', hasSelectedState: false, hasExpandedState: false));
    await select('메모');
    expect(node('메모'), isSemantics(label: '메모', value: '1단계', isSelected: true, hasExpandedState: true, isExpanded: true));

    // 범위: 범위 노드 모두 선택됨, 상세(단계·펼침)는 선택 노드만
    c.s!.setRange(RangeSel(anchor: idOf(e, '하나'), focus: idOf(e, '넷')));
    c.sync(true);
    await t.pumpAndSettle();
    final focus = c.s!.selectedNode.title;
    for (final title in ['하나', '둘', '넷']) {
      expect(node(title), isSemantics(label: title, hasSelectedState: true, isSelected: true));
      if (title != focus) expect(node(title), isSemantics(label: title, value: '', hasExpandedState: false));
    }
    expect(node('메모'), isSemantics(label: '메모', hasSelectedState: false));
    await close(t, e);
    sem.dispose();
  });

  // 회귀: 앞쪽 노드가 사라지면 남은 노드의 의미 노드 id가 사라진 노드 것으로 바뀌었다(자리 순서로 재사용)
  testWidgets('접어서 노드가 사라져도 남은 노드의 의미 노드 id는 그대로', (t) async {
    final sem = t.ensureSemantics();
    final e = await openTouch(t, touch: false, text: '# 메모\n\n- 가\n  - 가1\n  - 가2\n- 나\n- 다\n');
    final c = e.c;
    int id(String label) => t.getSemantics(find.bySemanticsLabel(label)).id;
    final survive = ['메모', '가', '나', '다'];
    final before = {for (final l in survive) l: id(l)};
    c.s!.toggleFold(idOf(e, '가'));
    c.sync(true, true);
    await t.pumpAndSettle();
    expect(find.semantics.byLabel('가1'), findsNothing);
    expect({for (final l in survive) l: id(l)}, before);
    await close(t, e);
    sem.dispose();
  });
}
