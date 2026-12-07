// JS 의미에 맞춘 세부 동작: 빈 userEvent, 명시적 null 범위, 알림 중 구독, 거짓 값 editing
import 'package:mindmap_core/mindmap_core.dart';
import 'package:mindmap_core/src/doc/cm/history.dart' as h;
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

void main() {
  test('빈 userEvent는 JS처럼 「없음」: 1ms 간격 인접 삽입 둘이 한 이벤트로 묶인다', () {
    var st = DocState.create('ab', history: HistoryConfig());
    st = st.update(changes: ChangeSpec(from: 1, insert: 'x'), annotations: [Transaction.userEvent.of(''), Transaction.time.of(1000)]).state;
    st = st.update(changes: ChangeSpec(from: 2, insert: 'y'), annotations: [Transaction.userEvent.of(''), Transaction.time.of(1001)]).state;
    expect(st.doc, 'axyb');
    expect(undoDepth(st), 1);
    Transaction? got;
    expect(h.undo(st, (tr) => got = tr), isTrue);
    expect(got!.state.doc, 'ab');
  });

  test('null을 명시한 범위는 「범위 없음」(인자를 아예 주지 않을 때만 현재 범위)', () {
    final s = open('- A\n- B\n- C\n');
    final a = s.idAt([0])!, b = s.idAt([1])!;
    expect(s.setRange(RangeSel(anchor: a, focus: b)), isTrue);
    expect(s.rangeNodes(null), isNull);
    expect(s.rangeNodes()!.length, 2);
    // extendRange(s, 1, null): 현재 선택(B) 하나에서 시작 → B~C
    final r = extendRange(s, 1, null)!;
    expect([r.anchor, r.focus], [b, s.idAt([2])]);
    // rangeTo(s, C, null): anchor = 현재 선택(B)
    expect(rangeTo(s, s.idAt([2])!, null)!.anchor, b);
  });

  test('변경 알림 도중 붙인 구독자는 그 알림부터 받는다(JS Set 순회)', () {
    final s = open('- A\n');
    final calls = <String>[];
    s.subscribe((c) {
      calls.add('first');
      if (calls.length == 1) s.subscribe((c) => calls.add('late'));
    });
    s.applyTextChange(ChangeSpec(from: 3, insert: '1'));
    expect(calls, ['first', 'late']);
  });

  test('normBackup: editing이 JS 거짓 값(빈 문자열·0·false)이면 그대로', () {
    for (final v in ['', 0, false]) {
      final b = {'docId': 'd', 'editing': v};
      expect(identical(normBackup(b), b), isTrue, reason: '$v');
    }
    expect(normBackup({'editing': {'kind': 'orphan', 'text': 'x'}})!['editing'], isA<List>());
  });

  test('update(userEvent: 빈 문자열)은 주석을 달지 않는다(CM spec.userEvent 참일 때만)', () {
    final tr = DocState.create('a', history: HistoryConfig()).update(changes: ChangeSpec(from: 1, insert: 'b'), userEvent: '');
    expect(tr.annotation(Transaction.userEvent), isNull);
  });
}
