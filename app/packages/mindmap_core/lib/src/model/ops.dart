// 실시간 편집 연산(3단계): 명령 하나의 전·후 문서 차이 = 묶음(batch) 하나. 서버(server/src/ops.ts)와 같은 규칙 —
// 공용 벡터 server/test/fixtures/ops/*.json을 양쪽 테스트가 읽는다.
// 묶음은 원자적: 복사본에 연산을 차례로 적용하고 끝에서 한 번만 정리(dropDangling)·불변식. 어기면 묶음 전체 거절.
// 대상이 없는 연산(다른 기기가 지운 토픽)은 그 연산만 건너뛴다. 접기는 `set folded`(foldOps) —
// 되돌리기 이력 밖이라 diffDocs·guarded·del.if는 접힘을 보지 않는다.
import 'dart:convert';

import 'doc.dart';
import 'invariants.dart';
import 'json.dart';

typedef Op = Map<String, Object?>;

/// 노드 칸: `title`·`note`·`checked`·`image` 통째, `style.<k>`·`extra.<k>`는 키 하나씩(같은 토픽의 다른 꾸밈은 둘 다 남게)
const lists = ['summaries', 'boundaries', 'relationships'];

/// 실시간 맵 노드 상한(2단계 서버 파서 상한과 같음)
const maxNodes = 20000;

class BatchResult {
  final TDoc doc;
  final int skipped;
  const BatchResult(this.doc, this.skipped);
}

/// 묶음 적용. 원본은 그대로, 새 문서를 돌려준다. 형식이 틀리거나 불변식을 어기면 null(묶음 전체 거절)
BatchResult? applyBatch(TDoc base, List<Op> ops) {
  final TDoc d;
  try {
    d = _clone(base);
  } on ContentError {
    return null;
  }
  final ix = <String, TNode>{for (final n in d.nodes) n.id: n};
  var skipped = 0;
  try {
    for (final op in ops) {
      if (!_apply(d, ix, op)) skipped++;
    }
  } on ContentError {
    return null;
  }
  d.reindex();
  d.dropDangling();
  if (d.nodes.length > maxNodes || checkInvariants(d) != null) return null;
  try {
    checkJsonDepth(docToJson(d));
  } on ContentError {
    return null;
  }
  return BatchResult(d, skipped);
}

// 접힘까지 그대로 복사(cloneDoc은 불변식도 본다 — 들어온 문서가 이미 맞아야 함)
TDoc _clone(TDoc d) => cloneDoc(d);

Never _bad(String what) => throw ContentError('연산 형식: $what');

String _str(Op op, String k) => op[k] is String ? op[k] as String : _bad(k);
String? _strOrNull(Op op, String k) => op[k] == null ? null : _str(op, k);

