// LF 텍스트 → 마인드맵 트리. 노드마다 원본 offset 구간을 보관한다(markmap to-tree.ts 방식 + 위치 유지).
// mdast(본문 첫 U+FEFF 위치 보정 포함)는 ../mdast/mdast.dart가 만든다.
import '../mdast/mdast.dart';
import 'js.dart';
import 'tree.dart';

export '../mdast/mdast.dart' show mdast;

// ---------- mdast Map 접근 ----------
String? typeOf(Object? n) => n is Map ? n['type'] as String? : null;

List<MdNode> kids(Object? n) => n is Map && n['children'] is List ? (n['children'] as List).cast<MdNode>() : const [];

int _off(MdNode n, String which) => ((n['position'] as Map)[which] as Map)['offset'] as int;

Span pos(MdNode n) => Range(_off(n, 'start'), _off(n, 'end'));

/// off가 있는 줄의 시작. 문서 첫 U+FEFF는 줄 앞 글자로 치지 않는다
int lineStart(String text, int off) {
  // JS lastIndexOf는 음수 fromIndex를 0으로 본다
  final from = off - 1 < 0 ? 0 : (off - 1 > text.length ? text.length : off - 1);
  final p = text.lastIndexOf('\n', from) + 1;
  return p == 0 && off > 0 && cu(text, 0) == 0xFEFF ? 1 : p;
}

/// off의 열(탭은 다음 4열 정지점)
int colAt(String text, int off) {
  var c = 0;
  for (var i = lineStart(text, off); i < off; i++) {
    c = cu(text, i) == 0x09 ? c + 4 - (c % 4) : c + 1;
  }
  return c;
}

Note _note(String text, MdNode n) {
  final s = pos(n);
  final ls = lineStart(text, s.start);
  // 블록 앞이 공백뿐일 때만 줄 시작부터 잡는다(`- - x`처럼 같은 줄에 다른 기호가 있으면 그대로)
  return Note(blankLine(sl(text, ls, s.start)) ? ls : s.start, s.end, n);
}

bool _hasPos(MdNode n) => n['position'] != null;
bool _sp(String text, int i) => i >= 0 && i < text.length && (cu(text, i) == 0x20 || cu(text, i) == 0x09);

/// 위치 없는 인라인: 문자 참조가 낀 www·이메일 자동 링크는 위치 없는 노드가 된다.
/// 처음·끝 인라인에 위치가 없으면 제목 구간을 블록 본문 범위에서 잡는다(ATX 기호·닫는 #, setext 밑줄, task 체크박스 제외)
Span _contentSpan(String text, MdNode block, bool checked) {
  final r = pos(block);
  var s = r.start, e = r.end;
  if (block['type'] == 'heading') {
    if (s < text.length && text[s] == '#') {
      while (s < text.length && text[s] == '#') {
        s++;
      }
      while (_sp(text, s)) {
        s++;
      }
      while (e > s && _sp(text, e - 1)) {
        e--;
      }
      var c = e;
      while (c > s && text[c - 1] == '#') {
        c--;
      }
      if (c < e && (c == s || _sp(text, c - 1))) {
        e = c;
        while (e > s && _sp(text, e - 1)) {
          e--;
        }
      }
    } else {
      e = text.lastIndexOf('\n', e - 1); // setext: 밑줄 줄 앞까지
    }
  } else if (checked) {
    final m = RegExp(r'^\[[ xX]\][ \t]*').firstMatch(sl(text, s, e));
    if (m != null) s += m.end;
  }
  return Range(s, e);
}

void _setTitle(String text, MNode n, List<MdNode> children, [MdNode? block]) {
  n.inline = children;
  // 문단 위치가 아니라 인라인 범위: task 체크박스 뒤가 텍스트가 아니면 문단 시작이 `[ ]`를 포함한다
  n.titleSpan = children.isEmpty
      ? null
      : _hasPos(children.first) && _hasPos(children.last)
          ? Range(pos(children.first).start, pos(children.last).end)
          : block != null
              ? _contentSpan(text, block, n.checked != null)
              : null;
  _applyTitle(text, n);
}

