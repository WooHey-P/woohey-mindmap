// 아웃라인·메모 편집기의 CodeMirror 편집 명령 포팅(UI 없음 — 단위 테스트 가능). 원본 버전:
//   @codemirror/lang-markdown 6.5.3 insertNewlineContinueMarkup(dist/index.js 94~296행: Context·getContext·renumberList·
//     nonTightList·blankLine) — Enter
//   @codemirror/commands newlineAndIndent·indentMore·indentLess·changeBySelectedLine — ⇧Enter·⌘Enter·Tab·⇧Tab,
//     그리고 위 명령이 거절할 때의 Enter
// 설정: indentUnit "  "(기본), tabSize 4, 한 범위 선택. Lezer 구문 트리 대신 core mdast(원문 offset)를 쓴다:
//   ListItem·BulletList/OrderedList·Blockquote·FencedCode ↔ listItem·list(ordered)·blockquote·code(``` 또는 ~~~로 시작).
// CodeMirror와 다른 점(shortcut):
//   - resolveInner(pos, -1)는 "시작 < pos ≤ 끝"인 노드를 고르고, 끝 뒤 같은 줄 공백까지 포함한다(mdast 끝은 공백을 뺀다)
//   - HTML 블록 안(markdownLanguage.isActiveAt이 거짓)도 마크다운으로 본다
//   - deleteMarkupBackward의 contextNodeForDelete는 mdast로 옮겼다(기호 노드가 없어 isMark 단계는 없다)
//   - deleteLine의 커서는 CM moveVertically(화면 줄·x 좌표) 대신 다음 원문 줄의 같은 글자 열
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mindmap_core/mindmap_core.dart' show ChangeSet, ChangeSpec, mdast;

/// 편집 결과: 원래 원문 좌표의 변경들과 변경 뒤 선택, CodeMirror가 붙이는 userEvent
class TextEditResult {
  final List<ChangeSpec> changes;
  final int anchor;
  final int head;
  final String userEvent;
  const TextEditResult(this.changes, this.anchor, this.head, this.userEvent);

  /// 변경을 적용한 원문(메모 드로어처럼 세션 밖 입력란용)
  String apply(String doc) => ChangeSet.of(changes, doc.length).apply(doc);
}

class _Line {
  final int from;
  final int to;
  final String text;
  const _Line(this.from, this.to, this.text);
}

_Line _lineAt(String doc, int pos) {
  final from = pos <= 0 ? 0 : doc.lastIndexOf('\n', pos - 1) + 1;
  final nl = doc.indexOf('\n', pos);
  final to = nl < 0 ? doc.length : nl;
  return _Line(from, to, doc.substring(from, to));
}

int _lineNumber(String doc, int pos) => '\n'.allMatches(doc.substring(0, pos)).length + 1;

/// CM countColumn(탭은 다음 탭 정지점). shortcut: 글자 묶음(cluster) 대신 UTF-16 단위로 센다 — 들여쓰기·기호 앞에만 쓴다
int countColumn(String s, int tabSize, [int? to]) {
  var n = 0;
  final end = math.min(to ?? s.length, s.length);
  for (var i = 0; i < end; i++) {
    n = s.codeUnitAt(i) == 9 ? n + tabSize - (n % tabSize) : n + 1;
  }
  return n;
}

final _ws = RegExp(r'\s');
final _nonWs = RegExp(r'\S');
String _slice(String s, int from, [int? to]) {
  final a = math.min(math.max(from, 0), s.length);
  final b = math.min(math.max(to ?? s.length, a), s.length);
  return s.substring(a, b);
}

int _start(Map n) => ((n['position'] as Map)['start'] as Map)['offset'] as int;
int _end(Map n) => ((n['position'] as Map)['end'] as Map)['offset'] as int;
List<Map> _kids(Map n) => [for (final c in n['children'] as List? ?? const []) c as Map];

// ---------- lang-markdown Context ----------
class _Ctx {
  final Map node; // list 또는 blockquote
  final int from, to;
  final String spaceBefore, spaceAfter, type;
  final Map? item;
  const _Ctx(this.node, this.from, this.to, this.spaceBefore, this.spaceAfter, this.type, this.item);

