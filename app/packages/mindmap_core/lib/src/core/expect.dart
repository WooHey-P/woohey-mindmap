// 비교용 트리 모델과, 연산의 기대 결과를 순수 트리 연산으로 계산하는 부분(안전망 verify의 기준).
import 'dart:convert';

import 'clip.dart';
import 'js.dart';
import 'ops.dart';
import 'parse.dart';
import 'tree.dart';

/// t: 제목의 정규화 mdast 인라인(JSON) — 링크 URL·강조·코드·HTML 원문 포함. 일반 text의 줄바꿈(lazy continuation)은 공백 하나로,
///    제목 줄바꿈(hard break·`<br>`)은 같은 break 하나로(헤딩↔리스트 형식이 달라도 같은 제목)
/// ck: 체크 상태. n: 메모 블록별 정규화 mdast(JSON). v: 가상 루트 이름
/// 참조(링크·이미지·각주)에는 문서 전체에서 실제로 해석되는 정의(첫 정의 우선)를 붙인다
/// x: 메모마다 그 앞에 있는 자식 수(부모 메모와 자식의 교차 순서)
/// 형식(헤딩/리스트)은 자리에 따라 바뀌므로 넣지 않는다
class M {
  String t;
  bool? ck;
  List<String> n;
  List<int> x;
  List<M> c;
  String? v;
  M({required this.t, this.ck, required this.n, required this.x, required this.c, this.v});

  Map<String, Object?> toJson() => {
    't': t,
    'ck': ck,
    'n': n,
    'x': x,
    'c': [for (final y in c) y.toJson()],
    if (v != null) 'v': v,
  };
}

typedef Defs = Map<String, MdNode>;
const Defs _noDefs = {};

Object? _resolve(Defs defs, String key) {
  final d = defs[key];
  if (d == null) return null;
  return d['type'] == 'definition' ? {'url': d['url'], 'title': d['title']} : _clean(d['children'], false, _noDefs);
}

final _softBreak = RegExp(r'[ \t]*\n[ \t]*');

// position을 빼고, 이웃 text를 합친다. 제목이면 text 값의 줄바꿈을 공백 하나로(html·inlineCode 등 리터럴은 그대로)
Object? _clean(Object? x, bool title, Defs defs) {
  if (x is List) {
    final out = <Object?>[];
    for (final y in x.map((v) => _clean(v, title, defs))) {
      final last = out.lastOrNull;
      if (y is Map && y['type'] == 'text' && last is Map && last['type'] == 'text') {
        last['value'] = '${last['value']}${y['value']}';
      } else {
        out.add(y);
      }
    }
    return title ? _tidyBreaks(out) : out;
  }
  if (x is Map) {
    final o = <String, Object?>{};
    for (final MapEntry(:key, :value) in x.entries) {
      if (key != 'position') o[key as String] = _clean(value, title, defs);
    }
    final type = o['type'];
    final value = o['value'];
    if (title && type == 'text' && value is String) o['value'] = value.replaceAll(_softBreak, ' ');
    // 코드 스팬 안 줄바꿈은 CommonMark에서 공백 하나와 같다(mdast 값에는 줄바꿈이 남는다)
    if (title && type == 'inlineCode' && value is String) o['value'] = value.replaceAll('\n', ' ');
    if (title && (type == 'break' || (type == 'html' && value is String && brTag.hasMatch(value)))) return {'type': 'break'};
    if (type == 'linkReference' || type == 'imageReference') o['def'] = _resolve(defs, 'd:${o['identifier']}');
    if (type == 'footnoteReference') o['def'] = _resolve(defs, 'f:${o['identifier']}');
    return o;
  }
  return x;
}

// 제목 줄바꿈 정리: 옆 text의 공백·탭을 떼고, 빈 text와 처음·끝 줄바꿈을 없앤다. 안쪽 연속 줄바꿈은 그대로
List<Object?> _tidyBreaks(List<Object?> xs) {
  bool isBr(Object? y) => y is Map && y['type'] == 'break';
  for (final (i, y) in xs.indexed) {
    if (y is! Map || y['type'] != 'text') continue;
    var v = '${y['value']}';
    if (isBr(at<Object?>(xs, i - 1))) v = v.replaceFirst(RegExp(r'^[ \t]+'), '');
    if (isBr(at<Object?>(xs, i + 1))) v = v.replaceFirst(RegExp(r'[ \t]+$'), '');
    y['value'] = v;
  }
  final out = xs.where((y) => !(y is Map && y['type'] == 'text' && y['value'] == '')).toList();
  while (out.isNotEmpty && isBr(out.first)) {
    out.removeAt(0);
  }
  while (out.isNotEmpty && isBr(out.last)) {
    out.removeLast();
  }
  return out;
}