void _applyTitle(String text, MNode n) {
  final span = n.titleSpan;
  if (span == null) {
    n.title = '';
    n.titleLits = [];
    return;
  }
  final (title, lits) = _titleText(text, span, n.inline);
  n.title = title;
  n.titleLits = lits;
}

/// 제목 줄바꿈으로 읽는 인라인 HTML(헤딩 형식). 리스트 항목 안의 것도 같은 뜻으로 읽는다
final brTag = RegExp(r'^<br\s*\/?>$', caseSensitive: false);

bool _isBr(MdNode c) => c['type'] == 'break' || (c['type'] == 'html' && brTag.hasMatch(c['value'] as String));

/// 제목 편집 원문(여러 줄 제목): hard break·`<br>`은 '\n', 그 밖 줄바꿈(lazy continuation)은 공백 하나.
/// 각 줄 앞뒤 공백·탭을 다듬고 맨 앞·끝 빈 줄만 없앤다. 리터럴(인라인 코드·HTML·여러 줄 링크)의 줄바꿈은
/// 화면용으로 공백으로 펴고(인라인 코드는 줄바꿈만), 원문을 titleLits에 남긴다
(String, List<TitleLit>) _titleText(String text, Span span, List<MdNode> inline) {
  final sps = <(int, int, String)>[]; // start, end, kind: 'br' | 'code' | 'lit'
  bool hasBreak(List<MdNode> xs) => xs.any((c) => _isBr(c) || (c.containsKey('children') && hasBreak(kids(c))));
  void walk(List<MdNode> xs) {
    for (final c in xs) {
      if (!_hasPos(c)) continue; // 위치 없는 자동 링크: 평문 그대로(구간 계산에서 빠진다)
      final p = pos(c);
      if (_isBr(c)) {
        var e = p.end;
        while (e < span.end && (cu(text, e) == 0x20 || cu(text, e) == 0x09)) {
          e++;
        }
        sps.add((p.start, e, 'br'));
      } else if (c['type'] == 'inlineCode') {
        sps.add((p.start, p.end, 'code'));
      } else if (c['type'] == 'html') {
        sps.add((p.start, p.end, 'lit'));
      } else if ((c['type'] == 'link' || c['type'] == 'image') &&
          sl(text, p.start, p.end).contains('\n') &&
          !(c.containsKey('children') && hasBreak(kids(c)))) {
        sps.add((p.start, p.end, 'lit'));
      } else if (c.containsKey('children')) {
        walk(kids(c));
      }
    }
  }

  walk(inline);
  final sorted = stableSorted(sps, (a, b) => a.$1 - b.$1);
  String soft(String s) => s.replaceAll(RegExp(r'[ \t]*\n[ \t]*'), ' ');
  final lits = <TitleLit>[];
  final out = StringBuffer();
  var cur = span.start;
  for (final (start, end, kind) in sorted) {
    out.write(soft(sl(text, cur, start)));
    final raw = sl(text, start, end);
    if (kind == 'br') {
      out.write('\n');
    } else {
      final display = kind == 'code' ? raw.replaceAll(RegExp(r'\n[ \t]*'), ' ') : soft(raw);
      if (display != raw) lits.add(TitleLit(display, raw));
      out.write(display);
    }
    cur = end;
  }
  out.write(soft(sl(text, cur, span.end)));
  final lines = out.toString().split('\n').map((l) => l.replaceAll(RegExp(r'^[ \t]+|[ \t]+$'), '')).toList();
  while (lines.isNotEmpty && lines.first.isEmpty) {
    lines.removeAt(0);
  }
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  return (lines.join('\n'), lits);
}

// 문서 전체의 정의(문서 순서). 키: 'd:'+링크 이름, 'f:'+각주 이름
List<Def> _collectDefs(MdNode tree) {
  final out = <Def>[];
  void walk(MdNode n) {
    final t = n['type'];
    final key = t == 'definition' ? 'd:${n['identifier']}' : t == 'footnoteDefinition' ? 'f:${n['identifier']}' : '';
    if (key.isNotEmpty) out.add(Def(key, n, _off(n, 'start')));
    kids(n).forEach(walk);
  }

  walk(tree);
  return out;
}

