// 세션 수준 무작위 시퀀스(명령 + 실행 취소 + 다시 실행 + 아웃라인 타이핑 + 접기·선택·범위).
// 매 단계 트리 = 텍스트 재파싱, id 표·선택·접힘 일관성, 저장 바이트 왕복. 끝에 전부 실행 취소 → 원본 바이트, 전부 다시 실행 → 마지막 텍스트.
// 기본 실행은 짧게(소스마다 시드 3개), FUZZ=long이면 시드 30개. 난수는 시드 고정 LCG(support/fuzz_gen.dart rng).
// 정답 기록과 단계별로 같은지는 doc_session_golden_test.dart가 본다.
// ignore_for_file: constant_identifier_names, non_constant_identifier_names
import 'dart:io';
import 'dart:math' show min;

import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/doc_helpers.dart';
import 'support/fuzz_gen.dart' show rng;
import 'support/helpers.dart' show apply;

final SEEDS = Platform.environment['FUZZ'] == 'long' ? 30 : 3;
const STEPS = 40;

const TITLES = ['가나다 😀', '- 대시로 시작', '**굵게** `코드`', '[ ] 체크 모양', '# 샵', '끝에 #', '첫 줄\n둘째 줄', ' 공백 \n\n- 대시\n# 샵 😀'];
const NOTES = ['한 줄 메모', '문단\n\n- 메모 속 항목', '```\n# 코드 안\n```', '### 메모 헤딩\n\n본문', ''];
const SNIPPETS = ['가', '😀👍', ' ', '\n', '\n\n- 친 항목\n', '## 친 헤딩\n\n', '`', '  '];
final _rangeCmds = <(String, cmd.CmdResult Function(Session, RangeSel))>[
  ('removeRange', cmd.removeRange),
  ('moveRangeUp', cmd.moveRangeUp),
  ('moveRangeDown', cmd.moveRangeDown),
  ('indentRange', cmd.indentRange),
  ('outdentRange', cmd.outdentRange),
];
final _loneLf = RegExp(r'(^|[^\r])\n');
bool _isLoAt(String t, int i) => i < t.length && (t.codeUnitAt(i) & 0xFC00) == 0xDC00;