/// 적용했으면 true, 대상이 없어 건너뛰면 false. 형식 오류는 ContentError
bool _apply(TDoc d, Map<String, TNode> ix, Op op) {
  switch (op['op']) {
    case 'set':
      final n = ix[_str(op, 'id')];
      final key = _str(op, 'key');
      _checkValue(key, op['value']);
      if (n == null || !_ok(op, () => _field(n, key))) return false;
      _setField(n, key, op['value']);
      return true;
    case 'ins':
      final j = op['node'];
      if (j is! Map || (j['children'] is List && (j['children'] as List).isNotEmpty)) _bad('node');
      final node = decodeNode(j);
      final p = ix[_str(op, 'parent')];
      final after = _strOrNull(op, 'after');
      if (p == null || ix.containsKey(node.id)) return false;
      _place(p, node, after, ix);
      ix[node.id] = node;
      return true;
    case 'mov':
      final n = ix[_str(op, 'id')], p = ix[_str(op, 'parent')];
      final after = _strOrNull(op, 'after');
      if (n == null || p == null || n.parent == null) return false;
      if (identical(n, p) || n.isAncestorOf(p) || after == n.id) return false; // 순환·자기 뒤
      if (!_ok(op, () => n.parent!.id)) return false; // 되돌리기: 아직 내가 옮긴 부모 아래일 때만
      n.parent!.children.remove(n);
      _place(p, n, after, ix);
      return true;
    case 'del':
      final n = ix[_str(op, 'id')];
      if (n == null || n.parent == null || !_ok(op, () => subtreeJson(n))) return false;
      n.parent!.children.remove(n);
      n.walk((x) => ix.remove(x.id));
      return true;
    case 'put':
      final l = _list(d, _str(op, 'list'));
      final item = op['item'];
      if (item is! Map || item['id'] is! String) _bad('item');
      final m = Map<String, Object?>.from(jsonDecode(jsonEncode(item)) as Map);
      final i = l.indexWhere((e) => e['id'] == m['id']);
      if (!_ok(op, () => i < 0 ? null : l[i])) return false; // 되돌리기: 그 항목이 내가 바꾼 그대로일 때만
      if (i < 0) {
        l.add(m);
      } else {
        l[i] = m;
      }
      return true;
    case 'drop':
      final l = _list(d, _str(op, 'list'));
      final id = _str(op, 'id');
      final i = l.indexWhere((e) => e['id'] == id);
      if (i < 0 || !_ok(op, () => l[i])) return false;
      final before = l.length;
      l.removeWhere((e) => e['id'] == id);
      return l.length != before;
    case 'lay':
      final k = _str(op, 'key');
      if (!_ok(op, () => d.layout[k])) return false;
      d.layout = {...d.layout, k: _copy(op['value'])}; // 앱 setLayout과 같게 null도 값(키를 지우는 명령 없음)
      return true;
    default:
      _bad('op');
  }
}

/// 조건(`if`, 되돌리기 전용): 없으면 통과, 있으면 지금 값과 같을 때만
bool _ok(Op op, Object? Function() now) => !op.containsKey('if') || _same(now(), op['if']);

/// 칸의 지금 값(없으면 null)
Object? _field(TNode n, String key) => switch (key) {
      'title' => n.title,
      'note' => n.note,
      'checked' => n.checked,
      'folded' => n.folded,
      'image' => n.image,
      _ => key.startsWith('style.') ? (n.style?[key.substring(6)]) : n.extra[key.substring(6)],
    };

/// 하위 전체 JSON, 접기 제외(`del.if`)
Object? subtreeJson(TNode n) {
  Object? strip(Object? j) => j is Map ? {for (final e in j.entries) if (e.key != 'folded') e.key: e.key == 'children' ? [for (final c in e.value as List) strip(c)] : e.value} : j;
  return strip(nodeToJson(n));
}

/// `after` 바로 뒤. after가 null이면 맨 앞, 없거나 이 부모의 자식이 아니면(다른 기기가 지우거나 옮김) 맨 뒤
void _place(TNode p, TNode n, String? after, Map<String, TNode> ix) {
  final a = after == null ? null : ix[after];
  final i = after == null ? 0 : (a != null && identical(a.parent, p) ? p.children.indexOf(a) + 1 : p.children.length);
  p.children.insert(i, n);
  n.parent = p;
}

List<Map<String, Object?>> _list(TDoc d, String name) => switch (name) {
      'summaries' => d.summaries,
      'boundaries' => d.boundaries,
      'relationships' => d.relationships,
      _ => _bad('list'),
    };

Object? _copy(Object? v) => v == null ? null : jsonDecode(jsonEncode(v));

void _checkValue(String key, Object? v) {
  final ok = switch (key) {
    'title' || 'note' => v is String && !v.contains('\r'),
    'checked' => v == null || v is bool,
    'folded' => v is bool,
    'image' => v == null || v is Map,
    _ when key.startsWith('style.') && key.length > 6 => true,
    _ when key.startsWith('extra.') && key.length > 6 && !_nodeKeys.contains(key.substring(6)) => true,
    _ => false,
  };
  if (!ok) _bad('set $key');
}

const _nodeKeys = {'id', 'title', 'note', 'checked', 'style', 'image', 'folded', 'children'};