/// CommonMark: 같은 이름이면 첫 정의가 이긴다
Map<String, MdNode> firstWins(List<Def> list) {
  final m = <String, MdNode>{};
  for (final d in list) {
    m.putIfAbsent(d.key, () => d.node);
  }
  return m;
}

/// 텍스트 조각의 참조가 문서에서처럼 참조로 읽히도록 앞에 붙이는 같은 이름의 임시 정의(해석 값은 쓰지 않는다).
/// 끝의 구분선 `***`이 경계를 끊는다. 접두사 안의 블록은 모델에서 뺀다
String synthDefs(Map<String, MdNode> defs) => defs.isEmpty
    ? ''
    : '${defs.keys.map((k) => k.startsWith('d:') ? '[${k.substring(2)}]: x' : '[^${k.substring(2)}]: x').join('\n\n')}\n\n***\n\n';

/// text는 LF만 있어야 한다(CRLF·BOM은 text.dart가 경계에서 처리). rootName은 가상 루트 제목(파일 이름)
MNode parse(String text, String rootName) {
  final tree = mdast(text);
  final root = MNode(Kind.root, null)
    ..virtual = true
    ..title = rootName;
  final stack = <MNode>[root];
  MNode top() => stack.last;

  for (final block in kids(tree)) {
    final t = block['type'];
    if (t == 'yaml' || t == 'toml') continue; // frontmatter는 건드리지 않음
    if (t == 'heading') {
      while (stack.length > 1 && top().depth >= (block['depth'] as int)) {
        stack.removeLast();
      }
      final n = _headingNode(text, block, top());
      top().children.add(n);
      stack.add(n);
    } else if (t == 'list') {
      _addList(text, block, top());
    } else {
      top().notes.add(_note(text, block));
    }
  }
  _computeEnds(root);
  final out = _promoteSingleH1(text, tree, root);
  out.defList = _collectDefs(tree);
  out.defs = firstWins(out.defList!);
  return out;
}

/// 헤딩 제목 앞 체크 상태. 앱이 쓰는 형식은 `\[x\] `(참조 링크로 읽히지 않게 둘 다 이스케이프),
/// 손으로 쓴 `[x] `도 체크로 읽는다. 앞 대괄호만 이스케이프한 `\[x] `는 글자 그대로
final headTask = RegExp(r'^(?:\\\[([ xX])\\\]|\[([ xX])\])(?:[ \t]+|$)');
final _boxText = RegExp(r'^\[[ xX]\](?:[ \t]+|$)');

MNode _headingNode(String text, MdNode h, MNode parent) {
  final n = MNode(Kind.heading, parent);
  n.depth = h['depth'] as int;
  n.headSpan = pos(h);
  n.start = n.headSpan.start;
  _setTitle(text, n, kids(h), h);
  // 체크 접두사는 줄바꿈 정규화 전 원문으로 본다(`[x] <br>A`의 구분 공백이 정규화로 사라지기 전에)
  final ts = n.titleSpan;
  final m = ts != null ? headTask.firstMatch(sl(text, ts.start, ts.end)) : null;
  final first = at(n.inline, 0);
  final vm = typeOf(first) == 'text' ? _boxText.firstMatch(first!['value'] as String) : null;
  // `[x]`가 참조 링크로 해석된 경우는 체크 상태가 아니다(첫 인라인이 text가 아님)
  if (m != null && vm != null && ts != null) {
    n.checked = (m[1] ?? m[2]) != ' ';
    final rest = (first!['value'] as String).substring(vm[0]!.length);
    n.inline = rest.isNotEmpty ? [{...first, 'value': rest}, ...n.inline.skip(1)] : n.inline.skip(1).toList();
    final s = ts.start + m[0]!.length;
    n.titleSpan = s < ts.end ? Range(s, ts.end) : null;
    _applyTitle(text, n);
  }
  return n;
}

