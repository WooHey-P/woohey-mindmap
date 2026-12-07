// 트리 연산 → 원본 텍스트 패치. 모든 연산은 (LF 원본, 그 원본의 트리, 경로) → OpResult이고,
// 편집은 허용 구간(allowed) 안에만 있다. 표현할 수 없거나 예외가 나면 거부(원문 불변)를 돌려준다.
import 'dart:convert';

import 'errors.dart';
import 'js.dart';
import 'parse.dart';
import 'text.dart';
import 'tree.dart';

/// { kind: 'heading'; depth } | { kind: 'list'; indent; marker; pad }
class Target {
  final Kind kind; // heading | list
  final int depth;
  final int indent;
  final String marker;
  final int pad;
  const Target.heading(this.depth) : kind = Kind.heading, indent = 0, marker = '', pad = 0;
  const Target.list(this.indent, this.marker, this.pad) : kind = Kind.list, depth = 0;
}

const _eol = '\n';

// ---------- 공통 ----------
String applyEdits(String text, List<TextEdit> edits) {
  // 뒤에서부터 적용. 같은 위치면 지우는 편집을 먼저(그래야 삽입 문자열이 지워지지 않음)
  final sorted = stableSorted(edits, (a, b) {
    final d = b.start - a.start;
    return d != 0 ? d : (b.end - b.start) - (a.end - a.start);
  });
  for (var i = 1; i < sorted.length; i++) {
    if (sorted[i].end > sorted[i - 1].start) throw CoreError('overlapping edits');
  }
  for (final e in sorted) {
    text = sl(text, 0, e.start) + e.text + sl(text, e.end);
  }
  return text;
}

final _blankGap = RegExp(r'\n[ \t]*\n');
bool _hasBlank(String gap) => _blankGap.hasMatch(gap);

// 앞 공백을 열 기준 공백으로 다시 쓴다(탭은 놓인 열에 따라 폭이 바뀌므로 옮기는 줄에 남기면 깊이가 달라진다).
// raw(코드·HTML 블록 안의 줄)면 컨테이너 들여쓰기(oldCol열까지)만 다시 쓰고 그 뒤 탭은 본문이라 원문 그대로
String _shiftLine(String l, int oldCol, int delta, bool raw) {
  var c = 0;
  var i = 0;
  while (i < l.length && (!raw || c < oldCol) && (cu(l, i) == 0x20 || cu(l, i) == 0x09)) {
    c = cu(l, i) == 0x09 ? c + 4 - (c % 4) : c + 1;
    i++;
  }
  final extra = c - oldCol > 0 ? c - oldCol : 0; // 컨테이너 너머 열(경계를 넘는 탭의 나머지 포함)
  final lead = c - extra + delta;
  return ' ' * ((lead > 0 ? lead : 0) + extra) + l.substring(i);
}

/// 줄마다 본문 열 oldCol → newCol. 빈 줄은 그대로.
/// base = chunk의 원문 시작 offset, keep = 원문 좌표의 코드·HTML 블록 구간(verbatim 결과)
String shiftLines(String chunk, int oldCol, int newCol, bool skipFirst, [int base = 0, List<Range> keep = const []]) {
  if (oldCol == newCol) return chunk;
  var off = base;
  final lines = chunk.split('\n');
  final out = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    final p = off;
    off += l.length + 1;
    if ((skipFirst && i == 0) || blankLine(l)) {
      out.add(l);
      continue;
    }
    // 코드·HTML 블록에 걸친 줄은 컨테이너 열까지만 옮기고 그 너머는 원문 그대로. 블록 첫 줄도 포함한다
    out.add(_shiftLine(l, oldCol, newCol - oldCol, keep.any((r) => p + l.length >= r.start && p <= r.end)));
  }
  return out.join('\n');
}

/// 블록들 안의 코드·HTML 블록 구간(그 안 줄은 들여쓰기 너머가 본문)
List<Range> verbatim(List<MdNode> blocks) {
  final out = <Range>[];
  void walk(MdNode b) {
    if (b['type'] == 'code' || b['type'] == 'html') {
      out.add(pos(b));
    } else {
      kids(b).forEach(walk);
    }
  }

  blocks.forEach(walk);
  return out;
}

/// 노드 하위 트리 전체 메모의 블록
List<MdNode> subtreeBlocks(MNode n) => [...n.notes.map((s) => s.block), ...n.children.expand(subtreeBlocks)];

final _edgeWs = RegExp(r'^[ \t]+|[ \t]+$');

/// 제목 편집 원문의 줄: 줄마다 앞뒤 공백·탭을 다듬고 맨 앞·끝 빈 줄(공백뿐 줄 포함)만 없앤다. 안쪽 빈 줄은 연속 줄바꿈으로 보존
List<String> titleText(String t) {
  final ls = t.split('\n').map((l) => l.replaceAll(_edgeWs, '')).toList();
  while (ls.isNotEmpty && ls.first.isEmpty) {
    ls.removeAt(0);
  }
  while (ls.isNotEmpty && ls.last.isEmpty) {
    ls.removeLast();
  }
  return ls;
}

final _oddBackslash = RegExp(r'(^|[^\\])(\\\\)*\\$');

/// 쓰기용 제목 줄(여러 줄 제목): titleText에 더해, 마지막이 아닌 줄이 홀수 개 `\`로 끝나면
/// 하나 더 붙여 글자로 남긴다(뒤에 붙는 줄바꿈 표기와 섞이지 않게)
List<String> titleLines(String t) {
  final ls = titleText(t);
  return [for (final (i, l) in ls.indexed) i < ls.length - 1 && _oddBackslash.hasMatch(l) ? '$l\\' : l];
}

final _numStart = RegExp(r'^(\d{1,9})([.)])(\s|$)');
final _blockStart = RegExp(r'^(#{1,6}(\s|$)|[-+*](\s|$)|>|`{3,}|~{3,}|=+\s*$|([-*_])(\s*\4){2,}\s*$)');

