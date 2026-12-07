// 연산 연속 적용(연산마다 파싱 1회). 시드 고정 무작위 시퀀스로 매 단계 안전망 통과를 확인한다.
// 기본 실행은 짧게(시퀀스 10개), FUZZ=long이면 100개.
import 'dart:io';

import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/fuzz_gen.dart';
import 'support/helpers.dart';

final _seqs = Platform.environment['FUZZ'] == 'long' ? 100 : 10;
const _steps = 40;
final _loneLf = RegExp(r'(^|[^\r])\n');

void main() {
  // LF, CRLF, 이중 BOM + 끝 줄바꿈 없음. refs.md는 참조 정의가 섞인 문서(끝 줄바꿈 없음)
  final sources = [
    for (final f in [...FIXTURES, 'refs.md']) ...[
      ('$f LF', fixture(f)),
      ('$f CRLF', crlf(fixture(f))),
      ('$f 이중BOM·끝개행없음', '﻿﻿${fixture(f).replaceFirst(RegExp(r'\n+$'), '')}'),
    ],
  ];

  for (final (name, src) in sources) {
    for (var b = 0; b < _seqs ~/ 10; b++) {
      final first = b * 10 + 1;
      test('fuzz $name: 시드 $first부터 10개 × $_steps단계', () {
        final failures = <String>[];
        var steps = 0, rejects = 0, guarded = 0, ranges = 0, multi = 0;
        final why = <String, int>{};
        for (var seed = first; seed < first + 10; seed++) {
          final r = rng(seed);
          var raw = bytes(src);
          for (var step = 0; step < _steps; step++) {
            final d = decode(raw);
            final ps = paths(model(parse(d.text, NAME)));
            if (ps.isEmpty) break;
            final o = randomOp(r, ps, d.text);
            if (o is RemoveOp && ps.length < 4) continue;
            // 단계마다 원본 바이트 경로를 그대로 탄다: decode → 연산(LF) → 안전망 → encode
            final res = apply(d.text, o);
            final rr = res.r;
            if (rr is OpFail) {
              if (OK_REJECTS.contains(rr.reason)) {
                rejects++;
                why[rr.reason] = (why[rr.reason] ?? 0) + 1;
                continue;
              }
              failures.add('seed $seed step $step ${o.name} ${o.path}: reject ${rr.reason}');
              break;
            }
            steps++;
            // 편집 대상 밖 참조의 해석이 실제로 바뀌는 연산은 안전망이 막는 것이 정상. 그 밖의 거부는 결함
            if (!res.v.ok && res.v.reason == 'tree mismatch' && refsChanged(d.text, res.out, editTarget(d.text, o))) {
              guarded++;
              continue;
            }
            if (!res.v.ok) {
              failures.add('seed $seed step $step ${o.name} ${o.path}: ${res.v.reason}');
              break; // 이 시퀀스는 중단(이후는 기대 트리가 무의미)
            }
            final count = switch (o) {
              RemoveOp(:final count) || MoveSiblingOp(:final count) || IndentOp(:final count) || OutdentOp(:final count) => count,
              InsertParentOp(:final count) => count,
              _ => null,
            };
            if ((count ?? 1) > 1) ranges++;
            // 범위 위·아래 이동: 넘어간 선택 밖 이웃의 원문은 결과에 그대로
            if (o is MoveSiblingOp && (o.count ?? 1) > 1 && (rr as OpOk).edits.isNotEmpty) {
              final n = nodeAt(res.tree, o.path);
              final sibs = n.parent!.children;
              final i = sibs.indexOf(n);
              final nb = sibs[o.dir < 0 ? i - 1 : i + o.count!];
              if (!res.out.contains(d.text.substring(nb.start, nb.end))) {
                failures.add('seed $seed step $step moveSibling 범위: 선택 밖 이웃 원문이 바뀜');
              }
            }
            final title = switch (o) {
              RenameOp(:final title) || InsertChildOp(:final title) || InsertSiblingOp(:final title) || InsertParentOp(:final title) => title,
              _ => '',
            };
            if (title.contains('\n')) multi++;
            raw = encode(d, res.out);
            if (d.eol == '\r\n' && _loneLf.hasMatch(str(raw))) {
              failures.add('seed $seed step $step ${o.name}: LF 섞임');
              break;
            }
          }
        }
        print('$name seed $first+: $steps steps, $rejects expected rejects, $guarded guarded, ${failures.length} failures, '
            'ranges $ranges, multiline $multi, rejects $why');
        expect(failures, isEmpty);
      }, timeout: const Timeout(Duration(minutes: 10)));
    }
  }
}
