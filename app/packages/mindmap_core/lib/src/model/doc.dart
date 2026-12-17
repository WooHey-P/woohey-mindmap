// .whmind 문서 모델: 노드 트리 + 문서 수준 목록. 노드 id는 불변.
// 모르는 필드 보존: 각 객체의 알려진 키 외 값은 `extra`에 그대로 두고 쓸 때 다시 낸다.
// style·image·요약·범위·관계선·떠 있는 토픽·layout은 JSON 맵 그대로 보관 — 안쪽의 모르는 키도 함께 보존된다.
import 'dart:math';

final _rand = Random.secure();
const _b32 = 'abcdefghijklmnopqrstuvwxyz234567';

/// 불변 id: 접두 + 128비트 base32(26자)
String newId([String prefix = 'n_']) {
  final b = StringBuffer(prefix);
  for (var i = 0; i < 26; i++) {
    b.write(_b32[_rand.nextInt(32)]);
  }
  return b.toString();
}

class TNode {
  final String id;
  String title; // 인라인 md 원문(줄바꿈 = hard break)
  String note; // md 원문
  bool? checked; // null = 체크박스 없음
  Map<String, Object?>? style; // {fill, shape, branch, ...}
  Map<String, Object?>? image; // {src: 'resources/…', w, h, ...}
  bool folded;
  final List<TNode> children;
  TNode? parent;
  final Map<String, Object?> extra; // 모르는 키

  TNode({
    String? id,
    this.title = '',
    this.note = '',
    this.checked,
    this.style,
    this.image,
    this.folded = false,
    List<TNode>? children,
    Map<String, Object?>? extra,
  })  : id = id ?? newId(),
        children = children ?? [],
        extra = extra ?? {} {
    for (final c in this.children) {
      c.parent = this;
    }
  }

  int get index => parent == null ? 0 : parent!.children.indexOf(this);

  void walk(void Function(TNode n) f) {
    f(this);
    for (final c in children) {
      c.walk(f);
    }
  }

  /// 하위 노드 수(자신 포함)
  int get size {
    var k = 0;
    walk((_) => k++);
    return k;
  }

  bool isAncestorOf(TNode n) {
    for (var a = n.parent; a != null; a = a.parent) {
      if (identical(a, this)) return true;
    }
    return false;
  }
}

class TDoc {
  String documentId;
  TNode root;
  List<Map<String, Object?>> summaries; // [{id, parent, label}] = 그 부모의 자식 전체 · [{id, parent, from, to, label}] = 형제 구간(형식 2)
  List<Map<String, Object?>> boundaries; // [{id, node, label}] = 그 노드 + 하위 전체 · [{id, parent, from, to, label}] = 형제 구간(형식 2)
  List<Map<String, Object?>> relationships; // [{id, from, to, label}] 관계선
  List<Map<String, Object?>> floating; // [{id, title, x, y}] 떠 있는 토픽 — x·y는 루트 가운데 기준 맵 좌표
  Map<String, Object?> layout;
  final Map<String, Object?> extra;
  final _byId = <String, TNode>{};

  TDoc({
    String? documentId,
    required this.root,
    List<Map<String, Object?>>? summaries,
    List<Map<String, Object?>>? boundaries,
    List<Map<String, Object?>>? relationships,
    List<Map<String, Object?>>? floating,
    Map<String, Object?>? layout,
    Map<String, Object?>? extra,
  })  : documentId = documentId ?? newId('d_'),
        summaries = summaries ?? [],
        boundaries = boundaries ?? [],
        relationships = relationships ?? [],
        floating = floating ?? [],
        layout = layout ?? {},
        extra = extra ?? {} {
    reindex();
  }

  /// 떠 있는 토픽(다른 토픽처럼 고르고 자식을 붙이게): 옛 `floating` 목록 항목을 루트의 자식 노드로 바꾼다 —
  /// 위치는 그 노드의 `style.float {x, y}`(루트 가운데 기준 맵 좌표, 노드 왼쪽 위). 같은 id·제목 그대로. 바꿀 게 없으면 그대로
  void migrateFloating() {
    if (floating.isEmpty) return;
    for (final f in floating) {
      final id = f['id'], title = f['title'], x = f['x'], y = f['y'];
      // 노드와 id가 겹치면 새 id로(버리지 않는다), 모르는 키는 노드의 extra.floating에 그대로(저장 왕복)
      final nid = id is String && byId(id) == null && !root.children.any((c) => c.id == id) ? id : newId();
      final rest = {for (final e in f.entries) if (!const {'id', 'title', 'x', 'y'}.contains(e.key)) e.key: e.value};
      root.children.add(TNode(
        id: nid,
        title: title is String ? title.replaceAll('\r', '') : '',
        style: {'float': {'x': x is num && x.isFinite ? x.toDouble() : 0.0, 'y': y is num && y.isFinite ? y.toDouble() : 0.0}},
        extra: rest.isEmpty ? null : {'floating': rest},
      ));
    }
    floating = [];
    reindex();
  }

  /// 트리를 바꾼 뒤 색인 다시(연산마다)
  void reindex() {
    _byId.clear();
    root.parent = null;
    void go(TNode n) {
      _byId[n.id] = n;
      for (final c in n.children) {
        c.parent = n;
        go(c);
      }
    }

    go(root);
  }

  TNode? byId(String id) => _byId[id];
  Iterable<TNode> get nodes => _byId.values;

  /// 노드에 달린 경계(없으면 null)
  Map<String, Object?>? boundaryOf(String nodeId) => boundaries.where((b) => b['node'] == nodeId).firstOrNull;

  /// 부모에 달린 자식 전체 요약(없으면 null). 형제 구간 요약은 [rangeOf]로
  Map<String, Object?>? summaryOf(String parentId) => summaries.where((x) => x['parent'] == parentId && !isRange(x)).firstOrNull;

  /// 형제 구간 장식(요약·범위)인가
  static bool isRange(Map<String, Object?> e) => e.containsKey('from');

  /// 형제 구간의 자식 번호(from ≤ to, 둘 다 parent의 자식). 맞지 않으면 null
  ({TNode parent, int from, int to})? rangeOf(Map<String, Object?> e) {
    final p = _byId[e['parent']];
    if (p == null) return null;
    final a = p.children.indexWhere((c) => c.id == e['from']), b = p.children.indexWhere((c) => c.id == e['to']);
    return a < 0 || b < a ? null : (parent: p, from: a, to: b);
  }

  /// 형식 2가 필요한가(형제 구간 장식이 있으면 옛 읽기는 잘못 그리므로 거부하게)
  bool get needsV2 => summaries.any(isRange) || boundaries.any(isRange);

  /// 노드가 사라지거나 옮겨진 뒤 맞지 않게 된 요약·범위·관계선 정리
  void dropDangling() {
    boundaries.removeWhere((b) => isRange(b) ? rangeOf(b) == null : _byId[b['node']] == null);
    summaries.removeWhere((x) => isRange(x) ? rangeOf(x) == null : _byId[x['parent']] == null);
    relationships.removeWhere((r) => _byId[r['from']] == null || _byId[r['to']] == null);
  }
}
