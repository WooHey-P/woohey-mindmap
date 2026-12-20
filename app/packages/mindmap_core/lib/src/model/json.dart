// content.json 읽기·쓰기. 키 순서 고정(알려진 키는 스키마 순, 모르는 키와 중첩 맵은 사전순) →
// 같은 문서는 같은 글자. 모르는 키는 값 그대로 보존(null과 없음 구분). 지문은 dirty 비교용.
import 'dart:convert';

import 'doc.dart';
import 'invariants.dart';

class ContentError implements Exception {
  final String message;
  const ContentError(this.message);
  @override
  String toString() => 'ContentError($message)';
}

const _nodeKeys = ['id', 'title', 'note', 'checked', 'style', 'image', 'folded', 'children'];
const _docKeys = ['documentId', 'root', 'summaries', 'boundaries', 'relationships', 'floating', 'layout'];

/// 중첩 값의 키를 사전순으로(같은 값 = 같은 글자)
Object? canon(Object? v) => switch (v) {
      Map() => {for (final k in (v.keys.map((k) => '$k').toList()..sort())) k: canon(v[k])},
      List() => [for (final x in v) canon(x)],
      _ => v,
    };

Map<String, Object?> _extra(Map<String, Object?> extra) => {for (final k in (extra.keys.toList()..sort())) k: canon(extra[k])};

Map<String, Object?> nodeToJson(TNode n) => {
      'id': n.id,
      'title': n.title,
      'note': n.note,
      'checked': n.checked,
      if (n.style != null) 'style': canon(n.style),
      if (n.image != null) 'image': canon(n.image),
      'folded': n.folded,
      'children': [for (final c in n.children) nodeToJson(c)],
      ..._extra(n.extra),
    };

Map<String, Object?> docToJson(TDoc d) => {
      'documentId': d.documentId,
      'root': nodeToJson(d.root),
      'summaries': canon(d.summaries),
      'boundaries': canon(d.boundaries),
      'relationships': canon(d.relationships),
      'floating': canon(d.floating),
      'layout': canon(d.layout),
      ..._extra(d.extra),
    };

String encodeContent(TDoc d) => jsonEncode(docToJson(d));

/// dirty 비교용 지문 = 정규화한 글자 그대로(문자열 비교. 해시 충돌 걱정 없음)
String fingerprint(TDoc d) => encodeContent(d);

T _as<T>(Object? v, String what) => v is T ? v : throw ContentError('$what: 형식이 맞지 않습니다');

Map<String, Object?>? _map(Object? v, String what) => v == null ? null : Map<String, Object?>.from(_as<Map>(v, what));

List<Map<String, Object?>> _maps(Object? v, String what) =>
    v == null ? [] : [for (final x in _as<List>(v, what)) Map<String, Object?>.from(_as<Map>(x, what))];

TNode _node(Object? j, int depth) {
  if (depth > maxDepth) throw const ContentError('트리가 너무 깊습니다');
  final m = _as<Map>(j, 'node');
  final kids = _as<List>(m['children'] ?? const [], 'children');
  return TNode(
    id: _as<String>(m['id'], 'node.id'),
    title: _as<String>(m['title'] ?? '', 'node.title'),
    note: _as<String>(m['note'] ?? '', 'node.note'),
    checked: m['checked'] == null ? null : _as<bool>(m['checked'], 'node.checked'),
    style: _map(m['style'], 'node.style'),
    image: _map(m['image'], 'node.image'),
    folded: _as<bool>(m['folded'] ?? false, 'node.folded'),
    children: [for (final c in kids) _node(c, depth + 1)],
    extra: {for (final e in m.entries) if (!_nodeKeys.contains(e.key)) '${e.key}': e.value},
  );
}

/// content.json 글자 → 문서. 형식·불변식이 틀리면 ContentError
TDoc decodeContent(String text) {
  final Object? j;
  try {
    j = jsonDecode(text);
  } on FormatException {
    throw const ContentError('content.json을 읽을 수 없습니다');
  }
  checkJsonDepth(j);
  final m = _as<Map>(j, 'content');
  final d = TDoc(
    documentId: _as<String>(m['documentId'], 'documentId'),
    root: _node(m['root'], 0),
    summaries: _maps(m['summaries'], 'summaries'),
    boundaries: _maps(m['boundaries'], 'boundaries'),
    relationships: _maps(m['relationships'], 'relationships'),
    floating: _maps(m['floating'], 'floating'),
    layout: _map(m['layout'], 'layout') ?? {},
    extra: {for (final e in m.entries) if (!_docKeys.contains(e.key)) '${e.key}': e.value},
  );
  final bad = checkInvariants(d);
  if (bad != null) throw ContentError(bad);
  return d;
}

/// 깊은 복사(이력 스냅샷·클립보드)
TDoc cloneDoc(TDoc d) => decodeContent(encodeContent(d));

TNode cloneNode(TNode n) => _node(jsonDecode(jsonEncode(nodeToJson(n))), 0);

/// 노드 JSON → 노드(실시간 연산 `ins`). 형식이 틀리면 ContentError
TNode decodeNode(Object? j) => _node(j, 0);

/// JSON 전체 깊이(모르는 키 안쪽 포함) ≤ maxDepth*2+8 — 재귀 직렬화가 스택을 넘지 않게. 명시적 스택으로 센다.
/// 읽기뿐 아니라 명령 확정에도 쓴다 — 들여쓰기가 모르는 키의 깊이를 늘려 다시 못 여는 파일을 만들지 않게
void checkJsonDepth(Object? j) {
  const limit = maxDepth * 2 + 8; // 노드 한 단계 = 객체 + children 배열
  final stack = <(Object?, int)>[(j, 1)];
  while (stack.isNotEmpty) {
    final (v, d) = stack.removeLast();
    if (d > limit) throw const ContentError('JSON이 너무 깊습니다');
    if (v is Map) {
      for (final x in v.values) {
        if (x is Map || x is List) stack.add((x, d + 1));
      }
    } else if (v is List) {
      for (final x in v) {
        if (x is Map || x is List) stack.add((x, d + 1));
      }
    }
  }
}