// 줄 앞머리가 블록 문법(헤딩·리스트·인용·펜스·구분선·setext 밑줄)으로 읽히지 않게
String _escLineStart(String t) {
  final num = _numStart.firstMatch(t);
  if (num != null) return '${num[1]}\\${t.substring(num[1]!.length)}';
  if (_blockStart.hasMatch(t)) return '\\$t';
  return t;
}

final _literalBoxRe = RegExp(r'^(?:\\\[([ xX])\\\]|\[([ xX])\])(?=[ \t]|$)');

// 체크 형식 앞머리(`[x] `·`\[x\] `)를 글자 형식 `\[x] `로. 헤딩에서 체크 상태로 읽히지 않는다
String _literalBox(String t) => t.replaceFirstMapped(_literalBoxRe, (m) => '\\[${m[1] ?? m[2]}]');

/// 리스트 항목 제목. 줄마다 앞머리를 이스케이프하고, 제목 줄바꿈은 줄 끝 `\` + 본문 열(col) 들여쓰기 줄로 쓴다.
/// literal: 첫 줄 앞머리 `[x] `를 글자로 만들지(입력 제목·글자인 원문). 원문 첫 인라인이 참조 링크면 false로 그대로 둔다
String escList(String t, [bool literal = true, bool entity = true, int col = 2]) {
  final ls = titleLines(t);
  final first = ls.isEmpty ? '' : ls.first;
  return [_escListFirst(first, literal, entity), ...ls.skip(1).map(_escLineStart)].join('\\\n${' ' * col}');
}

final _boxStart = RegExp(r'^\[[ xX]\]([ \t]|$)');

String _escListFirst(String t, bool literal, bool entity) {
  final e = _escLineStart(t);
  if (e != t) return e;
  final box = _boxStart.firstMatch(t);
  if (box != null && literal) return '\\$t';
  // 참조 링크 `[x]`로 시작하는 원문: 체크박스로 읽히지 않게 바로 뒤 공백만 문자 참조로(참조·공백은 그대로).
  // entity=false: 앞에 진짜 체크박스가 붙는 경우라 충돌하지 않으므로 그대로
  if (box != null && box[1]!.isNotEmpty && entity) return '${sl(t, 0, 3)}&#${box[1]!.codeUnitAt(0)};${sl(t, 4)}';
  return t;
}

final _closingHashes = RegExp(r'(^|\s)(#+)$');

// 헤딩 제목. 제목 줄바꿈은 `<br>`. ATX 닫는 #이 제목을 잘라먹지 않게. 앞머리 체크 모양은 글자 형식으로(체크 상태로 읽히지 않게)
String escHeading(String t, [bool literal = true]) {
  final h = titleLines(t).join('<br>').replaceFirstMapped(_closingHashes, (m) => '${m[1]}\\${m[2]}');
  return literal ? _literalBox(h) : h;
}

String _box(bool? c) => c == null ? '' : (c ? '[x] ' : '[ ] ');
// 헤딩 형식: 대괄호를 둘 다 이스케이프해 참조 링크 `[x]`로 읽히지 않게
String _headBox(bool? c) => c == null ? '' : (c ? r'\[x\] ' : r'\[ \] ');

/// 표현할 수 없는 연산. guard가 이 사유 그대로 거부 결과로 바꾼다
class Reject implements Exception {
  final String message;
  Reject(this.message);
  @override
  String toString() => 'Error: $message';
}

/// 연산 입력 텍스트: 줄바꿈은 LF로, 저장할 수 없는 고립 surrogate는 거부
String input(String s) {
  if (!wellFormed(s)) throw Reject('ill-formed text');
  return s.replaceAll(RegExp(r'\r\n?'), '\n');
}

// 본문 첫 U+FEFF는 내용이 아니라 표식이다(파서가 지움). 어떤 편집 범위에도 넣지 않는다
int bodyStart(String text) => text.startsWith('﻿') ? 1 : 0;

// 앞 블록과 사이의 공백을 지울 때 앞 줄의 줄 끝 공백은 남긴다(그 줄은 다른 노드의 바이트)
int _prevLineEnd(String text, int off) {
  var p = off;
  final lo = bodyStart(text);
  while (p > lo && isWs(cu(text, p - 1))) {
    p--;
  }
  final nl = text.indexOf('\n', p);
  return nl >= 0 && nl < off ? nl : p;
}

// off 뒤가 줄 끝까지 공백·탭뿐이면 그 줄 끝(빈 항목 `10. \t`의 end는 기호 바로 뒤라 끝 공백을 포함하지 않는다)
int _lineTail(String text, int off) {
  var e = off;
  while (cu(text, e) == 0x20 || cu(text, e) == 0x09) {
    e++;
  }
  return e >= text.length || cu(text, e) == 0x0A ? e : off;
}

int _nextNonWs(String text, int off) {
  while (off < text.length && isWs(cu(text, off))) {
    off++;
  }
  return off;
}

int _contentOf(Target t) => t.kind == Kind.heading ? 0 : t.indent + t.marker.length + t.pad;

class _Seg {
  final int start;
  final int end;
  final MNode? child;
  final List<Range> keep;
  _Seg(this.start, this.end, {this.child, this.keep = const []});
}