String _titleJson(MNode n, Defs defs) => jsonEncode(_clean(n.inline, true, defs));
String _blockJson(MdNode b, Defs defs) => jsonEncode(_clean(b, false, defs));

/// defs: 참조를 해석할 문서 정의(기본은 루트가 가진 것)
M model(MNode n, [Defs? defs]) {
  final d = defs ?? n.defs ?? _noDefs;
  return M(
    t: n.virtual ? '' : _titleJson(n, d),
    ck: n.checked,
    n: [for (final s in n.notes) _blockJson(s.block, d)],
    x: [for (final s in n.notes) n.children.where((c) => c.start < s.start).length],
    c: [for (final c in n.children) model(c, d)],
    v: n.virtual ? n.title : null,
  );
}

// 기대값을 만들 수 없는 입력 표시. 실제 결과와 절대 같지 않으므로 verify가 거부한다
const bad = '!unrepresentable';

/// 입력한 제목(여러 줄이면 '\n')의 기대 제목. 리스트·헤딩 어느 자리에서도 같은 뜻이어야 한다
String titleKey(String title, [Defs defs = _noDefs]) {
  final pre = synthDefs(defs);
  final t = title.replaceAll(RegExp(r'\r\n?'), '\n');
  final li = at(parse('$pre- ${escList(t)}', '').children, 0);
  final h = at(parse('$pre## ${escHeading(t)}', '').children, 0);
  if (li == null || li.kind != Kind.list || h == null || h.kind != Kind.heading) return bad;
  final a = model(li, defs);
  final b = model(h, defs);
  return a.t == b.t && a.ck == null && b.ck == null && a.n.isEmpty && b.n.isEmpty && a.c.isEmpty && b.c.isEmpty ? a.t : bad;
}

/// 메모 텍스트의 기대 블록. 헤딩·리스트·frontmatter가 있으면 노드가 되므로 이 연산으로는 표현 불가.
/// resolve: 메모를 바꾼 뒤 문서에서 참조가 해석될 정의, names: 참조로 읽히게 할 문서 정의 이름
List<String> noteKey(String note, [Defs resolve = _noDefs, Defs names = _noDefs]) {
  final text = note.replaceAll(RegExp(r'\r\n?'), '\n').replaceFirst(RegExp(r'\n+$'), '');
  if (jsTrim(text).isEmpty) return [];
  // 임시 정의는 메모 앞에: 뒤에 두면 닫히지 않은 펜스 등이 삼킨다
  final pre = synthDefs(names);
  final blocks = kids(mdast(pre + text)).where((b) => pos(b).start >= pre.length).toList();
  if (blocks.any((b) => const {'heading', 'list', 'yaml', 'toml'}.contains(b['type']))) return [bad];
  return [for (final b in blocks) _blockJson(b, resolve)];
}

/// setNote 뒤 문서 정의: 그 노드의 기존 메모 안 정의를 빼고, 새 메모의 정의를 메모 자리에 넣어 첫 정의 우선으로
Defs _defsAfterNote(MNode tree, MNode n, String note) {
  final list = tree.defList ?? const <Def>[];
  final own = parse(note.replaceAll(RegExp(r'\r\n?'), '\n'), '').defList ?? const <Def>[];
  final pos0 = n.notes.isNotEmpty ? n.notes[0].start : n.headSpan.end;
  final kept = list.where((d) => !n.notes.any((s) => s.start <= d.start && d.start < s.end)).toList();
  return firstWins([...kept.where((d) => d.start < pos0), ...own, ...kept.where((d) => d.start >= pos0)]);
}

M _at(M m, List<int> p) => p.fold(m, (n, i) => n.c[i]);

// ---------- 메모에 헤딩·리스트(새 노드가 되는 메모) ----------
// 헤딩·루트 노드의 메모는 파일 최상위 블록이다. 최상위 블록 열(헤딩·최상위 리스트 항목·메모)을 문서 순서로 펼친 뒤
// 이 노드의 메모 블록을 메모 텍스트 단독 파싱 결과로 바꿔 끼우고, parse와 같은 스택 규칙(루트 승격 포함)으로 다시 접는다
sealed class _Item {
  final int start;
  const _Item(this.start);
}

class _ItemH extends _Item {
  final int depth;
  final String t;
  final bool? ck;
  const _ItemH(this.depth, this.t, this.ck, super.start);
}

