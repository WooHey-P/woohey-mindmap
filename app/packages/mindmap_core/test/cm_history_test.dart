// CodeMirror history 정답(test/golden/cm_history.json) 대조 + 세션 이력 시나리오.
import 'dart:convert';
import 'dart:io';

import 'package:mindmap_core/src/doc/cm/change_set.dart';
import 'package:mindmap_core/src/doc/cm/history.dart';
import 'package:test/test.dart';

// 정답을 만든 생성기와 같은 시험용 효과·필드
final mark = StateEffectType<String>();
final pos = StateEffectType<int>(map: (v, m) => v > m.length ? null : m.mapPos(v, 1, MapMode.trackDel));
final markField = StateField<String?>(
  create: () => null,
  update: (v, tr) {
    for (final e in tr.effects) {
      if (e.isType(mark)) v = e.value as String;
    }
    return v;
  },
);
final List<InvertedEffects> inv = [
  (tr) => tr.effects.any((e) => e.isType(mark)) ? [mark.of(tr.startState.field(markField) ?? 'none')] : [],
  (tr) => [
        for (final e in tr.effects)
          if (e.isType(pos)) pos.of(e.value as int),
      ],
];
List<Object> effJSON(List<StateEffect<Object?>> es) => [
      for (final e in es) [e.isType(mark) ? 'mark' : 'pos', e.value!],
    ];