void _setField(TNode n, String key, Object? v) {
  switch (key) {
    case 'title':
      n.title = v as String;
    case 'note':
      n.note = v as String;
    case 'checked':
      n.checked = v as bool?;
    case 'folded':
      n.folded = v as bool;
    case 'image':
      n.image = v == null ? null : Map<String, Object?>.from(_copy(v) as Map);
    default:
      final k = key.substring(6);
      if (key.startsWith('style.')) {
        final s = {...?n.style};
        if (v == null) {
          s.remove(k);
        } else {
          s[k] = _copy(v);
        }
        n.style = s.isEmpty ? null : s; // 앱 명령과 같게: 빈 꾸밈은 없음
      } else if (v == null) {
        n.extra.remove(k);
      } else {
        n.extra[k] = _copy(v);
      }
  }
}

/// 되돌리기용 조건 붙이기: from(내 편집 직후)의 값이 지금도 그대로일 때만 적용되게(설계 §8, 판정은 서버 순서에서)
List<Op> guarded(TDoc from, List<Op> ops) {
  // 조건은 묶음 안 앞 연산이 만든 중간 상태 기준(예: 부모 추가 되돌리기 = 자식을 먼저 빼고 빈 부모를 지움)
  final d = _clone(from);
  final ix = <String, TNode>{for (final n in d.nodes) n.id: n};
  Object? item(String list, Object? id) => _copy(_list(d, list).where((e) => e['id'] == id).firstOrNull);
  final out = <Op>[];
  for (final op in ops) {
    final n = op['id'] is String ? ix[op['id']] : null;
    out.add(switch (op['op']) {
      'set' when n != null => {...op, 'if': _copy(_field(n, op['key'] as String))},
      'mov' when n?.parent != null => {...op, 'if': n!.parent!.id},
      'del' when n != null => {...op, 'if': subtreeJson(n)},
      'put' => {...op, 'if': item(op['list'] as String, (op['item'] as Map)['id'])},
      'drop' => {...op, 'if': item(op['list'] as String, op['id'])},
      'lay' => {...op, 'if': _copy(d.layout[op['key'] as String])},
      _ => op,
    });
    _apply(d, ix, op);
  }
  return out;
}

// ---------- diff: 전·후 문서 → 묶음 ----------

/// 명령 전(a)·후(b) 문서 차이. 순서: ins·mov(후 문서 전위 순서) → set → del → 목록 → layout.
/// 같은 부모 안에서 상대 순서를 지킨 노드(최장 증가 부분열)는 옮기지 않는다 — 불필요한 이동이 동시 편집을 흔들지 않게.
/// documentId·옛 floating 목록·문서 extra·접힘은 비교하지 않는다.
List<Op> diffDocs(TDoc a, TDoc b) {
  final out = <Op>[];
  final sets = <Op>[];
  void fields(TNode x, TNode y) {
    if (x.title != y.title) sets.add({'op': 'set', 'id': y.id, 'key': 'title', 'value': y.title});
    if (x.note != y.note) sets.add({'op': 'set', 'id': y.id, 'key': 'note', 'value': y.note});
    if (x.checked != y.checked) sets.add({'op': 'set', 'id': y.id, 'key': 'checked', 'value': y.checked});
    if (!_same(x.image, y.image)) sets.add({'op': 'set', 'id': y.id, 'key': 'image', 'value': _copy(y.image)});
    // shortcut: 값이 null인 키와 없는 키를 같게 본다(null = 지움) — 모르는 키에 null을 둔 파일만 해당, 생기면 'unset' 연산으로
    void keys(String pre, Map<String, Object?>? p, Map<String, Object?>? q) {
      for (final k in {...?p?.keys, ...?q?.keys}.toList()..sort()) {
        if (!_same(p?[k], q?[k]) || (p?.containsKey(k) ?? false) != (q?.containsKey(k) ?? false)) {
          sets.add({'op': 'set', 'id': y.id, 'key': '$pre.$k', 'value': _copy(q?[k])});
        }
      }
    }

    keys('style', x.style, y.style);
    keys('extra', x.extra, y.extra);
  }

  fields(a.root, b.root);
  void kids(TNode p) {
    final stay = _stay(a, p);
    TNode? prev;
    for (final c in p.children) {
      final old = a.byId(c.id);
      if (old == null) {
        out.add({'op': 'ins', 'parent': p.id, 'after': prev?.id, 'node': _bare(c)});
      } else {
        if (!stay.contains(c.id)) out.add({'op': 'mov', 'id': c.id, 'parent': p.id, 'after': prev?.id});
        fields(old, c);
      }
      kids(c);
      prev = c;
    }
  }

  kids(b.root);
  out.addAll(sets);
  for (final x in a.nodes) {
    if (b.byId(x.id) != null || x.parent == null) continue;
    if (b.byId(x.parent!.id) != null) out.add({'op': 'del', 'id': x.id}); // 부모째 지워지면 부모 del이 데려감
  }
  for (final name in lists) {
    final p = _list(a, name), q = _list(b, name);
    final qi = {for (final e in q) e['id']: e};
    for (final e in p) {
      if (!qi.containsKey(e['id'])) out.add({'op': 'drop', 'list': name, 'id': e['id']});
    }
    final pi = {for (final e in p) e['id']: e};
    for (final e in q) {
      if (!_same(pi[e['id']], e)) out.add({'op': 'put', 'list': name, 'item': _copy(e)});
    }
  }
  for (final k in {...a.layout.keys, ...b.layout.keys}.toList()..sort()) {
    if (!_same(a.layout[k], b.layout[k]) || a.layout.containsKey(k) != b.layout.containsKey(k)) {
      out.add({'op': 'lay', 'key': k, 'value': _copy(b.layout[k])});
    }
  }
  return out;
}