class _ItemLi extends _Item {
  final M m;
  const _ItemLi(this.m, super.start);
}

class _ItemN extends _Item {
  final String j;
  const _ItemN(this.j, super.start);
}

List<_Item> _flatItems(MNode n, Defs defs, [List<_Item>? acc]) {
  final out = acc ?? <_Item>[];
  if (!n.virtual) out.add(_ItemH(n.depth, _titleJson(n, defs), n.checked, n.headSpan.start));
  for (final s in n.notes) {
    out.add(_ItemN(_blockJson(s.block, defs), s.start));
  }
  for (final c in n.children) {
    if (c.kind == Kind.list) {
      out.add(_ItemLi(model(c, defs), c.start));
    } else {
      _flatItems(c, defs, out);
    }
  }
  // 재귀마다 같은 배열을 정렬해도 안정 정렬이라 결과는 마지막 정렬과 같다 → 한 번만 정렬한다
  final sorted = stableSorted(out, (a, b) => a.start - b.start);
  out
    ..clear()
    ..addAll(sorted);
  return out;
}

M _fold(List<_Item> items, String v) {
  final root = M(t: '', ck: null, n: [], x: [], c: [], v: v);
  final stack = <(M, int)>[(root, 0)];
  var first = 0; // 첫 헤딩 깊이
  var h1 = 0;
  var listFirst = false;
  for (final x in items) {
    final top = stack.last.$1;
    switch (x) {
      case _ItemH(:final depth, :final t, :final ck):
        while (stack.length > 1 && stack.last.$2 >= depth) {
          stack.removeLast();
        }
        final m = M(t: t, ck: ck, n: [], x: [], c: []);
        stack.last.$1.c.add(m);
        stack.add((m, depth));
        if (first == 0) first = depth;
        if (depth == 1) h1++;
      case _ItemLi(:final m):
        top.c.add(m);
        if (first == 0) listFirst = true;
      case _ItemN(:final j):
        top.n.add(j);
        top.x.add(top.c.length);
    }
  }
  return first == 1 && h1 == 1 && !listFirst ? _promote(root) : root;
}

/// 문서 순서의 코드·HTML 값(들여쓰기 너머 원문)
String _verbatimValues(MdNode root) {
  final out = <String>[];
  void walk(MdNode n) {
    if (n['type'] == 'code' || n['type'] == 'html') out.add('${n['type']}:${n['value']}');
    kids(n).forEach(walk);
  }

  walk(root);
  return jsonEncode(out);
}

/// 메모 텍스트에 헤딩·리스트가 있는 setNote의 기대 모델. 리스트 항목이면 그 노드만 바뀌므로 m을 고치고 null, 헤딩·루트면 전체 모델
M? _noteWithNodes(MNode tree, M m, List<int> path, String note, Defs after) {
  final n = nodeAt(tree, path);
  final raw = note.replaceAll(RegExp(r'\r\n?'), '\n').replaceFirst(RegExp(r'\n+$'), '');
  if (kids(mdast(raw)).any((b) => b['type'] == 'yaml' || b['type'] == 'toml')) {
    return M(t: bad, ck: m.ck, n: m.n, x: m.x, c: m.c, v: m.v);
  }
  final pre = synthDefs(after);
  final pos0 = n.notes.isNotEmpty ? n.notes[0].start : n.headSpan.end; // ops.setNote가 메모를 쓰는 자리
  if (n.kind == Kind.list) {
    // 항목 본문 열로 들여 쓴 메모 = 항목 안의 블록들. 단독 항목에 넣어 파싱한 결과를 기대값으로
    final body = shiftLines(raw, 0, 2, false, 0, verbatim(kids(mdast(raw))));
    final node = _at(m, path);
    // 들여 옮기면 탭이 놓인 열이 바뀌어 코드·HTML 값이 달라질 수 있다: 메모 단독 파싱 값과 다르면 표현 불가
    if (_verbatimValues(mdast(raw)) != _verbatimValues(mdast('- x\n\n$body'))) {
      node.t = bad;
      return null;
    }
    final t = parse('$pre- x\n\n$body', '');
    final item = t.children.length == 1 ? t.children[0] : null;
    if (item == null || item.kind != Kind.list || item.start < pre.length) {
      node.t = bad;
      return null;
    }
    final k0 = n.children.where((c) => c.start < pos0).length; // 메모 자리 앞의 기존 자식 수
    node.n = [for (final s in item.notes) _blockJson(s.block, after)];
    node.x = [for (final v in model(item, after).x) v + k0];
    node.c.insertAll(k0, [for (final c in item.children) model(c, after)]);
    return null;
  }
  final drop = {for (final s in n.notes) s.start};
  final rest = _flatItems(tree, tree.defs ?? _noDefs).where((x) => !(x is _ItemN && drop.contains(x.start))).toList();
  final memo = _flatItems(parse(pre + raw, ''), after).where((x) => x.start >= pre.length).toList();
  final k = rest.indexWhere((x) => x.start >= pos0);
  final items = k < 0 ? [...rest, ...memo] : [...rest.take(k), ...memo, ...rest.skip(k)];
  return _fold(items, tree.virtual ? tree.title : '');
}