void main() {
  for (final (name, src) in VARIANTS) {
    test('세션 퍼즈 $name', () {
      final failures = <String>[];
      var cmds = 0, rejects = 0, undos = 0, typed = 0, split = 0, ranges = 0;
      for (var seed = 1; seed <= SEEDS; seed++) {
        final r = rng(seed);
        T pick<T>(List<T> a) => a[(r() * a.length).floor()];
        final s = open(src);
        final orig = s.snapshotForSave().bytes;
        final eol = decode(orig).eol;
        var step = 0;
        try {
          for (; step < STEPS; step++) {
            final nodes = allNodes(s.tree);
            final k = (r() * 12).floor();
            if (k <= 5) {
              final n = pick(nodes);
              final path = s.pathOf(s.idOf(n)!)!;
              // 형제 범위: path부터 연속 형제 2~3개(있는 만큼)
              final sibs = n.parent?.children ?? const <MNode>[];
              final c = 2 + (r() * 2).floor(), room = sibs.length - sibs.indexOf(n);
              final count = c < room ? c : room;
              final ranged = n.parent != null && count >= 2
                  ? <Op>[
                      RemoveOp(path, count: count),
                      MoveSiblingOp(path, r() < 0.5 ? -1 : 1, count: count),
                      IndentOp(path, count: count),
                      OutdentOp(path, count: count),
                      InsertParentOp(path, pick(TITLES), count: count),
                    ]
                  : <Op>[];
              final ops = <Op>[
                ...ranged,
                RenameOp(path, pick(TITLES)),
                SetNoteOp(path, pick(NOTES)),
                InsertChildOp(path, pick(TITLES)),
                InsertSiblingOp(path, pick(TITLES), after: r() < 0.5),
                RemoveOp(path),
                MoveSiblingOp(path, r() < 0.5 ? -1 : 1),
                IndentOp(path),
                OutdentOp(path),
                InsertParentOp(path, pick(TITLES)),
                PasteOp(path, copySubtree(s.text, s.tree, s.pathOf(s.idOf(pick(nodes))!)!)),
              ];
              final o = pick(ops);
              if (o is RemoveOp && nodes.length < 4) continue;
              final before = s.text;
              final res = s.execute(o);
              final core = apply(before, o);
              switch (res) {
                case ExecFail(:final reason):
                  rejects++;
                  if (core.r.ok && core.v.ok) failures.add('seed $seed step $step ${o.name}: 세션만 거부 $reason');
                  if (s.text != before) failures.add('seed $seed step $step ${o.name}: 거부인데 텍스트 바뀜');
                case ExecOk(:final focusId):
                  cmds++;
                  final cnt = switch (o) {
                    RemoveOp(:final count) || MoveSiblingOp(:final count) || IndentOp(:final count) => count,
                    OutdentOp(:final count) || InsertParentOp(:final count) => count,
                    _ => null,
                  };
                  if ((cnt ?? 1) > 1) ranges++;
                  if (s.text != core.out) failures.add('seed $seed step $step ${o.name}: core와 결과 다름');
                  if (s.nodeOf(focusId) == null) failures.add('seed $seed step $step: 포커스 없음');
              }
            } else if (k == 6 || k == 7) {
              if (k == 6 ? cmd.undo(s) : cmd.redo(s)) undos++;
            } else if (k <= 9) {
              // 아웃라인 타이핑·삭제(가끔 줄 전체 교체). surrogate 쌍을 가르면 세션이 받지 않아야 한다(텍스트·rev 불변)
              final t = s.text;
              final from = (r() * (t.length + 1)).floor();
              final to = k == 8 ? from : min(t.length, from + 1 + (r() * 5).floor());
              final insert = k == 8 ? pick(SNIPPETS) : (r() < 0.3 ? '- 교체한 줄\n' : '');
              final rev = s.rev;
              final splits = _isLoAt(t, from) || _isLoAt(t, to);
              final ok = s.applyTextChange(ChangeSpec(from: from, to: to, insert: insert));
              if (splits) split++;
              if (ok == splits || (!ok && (s.text != t || s.rev != rev))) {
                failures.add('seed $seed step $step: 타이핑 수락 $ok, 쌍 가름 $splits');
              }
              typed++;
            } else if (k == 10) {
              s.toggleFold(s.idOf(pick(nodes))!);
            } else if (r() < 0.5) {
              s.select(s.idOf(pick(nodes))!);
            } else {
              // 범위 선택: Shift+↑·↓ 또는 Shift+클릭(다른 부모면 null → 단일 선택)
              final next = r() < 0.5 ? extendRange(s, r() < 0.5 ? -1 : 1) : rangeTo(s, s.idOf(pick(nodes))!);
              if (next != null) s.setRange(next);
              // 범위 명령(삭제·이동): 실패해도 텍스트 불변, 이동이면 같은 범위가 남는다
              if (s.range != null && r() < 0.5) {
                final sel = s.range!;
                final before = s.text;
                final (fname, f) = pick(_rangeCmds);
                final res = f(s, sel);
                if (!res.ok && s.text != before) failures.add('seed $seed step $step $fname: 거부인데 텍스트 바뀜');
                if (res.ok && fname != 'removeRange' && s.range != sel) failures.add('seed $seed step $step $fname: 범위 유지 안 됨');
                if (res.ok) ranges++;
              }
            }
            invariants(s);
            final b = s.snapshotForSave().bytes;
            if (decode(b).text != s.text) failures.add('seed $seed step $step: 저장 바이트 왕복 실패');
            if (eol == '\r\n' && _loneLf.hasMatch(str(b))) failures.add('seed $seed step $step: LF 섞임');
            if (failures.isNotEmpty) break;
          }
          while (cmd.redo(s)) {} // 이력 끝(마지막이 실행 취소였을 수 있다)
          final last = s.text;
          while (cmd.undo(s)) {}
          if (!_eq(s.snapshotForSave().bytes, orig)) failures.add('seed $seed: 전부 실행 취소 ≠ 원본 바이트');
          if (s.dirty) failures.add('seed $seed: 원본으로 돌아왔는데 dirty');
          while (cmd.redo(s)) {}
          if (s.text != last) failures.add('seed $seed: 전부 다시 실행 ≠ 마지막 텍스트');
          invariants(s);
        } on TestFailure {
          rethrow;
        } catch (e) {
          failures.add('seed $seed step $step: ${e.toString().split('\n').first}');
        }
        if (failures.isNotEmpty) break;
      }
      print('$name: 명령 $cmds(범위 $ranges), 거부 $rejects, 취소·재실행 $undos, 타이핑 $typed(쌍 가름 거부 $split), 실패 ${failures.length}');
      expect(failures, isEmpty);
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}

bool _eq(List<int> a, List<int> b) => a.length == b.length && Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
