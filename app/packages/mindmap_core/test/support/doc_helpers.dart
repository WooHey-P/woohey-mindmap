// 세션 열기·저장 바이트·이력 깊이·세션 불변식.
// ignore_for_file: constant_identifier_names, non_constant_identifier_names
import 'dart:convert';

import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

export 'helpers.dart' show NAME, bytes, str, fixture, crlf, FIXTURES;

Session open(String src, [String name = NAME]) => openSession(bytes(src), name: name);
String saved(Session s) => str(s.snapshotForSave().bytes);
List<int> depth(Session s) => [undoDepth(s.state), redoDepth(s.state)];

/// 소스 변형: LF, CRLF, BOM(+CRLF)
final VARIANTS = [
  for (final f in FIXTURES) ...[
    ('$f LF', fixture(f)),
    ('$f CRLF', crlf(fixture(f))),
    ('$f BOM·CRLF', '﻿${crlf(fixture(f))}'),
  ],
];

List<MNode> allNodes(MNode t) {
  final out = <MNode>[];
  void walk(MNode n) {
    out.add(n);
    n.children.forEach(walk);
  }

  walk(t);
  return out;
}

String modelJson(MNode t) => jsonEncode(model(t).toJson());

/// 세션 불변식: 트리 = 현재 텍스트 재파싱, id 표는 모든 노드에 하나씩, 선택은 살아 있는 노드, 접힘은 자식 있는 노드만
void invariants(Session s) {
  final t = s.tree;
  expect(modelJson(t), modelJson(parse(s.text, s.name)));
  final nodes = allNodes(t);
  final ids = nodes.map((n) => s.idOf(n)!).toList();
  expect(ids.toSet().length, nodes.length);
  for (final n in nodes) {
    expect(s.pathOf(s.idOf(n)!), pathOf(n));
  }
  expect(s.nodeOf(s.selection), isNotNull);
  for (final id in s.folded) {
    expect(s.nodeOf(id)?.children.length, greaterThan(0));
  }
  // 범위 선택은 같은 부모의 살아 있는 형제이고 focus = 선택
  if (s.range != null) {
    expect(s.rangeNodes(), isNotNull);
    expect(s.range!.focus, s.selection);
  }
}

/// toMatchObject처럼: 결과(toJson)가 주어진 키·값(값 자리에 Matcher 가능)을 모두 가진다
Matcher like(Map<String, Object?> want) => isA<Object>().having(
  (r) => (r as dynamic).toJson(),
  'toJson()',
  allOf([for (final e in want.entries) containsPair(e.key, e.value)]),
);