// 자식 k 자리에 끼우기. 그 자리(앞 형제와 다음 형제 사이)의 부모 메모는 새 자식 앞에 남는다(ops.place와 같은 규칙)
void _insertAt(M m, int k, List<M> xs) {
  m.c.insertAll(k > m.c.length ? m.c.length : k, xs);
  m.x = [for (final v in m.x) v > k ? v + xs.length : v];
}

// 자식 i부터 cnt개 빼기. 사이에 끼었던 부모 메모는 그 자리(i)에 남는다
List<M> _removeAt(M m, int i, int cnt) {
  final s = i > m.c.length ? m.c.length : i;
  final e = s + cnt > m.c.length ? m.c.length : s + cnt;
  final out = m.c.sublist(s, e);
  m.c.removeRange(s, e);
  m.x = [for (final v in m.x) v > i ? (v - cnt > i ? v - cnt : i) : v];
  return out;
}

// 리터럴(HTML·링크 title)의 화면용 한 줄 값은 공백으로 펴진 값이다. 고치지 않은 것(펴진 값이 같음)은 원래 값으로 기대한다(ops.renameTitle이 원문을 되살린다)
String _keepLiterals(String key, MNode n, Defs defs) {
  if (key == bad) return key;
  String soft(String v) => v.replaceAll(_softBreak, ' ');
  final html = <String>[];
  final titles = <String>[];
  void collect(Object? x) {
    if (x is List) return x.forEach(collect);
    if (x is! Map) return;
    final value = x['value'];
    final title = x['title'];
    if (x['type'] == 'html' && value is String && value.contains('\n')) html.add(value);
    if ((x['type'] == 'link' || x['type'] == 'image') && title is String && title.contains('\n')) titles.add(title);
    collect(x['children']);
  }

  collect(_clean(n.inline, true, defs));
  if (html.isEmpty && titles.isEmpty) return key;
  String take(List<String> list, String v) {
    final k = list.indexWhere((w) => soft(w) == v);
    return k < 0 ? v : list.removeAt(k);
  }

  Object? fix(Object? x) {
    if (x is List) return x.map(fix).toList();
    if (x is! Map) return x;
    final o = <String, Object?>{...x.cast<String, Object?>()};
    final value = o['value'];
    final title = o['title'];
    if (o['type'] == 'html' && value is String) o['value'] = take(html, value);
    if ((o['type'] == 'link' || o['type'] == 'image') && title is String) o['title'] = take(titles, title);
    if (o['children'] != null) o['children'] = fix(o['children']);
    return o;
  }

  return jsonEncode(fix(jsonDecode(key)));
}

// 루트 승격: 가상 루트의 유일한 자식 H1은 루트로 올라간다
M _promote(M m) {
  final h = m.c[0];
  return M(t: h.t, ck: h.ck, n: [...m.n, ...h.n], x: [...m.x.map((_) => 0), ...h.x], c: h.c);
}

