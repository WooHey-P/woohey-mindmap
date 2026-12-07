// 세션 퍼즈 정답 대조(test/golden/session.json).
// 정답 기록의 동작(명령·실행 취소·다시 실행·타이핑·접기·선택·범위)을 그대로 재생하고 단계마다 상태를 비교한다.
// 노드는 경로로 가리킨다(id는 세션마다 무작위). 타이핑은 정답 기록이 고정한 시각과 같은 Transaction.time으로 보낸다(이력 합치기 대조).
import 'dart:convert';
import 'dart:io';

import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';

const _now = 1000000000000; // 정답 기록의 고정 시각

List<int>? _p(Session s, String id) => s.pathOf(id);

Map<String, Object?> _state(Session s) => {
  'text': s.text,
  'depth': depth(s),
  'sel': _p(s, s.selection),
  'range': s.range == null ? null : [_p(s, s.range!.anchor), _p(s, s.range!.focus)],
  'folded': [for (final id in s.folded) s.pathOf(id)!.join('.')]..sort(),
};

Map<String, Object?> _res(Session s, Object r) => switch (r) {
  ExecOk(:final changed, :final focusId) || cmd.CmdOk(:final changed, :final focusId) => {
    'ok': true,
    'changed': changed,
    'focus': _p(s, focusId),
  },
  ExecFail(:final reason) || cmd.CmdFail(:final reason) => {'ok': false, 'reason': reason},
  _ => throw ArgumentError(r),
};

final _rangeCmds = <String, cmd.CmdResult Function(Session, RangeSel)>{
  'removeRange': cmd.removeRange,
  'moveRangeUp': cmd.moveRangeUp,
  'moveRangeDown': cmd.moveRangeDown,
  'indentRange': cmd.indentRange,
  'outdentRange': cmd.outdentRange,
};

String _id(Session s, Object? path) => s.idAt((path as List).cast<int>())!;

/// 한 단계 재생 → 정답 기록과 같은 모양의 기록
Map<String, Object?> _replay(Session s, Map<String, Object?> st) {
  final a = st['a'] as String;
  final rec = <String, Object?>{'a': a};
  switch (a) {
    case 'skip':
      return rec;
    case 'op':
      final o = Op.fromJson((st['op'] as Map).cast<String, Object?>());
      rec['op'] = st['op'];
      rec['res'] = _res(s, s.execute(o));
    case 'undo':
      rec['res'] = cmd.undo(s);
    case 'redo':
      rec['res'] = cmd.redo(s);
    case 'type':
      final from = st['from'] as int, to = st['to'] as int, insert = st['insert'] as String;
      rec.addAll({'from': from, 'to': to, 'insert': insert});
      rec['res'] = s.dispatch(
        s.state.update(
          changes: ChangeSpec(from: from, to: to, insert: insert),
          userEvent: 'input.type',
          annotations: [Transaction.time.of(_now)],
        ),
      );
    case 'fold':
      rec['path'] = st['path'];
      rec['res'] = s.toggleFold(_id(s, st['path']));
    case 'select':
      rec['path'] = st['path'];
      rec['res'] = s.select(_id(s, st['path']));
    case 'extend' || 'rangeTo':
      final RangeSel? next;
      if (a == 'extend') {
        rec['dir'] = st['dir'];
        next = extendRange(s, st['dir'] as int);
      } else {
        rec['path'] = st['path'];
        next = rangeTo(s, _id(s, st['path']));
      }
      rec['next'] = next == null ? null : [_p(s, next.anchor), _p(s, next.focus)];
      if (next != null) rec['set'] = s.setRange(next);
      if (st['cmd'] case final String f) {
        rec['cmd'] = f;
        rec['cmdRes'] = _res(s, _rangeCmds[f]!(s, s.range!));
      }
    default:
      throw ArgumentError('unknown action $a');
  }
  rec['after'] = _state(s);
  return rec;
}

void main() {
  final cases = (jsonDecode(File('test/golden/session.json').readAsStringSync()) as List).cast<Map<String, Object?>>();
  for (final c in cases) {
    test('세션 퍼즈 대조 ${c['name']} 시드 ${c['seed']}', () {
      expect(c['error'], isNull, reason: '정답 기록 쪽 예외');
      final s = open(c['src'] as String);
      final steps = (c['steps'] as List).cast<Map<String, Object?>>();
      for (final (i, st) in steps.indexed) {
        final got = _replay(s, st);
        // JSON 왕복으로 같은 모양(정수 리스트·null)끼리 비교
        expect(jsonDecode(jsonEncode(got)), st, reason: '단계 $i ${st['a']}');
        invariants(s);
      }
      while (cmd.redo(s)) {}
      final last = _state(s);
      while (cmd.undo(s)) {}
      final undone = _state(s);
      while (cmd.redo(s)) {}
      expect(jsonDecode(jsonEncode({'last': last, 'undone': undone, 'redone': _state(s)})), c['end']);
    });
  }
}