// ---------- 렌더: 노드 하위 트리를 목표 형식으로 ----------
String render(String text, MNode n, Target t, [bool force = false]) {
  if (n.kind == Kind.list && t.kind == Kind.list) {
    final same = t.indent == n.indent && t.marker == n.marker && t.pad == n.pad;
    if (!force && same) return sl(text, n.start, n.end);
    // 리스트 → 리스트: 첫 줄 기호만 갈고 나머지 줄은 본문 열 차이만큼 이동(하위는 리스트뿐이라 안전)
    final rest = sl(text, n.contentStart, n.end);
    final lead = rest.startsWith('\n') || rest == '' ? '' : ' ' * t.pad;
    final head = same ? sl(text, n.start, n.contentStart) : ' ' * t.indent + t.marker + lead;
    return head + shiftLines(rest, n.contentCol, _contentOf(t), true, n.contentStart, verbatim(subtreeBlocks(n)));
  }
  if (!force && n.kind == Kind.heading && t.kind == Kind.heading && t.depth == n.depth) return sl(text, n.start, n.end);

  // 일반 경로: 제목 줄을 새로 만들고, 메모·하위를 원본 조각에서 재조립
  final newCol = _contentOf(t);
  final firstIsText = typeOf(at(n.inline, 0)) == 'text';
  String head;
  if (t.kind == Kind.heading) {
    if (n.kind == Kind.heading && t.depth == n.depth) {
      head = sl(text, n.headSpan.start, n.headSpan.end);
    } else {
      if (n.checked != null && n.title.isEmpty) throw Reject('empty checked title cannot change form');
      final title = jsTrimEnd(_headBox(n.checked) + escHeading(n.title, firstIsText));
      head = '#' * t.depth + (title.isNotEmpty ? ' $title' : '');
    }
  } else {
    // list 대상(원본은 heading): 체크 상태는 체크박스로 되돌린다
    // 빈 제목 `- [x]`는 GFM task가 아니다
    if (n.checked != null && n.title.isEmpty) throw Reject('empty checked title cannot change form');
    final title = jsTrimEnd(_box(n.checked) + escList(n.title, firstIsText, n.checked == null, _contentOf(t)));
    head = ' ' * t.indent + t.marker + (title.isNotEmpty ? ' ' * t.pad + title : '');
  }
  final segs = stableSorted([
    for (final s in n.notes) _Seg(s.start, s.end, keep: verbatim([s.block])),
    for (final c in n.children) _Seg(c.start, c.end, child: c),
  ], (a, b) => a.start - b.start);
  final out = StringBuffer(head);
  var prevEnd = n.headSpan.end;
  for (final (i, s) in segs.indexed) {
    var gap = sl(text, prevEnd, s.start);
    // 리스트 제목 바로 밑 문단은 제목에 이어붙는다(lazy continuation) → 빈 줄 강제.
    // 순서 리스트도 1이 아니면 문단을 끊지 못한다.
    if (i == 0 && t.kind == Kind.list && !_hasBlank(gap) && (s.child == null || s.child!.ordered)) gap = _eol + _eol;
    // `- ```code`처럼 기호 줄에서 시작한 블록은 새 제목 줄 다음 줄로
    if (i == 0 && !gap.contains('\n')) gap = _eol + _eol;
    out.write(gap);
    final child = s.child;
    if (child == null) {
      out.write(shiftLines(sl(text, s.start, s.end), n.contentCol, newCol, false, s.start, s.keep));
    } else {
      out.write(render(text, child, _childTarget(n, t, child, newCol - n.contentCol, newCol), force));
    }
    prevEnd = s.end;
  }
  return out.toString();
}

Target _childTarget(MNode n, Target t, MNode c, int delta, int newCol) {
  if (c.kind == Kind.list) return Target.list(c.indent + delta > 0 ? c.indent + delta : 0, c.marker, c.pad);
  if (t.kind == Kind.heading) {
    final d = t.depth + (c.depth - n.depth);
    return d <= 6 ? Target.heading(d) : const Target.list(0, '-', 1);
  }
  return Target.list(newCol, '-', 1);
}

Target ownTarget(MNode n) => n.kind == Kind.list ? Target.list(n.indent, n.marker, n.pad) : Target.heading(n.depth);

// ---------- 위치에 맞는 형식 결정 ----------
/// sibOf가 만드는 형제 정보(아직 파일에 없는 형제)
class SibData implements Sib {
  @override
  final Kind kind;
  @override
  final int depth;
  @override
  final int indent;
  @override
  final String marker;
  @override
  final int pad;
  @override
  final bool ordered;
  const SibData(this.kind, this.depth, this.indent, this.marker, this.pad, this.ordered);
}

int _headingDepthFor(MNode parent, List<Sib> sibs, int index) {
  final near = [at(sibs, index), at(sibs, index - 1), ...sibs].where((s) => s != null && s.kind == Kind.heading).firstOrNull;
  return near != null ? near.depth : parent.depth + 1;
}

final _orderedMarker = RegExp(r'^(\d+)([.)])$');

String _nextOrderedMarker(Sib prev) {
  final m = _orderedMarker.firstMatch(prev.marker)!;
  final next = '${int.parse(m[1]!) + 1}';
  // CommonMark 번호는 9자리까지. 넘으면 같은 번호를 다시 쓴다(첫 항목 뒤 번호는 뜻이 없다)
  return (next.length <= 9 ? next : m[1]!) + m[2]!;
}

Target _listTarget(MNode parent, List<Sib> sibs, int index, Sib? own) {
  final prev = at(sibs, index - 1)?.kind == Kind.list ? sibs[index - 1] : null;
  final next = at(sibs, index)?.kind == Kind.list ? sibs[index] : null;
  final nb = prev ?? next;
  if (nb != null) {
    final marker = nb.ordered ? (prev != null ? _nextOrderedMarker(prev) : nb.marker) : nb.marker;
    return Target.list(nb.indent, marker, nb.pad);
  }
  final indent = parent.kind == Kind.list ? parent.contentCol : 0;
  // 새 리스트 시작: 순서 리스트는 1부터(문단 끊기 규칙), 불릿은 자기 기호, heading 출신은 '-'
  var marker = '-';
  if (own?.kind == Kind.list) marker = own!.ordered ? '1${sl(own.marker, -1)}' : own.marker;
  return Target.list(indent, marker, own?.kind == Kind.list ? own!.pad : 1);
}