  bool get quote => node['type'] == 'blockquote';
  bool get ordered => node['type'] == 'list' && node['ordered'] == true;

  String blank(int? maxWidth, [bool trailing = true]) {
    var result = spaceBefore + (quote ? '>' : '');
    if (maxWidth != null) {
      while (result.length < maxWidth) {
        result += ' ';
      }
      return result;
    }
    for (var i = to - from - result.length - spaceAfter.length; i > 0; i--) {
      result += ' ';
    }
    return result + (trailing ? spaceAfter : '');
  }

  String marker(String doc, int add) {
    final number = ordered ? '${int.parse(_itemNumber(item!, doc)!.group(2)!) + add}' : '';
    return spaceBefore + number + type + spaceAfter;
  }
}

RegExpMatch? _itemNumber(Map item, String doc) =>
    RegExp(r'^(\s*)(\d+)(?=[.)])').firstMatch(_slice(doc, _start(item), _start(item) + 10));

/// resolveInner(pos, -1)에서 루트까지의 조상(바깥 → 안쪽). forDelete = contextNodeForDelete: 커서 앞에서 끝난 목록이 있으면
/// 그 마지막 항목으로 내려간다(빈 줄·들여쓰기 줄의 Backspace)
List<Map> _ancestors(String doc, int pos, {bool forDelete = false}) {
  final out = <Map>[];
  Map n;
  try {
    n = mdast(doc);
  } catch (_) {
    return out;
  }
  bool covers(Map c) {
    final s = _start(c), e = _end(c);
    if (s >= pos) return false;
    if (pos <= e) return true;
    return !_slice(doc, e, pos).contains('\n') && _slice(doc, e, pos).trim().isEmpty;
  }

  for (;;) {
    final next = _kids(n).where((c) => c['position'] != null && covers(c)).firstOrNull;
    if (next == null) break;
    out.add(next);
    n = next;
  }
  if (!forDelete) return out;
  for (var scan = pos;;) {
    final prev = _kids(n).where((c) => c['position'] != null && _end(c) <= scan).lastOrNull; // childBefore(scan)
    if (prev == null || prev['type'] != 'list' || _kids(prev).isEmpty) return out;
    n = _kids(prev).last;
    out.addAll([prev, n]);
    scan = _end(n);
  }
}

bool _fenced(Map n, String doc) => n['type'] == 'code' && RegExp(r'^ *(```|~~~)').hasMatch(_slice(doc, _start(n), _start(n) + 8));

List<_Ctx> _getContext(List<Map> path, String doc) {
  final context = <_Ctx>[];
  if (path.any((n) => _fenced(n, doc))) return context;
  for (var i = 0; i < path.length; i++) {
    final node = path[i];
    final type = node['type'];
    if (type != 'listItem' && type != 'blockquote') continue;
    final line = _lineAt(doc, _start(node));
    final startPos = _start(node) - line.from;
    final rest = _slice(line.text, startPos);
    final parent = i > 0 ? path[i - 1] : null;
    RegExpMatch? m;
    if (type == 'blockquote' && (m = RegExp(r'^ *>( ?)').firstMatch(rest)) != null) {
      context.add(_Ctx(node, startPos, startPos + m!.group(0)!.length, '', m.group(1)!, '>', null));
    } else if (type == 'listItem' && parent != null && parent['ordered'] == true &&
        (m = RegExp(r'^( *)\d+([.)])( *)').firstMatch(rest)) != null) {
      var after = m!.group(3)!, len = m.group(0)!.length;
      if (after.length >= 4) {
        after = after.substring(0, after.length - 4);
        len -= 4;
      }
      context.add(_Ctx(parent, startPos, startPos + len, m.group(1)!, after, m.group(2)!, node));
    } else if (type == 'listItem' && parent != null && parent['ordered'] != true &&
        (m = RegExp(r'^( *)([-+*])( {1,4}\[[ xX]\])?( +)').firstMatch(rest)) != null) {
      var after = m!.group(4)!, len = m.group(0)!.length;
      if (after.length > 4) {
        after = after.substring(0, after.length - 4);
        len -= 4;
      }
      var t = m.group(2)!;
      if (m.group(3) != null) t += m.group(3)!.replaceFirst(RegExp('[xX]'), ' ');
      context.add(_Ctx(parent, startPos, startPos + len, m.group(1)!, after, t, node));
    }
  }
  return context;
}

