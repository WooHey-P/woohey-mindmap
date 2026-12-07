// 안전망: 연산 결과를 적용하기 전에 ③ 편집·허용 구간 유효 ② 편집은 허용 구간 안이고 after = 편집 적용 결과 ① 다시 파싱한 트리 = 기대 트리를 확인한다.
import 'dart:convert';

import 'expect.dart';
import 'js.dart';
import 'ops.dart';
import 'parse.dart';
import 'text.dart';
import 'tree.dart';

/// { ok: true } | { ok: false; reason }
class VerifyResult {
  final bool ok;
  final String? reason;
  const VerifyResult.pass() : ok = true, reason = null;
  const VerifyResult.fail(String this.reason) : ok = false;
  Map<String, Object?> toJson() => ok ? {'ok': true} : {'ok': false, 'reason': reason};
}

/// verify의 out: 통과 시 after의 파싱 트리를 담는다(재사용)
class VerifyOut {
  MNode? tree;
}

VerifyResult _fail(String reason) => VerifyResult.fail(reason);

/// before·after는 LF 텍스트. expected는 expectTree 결과(루트 승격도 거기서 정한다)
VerifyResult verify(String before, String after, OpResult r, M expected, [VerifyOut? out]) {
  final OpOk res;
  switch (r) {
    case OpFail(:final reason):
      return _fail(reason);
    case OpOk():
      res = r;
  }
  bool valid(Range x) => 0 <= x.start && x.start <= x.end && x.end <= before.length;

  // ③ 편집·허용 구간이 정수이고 원문 안. 편집끼리 겹치지 않음(같은 위치 삽입 둘은 순서가 모호하므로 거부)
  for (final e in res.edits) {
    if (!valid(e)) return _fail('edit out of range');
  }
  for (final a in res.allowed) {
    if (!valid(a)) return _fail('allowed out of range');
  }
  final es = stableSorted(res.edits, (a, b) {
    final d = a.start - b.start;
    return d != 0 ? d : a.end - b.end;
  });
  for (var i = 1; i < es.length; i++) {
    final a = es[i - 1];
    final b = es[i];
    if (b.start < a.end) return _fail('overlapping edits');
    if (a.start == a.end && b.start == b.end && a.start == b.start) return _fail('two inserts at one position');
  }
  // 편집 경계가 서로게이트 쌍 가운데면 거부: 결과가 올바른 문자열이어도 글자 하나를 반만 바꾼 것이다
  bool splits(int p) =>
      p > 0 && p < before.length && (before.codeUnitAt(p - 1) & 0xFC00) == 0xD800 && (before.codeUnitAt(p) & 0xFC00) == 0xDC00;
  if (es.any((e) => splits(e.start) || splits(e.end))) return _fail('edit splits a character');

  // ② 모든 편집은 허용 구간 안, after는 정확히 before에 편집을 적용한 결과(→ 허용 구간 밖 바이트는 그대로)
  for (final e in es) {
    if (!res.allowed.any((a) => a.start <= e.start && e.end <= a.end)) return _fail('edit outside allowed range');
  }
  // 본문 첫 U+FEFF는 파서가 지우는 표식이라 트리 비교로는 안 보인다: 지우거나 새로 끼우는 편집은 직접 막는다
  final bom = before.startsWith('﻿');
  if (bom != after.startsWith('﻿') || (bom && es.any((e) => e.start < 1))) return _fail('body BOM changed');
  if (!wellFormed(after)) return _fail('ill-formed text');
  if (after.contains('\r')) return _fail('CR in text'); // encode가 받지 않는다(LF 텍스트만)
  if (applyEdits(before, es) != after) return _fail('after does not match edits');

  // ① 다시 파싱한 트리 = 기대 트리
  MNode tree;
  try {
    tree = parse(after, expected.v ?? '');
  } catch (_) {
    return _fail('parse failed');
  }
  if (jsonEncode(model(tree).toJson()) != jsonEncode(expected.toJson())) return _fail('tree mismatch');
  out?.tree = tree;
  return const VerifyResult.pass();
}