/// prefer: Kind.heading | Kind.list
Target decide(MNode parent, List<Sib> sibs, int index, Kind prefer, Sib? own) {
  if (parent.kind == Kind.list) return _listTarget(parent, sibs, index, own);
  final listOk = sibs.take(index).every((s) => s.kind == Kind.list);
  final depth = _headingDepthFor(parent, sibs, index);
  final headOk = sibs.skip(index).every((s) => s.kind == Kind.heading) && depth <= 6;
  final kind = prefer == Kind.heading ? (headOk ? Kind.heading : Kind.list) : (listOk ? Kind.list : Kind.heading);
  if (kind == Kind.heading) return Target.heading(depth);
  if (!listOk) throw CoreError('no valid form at this position');
  return _listTarget(parent, sibs, index, own);
}

// ---------- 삽입 위치 ----------
TextEdit place(String text, MNode parent, int index, String chunk, Target t, [List<MNode> exclude = const []]) {
  final sibs = parent.children.where((c) => !exclude.contains(c)).toList();
  final prev = at(sibs, index - 1);
  final next = at(sibs, index);
  TextEdit ins(int p, String s) => TextEdit(p, p, s);
  if (next != null && next.shared) throw Reject('node shares a line with its parent');
  // 삽입 자리(앞 형제와 다음 형제 사이)에 부모 메모가 있으면 새 노드는 그 메모 뒤로(메모와 자식의 순서 규칙, expect.insertAt과 같다)
  final gapNote = prev != null && parent.notes.any((s) => s.start >= prev.end && (next == null || s.start < next.start));
  if (t.kind == Kind.list) {
    if (prev?.kind == Kind.list && !gapNote) return ins(_lineTail(text, prev!.end), _eol + (prev.loose ? _eol : '') + chunk);
    if (next?.kind == Kind.list) return ins(next!.start, chunk + _eol + (next.loose ? _eol : ''));
  }
  if (next != null) return ins(next.start, chunk + _eol + _eol);
  final p = parent.end;
  // 빈 문서 맨 앞(본문 첫 U+FEFF 뒤 포함)
  final lead = sl(text, 0, p);
  if (lead.isEmpty || lead == '﻿') return ins(p, chunk + (text.length > p ? _eol + _eol : _eol));
  // 메모 뒤에는 빈 줄 필수(HTML 블록·문단이 새 항목을 삼킴). 제목 바로 밑 리스트 자식만 붙여 쓴다
  final afterNote = parent.notes.any((s) => s.end == p);
  final sep = parent.kind == Kind.list && t.kind == Kind.list && !afterNote ? _eol : _eol + _eol;
  return ins(p, sep + chunk);
}

// ---------- 삭제 범위 ----------
/// 같은 부모의 연속된 형제 nodes를 인접 공백과 함께 지운다. 사이에 부모 메모가 끼면 메모를 경계로 나눈 구간마다 지운다(메모 바이트는 그대로).
/// avoid: 이동의 삽입 위치(그 안을 지우는 후보는 쓰지 않는다)
List<TextEdit> _removal(String text, List<MNode> nodes, [int avoid = -1]) {
  if (nodes.any((x) => x.shared)) throw Reject('node shares a line with its parent');
  final p = nodes[0].parent!;
  final runs = <List<MNode>>[];
  for (final n in nodes) {
    final run = runs.lastOrNull;
    final tail = run?.last;
    if (tail != null && !p.notes.any((s) => s.start >= tail.end && s.start < n.start)) {
      run!.add(n);
    } else {
      runs.add([n]);
    }
  }
  return [for (final run in runs) ..._runRemoval(text, run, nodes, avoid)];
}

List<TextEdit> _runRemoval(String text, List<MNode> nodes, List<MNode> all, int avoid) {
  final first = nodes.first;
  final last = nodes.last;
  final sibs = first.parent!.children;
  final i = sibs.indexOf(first);
  final prev = at(sibs, i - 1);
  final next = at(sibs, i + nodes.length);
  // 형제 사이에 부모 메모가 낄 수 있으므로 형제 offset이 아니라 인접 공백까지만 지운다
  final before = _prevLineEnd(text, first.start);
  final j = _nextNonWs(text, last.end);
  final after = j >= text.length ? text.length : lineStart(text, j);
  // 앞 간격에만 빈 줄이 있으면 뒤 공백 쪽을 지운다(앞 블록이 HTML·문단이면 빈 줄 없이 다음 블록을 삼키므로 빈 줄을 남긴다)
  final keepBlank = j < text.length &&
      _hasBlank(sl(text, before, first.start)) &&
      !_hasBlank(sl(text, last.end, j)) &&
      !(avoid > first.start && avoid < after);
  TextEdit rem;
  if (next != null && next.kind == last.kind && after == next.start) {
    rem = TextEdit(first.start, after, '');
  } else if (before > bodyStart(text) && !keepBlank) {
    rem = TextEdit(before, last.end, ''); // 앞 공백과 함께(삽입 위치가 범위 안에 안 들어오게)
  } else {
    rem = TextEdit(first.start, after, '');
  }
  // 다음 형제도 지우는 중이면 번호를 물려줄 필요가 없다
  if (next == null || !next.ordered || all.contains(next) || next.listId != last.listId || prev?.listId == next.listId) return [rem];
  return _orderedFirstRemoval(text, nodes, next, rem);
}