void _renumberList(Map after, Map list, String doc, List<ChangeSpec> changes, [int offset = 0]) {
  final items = _kids(list);
  var prev = -1;
  for (var i = items.indexWhere((x) => identical(x, after)); i >= 0 && i < items.length; i++) {
    final node = items[i];
    final m = _itemNumber(node, doc);
    if (m == null) return;
    final number = int.parse(m.group(2)!);
    if (prev >= 0) {
      if (number != prev + 1) return;
      changes.add(ChangeSpec(from: _start(node) + m.group(1)!.length, to: _start(node) + m.group(0)!.length, insert: '${prev + 2 + offset}'));
    }
    prev = number;
  }
}

bool _nonTightList(Map node, String doc) {
  if (node['type'] != 'list') return false;
  final items = _kids(node);
  if (items.length < 2) return false;
  final line1 = _lineAt(doc, _end(items[0])), line2 = _lineAt(doc, _start(items[1]));
  final empty = RegExp(r'^[\s>]*$').hasMatch(line1.text);
  return _lineNumber(doc, line1.from) + (empty ? 0 : 1) < _lineNumber(doc, line2.from);
}

String _blankLine(List<_Ctx> context, _Line line) {
  var insert = '';
  for (var i = 0, e = context.length - 2; i <= e; i++) {
    insert += context[i].blank(i < e ? countColumn(line.text, 4, context[i + 1].from) - insert.length : null, i < e);
  }
  return insert; // normalizeIndent: indentUnit이 탭일 때만 바꾼다(여기는 공백)
}

