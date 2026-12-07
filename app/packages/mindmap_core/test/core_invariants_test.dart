// fixture × 모든 단일 연산 — 안전망 통과 + 연산별 편집 위치 규칙.
// CRLF 원본은 decode → 연산(LF) → encode 경로로 돌린다.
import 'package:mindmap_core/mindmap_core.dart';
import 'package:mindmap_core/src/core/js.dart';
import 'package:test/test.dart';

import 'support/helpers.dart';

int _fmEnd(String t) => t.startsWith('---') ? t.indexOf('---', 3) + 3 : 0;

void _walk(MNode n, void Function(MNode) f) {
  f(n);
  for (final c in n.children) {
    _walk(c, f);
  }
}

final _loneLf = RegExp(r'(^|[^\r])\n');

void main() {
  final sources = [
    for (final f in FIXTURES) ...[(name: '$f LF', raw: fixture(f)), (name: '$f CRLF', raw: crlf(fixture(f)))],
  ];

  for (final (:name, :raw) in sources) {
    group(name, () {
      final d = decode(bytes(raw));
      final text = d.text;

      test('(a) 무연산 직렬화 = 원본 바이트, 렌더러 항등', () {
        expect(str(encode(d, applyEdits(text, []))), raw);
        _walk(parse(text, NAME), (n) {
          if (n.kind == Kind.root) return;
          expect(render(text, n, ownTarget(n)), sl(text, n.start, n.end));
          // 지름길 없이 재조립해도 같아야 한다(조각이 구간을 빈틈없이 덮는지)
          expect(render(text, n, ownTarget(n), true), sl(text, n.start, n.end));
        });
      });

      List<Op> cases;
      try {
        cases = allOps(model(parse(text, NAME)));
      } catch (e) {
        // 파서 준비 전: 연산 목록을 만들 수 없으면 실패 하나로 남긴다
        test('(b)(c) 연산 목록', () => fail('parse failed: $e'));
        return;
      }

      for (final o in cases) {
        test('(b)(c) ${label(o)}', () {
          final res = apply(text, o);
          final r = res.r;
          // (b) 안전망 통과: 다시 파싱한 트리 = 기대 트리, 허용 구간 밖 불변
          expect(res.v.toJson(), {'ok': true});
          if (r is! OpOk) return;
          final out = res.out;
          final before = res.tree;
          // (c) 연산별 편집 위치: 허용 구간이 노드 구조에 맞는 곳에 있는지
          final n = o.path.isNotEmpty ? nodeAt(before, o.path) : before;
          void within(Range e, int s, int t) {
            expect(e.start, greaterThanOrEqualTo(s));
            expect(e.end, lessThanOrEqualTo(t));
          }

          (int, int) nodeZone(MNode x) {
            var s = x.notes.fold(x.start, (a, z) => z.start < a ? z.start : a);
            while (s > 0 && isWs(cu(text, s - 1))) {
              s--;
            }
            var t = x.end;
            while (t < text.length && isWs(cu(text, t))) {
              t++;
            }
            return (s, t);
          }

          void withinZone(Range e, MNode x) {
            final (s, t) = nodeZone(x);
            within(e, s, t);
          }

          for (final a in r.allowed) {
            expect(r.edits.any((e) => e.start >= a.start && e.end <= a.end), isTrue);
          }
          final inserts = r.edits.where((e) => e.start == e.end).toList();
          final deletes = r.edits.where((e) => e.start != e.end).toList();
          switch (o) {
            case RenameOp(:final title):
              for (final a in r.allowed) {
                within(a, n.headSpan.start, n.headSpan.end);
              }
              // 제목 원문이 한 줄이고 새 제목도 한 줄이면 바뀐 줄은 그 줄 하나
              final ts = n.titleSpan;
              if (!(ts != null && sl(text, ts.start, ts.end).contains('\n')) && !title.contains('\n')) {
                final a = text.split('\n');
                final b = out.split('\n');
                expect(b.length, a.length);
                expect([for (final (i, l) in a.indexed) if (l != b[i]) l], hasLength(1));
              }
            case SetNoteOp():
              for (final a in r.allowed) {
                withinZone(a, n);
              }
            case InsertChildOp() || InsertSiblingOp():
              expect(deletes, isEmpty);
              final p = o is InsertChildOp || n.parent == null ? n : n.parent!;
              expect(r.allowed.every((a) => a.start == a.end), isTrue);
              for (final e in inserts) {
                within(e, p.start, p.end);
              }
            case RemoveOp() || MoveSiblingOp() || IndentOp() || OutdentOp():
              // 삭제 1개(노드+인접 공백) + 삽입 1개(이동만) + 다음 형제 번호 교체(선택)
              if (r.edits.isEmpty) break;
              final cut = r.edits.where((e) => e.start != e.end && e.text == '').toList();
              final renum = r.edits.where((e) => e.start != e.end && e.text != '').toList();
              expect(cut, hasLength(1));
              withinZone(cut[0], n);
              expect(ws(sl(text, cut[0].start, cut[0].end)), ws(sl(text, n.start, n.end)));
              expect(inserts, hasLength(o is RemoveOp ? 0 : 1));
              final sibs = n.parent!.children;
              final sib = at(sibs, sibs.indexOf(n) + 1);
              // 번호 교체는 다음 형제의 기호 줄 안(기호 폭이 맞춰지는 경우)
              for (final e in renum) {
                final nl = text.indexOf('\n', sib!.start);
                within(e, sib.start, nl < 0 ? text.length : nl);
              }
            case InsertParentOp():
              // 편집 하나: 새 줄 + 옮긴 하위 트리(대상 구간과 그 앞뒤 공백 안)
              expect(r.edits, hasLength(1));
              withinZone(r.edits[0], n);
            case PasteOp():
              break;
          }
          // 공통: frontmatter 불변, 원래 줄바꿈으로 저장
          expect(sl(out, 0, _fmEnd(out)), sl(text, 0, _fmEnd(text)));
          final saved = str(encode(d, out));
          if (d.eol == '\r\n') expect(_loneLf.hasMatch(saved), isFalse);
          expect(decode(bytes(saved)).text, out);
        });
      }
    });
  }

  test('경로 수 확인(fixture 노드 수)', () {
    for (final f in FIXTURES) {
      expect(paths(model(parse(fixture(f), NAME))).length, greaterThan(10));
    }
  });
}