// 순서 리스트 첫 항목(들) 삭제. 1이 아닌 번호는 문단을 끊지 못해 다음 항목이 앞 문단에 이어붙을 수 있다.
// 보존 우선 후보: 원문을 더 많이 남기는 순서로 만들어, 다시 파싱한 문서가 이 항목들만 뺀 원래 문서와 같은 첫 후보를 쓴다.
//  ① 항목 줄만 삭제(이웃 빈 구분 줄 보존) ② 이웃 공백까지 삭제 ③ ②에 번호 교체(빠진 첫 항목 번호, 폭은 뒤 공백으로 유지)
//  ④ 빈 줄 하나로 끊기(기존 번호·항목 보존)
List<TextEdit> _orderedFirstRemoval(String text, List<MNode> nodes, MNode next, TextEdit rem) {
  final first = nodes.first;
  final last = nodes.last;
  // 후보 확정: 다시 파싱한 문서가 원래 문서에서 이 항목들만 뺀 것과 같은가(목록 번호·느슨함은 후보가 바꾸는 것이라 뺀다)
  final want = _shape(mdast(text), {for (final x in nodes) x.markerStart});
  bool keeps(List<TextEdit> edits) => _shape(mdast(applyEdits(text, edits))) == want;
  final cands = <List<TextEdit>>[];
  final e = _lineTail(text, last.end);
  if (cu(text, e) == 0x0A && e + 1 <= next.start) cands.add([TextEdit(first.start, e + 1, '')]);
  cands.add([rem]);
  final renum = _renumber(text, nodes.firstWhere((x) => x.listId == next.listId), next);
  if (renum != null) cands.add([rem, renum]);
  if (rem.start == first.start && rem.end == next.start) cands.add([TextEdit(first.start, next.start, '\n')]);
  for (final c in cands) {
    if (keeps(c)) return c;
  }
  throw Reject('cannot renumber without changing indentation');
}

// 다음 항목에 빠진 항목의 번호를 준다. 폭이 줄면 뒤 공백으로 채워 본문 열을 그대로 두고, 맞출 수 없으면 null
TextEdit? _renumber(String text, MNode n, MNode next) {
  if (next.marker == n.marker) return null;
  final marker = sl(n.marker, 0, -1) + sl(next.marker, -1);
  final diff = next.marker.length - marker.length;
  var cs = next.markerStart + next.marker.length;
  while (cu(text, cs) == 0x20 || cu(text, cs) == 0x09) {
    cs++;
  }
  final emptyLine = cs >= text.length || cu(text, cs) == 0x0A;
  final rawPad = colAt(text, cs) - next.indent - next.marker.length;
  if (diff < 0 || (diff > 0 && (emptyLine || rawPad + diff > 4))) return null;
  return TextEdit(next.markerStart, next.markerStart + next.marker.length, marker + ' ' * diff);
}

/// 비교용 mdast: 위치·목록 시작 번호·느슨함을 빼고, drop 위치들에서 시작하는 리스트 항목은 없앤다
String _shape(MdNode root, [Set<int> drop = const {}]) {
  Object? strip(MdNode x) {
    final o = <String, Object?>{};
    for (final MapEntry(:key, :value) in x.entries) {
      if (key == 'position' || key == 'start' || key == 'spread') continue;
      o[key] = key == 'children'
          ? [
              for (final c in (value as List).cast<MdNode>())
                if (!(c['type'] == 'listItem' && drop.contains(c['position'] == null ? -1 : pos(c).start))) strip(c),
            ]
          : value;
    }
    return o;
  }

  return jsonEncode(strip(root));
}

// ---------- 연산 ----------
OpResult _reject(String reason) => OpFail(reason);
OpResult _ok(List<TextEdit> edits, List<Range> allowed, Path focus, [Moved? moved]) => OpOk(edits, allowed, focus, moved);
Range _span(TextEdit e) => Range(e.start, e.end);

String _message(Object e) => switch (e) {
  CoreError(:final message) => message,
  _ => '$e', // shortcut: JS 런타임 오류(TypeError 등)의 메시지는 재현하지 않는다
};

// 예외는 거부로. 사유에는 연산 이름과 경로만 넣는다(원문을 남기지 않음)
OpResult guard(String name, String text, Path path, OpResult Function() f) {
  if (text.contains('\r')) return _reject('$name: LF 텍스트만 받는다');
  try {
    return f();
  } on Reject catch (e) {
    return _reject(e.message);
  } catch (e) {
    return _reject('$name ${path.isEmpty ? 'root' : path.join('.')}: ${_message(e)}');
  }
}

OpResult renameTitle(String text, MNode tree, Path path, String title) {
  return guard('rename', text, path, () {
    final n = nodeAt(tree, path);
    if (n.virtual) return _reject('virtual root title is the file name');
    final typed = input(title);
    // 읽어 온 제목 그대로 확정 = 편집 없음(원문의 줄바꿈 형식·들여쓰기·리터럴을 그대로 둔다)
    if (titleText(typed).join('\n') == n.title) return _ok([], [], path);
    var t = n.kind == Kind.list ? escList(typed, true, true, n.contentCol) : escHeading(typed);
    // 고치지 않은 리터럴(줄바꿈 있는 인라인 코드·HTML·링크)은 원문으로 되살린다(헤딩엔 줄바꿈 리터럴이 없다)
    var from = 0;
    for (final l in n.kind == Kind.list ? n.titleLits : const <TitleLit>[]) {
      final k = t.indexOf(l.display, from);
      if (k < 0) continue;
      t = sl(t, 0, k) + l.raw + sl(t, k + l.display.length);
      from = k + l.raw.length;
    }
    final allowed = [n.headSpan];
    final ts = n.titleSpan;
    if (ts != null) return _ok([TextEdit(ts.start, ts.end, t)], allowed, path);
    final p = n.kind == Kind.list ? n.contentStart : n.headSpan.end;
    // `- ```code` 처럼 기호 줄에 다른 블록이 있으면 제목 줄을 새로 끼우고 그 블록은 메모로 내린다
    if (n.kind == Kind.list && p < text.length && cu(text, p) != 0x0A) {
      return _ok([TextEdit(p, p, t + _eol + ' ' * n.contentCol)], allowed, path);
    }
    final needSpace = cu(text, p - 1) != 0x20;
    return _ok([TextEdit(p, p, (needSpace ? ' ' : '') + t)], allowed, path);
  });
}