/// lang-markdown insertNewlineContinueMarkup(설정 기본값). 마크다운 문맥이 아니면 null(→ newlineAndIndent)
TextEditResult? insertNewlineContinueMarkup(String doc, int anchor, int head) {
  if (anchor != head) return null;
  final pos = head;
  final line = _lineAt(doc, pos);
  final context = _getContext(_ancestors(doc, pos), doc);
  while (context.isNotEmpty && context.last.from > pos - line.from) {
    context.removeLast();
  }
  if (context.isEmpty) return null;
  final inner = context.last;
  if (inner.to - inner.spaceAfter.length > pos - line.from) return null;
  // CM 원본도 pos(문서 좌표)를 줄 안 좌표와 비교한다(그대로 옮김)
  final emptyLine = pos >= (inner.to - inner.spaceAfter.length) && !_nonWs.hasMatch(_slice(line.text, inner.to));
  // 목록의 빈 항목
  if (inner.item != null && emptyLine) {
    if (_start(inner.item!) < line.from && !RegExp(r'^[\s>]*$').hasMatch(_slice(line.text, 0, inner.to))) return null;
    final items = _kids(inner.node);
    final first = items.first, second = items.length > 1 ? items[1] : null;
    // 두 번째 항목이 아니거나 앞이 빈 줄: 기호 한 단계를 지운다
    if (_end(first) >= pos ||
        (second != null && _end(second) < pos) ||
        (line.from > 0 && !RegExp(r'[^\s>]').hasMatch(_lineAt(doc, line.from - 1).text))) {
      final next = context.length > 1 ? context[context.length - 2] : null;
      int delTo;
      var insert = '';
      if (next != null && next.item != null) {
        delTo = line.from + next.from;
        insert = next.marker(doc, 1);
      } else {
        delTo = line.from + (next != null ? next.to : 0);
      }
      final changes = [ChangeSpec(from: delTo, to: pos, insert: insert)];
      if (inner.ordered) _renumberList(inner.item!, inner.node, doc, changes, -2);
      if (next != null && next.ordered) _renumberList(next.item!, next.node, doc, changes);
      final c = delTo + insert.length;
      return TextEditResult(changes, c, c, 'input');
    }
    // 두 번째 항목을 내린다(두 항목 목록을 느슨하게)
    final insert = _blankLine(context, line);
    final c = pos + insert.length + 1;
    return TextEditResult([ChangeSpec(from: line.from, insert: '$insert\n')], c, c, 'input');
  }
  if (inner.quote && emptyLine && line.from > 0) {
    final prevLine = _lineAt(doc, line.from - 1);
    final quoted = RegExp(r'>\s*$').firstMatch(prevLine.text);
    // 정렬된 빈 인용 줄 두 개
    if (quoted != null && quoted.start == inner.from) {
      final changes = [
        ChangeSpec(from: prevLine.from + quoted.start, to: prevLine.to),
        ChangeSpec(from: line.from + inner.from, to: line.to),
      ];
      final c = ChangeSet.of(changes, doc.length).mapPos(pos)!;
      return TextEditResult(changes, c, c, 'input');
    }
  }
  final changes = <ChangeSpec>[];
  if (inner.ordered) _renumberList(inner.item!, inner.node, doc, changes);
  final continued = inner.item != null && _start(inner.item!) < line.from;
  var insert = '';
  // 내어쓰지 않았으면
  if (!continued || RegExp(r'^[\s\d.)\-+*>]*').firstMatch(line.text)!.group(0)!.length >= inner.to) {
    for (var i = 0, e = context.length - 1; i <= e; i++) {
      insert += i == e && !continued
          ? context[i].marker(doc, 1)
          : context[i].blank(i < e ? countColumn(line.text, 4, context[i + 1].from) - insert.length : null);
    }
  }
  var from = pos;
  while (from > line.from && _ws.hasMatch(line.text[from - line.from - 1])) {
    from--;
  }
  if (_nonTightList(inner.node, doc)) insert = '${_blankLine(context, line)}\n$insert';
  changes.add(ChangeSpec(from: from, to: pos, insert: '\n$insert'));
  final c = from + insert.length + 1;
  return TextEditResult(changes, c, c, 'input');
}

/// lang-markdown deleteMarkupBackward(Backspace): 커서가 목록·인용 기호 바로 뒤면 기호 한 단계를 지운다(첫 번째가 아닌 목록 항목은
/// 먼저 공백으로 바꾼다). 기호 뒤가 아니면 null(→ 한 글자 지우기)
TextEditResult? deleteMarkupBackward(String doc, int anchor, int head) {
  if (anchor != head) return null;
  final pos = head;
  final line = _lineAt(doc, pos);
  // mdast(CommonMark)는 문단 바로 아래 기호만 있는 줄("- a\n  - ")을 setext 밑줄·문단 이어짐으로 본다(Lezer는 빈 목록 항목).
  // 그런 줄이면 커서 자리에 글자 하나를 넣은 원문으로 문맥만 구한다(커서 앞 좌표·기호 모양은 그대로)
  final marksOnly = RegExp(r'^[\s>]*(?:[-+*]|\d+[.)])(?: +\[[ xX]\])?\s*$').hasMatch(line.text);
  final probe = marksOnly ? '${doc.substring(0, pos)}x${doc.substring(pos)}' : doc;
  final context = _getContext(_ancestors(probe, pos, forDelete: true), probe);
  if (context.isEmpty) return null;
  final inner = context.last;
  final col = pos - line.from;
  final spaceEnd = inner.to - inner.spaceAfter.length + (inner.spaceAfter.isNotEmpty ? 1 : 0);
  // 기호 뒤 남는 공백
  if (col > spaceEnd && !_nonWs.hasMatch(_slice(line.text, spaceEnd, col))) {
    final c = line.from + spaceEnd;
    return TextEditResult([ChangeSpec(from: c, to: pos)], c, c, 'delete');
  }
  if (col != spaceEnd) return null;
  // 그 구조의 기호가 있는 줄이거나 앞이 들여쓰기뿐일 때만
  if (!((inner.item != null && line.from <= _start(inner.item!)) || RegExp(r'^[\s>]*$').hasMatch(_slice(line.text, 0, inner.to)))) return null;
  final start = line.from + inner.from;
  // 목록 기호를 공백으로(첫 항목이 아닐 때). normalizeIndent는 indentUnit이 탭일 때만 바꾼다(여기는 공백)
  if (inner.item != null && _start(inner.node) < _start(inner.item!) && _nonWs.hasMatch(_slice(line.text, inner.from, inner.to))) {
    final insert = inner.blank(countColumn(line.text, 4, inner.to) - countColumn(line.text, 4, inner.from));
    final c = start + insert.length;
    return TextEditResult([ChangeSpec(from: start, to: line.from + inner.to, insert: insert)], c, c, 'delete');
  }
  // 들여쓰기 한 단계
  if (start < pos) return TextEditResult([ChangeSpec(from: start, to: pos)], start, start, 'delete');
  return null;
}

