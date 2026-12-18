// 문서 불변식: 불러오기·연산 뒤에 확인한다. 틀리면 이유 문자열, 맞으면 null.
import 'doc.dart';

const maxDepth = 512;

String? checkInvariants(TDoc d) {
  final seen = <String>{};
  String? bad;
  void go(TNode n, TNode? parent, int depth) {
    if (bad != null) return;
    if (depth > maxDepth) {
      bad = '트리가 너무 깊습니다';
      return;
    }
    if (n.id.isEmpty || !seen.add(n.id)) {
      bad = '노드 id가 비었거나 겹칩니다(${n.id})';
      return;
    }
    if (!identical(n.parent, parent)) {
      bad = '부모 연결이 맞지 않습니다(${n.id})';
      return;
    }
    if (n.title.contains('\r') || n.note.contains('\r')) {
      bad = '제목·메모에 CR이 있습니다(${n.id})';
      return;
    }
    for (final c in n.children) {
      go(c, n, depth + 1);
    }
  }

  go(d.root, null, 0);
  if (bad != null) return bad;
  final kinds = <String>{};
  final ranges = <String>{};
  for (final b in d.boundaries) {
    if (b['id'] is! String || !kinds.add(b['id'] as String)) return '범위 id가 비었거나 겹칩니다';
    if (TDoc.isRange(b)) {
      if (d.rangeOf(b) == null) return '범위 구간이 맞지 않습니다';
      if (!ranges.add('b|${b['parent']}|${b['from']}|${b['to']}')) return '같은 구간에 범위가 둘 이상입니다';
    } else if (!seen.contains(b['node'])) {
      return '범위가 없는 노드를 가리킵니다';
    }
    if (b['label'] != null && b['label'] is! String) return '범위 이름 형식이 맞지 않습니다';
  }
  for (final s in d.summaries) {
    if (s['id'] is! String || !kinds.add(s['id'] as String)) return '요약 id가 비었거나 겹칩니다';
    if (!seen.contains(s['parent'])) return '요약이 없는 노드를 가리킵니다';
    if (TDoc.isRange(s)) {
      if (d.rangeOf(s) == null) return '요약 구간이 맞지 않습니다';
      if (!ranges.add('s|${s['parent']}|${s['from']}|${s['to']}')) return '같은 구간에 요약이 둘 이상입니다';
    }
    if (s['label'] != null && s['label'] is! String) return '요약 이름 형식이 맞지 않습니다';
  }
  final whole = d.boundaries.where((b) => !TDoc.isRange(b)), allKids = d.summaries.where((s) => !TDoc.isRange(s));
  if (whole.map((b) => b['node']).toSet().length != whole.length) return '한 노드에 범위가 둘 이상입니다';
  if (allKids.map((s) => s['parent']).toSet().length != allKids.length) return '한 노드에 요약이 둘 이상입니다';
  for (final r in d.relationships) {
    if (r['id'] is! String || !kinds.add(r['id'] as String)) return '관계선 id가 비었거나 겹칩니다';
    if (!seen.contains(r['from']) || !seen.contains(r['to']) || r['from'] == r['to']) return '관계선 끝이 맞지 않습니다';
    if (r['label'] != null && r['label'] is! String) return '관계선 이름 형식이 맞지 않습니다';
    final b = r['bend'];
    if (b != null && (b is! Map || b['x'] is! num || b['y'] is! num || !(b['x'] as num).isFinite || !(b['y'] as num).isFinite)) return '관계선 모양 형식이 맞지 않습니다';
  }
  for (final f in d.floating) {
    if (f['id'] is! String || !kinds.add(f['id'] as String)) return '떠 있는 토픽 id가 비었거나 겹칩니다';
    if (f['title'] is! String || (f['title'] as String).contains('\r')) return '떠 있는 토픽 제목 형식이 맞지 않습니다';
    final x = f['x'], y = f['y'];
    if (x is! num || y is! num || !x.isFinite || !y.isFinite) return '떠 있는 토픽 위치 형식이 맞지 않습니다';
  }
  return null;
}