OpResult setNote(String text, MNode tree, Path path, String note) {
  return guard('setNote', text, path, () {
    final n = nodeAt(tree, path);
    note = input(note);
    final empty = jsTrim(note).isEmpty;
    // 제목 없는 항목의 첫 블록은 제목(문단)이 되거나 항목 밖으로 밀려난다 → 표현 불가
    if (!empty && n.kind == Kind.list && n.titleSpan == null) return _reject('untitled list item cannot hold a note');
    final raw = note.replaceFirst(RegExp(r'\n+$'), '');
    final body = shiftLines(raw, 0, n.contentCol, false, 0, verbatim(kids(mdast(raw))));
    // 뒤가 빈 줄 없이 붙어 있으면 빈 줄 하나 추가(순서 리스트·문단 이어붙음 방지)
    String tail(int end) {
      final j = _nextNonWs(text, end);
      return j < text.length && !_hasBlank(sl(text, end, j)) ? _eol : '';
    }

    if (n.notes.isEmpty) {
      if (empty) return _ok([], [], path);
      final p = n.headSpan.end;
      final e = p == 0 ? TextEdit(0, 0, body + _eol + _eol) : TextEdit(p, p, _eol + _eol + body + tail(p));
      return _ok([e], [_span(e)], path);
    }
    // 연속된 메모 묶음(run) 단위. 사이에 하위 노드·제목이 끼면 다른 묶음
    bool between(int a, int b) => allWs(sl(text, a, b)) && !n.children.any((c) => c.start >= a && c.start < b);
    final runs = <Range>[];
    for (final s in n.notes) {
      final last = runs.lastOrNull;
      if (last != null && between(last.end, s.start)) {
        last.end = s.end;
      } else {
        runs.add(Range(s.start, s.end));
      }
    }
    // 흩어진 묶음을 첫 묶음 자리로 합치면 새 메모의 정의가 사이(하위 노드)의 같은 이름 정의보다 앞서게 된다.
    // 첫 정의 우선이라 손대지 않은 참조의 주소가 바뀔 수 있다 → 그런 입력은 거부
    if (runs.length > 1) {
      final own = {for (final d in parse(raw, '').defList ?? const <Def>[]) d.key};
      final lo = runs.first.end;
      final hi = runs.last.start;
      bool mine(int p) => n.notes.any((s) => s.start <= p && p < s.end);
      if ((tree.defList ?? const <Def>[]).any((d) => d.start > lo && d.start < hi && own.contains(d.key) && !mine(d.start))) {
        return _reject('merging scattered notes would reorder a same-name link definition');
      }
    }
    final edits = [for (final r in runs.skip(1)) TextEdit(_prevLineEnd(text, r.start), r.end, '')];
    final r0 = runs.first;
    if (empty) {
      edits.add(TextEdit(_prevLineEnd(text, r0.start), r0.end, ''));
    } else {
      edits.add(TextEdit(r0.start, r0.end, body + tail(r0.end)));
    }
    return _ok(edits, edits.map(_span).toList(), path);
  });
}

String _newChunk(String title, Target t) {
  if (t.kind == Kind.heading) return '${'#' * t.depth} ${escHeading(title)}';
  return ' ' * t.indent + t.marker + ' ' * t.pad + escList(title, true, true, _contentOf(t));
}

OpResult insertChild(String text, MNode tree, Path path, String title) {
  return guard('insertChild', text, path, () {
    final p = nodeAt(tree, path);
    final index = p.children.length;
    final last = at(p.children, index - 1);
    final prefer = last != null ? (last.kind == Kind.heading ? Kind.heading : Kind.list) : (p.virtual ? Kind.heading : Kind.list);
    final t = decide(p, p.children, index, prefer, null);
    final e = place(text, p, index, _newChunk(input(title), t), t);
    return _ok([e], [_span(e)], [...path, index]);
  });
}

OpResult insertSibling(String text, MNode tree, Path path, String title, [bool? after]) {
  final a = siblingAfter(after);
  return guard('insertSibling', text, path, () {
    final n = nodeAt(tree, path);
    final p = n.parent;
    if (p == null) return insertChild(text, tree, path, title);
    final index = p.children.indexOf(n) + (a ? 1 : 0);
    final t = decide(p, p.children, index, n.kind == Kind.heading ? Kind.heading : Kind.list, n.kind == Kind.list ? n : null);
    final e = place(text, p, index, _newChunk(input(title), t), t);
    return _ok([e], [_span(e)], [...path.take(path.length - 1), index]);
  });
}

/// 형제 범위: path의 노드부터 같은 부모의 연속된 형제 count개(사이에 부모 메모가 껴도 된다: 메모는 선택이 아니라 그대로 남는다).
/// 루트·범위 밖은 거부
List<MNode> siblingRange(MNode tree, Path path, [int count = 1]) {
  if (count < 1) throw Reject('range out of bounds');
  final n = nodeAt(tree, path);
  final p = n.parent;
  if (p == null) throw Reject(count > 1 ? 'range includes root' : 'root');
  final sibs = p.children;
  final i = sibs.indexOf(n);
  if (i + count > sibs.length) throw Reject('range out of bounds');
  return sibs.sublist(i, i + count);
}

OpResult remove(String text, MNode tree, Path path, [int? count]) {
  final k = count ?? 1;
  return guard('remove', text, path, () {
    final n = nodeAt(tree, path);
    final p = n.parent;
    if (p == null) return _reject('cannot delete root');
    final nodes = siblingRange(tree, path, k);
    final edits = _removal(text, nodes);
    final i = path.last;
    // 다음 선택: 다음 형제(범위 첫 자리) → 이전 형제 → 부모
    final up = path.take(path.length - 1).toList();
    final focus = i + k < p.children.length ? path : (i > 0 ? [...up, i - 1] : up);
    return _ok(edits, edits.map(_span).toList(), focus);
  });
}