/// @codemirror/commands deleteLine(⇧⌘K): 선택한 줄들을 앞 줄바꿈과 함께(첫 줄이면 뒤 줄바꿈과) 지우고, 커서는 다음 줄의 같은 열
TextEditResult deleteLine(String doc, int anchor, int head) {
  final lo = math.min(anchor, head), hi = math.max(anchor, head);
  var end = _lineAt(doc, hi);
  if (lo != hi && hi == end.from) end = _lineAt(doc, hi - 1); // selectedLineBlocks: 줄 맨 앞에서 끝난 선택은 그 줄을 빼고
  var from = _lineAt(doc, lo).from, to = end.to;
  if (from > 0) {
    from--;
  } else if (to < doc.length) {
    to++;
  }
  final cur = _lineAt(doc, head);
  final next = cur.to < doc.length ? _lineAt(doc, cur.to + 1) : null;
  final target = next == null ? doc.length : math.min(next.from + head - cur.from, next.to);
  final changes = [ChangeSpec(from: from, to: to)];
  final c = ChangeSet.of(changes, doc.length).mapPos(target)!;
  return TextEditResult(changes, c, c, 'delete.line');
}

/// @codemirror/commands newlineAndIndent. atEof = insertBlankLine(⌘Enter). 마크다운 언어의 들여쓰기는 null이라
/// 현재 줄의 앞 공백 열만큼 이어 쓴다
TextEditResult newlineAndIndent(String doc, int anchor, int head, {bool atEof = false}) {
  var from = math.min(anchor, head), to = math.max(anchor, head);
  final line = _lineAt(doc, from);
  final explode = !atEof && from == to && RegExp(r'\(\)|\[\]|\{\}').hasMatch(_slice(doc, from - 1, from + 1));
  if (atEof) from = to = (to <= line.to ? line : _lineAt(doc, to)).to;
  final indent = countColumn(RegExp(r'^\s*').firstMatch(_lineAt(doc, from).text)!.group(0)!, 4);
  while (to < line.to && _ws.hasMatch(doc[to])) {
    to++;
  }
  if (explode) {
    to = from;
  } else if (from > line.from && from < line.from + 100 && !_nonWs.hasMatch(_slice(line.text, 0, from - line.from))) {
    from = line.from;
  }
  final ind = ' ' * indent;
  final insert = explode ? '\n$ind\n${' ' * countColumn(RegExp(r'^\s*').firstMatch(line.text)!.group(0)!, 4)}' : '\n$ind';
  final c = from + 1 + ind.length;
  return TextEditResult([ChangeSpec(from: from, to: to, insert: insert)], c, c, 'input');
}

TextEditResult _bySelectedLine(String doc, int anchor, int head, String userEvent, void Function(_Line line, List<ChangeSpec> out) f) {
  final from = math.min(anchor, head), to = math.max(anchor, head);
  final changes = <ChangeSpec>[];
  for (var pos = from; pos <= to;) {
    final line = _lineAt(doc, pos);
    if (from == to || to > line.from) f(line, changes);
    pos = line.to + 1;
  }
  final cs = ChangeSet.of(changes, doc.length);
  return TextEditResult(changes, cs.mapPos(anchor, 1)!, cs.mapPos(head, 1)!, userEvent);
}