/// 두 문서에 다 있는 토픽의 접힘 차이(새 토픽의 접힘은 ins에 들어 있다)
List<Op> foldOps(TDoc a, TDoc b) => [
      for (final y in b.nodes)
        if (a.byId(y.id) case final x? when x.folded != y.folded) {'op': 'set', 'id': y.id, 'key': 'folded', 'value': y.folded},
    ];

/// 후 문서 부모 p의 자식 중 전 문서에서도 p의 자식이고 상대 순서를 지킨 최대 집합(LIS)
Set<String> _stay(TDoc a, TNode p) {
  final ap = a.byId(p.id);
  if (ap == null) return const {};
  final pos = {for (var i = 0; i < ap.children.length; i++) ap.children[i].id: i};
  final ids = [for (final c in p.children) if (pos.containsKey(c.id)) c.id];
  final seq = [for (final id in ids) pos[id]!];
  // O(n log n) LIS, 복원용 앞 번호
  final tails = <int>[], prev = List<int>.filled(seq.length, -1), at = <int>[];
  for (var i = 0; i < seq.length; i++) {
    var lo = 0, hi = tails.length;
    while (lo < hi) {
      final m = (lo + hi) >> 1;
      if (tails[m] < seq[i]) {
        lo = m + 1;
      } else {
        hi = m;
      }
    }
    if (lo > 0) prev[i] = at[lo - 1];
    if (lo == tails.length) {
      tails.add(seq[i]);
      at.add(i);
    } else {
      tails[lo] = seq[i];
      at[lo] = i;
    }
  }
  final keep = <String>{};
  for (var i = at.isEmpty ? -1 : at.last; i >= 0; i = prev[i]) {
    keep.add(ids[i]);
  }
  return keep;
}

/// 자식 없는 노드 JSON(ins용)
Map<String, Object?> _bare(TNode n) => {...nodeToJson(n), 'children': const []};

/// JSON 값 같음. 수는 값으로(서버 JSON 왕복에서 10.0이 10이 되어도 같게 — 서버 ops.ts와 같은 판정)
bool _same(Object? x, Object? y) => switch ((x, y)) {
      (num a, num b) => a == b,
      (Map a, Map b) => a.length == b.length && a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k])),
      (List a, List b) => a.length == b.length && Iterable.generate(a.length).every((i) => _same(a[i], b[i])),
      _ => x == y,
    };