void _addList(String text, MdNode list, MNode parent) {
  final loose = list['spread'] == true || kids(list).any((i) => i['spread'] == true);
  for (final item in kids(list)) {
    parent.children.add(_itemNode(text, item, list, parent, loose));
  }
}

final _markerRe = RegExp(r'[-*+]|\d{1,9}[.)]');

MNode _itemNode(String text, MdNode item, MdNode list, MNode parent, bool loose) {
  final n = MNode(Kind.list, parent);
  final s = pos(item).start;
  final ls = lineStart(text, s);
  // `- - a`처럼 조상 기호와 한 줄을 쓰면 노드는 자기 기호부터
  n.shared = !blankLine(sl(text, ls, s));
  n.start = n.shared ? s : ls;
  n.markerStart = s;
  n.indent = colAt(text, s);
  n.marker = _markerRe.matchAsPrefix(text, s)![0]!;
  final afterMarker = s + n.marker.length;
  var cs = afterMarker;
  while (cu(text, cs) == 0x20 || cu(text, cs) == 0x09) {
    cs++;
  }
  final lineEndHere = cu(text, cs) == 0x0A || cs >= text.length;
  final markerEndCol = n.indent + n.marker.length;
  n.pad = lineEndHere ? 1 : colAt(text, cs) - markerEndCol;
  n.contentStart = lineEndHere ? afterMarker : cs;
  // 기호 뒤 공백이 5열 이상이면 본문은 1열 뒤(들여쓴 코드) — CommonMark 규칙
  if (n.pad > 4) {
    n.pad = 1;
    n.contentStart = afterMarker + 1;
  }
  n.contentCol = markerEndCol + n.pad;
  n.ordered = list['ordered'] == true;
  n.loose = loose;
  n.listId = pos(list).start;
  n.checked = item['checked'] as bool?;
  final children = kids(item);
  final first = at(children, 0);
  final hasLabel = typeOf(first) == 'paragraph' || typeOf(first) == 'heading';
  if (hasLabel) _setTitle(text, n, kids(first), first);
  n.headSpan = Range(n.start, hasLabel ? pos(first!).end : n.contentStart);
  for (final b in hasLabel ? children.skip(1) : children) {
    if (b['type'] == 'list') {
      _addList(text, b, n);
    } else {
      n.notes.add(_note(text, b));
    }
  }
  return n;
}

int _computeEnds(MNode n) {
  var end = n.headSpan.end;
  for (final s in n.notes) {
    if (s.end > end) end = s.end;
  }
  for (final c in n.children) {
    final e = _computeEnds(c);
    if (e > end) end = e;
  }
  n.end = end;
  return end;
}

// 루트 규칙: 첫 헤딩이 H1이고, 최상위 H1이 그것 하나뿐이고, 그 앞에 최상위 리스트가 없을 때만 루트로 승격
MNode _promoteSingleH1(String text, MdNode tree, MNode root) {
  final top = kids(tree);
  final firstHeading = top.indexWhere((b) => b['type'] == 'heading');
  final h1count = top.where((b) => b['type'] == 'heading' && b['depth'] == 1).length;
  if (firstHeading < 0 || h1count != 1) return _finishVirtual(text, tree, root);
  if (top[firstHeading]['depth'] != 1) return _finishVirtual(text, tree, root);
  if (top.take(firstHeading).any((b) => b['type'] == 'list')) return _finishVirtual(text, tree, root);
  final h1 = root.children[0];
  h1.parent = null;
  h1.kind = Kind.root;
  h1.notes = [...root.notes, ...h1.notes]; // 헤딩 앞 내용 = 루트 메모
  return h1;
}

MNode _finishVirtual(String text, MdNode tree, MNode root) {
  final fm = kids(tree).where((b) => b['type'] == 'yaml' || b['type'] == 'toml').firstOrNull;
  final at = fm != null ? pos(fm).end : (text.startsWith('﻿') ? 1 : 0);
  root.headSpan = Range(at, at);
  root.start = at;
  if (root.end < at) root.end = at;
  if (root.notes.isEmpty && root.children.isEmpty) root.end = at;
  return root;
}