bool _within(MNode? a, bool Function(MNode) hit) {
  for (; a != null; a = a.parent) {
    if (hit(a)) return true;
  }
  return false;
}

/// 범용 이동: index는 노드를 뺀 뒤 newParent.children 기준
OpResult moveTo(String text, MNode tree, Path path, Path parentPath, int index) {
  return guard('moveTo', text, path, () {
    final n = nodeAt(tree, path);
    final p = nodeAt(tree, parentPath);
    if (n.parent == null) return _reject('cannot move root');
    if (_within(p, (a) => identical(a, n))) return _reject('cannot move into itself');
    final sibs = p.children.where((c) => !identical(c, n)).toList();
    if (index < 0 || index > sibs.length) return _reject('index out of range');
    final t = decide(p, sibs, index, n.kind == Kind.heading ? Kind.heading : Kind.list, n);
    final ins = place(text, p, index, render(text, n, t), t, [n]);
    final rems = _removal(text, [n], ins.start);
    for (final r in rems) {
      if (ins.start > r.start && ins.start < r.end) throw CoreError('insert point inside edited range');
    }
    final to = [..._parentAfterCut(path, parentPath, 1), index];
    final edits = [...rems, ins];
    return _ok(edits, edits.map(_span).toList(), to, Moved(path, to));
  });
}

// 노드(범위면 count개)를 뺀 뒤의 부모 경로(같은 부모의 뒤 형제를 지나가면 당겨진다)
List<int> _parentAfterCut(Path path, Path parentPath, int count) {
  final d = path.length - 1;
  final pp = [...parentPath];
  var prefix = pp.length > d;
  for (var k = 0; prefix && k < d; k++) {
    if (pp[k] != path[k]) prefix = false;
  }
  if (prefix && pp[d] > path[d]) pp[d] -= count;
  return pp;
}

/// 형제 순서 위·아래(범위면 범위째)
OpResult moveSibling(String text, MNode tree, Path path, int dir, [int? count]) {
  final k = count ?? 1;
  return guard('moveSibling', text, path, () {
    final n = nodeAt(tree, path);
    if (n.shared) return _reject('node shares a line with its parent');
    final p = n.parent;
    if (p == null) return k > 1 ? _reject('range includes root') : _ok([], [], path);
    final nodes = siblingRange(tree, path, k);
    if (nodes.any((x) => x.shared)) return _reject('node shares a line with its parent');
    final sibs = p.children;
    final i = sibs.indexOf(n);
    if (i + dir < 0 || i + k - 1 + dir >= sibs.length) return _ok([], [], path);
    // 선택 범위를 잘라 넘어가는 이웃의 반대편에 넣는다. 자리 형식 변환은 선택 범위에만(선택 밖 이웃은 바이트 그대로)
    final up = path.take(path.length - 1).toList();
    return k == 1 ? moveTo(text, tree, path, up, i + dir) : _moveGroup(text, tree, path, k, up, i + dir);
  });
}

/// 바로 위 형제의 마지막 자식으로(범위면 범위째)
OpResult indent(String text, MNode tree, Path path, [int? count]) {
  final k = count ?? 1;
  return guard('indent', text, path, () {
    if (path.isNotEmpty && nodeAt(tree, path).shared) return _reject('node shares a line with its parent');
    if (path.isNotEmpty && k > 1) siblingRange(tree, path, k);
    if (path.isEmpty || path.last == 0) return k > 1 && path.isEmpty ? _reject('range includes root') : _ok([], [], path);
    final i = path.last;
    final prevPath = [...path.take(path.length - 1), i - 1];
    final atIndex = nodeAt(tree, prevPath).children.length;
    return k == 1 ? moveTo(text, tree, path, prevPath, atIndex) : _moveGroup(text, tree, path, k, prevPath, atIndex);
  });
}

/// 부모의 다음 형제로(범위면 범위째, 순서 유지)
OpResult outdent(String text, MNode tree, Path path, [int? count]) {
  final k = count ?? 1;
  return guard('outdent', text, path, () {
    if (path.isNotEmpty && nodeAt(tree, path).shared) return _reject('node shares a line with its parent');
    if (path.isNotEmpty && k > 1) siblingRange(tree, path, k);
    if (path.length < 2) return k > 1 && path.isEmpty ? _reject('range includes root') : _ok([], [], path);
    final parentPath = path.take(path.length - 1).toList();
    final to = parentPath.last + 1;
    final gp = parentPath.take(parentPath.length - 1).toList();
    return k == 1 ? moveTo(text, tree, path, gp, to) : _moveGroup(text, tree, path, k, gp, to);
  });
}

/// 형제 범위를 다른 부모의 index 자리로 한 번에: 원문 구간 하나를 지우고 자리 형식으로 렌더한 묶음을 한 번에 넣는다
OpResult _moveGroup(String text, MNode tree, Path path, int count, Path parentPath, int index) {
  final nodes = siblingRange(tree, path, count);
  final p = nodeAt(tree, parentPath);
  if (_within(p, nodes.contains)) return _reject('cannot move into itself');
  final rest = p.children.where((c) => !nodes.contains(c)).toList();
  if (index < 0 || index > rest.length) return _reject('index out of range');
  // 묶음 안 리스트 사이 빈 줄: 들어갈 자리의 이웃 리스트를 따르고, 없으면 원래 리스트
  final nb = [at(rest, index - 1), at(rest, index)].where((x) => x?.kind == Kind.list).firstOrNull;
  final loose = nb != null ? nb.loose : nodes[0].loose;
  final sibs = <Sib>[...rest];
  final chunk = StringBuffer();
  Target? firstT;
  Target? prevT;
  for (final (k, n) in nodes.indexed) {
    final t = decide(p, sibs, index + k, n.kind == Kind.heading ? Kind.heading : Kind.list, n);
    final r = render(text, n, t);
    if (prevT == null) {
      firstT = t;
    } else {
      chunk.write(prevT.kind == Kind.list && t.kind == Kind.list ? _eol + (loose ? _eol : '') : _eol + _eol);
    }
    chunk.write(r);
    sibs.insert(index + k, sibOf(t));
    prevT = t;
  }
  final ins = place(text, p, index, chunk.toString(), firstT!, nodes);
  final rems = _removal(text, nodes, ins.start);
  for (final r in rems) {
    if (ins.start > r.start && ins.start < r.end) throw CoreError('insert point inside edited range');
  }
  final to = [..._parentAfterCut(path, parentPath, count), index];
  final edits = [...rems, ins];
  return _ok(edits, edits.map(_span).toList(), to, Moved(path, to, count));
}