/// Tab(indentWithTab): 선택한 줄마다 앞에 indentUnit("  ")
TextEditResult indentMore(String doc, int anchor, int head) =>
    _bySelectedLine(doc, anchor, head, 'input.indent', (line, out) => out.add(ChangeSpec(from: line.from, insert: '  ')));

/// ⇧Tab: 선택한 줄마다 앞 공백을 indentUnit만큼 줄인다
TextEditResult indentLess(String doc, int anchor, int head) => _bySelectedLine(doc, anchor, head, 'delete.dedent', (line, out) {
      final space = RegExp(r'^\s*').firstMatch(line.text)!.group(0)!;
      if (space.isEmpty) return;
      final insert = ' ' * math.max(0, countColumn(space, 4) - 2);
      var keep = 0;
      while (keep < space.length && keep < insert.length && space.codeUnitAt(keep) == insert.codeUnitAt(keep)) {
        keep++;
      }
      out.add(ChangeSpec(from: line.from + keep, to: line.from + space.length, insert: insert.substring(keep)));
    });

// ---------- 키 ----------
bool get _apple => switch (defaultTargetPlatform) {
      TargetPlatform.macOS || TargetPlatform.iOS => true,
      TargetPlatform.android || TargetPlatform.fuchsia || TargetPlatform.linux || TargetPlatform.windows => false,
    };

/// CodeMirror "Mod"(mac ⌘, 그 밖 Ctrl)만 눌렸는가(⇧ 여부는 따로)
bool modOnly() {
  final k = HardwareKeyboard.instance;
  return !k.isAltPressed && (_apple ? k.isMetaPressed && !k.isControlPressed : k.isControlPressed && !k.isMetaPressed);
}

/// 수정 키가 하나도 없는가(⇧ 포함)
bool noModifiers() {
  final k = HardwareKeyboard.instance;
  return !k.isAltPressed && !k.isMetaPressed && !k.isControlPressed && !k.isShiftPressed;
}

enum HistoryKey { undo, redo }

/// historyKeymap: Mod-z 실행 취소, Mod-y(mac은 Mod-Shift-z)·Linux Ctrl-Shift-z 다시 실행
HistoryKey? historyKey(KeyEvent e) {
  if (e is KeyUpEvent || !modOnly()) return null;
  final shift = HardwareKeyboard.instance.isShiftPressed;
  if (e.logicalKey == LogicalKeyboardKey.keyZ) {
    if (!shift) return HistoryKey.undo;
    return _apple || defaultTargetPlatform == TargetPlatform.linux ? HistoryKey.redo : null;
  }
  if (e.logicalKey == LogicalKeyboardKey.keyY && !shift && !_apple) return HistoryKey.redo;
  return null;
}

/// 아웃라인·메모 keymap 중 Enter·Tab·실행 취소 밖의 편집 키: Backspace(markdownKeymap deleteMarkupBackward),
/// ⇧⌘K(deleteLine), ⌘[·⌘](indentLess·indentMore — 웹에서 브라우저 뒤로·앞으로 가지 않게). 해당 없으면 null(입력란 기본 동작)
TextEditResult? editKey(KeyEvent e, String doc, int anchor, int head) {
  final k = e.logicalKey;
  if (k == LogicalKeyboardKey.backspace && noModifiers()) return deleteMarkupBackward(doc, anchor, head);
  if (!modOnly()) return null;
  if (HardwareKeyboard.instance.isShiftPressed) return k == LogicalKeyboardKey.keyK ? deleteLine(doc, anchor, head) : null;
  if (k == LogicalKeyboardKey.bracketLeft) return indentLess(doc, anchor, head);
  if (k == LogicalKeyboardKey.bracketRight) return indentMore(doc, anchor, head);
  return null;
}

bool isEnter(KeyEvent e) => e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter;
