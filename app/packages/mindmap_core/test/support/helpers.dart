// 앱의 한 연산 경로(파싱 → 연산 → 적용 → 기대 트리 → 안전망)와 fixture 도구.
// ignore_for_file: constant_identifier_names
import 'dart:convert';
import 'dart:typed_data';

import 'read.dart';
import 'package:mindmap_core/mindmap_core.dart';
import 'package:mindmap_core/src/core/js.dart';
import 'package:mindmap_core/src/core/parse.dart' show kids, pos;

const NAME = '파일.md';

OpResult run(String text, MNode tree, Op o) => o is PasteOp ? pasteAsChildren(text, tree, o.path, o.clip) : runOp(text, tree, o);

typedef Applied = ({OpResult r, String out, VerifyResult v, MNode tree});

/// 앱의 한 연산 경로: 파싱 1회 → 연산(거부면 여기서 멈춤) → 적용 → 기대 트리 → 안전망
Applied apply(String text, Op o, [String name = NAME]) {
  final tree = parse(text, name);
  final r = run(text, tree, o);
  if (r is OpFail) return (r: r, out: text, v: VerifyResult.fail(r.reason), tree: tree);
  final out = applyEdits(text, (r as OpOk).edits);
  return (r: r, out: out, v: verify(text, out, r, expectTree(tree, o)), tree: tree);
}

List<List<int>> paths(M m, [List<int> pre = const []]) => [
  for (final (i, c) in m.c.indexed) ...[
    [...pre, i],
    ...paths(c, [...pre, i]),
  ],
];

String label(Op o) {
  final p = o.path.isEmpty ? 'root' : o.path.join('.');
  final dir = o is MoveSiblingOp ? ' ${o.dir}' : '';
  final after = o is InsertSiblingOp && o.after != null ? ' ${o.after! ? 'after' : 'before'}' : '';
  final empty = o is SetNoteOp && o.note.isEmpty ? ' empty' : '';
  return '${o.name} $p$dir$after$empty';
}

const FIXTURES = ['multi-h1.md', 'single-h1.md', 'tasks-tabs.md'];

Object? _noPos(Object? x) {
  if (x is List) return x.map(_noPos).toList();
  if (x is! Map) return x;
  return {
    for (final MapEntry(:key, :value) in x.entries)
      if (key != 'position') key: _noPos(value),
  };
}

/// 편집 대상 밖 참조의 해석이 실제로 바뀌었는가(해당하면 안전망 거부가 정상)
bool refsChanged(String before, String after, [List<Range> exclude = const []]) {
  final names = <String>{};
  void walk(MdNode n) {
    final at = n['position'] == null ? -1 : pos(n).start;
    final outside = !exclude.any((r) => r.start <= at && at < r.end);
    if (outside && (n['type'] == 'linkReference' || n['type'] == 'imageReference')) names.add('d:${n['identifier']}');
    if (outside && n['type'] == 'footnoteReference') names.add('f:${n['identifier']}');
    kids(n).forEach(walk);
  }

  walk(mdast(before));
  final a = parse(before, '').defs!;
  final b = parse(after, '').defs!;
  String val(MdNode? d) => d == null
      ? 'none'
      : d['type'] == 'definition'
      ? jsonEncode([d['url'], d['title']])
      : jsonEncode(_noPos(d['children']));
  return names.any((k) => val(a[k]) != val(b[k]));
}

/// 퍼즈 분류용: 연산이 바꾸는 원문(편집 대상) 구간
List<Range> editTarget(String text, Op o) {
  final n = nodeAt(parse(text, NAME), o.path);
  switch (o) {
    case SetNoteOp():
      return [for (final s in n.notes) Range(s.start, s.end)];
    case RenameOp():
      return n.titleSpan != null ? [n.titleSpan!] : [];
    case RemoveOp(:final count):
      final sibs = n.parent?.children ?? [n];
      final i = sibs.indexOf(n);
      return [for (final x in sibs.skip(i).take(count ?? 1)) Range(x.start, x.end)];
    case InsertChildOp() || InsertSiblingOp() || MoveSiblingOp() || IndentOp() || OutdentOp() || PasteOp() || InsertParentOp():
      return [];
  }
}

String fixture(String name) => readTextSync('../../../test/fixtures/$name');
String crlf(String s) => s.replaceAll(RegExp(r'\r?\n'), '\r\n');
Uint8List bytes(String s) => utf8.encode(s);

/// TextDecoder(ignoreBOM: true): 맨 앞 BOM도 글자로 남긴다(Dart 디코더는 지운다)
String str(Uint8List b) {
  final bom = b.length >= 3 && b[0] == 0xef && b[1] == 0xbb && b[2] == 0xbf;
  return (bom ? '﻿' : '') + utf8.decode(b, allowMalformed: true);
}

List<Op> allOps(M m) => [
  for (final path in paths(m)) ...[
    RenameOp(path, '새 제목 ✓'),
    SetNoteOp(path, '새 메모 첫 줄\n\n```\n# 코드\n- 코드\n```'),
    SetNoteOp(path, ''),
    InsertChildOp(path, '새 자식'),
    InsertSiblingOp(path, '새 아래 형제', after: true),
    InsertSiblingOp(path, '새 위 형제', after: false),
    RemoveOp(path),
    MoveSiblingOp(path, -1),
    MoveSiblingOp(path, 1),
    IndentOp(path),
    OutdentOp(path),
    InsertParentOp(path, '새 부모'),
  ],
  const InsertChildOp([], '루트 새 자식'),
  const SetNoteOp([], '루트 메모 교체'),
];

/// JS `/\s/g` 제거
String ws(String s) => String.fromCharCodes(s.codeUnits.where((c) => !isWs(c)));