/// 연산 전 트리에 연산을 순수 트리 연산으로 적용한 기대 모델.
/// 루트 승격은 "이 연산 뒤 가상 루트의 유일한 자식이 H1"임을 여기서 판정할 때만 반영한다(강등은 연산으로 생기지 않는다)
M expectTree(MNode tree, Op o) {
  final defs = tree.defs ?? _noDefs;
  final m = model(tree);
  // 최상위 H1로 확실히 남는 모델 노드(옮긴 노드는 형식이 바뀔 수 있어 뺀다)
  final h1s = Set<M>.identity();
  if (tree.virtual) {
    for (final (i, c) in tree.children.indexed) {
      if (c.kind == Kind.heading && c.depth == 1) h1s.add(m.c[i]);
    }
  }
  final p = o.path;
  final node = _at(m, p);
  final parent = p.isNotEmpty ? _at(m, p.sublist(0, p.length - 1)) : null;
  final i = p.isNotEmpty ? p.last : -1;
  M fresh(String title) => M(t: titleKey(title, defs), ck: null, n: [], x: [], c: []);
  // 빈 가상 루트에 처음 넣는 헤딩은 H1이 된다(ops.decide: 부모 깊이 + 1)
  bool firstUnderEmptyRoot() => tree.virtual && p.isEmpty && m.c.isEmpty;
  void addChild(M x, bool heading) {
    if (heading && firstUnderEmptyRoot()) h1s.add(x);
    _insertAt(node, node.c.length, [x]);
  }

  switch (o) {
    case RenameOp(:final title):
      if (node.v == null) node.t = _keepLiterals(titleKey(title, defs), nodeAt(tree, p), defs);
    case SetNoteOp(:final note):
      // 참조로 읽힐 이름·해석 값 모두 메모를 바꾼 뒤의 정의로(지운 정의는 남기지 않는다)
      final after = _defsAfterNote(tree, nodeAt(tree, p), note);
      node.n = noteKey(note, after, after);
      // 새 메모는 첫 메모 자리(없으면 제목 바로 뒤 = 자식 앞)에 모인다(ops.setNote)
      final x0 = node.x.isEmpty ? 0 : node.x[0];
      node.x = [for (final _ in node.n) x0];
      // 헤딩·리스트가 있어 새 노드가 되는 메모: 단독 파싱 결과를 그 자리에 끼운 트리
      if (node.n.isNotEmpty && node.n[0] == bad) {
        final whole = _noteWithNodes(tree, m, p, note, after);
        if (whole != null) return whole;
      }
    case InsertChildOp(:final title):
      addChild(fresh(title), true);
    case InsertSiblingOp(:final title, :final after):
      if (parent == null) {
        addChild(fresh(title), true);
      } else {
        _insertAt(parent, i + (siblingAfter(after) ? 1 : 0), [fresh(title)]);
      }
    // 형제 범위(count): path부터 연속된 형제 묶음을 한 덩어리로(선택 범위만 잘라 옮긴다)
    case RemoveOp(:final count):
      if (parent != null) _removeAt(parent, i, count ?? 1);
    case MoveSiblingOp(:final dir, :final count):
      final k = count ?? 1;
      if (parent == null || i + dir < 0 || i + k - 1 + dir >= parent.c.length) break;
      final block = _removeAt(parent, i, k);
      block.forEach(h1s.remove);
      _insertAt(parent, i + dir, block);
    case IndentOp(:final count):
      if (parent == null || i == 0) break;
      final block = _removeAt(parent, i, count ?? 1);
      block.forEach(h1s.remove);
      _insertAt(parent.c[i - 1], parent.c[i - 1].c.length, block);
    case OutdentOp(:final count):
      if (p.length < 2) break;
      final block = _removeAt(parent!, i, count ?? 1);
      block.forEach(h1s.remove);
      _insertAt(_at(m, p.sublist(0, p.length - 2)), p[p.length - 2] + 1, block);
    case InsertParentOp(:final title, :final count):
      // 대상 자리에 새 노드, 대상들은 그 자식(ops.insertParent: 앞 형제 삽입 + 들여쓰기)
      if (parent == null) break;
      final k = count ?? 1;
      final np = fresh(title);
      final e = i + k > parent.c.length ? parent.c.length : i + k;
      np.c = parent.c.sublist(i, e);
      parent.c.replaceRange(i, e, [np]);
      np.c.forEach(h1s.remove);
      // 부모 메모 자리: 대상 앞 메모는 새 부모 앞, 대상 뒤 메모는 새 부모 뒤(대상 사이 메모는 ops가 거부)
      parent.x = [for (final v in parent.x) v <= i ? v : (v >= i + k ? v - k + 1 : i + 1)];
      // 가상 루트 아래 H1 자리에 들어간 새 부모는 H1(남은 유일한 자식이면 루트로 승격)
      final n0 = nodeAt(tree, p);
      if (tree.virtual && p.length == 1 && n0.kind == Kind.heading && n0.depth == 1) h1s.add(np);
    case PasteOp(:final clip):
      switch (readClip(clip, defs)) {
        case ClipReject():
          break;
        case ClipLine(:final title):
          addChild(fresh(title), true);
        case ClipNodes(:final nodes):
          final ms = [for (final x in nodes) model(x, defs)];
          if (ms.length == 1) {
            addChild(ms[0], nodes[0].kind != Kind.list);
          } else {
            _insertAt(node, node.c.length, ms);
          }
      }
  }
  return m.v != null && m.c.length == 1 && h1s.contains(m.c[0]) ? _promote(m) : m;
}