/// 부모 삽입(⌘Enter): 대상(path부터 count개 형제) 자리에 같은 형식의 새 노드를 넣고 대상들을 하위 트리·메모째 그 자식으로.
/// 새 노드 형식은 그 자리의 형제 추가 규칙(decide), 대상 형식은 새 깊이의 자리 규칙(decide·render).
/// 편집은 첫 대상 줄 시작 ~ 마지막 대상 끝 하나. 대상 사이에 낀 부모 메모는 바이트 그대로 새 부모 뒤에 둔다
OpResult insertParent(String text, MNode tree, Path path, String title, [int? count]) {
  final cnt = count ?? 1;
  return guard('insertParent', text, path, () {
    final n = nodeAt(tree, path);
    final p = n.parent;
    if (p == null) return _reject('cannot insert a parent above the root');
    final nodes = siblingRange(tree, path, cnt);
    // 알려진 한계(거부해도 원문 그대로): 부모 기호와 한 줄인 항목(`- - A`), 기호만 있는 빈 항목(새 항목 밑에서 setext 밑줄이 된다)
    if (nodes.any((x) => x.shared)) throw Reject('node shares a line with its parent');
    bool bareMarker(MNode x) {
      final e = text.indexOf('\n', x.markerStart);
      return blankLine(sl(text, x.markerStart + x.marker.length, e < 0 ? text.length : e));
    }

    if (nodes.any((x) => x.kind == Kind.list && x.titleSpan == null && x.checked == null && bareMarker(x))) {
      throw Reject('untitled list item cannot go under a new parent');
    }
    final first = nodes.first;
    final last = nodes.last;
    final t = decide(p, p.children, p.children.indexOf(first), first.kind == Kind.heading ? Kind.heading : Kind.list,
        first.kind == Kind.list ? first : null);
    // 아직 파일에 없는 새 부모(자식 형식 결정용): decide·listTarget이 보는 값만
    final np = MNode(t.kind, p)
      ..depth = t.kind == Kind.heading ? t.depth : 0
      ..contentCol = _contentOf(t);
    final sibs = <Sib>[];
    final out = StringBuffer(_newChunk(input(title), t));
    Target? prevT;
    for (final (k, x) in nodes.indexed) {
      final ct = decide(np, sibs, k, x.kind == Kind.heading ? Kind.heading : Kind.list, x);
      String sep;
      if (prevT == null) {
        sep = t.kind == Kind.list && ct.kind == Kind.list ? _eol : _eol + _eol; // 리스트 항목 밑 첫 리스트는 붙여 쓴다(place와 같다)
      } else if (prevT.kind != Kind.list || ct.kind != Kind.list) {
        sep = _eol + _eol;
      } else {
        final prev = nodes[k - 1];
        final noteBetween = p.notes.any((s) => s.start >= prev.end && s.start < x.start);
        sep = _eol + (!noteBetween && _hasBlank(sl(text, prev.end, x.start)) ? _eol : '');
      }
      out.write(sep + render(text, x, ct));
      sibs.add(sibOf(ct));
      prevT = ct;
    }
    final mids = p.notes.where((s) => s.start > first.start && s.start < last.end).toList();
    if (mids.isNotEmpty) {
      for (final s in mids) {
        out.write(_eol + _eol + sl(text, s.start, s.end));
      }
      // 마지막 대상 뒤 원래 경계는 그대로 두고, 빈 줄이 없을 때만 줄바꿈을 더한다(문단이 다음 블록을 삼키지 않게)
      final j = _nextNonWs(text, last.end);
      if (j < text.length && !_hasBlank(sl(text, last.end, j))) out.write(_eol);
    }
    final e = TextEdit(first.start, last.end, out.toString());
    return _ok([e], [_span(e)], path, Moved(path, [...path, 0], cnt));
  });
}

final _digit = RegExp(r'\d');

Sib sibOf(Target t) => t.kind == Kind.heading
    ? SibData(Kind.heading, t.depth, 0, '', 0, false)
    : SibData(Kind.list, 0, t.indent, t.marker, t.pad, _digit.hasMatch(t.marker));

/// 붙여넣기(paste)는 clip.dart의 pasteAsChildren
OpResult runOp(String text, MNode tree, Op o) => switch (o) {
  RenameOp(:final path, :final title) => renameTitle(text, tree, path, title),
  SetNoteOp(:final path, :final note) => setNote(text, tree, path, note),
  InsertChildOp(:final path, :final title) => insertChild(text, tree, path, title),
  InsertSiblingOp(:final path, :final title, :final after) => insertSibling(text, tree, path, title, siblingAfter(after)),
  RemoveOp(:final path, :final count) => remove(text, tree, path, count),
  MoveSiblingOp(:final path, :final dir, :final count) => moveSibling(text, tree, path, dir, count),
  IndentOp(:final path, :final count) => indent(text, tree, path, count),
  OutdentOp(:final path, :final count) => outdent(text, tree, path, count),
  InsertParentOp(:final path, :final title, :final count) => insertParent(text, tree, path, title, count),
  PasteOp() => throw ArgumentError('paste는 clip.dart의 pasteAsChildren'),
};