void main() {
  final scenarios = (jsonDecode(File('test/golden/cm_history.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
  for (var k = 0; k < scenarios.length; k++) {
    final sc = scenarios[k];
    test('history #$k', () {
      final cfg = sc['config'] as Map;
      var state = DocState.create(
        sc['doc'] as String,
        history: HistoryConfig(minDepth: cfg['minDepth'] as int? ?? 100, newGroupDelay: cfg['newGroupDelay'] as int? ?? 500),
        fields: [markField],
        invertedEffects: inv,
      );
      final steps = (sc['steps'] as List).cast<Map<String, dynamic>>();
      for (var i = 0; i < steps.length; i++) {
        final s = steps[i];
        final why = 'step $i ${jsonEncode(s)}';
        switch (s['op']) {
          case 'undo' || 'redo':
            Transaction? got;
            final ok = (s['op'] == 'undo' ? undo : redo)(state, (tr) => got = tr);
            if (got != null) state = got!.state;
            expect(ok, s['ok'], reason: why);
            expect(got == null ? [] : effJSON(got!.effects), s['effects'], reason: why);
            if (got != null) expect(got!.isUserEvent(s['op'] as String), isTrue);
          case 'tr':
            final effects = <StateEffect<Object?>>[
              for (final e in (s['effects'] as List? ?? const []))
                (e as List)[0] == 'mark' ? mark.of(e[1] as String) : pos.of(e[1] as int),
            ];
            final sel = s['sel'] as Map?;
            final iso = s['isolate'] as String?;
            state = state
                .update(
                  changes: s['specs'] == null
                      ? null
                      : [
                          for (final c in s['specs'] as List)
                            ChangeSpec(from: c['from'] as int, to: c['to'] as int, insert: c['insert'] as String),
                        ],
                  selection: sel == null ? null : Sel(sel['anchor'] as int, sel['head'] as int),
                  effects: effects,
                  userEvent: s['userEvent'] as String?,
                  annotations: [
                    Transaction.time.of(s['time'] as int),
                    if (iso != null) isolateHistory.of(Isolate.values.byName(iso)),
                    if (s['addToHistory'] == false) Transaction.addToHistory.of(false),
                  ],
                )
                .state;
        }
        expect([state.doc, undoDepth(state), redoDepth(state), state.field(markField), state.selection.anchor, state.selection.head],
            [s['doc'], s['undo'], s['redo'], s['field'], (s['selection'] as List)[0], (s['selection'] as List)[1]],
            reason: why);
      }
      expect(historyToJSON(state), sc['final']);
    });
  }

  // ---------- 세션 이력 규칙 ----------
  group('맵 명령 = isolateHistory full + map.cmd', () {
    // 세션과 같은 구성: setAnchor 효과 + anchorBefore 주석 + invertedEffects
    final setAnchor = StateEffectType<String>();
    final anchorBefore = AnnotationType<String>();
    final anchorField = StateField<String?>(
      create: () => null,
      update: (v, tr) {
        for (final e in tr.effects) {
          if (e.isType(setAnchor)) return e.value as String;
        }
        return v;
      },
    );
    List<StateEffect<Object?>> anchorHistory(Transaction tr) {
      if (!tr.effects.any((e) => e.isType(setAnchor))) return [];
      final b = tr.annotation(anchorBefore) ?? tr.startState.field(anchorField);
      return b == null ? [] : [setAnchor.of(b)];
    }

    const t = 1000; // 모두 같은 시각(명령 직후 타이핑)
    DocState type(DocState s, int at, String text) =>
        s.update(changes: ChangeSpec(from: at, insert: text), userEvent: 'input.type', annotations: [Transaction.time.of(t)]).state;
    DocState cmd(DocState s, int from, int to, String text, String before, String after) => s
        .update(
          changes: ChangeSet.of([ChangeSpec(from: from, to: to, insert: text)], s.doc.length),
          effects: [setAnchor.of(after)],
          annotations: [
            isolateHistory.of(Isolate.full),
            anchorBefore.of(before),
            Transaction.userEvent.of('map.cmd'),
            Transaction.time.of(t),
          ],
        )
        .state;
    DocState undoOnce(DocState s, [List<Object?>? effects]) {
      late Transaction got;
      expect(undo(s, (tr) => got = tr), isTrue);
      effects?.addAll([for (final e in got.effects) e.value]);
      expect(got.isUserEvent('undo'), isTrue);
      return got.state;
    }

    test('명령 하나 = 실행 취소 한 번, 이웃 타이핑과 합쳐지지 않는다', () {
      var s = DocState.create('- a\n- b\n', fields: [anchorField], invertedEffects: [anchorHistory]);
      s = type(s, 3, '1');
      s = cmd(s, 2, 4, 'x', 'A0', 'A1');
      s = cmd(s, 2, 3, 'y', 'A1', 'A2');
      s = type(s, 3, '2');
      expect(s.doc, '- y2\n- b\n');
      expect(undoDepth(s), 4);
      final effs = <Object?>[];
      s = undoOnce(s, effs);
      expect(s.doc, '- y\n- b\n');
      expect(effs, isEmpty); // 타이핑 이벤트에는 효과가 없다
      s = undoOnce(s, effs);
      expect(s.doc, '- x\n- b\n');
      expect(s.field(anchorField), 'A1'); // 명령 전 anchor
      s = undoOnce(s, effs);
      expect(s.doc, '- a1\n- b\n');
      expect(s.field(anchorField), 'A0');
      s = undoOnce(s);
      expect(s.doc, '- a\n- b\n');
      expect(undo(s, (_) {}), isFalse);
      expect(redoDepth(s), 4);

      // 다시 실행은 명령 뒤 anchor(실행 취소의 역효과 = 그 직전 필드 값)
      for (final (doc, anchor) in [('- a1\n- b\n', 'A0'), ('- x\n- b\n', 'A1'), ('- y\n- b\n', 'A2')]) {
        late Transaction got;
        expect(redo(s, (tr) => got = tr), isTrue);
        expect(got.isUserEvent('redo'), isTrue);
        s = got.state;
        expect([s.doc, s.field(anchorField)], [doc, anchor]);
      }
    });

    test('isolate 없는 같은 시각 인접 타이핑은 한 이벤트, 새 변경은 다시 실행 목록을 비운다', () {
      var s = DocState.create('- a\n');
      s = type(s, 3, '1');
      s = type(s, 4, '2');
      expect(undoDepth(s), 1);
      s = undoOnce(s);
      expect([s.doc, redoDepth(s)], ['- a\n', 1]);
      s = type(s, 0, 'z');
      expect([undoDepth(s), redoDepth(s)], [1, 0]);
    });

    test('addToHistory:false 변경은 이력 이벤트를 매핑한다', () {
      var s = DocState.create('ab');
      s = type(s, 2, 'c');
      s = s.update(changes: const ChangeSpec(from: 0, insert: 'X'), annotations: [Transaction.addToHistory.of(false)]).state;
      s = undoOnce(s);
      expect(s.doc, 'Xab');
    });
  });
}
