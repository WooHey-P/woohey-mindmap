// 아웃라인 = md 원문 편집기. 세션의 원문·이력을 그대로 쓴다.
//
// Flutter는 TextField(컨트롤러 값)를 세션과 맞춘다:
//   - 사용자 입력: 이전 값과 새 값의 최소 차이(CM findDiff와 같은 규칙, 기준 = 이전 선택 시작)를 변경 하나로 만들어
//     session.dispatch 1회. userEvent는 CM과 같게: 조합 시작 'input.type.compose.start', 조합 중·조합 확정 변경
//     'input.type.compose', 그 밖 'input.type'. 선택도 함께 넘긴다(세션 state.selection = CM 뷰 선택 — 실행 취소가 커서를 되돌린다).
//   - 커서만 움직이면 선택만 담은 트랜잭션('select', 문서 불변 — 구독 알림 없음)으로 세션 선택을 맞춘다.
//   - 세션이 거부한 입력(저장할 수 없는 글자)은 입력란도 세션 원문으로 되돌린다.
//   - 맵 명령·실행 취소는 호스트가 구독에서 sync(tr)를 불러 반영한다(커서는 세션 선택 = 변경으로 옮긴 위치).
//   - ⌘Z·⇧⌘Z는 TextField 자체 이력이 아니라 세션 이력(cmd.undo·redo — 맵과 같은 이력).
//   - Enter·⇧Enter·⌘Enter·Tab·⇧Tab·Backspace(목록 기호)·⇧⌘K·⌘[·⌘]는 CodeMirror 명령 포팅(md_commands.dart). 한글 조합 중에는 키를 처리하지 않는다
//     (조합 중 Enter는 IME가 조합만 확정 — 다음 Enter가 원문 줄바꿈).
//   - 선택 노드 제목 줄 강조·메모 줄 표시·줄 번호는 TextField 뒤에 그린다(RenderEditable의 글자 위치 기준).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' hide Clip;

import '../input/ime_hold.dart';
import '../input/keymap.dart';
import '../ui/fonts.dart';
import '../ui/md_highlight.dart';
import 'md_commands.dart';

/// 앱 조정자가 넘기는 아웃라인 호스트
abstract interface class OutlineHost {
  DocSession session();

  /// 아웃라인 커서가 움직였다(docChanged면 원문도 바뀜) — 포커스가 아웃라인에 있을 때만
  void cursor(bool docChanged);

  /// Esc → 맵으로(패널은 열린 채)
  void escape();

  /// F6 → 맵으로
  void f6();

  /// ⌥Enter → 커서 노드 메모
  void openNote();

  /// 포커스가 아웃라인을 떠남(미뤄 둔 커서→선택 동기를 바로)
  void blur();

  /// 지금 맵 선택 노드(조합이 끝난 뒤 미뤄 둔 강조를 다시 계산할 때)
  MNode current();
}

/// 컨트롤러가 쓰는 아웃라인 패널 약속 — 원문 편집기([OutlineView], .md)와 트리 목록([OutlineTree], .whmind)이 함께 구현한다.
/// head = 커서 위치(투영 원문 좌표), focus(head) = 그 노드로 커서·포커스, mark = 맵 선택 노드 표시, sync = 세션 변경 반영
abstract interface class OutlineSurface implements Listenable {
  FocusNode get focusNode;
  bool get composing;
  bool get hasFocus;
  int get head;
  void attach(DocSession s);
  void sync(Transaction tr);
  void focus([int? head]);
  void mark(MNode? n, bool scroll);
  void measure();
  void dispose();
}

/// 원문 위치 → 노드: 그 위치를 덮는 메모의 노드, 아니면 위치 앞에서 시작한 마지막 자식으로 내려간다(frontmatter·루트 메모는 루트)
MNode nodeAtPos(MNode root, int pos) {
  var n = root;
  for (;;) {
    if (n.notes.any((s) => s.start <= pos && pos <= s.end) && !n.children.any((c) => c.start <= pos && pos <= c.end)) return n;
    MNode? next;
    for (final c in n.children) {
      if (c.start <= pos) next = c;
    }
    if (next == null) return n;
    n = next;
  }
}

/// CM findDiff(view/dist/index.js): a → b의 바뀐 구간 {from, toA, toB}. 같으면 null
({int from, int toA, int toB})? findDiff(String a, String b, int preferredPos) {
  final minLen = math.min(a.length, b.length);
  var from = 0;
  while (from < minLen && a.codeUnitAt(from) == b.codeUnitAt(from)) {
    from++;
  }
  if (from == minLen && a.length == b.length) return null;
  var toA = a.length, toB = b.length;
  while (toA > 0 && toB > 0 && a.codeUnitAt(toA - 1) == b.codeUnitAt(toB - 1)) {
    toA--;
    toB--;
  }
  if (toA < from && a.length < b.length) {
    final move = preferredPos <= from && preferredPos >= toA ? from - preferredPos : 0;
    from -= move;
    toB = from + (toB - toA);
    toA = from;
  } else if (toB < from) {
    final move = preferredPos <= from && preferredPos >= toB ? from - preferredPos : 0;
    from -= move;
    toA = from + (toA - toB);
    toB = from;
  }
  return (from: from, toA: toA, toB: toB);
}

bool _composingOf(TextEditingValue v) => v.composing.isValid && !v.composing.isCollapsed;

/// 입력란 선택 → CM 선택(없으면 null = 변경으로 옮긴 이전 선택)
Sel? selOfValue(TextEditingValue v) {
  if (!v.selection.isValid) return null;
  final n = v.text.length;
  return Sel(v.selection.baseOffset.clamp(0, n), v.selection.extentOffset.clamp(0, n));
}

/// 입력란 원문 변화(old → v, 원문이 다를 때) → CM DOM 입력과 같은 트랜잭션: 최소 차이 변경 1개 + 새 선택 + userEvent
/// (조합 시작 'input.type.compose.start', 조합 중·조합 확정 'input.type.compose', 그 밖 'input.type')
Transaction inputTransaction(DocState st, TextEditingValue old, TextEditingValue v) {
  final d = findDiff(old.text, v.text, old.selection.isValid ? old.selection.start : old.text.length)!;
  final userEvent = _composingOf(old)
      ? 'input.type.compose'
      : _composingOf(v)
          ? 'input.type.compose.start'
          : 'input.type';
  return st.update(
    changes: ChangeSpec(from: d.from, to: d.toA, insert: v.text.substring(d.from, d.toB)),
    selection: selOfValue(v),
    userEvent: userEvent,
  );
}

class OutlineView extends ChangeNotifier implements OutlineSurface {
  OutlineView(this.host) {
    controller.addListener(_onValue);
    focusNode.addListener(_onFocus);
  }

  final OutlineHost host;
  final controller = MdTextController();
  @override
  late final focusNode = FocusNode(debugLabel: 'outline', onKeyEvent: _onKey);
  final scroll = ScrollController();
  final _hold = ImeHold();

  /// 강조 트랜잭션 수(같은 노드 안 커서 이동에서 늘지 않는지 회귀 확인용)
  int marks = 0;

  /// 맵 선택 노드의 제목 줄·메모 줄(줄 시작 위치 — 원문이 바뀌면 변경으로 옮긴다. CM 줄 장식과 같다)
  List<int> titleLines = [];
  List<int> noteLines = [];

  /// 강조·스크롤 다시 그리기 신호
  final repaint = ValueNotifier<int>(0);

  final _editorKey = GlobalKey();
  final _paintKey = GlobalKey();
  bool? _deferred; // 조합 중이라 미룬 강조(scroll 여부). 조합이 끝나면 현재 선택으로 한 번
  bool _inView = false; // 이 뷰의 트랜잭션을 세션에 넣는 중(구독에서 다시 반영하지 않게)
  bool _applying = false; // 세션 → 입력란 반영 중(입력으로 보지 않게)
  bool _attached = false;
  bool _focusing = false; // focus() 직후 포커스가 실제로 옮겨지기 전(CM view.focus()는 동기)
  bool _wasFocused = false;
  bool _wasComposing = false;
  TextEditingValue _synced = TextEditingValue.empty;

  /// 세션을 붙인다(세션을 바꾸면 다시 부른다). 이력·원문은 건드리지 않는다
  @override
  void attach(DocSession s) {
    _attached = true;
    titleLines = [];
    noteLines = [];
    _deferred = null;
    _set(_valueOf(s));
    repaint.value++;
  }

  TextEditingValue _valueOf(DocSession s) {
    final sel = s.state.selection;
    return TextEditingValue(text: s.text, selection: TextSelection(baseOffset: sel.anchor, extentOffset: sel.head));
  }

  void _set(TextEditingValue v) {
    _applying = true;
    try {
      controller.value = v;
    } finally {
      _applying = false;
    }
    _synced = v;
  }

  void _mapMarks(ChangeDesc ch) {
    titleLines = [for (final p in titleLines) ch.mapPos(p)!];
    noteLines = [for (final p in noteLines) ch.mapPos(p)!];
    repaint.value++;
  }

  // ---------- 입력란 → 세션 ----------
  void _onValue() {
    if (_applying || !_attached) return;
    final v = controller.value, old = _synced;
    final s = host.session();
    if (v.text == old.text) {
      _synced = v;
      final sel = selOfValue(v);
      final moved = sel != null && (old.selection.baseOffset != v.selection.baseOffset || old.selection.extentOffset != v.selection.extentOffset);
      if (moved && !s.state.selection.eq(sel)) {
        s.dispatch(s.state.update(selection: sel, userEvent: 'select'));
      }
      if (moved && hasFocus) host.cursor(false);
      _after();
      return;
    }
    if (old.text != s.text) {
      _set(_valueOf(s)); // 어긋난 상태(있어서는 안 됨): 세션 원문으로
      _after();
      return;
    }
    if (!_dispatch(s, inputTransaction(s.state, old, v))) {
      _set(_valueOf(s)); // 거부된 입력은 화면에서도 되돌린다
      _after();
      return;
    }
    _synced = v;
    if (s.text != v.text) _set(_valueOf(s)); // CR 정규화 등으로 다르면 세션 원문으로
    if (hasFocus) host.cursor(true);
    _after();
  }

  bool _dispatch(DocSession s, Transaction tr) {
    _inView = true;
    final bool ok;
    try {
      ok = s.dispatch(tr);
    } finally {
      _inView = false;
    }
    if (ok) _mapMarks(tr.changes);
    return ok;
  }

  // 조합 시작·끝(호스트 힌트·busy)과 미룬 강조
  void _after() {
    final c = composing;
    if (c != _wasComposing) {
      _wasComposing = c;
      notifyListeners();
    }
    _flushDeferred();
  }

  void _onFocus() {
    _focusing = false;
    final f = focusNode.hasFocus;
    if (f == _wasFocused) return;
    _wasFocused = f;
    notifyListeners();
    if (!f) host.blur();
  }

  /// 편집 명령(Enter·Tab 등)을 세션 트랜잭션 1회로
  void _run(TextEditResult r) {
    if (r.changes.isEmpty) return;
    final s = host.session();
    final ok = _dispatch(s, s.state.update(changes: r.changes, selection: Sel(r.anchor, r.head), userEvent: r.userEvent));
    _set(_valueOf(s));
    if (ok && hasFocus) host.cursor(true);
  }

  void _history(HistoryKey k) {
    final s = host.session();
    final done = switch (k) {
      HistoryKey.undo => cmd.undo(s),
      HistoryKey.redo => cmd.redo(s),
    };
    if (_valueOfDiffers(s)) _set(_valueOf(s)); // 호스트가 sync를 부르지 않은 경우의 안전망
    if (done && hasFocus) host.cursor(true);
  }

  bool _valueOfDiffers(DocSession s) => controller.text != s.text;

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent || !_attached) return KeyEventResult.ignored;
    // 조합 중 Enter·Tab·Esc는 입력기 몫(조합만 끝냄): 편집 명령도 Flutter 기본 Tab 포커스 이동도 없다. 그 키를 뗄 때까지
    // 같은 키의 down·반복도 명령이 아니다(ime_hold.dart — 제목 입력란과 같은 규칙). 잡지 않은 키의 반복은 CM처럼 평소 명령
    if (composing) {
      if (!imeKeys.contains(e.logicalKey)) return KeyEventResult.ignored;
      _hold.hold(e.physicalKey);
      return KeyEventResult.skipRemainingHandlers;
    }
    if (_hold.held(e)) return KeyEventResult.handled;
    final k = HardwareKeyboard.instance;
    final key = e.logicalKey;
    final v = controller.value;
    final doc = v.text;
    final a = v.selection.isValid ? v.selection.baseOffset : doc.length;
    final h = v.selection.isValid ? v.selection.extentOffset : doc.length;
    if (key == LogicalKeyboardKey.escape && noModifiers()) {
      host.escape();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f6 && noModifiers()) {
      host.f6();
      return KeyEventResult.handled;
    }
    if (keymap.hits(Cmd.note, e)) {
      host.openNote(); // 메모(기본 ⌥Enter — 도움말에서 바꿀 수 있음)
      return KeyEventResult.handled;
    }
    if (isEnter(e)) {
      if (noModifiers()) {
        _run(insertNewlineContinueMarkup(doc, a, h) ?? newlineAndIndent(doc, a, h));
        return KeyEventResult.handled;
      }
      if (k.isShiftPressed && !k.isAltPressed && !k.isMetaPressed && !k.isControlPressed) {
        _run(newlineAndIndent(doc, a, h));
        return KeyEventResult.handled;
      }
      if (modOnly() && !k.isShiftPressed) {
        _run(newlineAndIndent(doc, a, h, atEof: true)); // defaultKeymap Mod-Enter = insertBlankLine
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.tab && !k.isAltPressed && !k.isMetaPressed && !k.isControlPressed) {
      _run(k.isShiftPressed ? indentLess(doc, a, h) : indentMore(doc, a, h));
      return KeyEventResult.handled;
    }
    final hk = historyKey(e);
    if (hk != null) {
      _history(hk);
      return KeyEventResult.handled;
    }
    final r = editKey(e, doc, a, h);
    if (r == null) return KeyEventResult.ignored;
    _run(r);
    return KeyEventResult.handled;
  }

  // ---------- 세션 → 입력란 ----------
  /// 세션 구독: 이 뷰가 아닌 곳(맵 명령·실행 취소)의 트랜잭션을 반영
  @override
  void sync(Transaction tr) {
    if (!_attached || _inView) return;
    final s = host.session();
    if (controller.text == tr.startState.doc) {
      _mapMarks(tr.changes);
    } else {
      // CM view.setState: 줄 장식도 처음부터
      titleLines = [];
      noteLines = [];
      repaint.value++;
    }
    _set(_valueOf(s));
    _after();
  }

  @override
  bool get composing => _composingOf(controller.value);
  @override
  bool get hasFocus => focusNode.hasFocus || _focusing;
  @override
  int get head => _attached ? host.session().state.selection.head : 0;

  /// 포커스를 받고(head를 주면 그 자리에 커서) 커서 줄을 화면 안으로
  @override
  void focus([int? head]) {
    if (!_attached) return;
    if (!focusNode.hasFocus) {
      _focusing = true;
      focusNode.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusing = false);
    }
    if (head != null) {
      final h = math.min(head, controller.text.length);
      controller.selection = TextSelection.collapsed(offset: h);
      _reveal(h, center: false);
    }
  }

  /// 맵 선택 노드의 제목 줄 강조·메모 줄 표시, scroll이면 제목 줄로 스크롤.
  /// 세션 디스패치 도중에 불릴 수 있어 다음 마이크로태스크에 적용하고, 한글 조합 중에는 조합 줄을 건드리지 않게 미룬다
  @override
  void mark(MNode? n, bool scroll) {
    scheduleMicrotask(() {
      if (!_attached || controller.text != host.session().text) return;
      if (composing) {
        _deferred = (_deferred ?? false) || scroll;
        return;
      }
      final head = n != null && !n.virtual ? n.headSpan : null;
      marks++;
      titleLines = head == null ? [] : _linesOf(head.start, head.end);
      noteLines = [for (final s in n?.notes ?? const <Note>[]) ..._linesOf(s.start, s.end)];
      repaint.value++;
      if (scroll && head != null) _reveal(head.start, center: true);
    });
  }

  // 조합이 끝났으면 미룬 강조를 지금 선택·원문으로 한 번(조합 중 들어온 이전 좌표는 버린다)
  void _flushDeferred() {
    if (_deferred == null || composing) return;
    final scroll = _deferred!;
    _deferred = null;
    mark(host.current(), scroll);
  }

  List<int> _linesOf(int start, int end) {
    final doc = controller.text;
    final a = _lineStartOf(doc, math.min(start, doc.length));
    final b = _lineStartOf(doc, math.min(math.max(end - 1, start), doc.length));
    final out = <int>[a];
    for (var p = a; p < b;) {
      p = doc.indexOf('\n', p) + 1;
      if (p <= 0) break;
      out.add(p);
    }
    return out;
  }

  /// 레이아웃은 Flutter가 맞춘다
  @override
  void measure() {}

  RenderEditable? _editable() {
    RenderEditable? find(RenderObject? r) {
      if (r == null) return null;
      if (r is RenderEditable) return r;
      RenderEditable? hit;
      r.visitChildren((c) => hit ??= find(c));
      return hit;
    }

    final r = find(_editorKey.currentContext?.findRenderObject());
    return r != null && r.attached && r.hasSize ? r : null;
  }

  // center: 그 줄을 가운데로(CM scrollIntoView y:'center'), 아니면 화면 밖일 때만 최소 이동
  void _reveal(int pos, {required bool center}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final re = _editable();
      if (re == null || !scroll.hasClients || pos > controller.text.length) return;
      final r = re.getLocalRectForCaret(TextPosition(offset: pos));
      final view = re.size.height;
      final line = _lineHeight;
      double target;
      if (center) {
        target = scroll.offset + r.center.dy - view / 2;
      } else if (r.center.dy - line / 2 < 0) {
        target = scroll.offset + r.center.dy - line / 2;
      } else if (r.center.dy + line / 2 > view) {
        target = scroll.offset + r.center.dy + line / 2 - view;
      } else {
        return;
      }
      scroll.jumpTo(target.clamp(0.0, scroll.position.maxScrollExtent));
    });
  }

  static const double _lineHeight = 13 * 1.75;

  @override
  void dispose() {
    _hold.dispose();
    controller.dispose();
    focusNode.dispose();
    scroll.dispose();
    repaint.dispose();
    super.dispose();
  }
}

int _lineStartOf(String doc, int pos) => pos <= 0 ? 0 : doc.lastIndexOf('\n', pos - 1) + 1;

/// 아웃라인 패널(index.html `#outline`): 머리말 + 줄 번호 + 원문 편집기. 포커스가 안에 있으면 테두리
class OutlinePanel extends StatelessWidget {
  const OutlinePanel({super.key, required this.view, this.onClose});
  final OutlineView view;

  /// 휴대폰 전체 화면: 머리말 「맵으로」 = ⌘\ 닫기(커서 노드를 맵에서 선택)
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final p = MdPalette.of(context);
    final style = mdEditorStyle(p);
    return ListenableBuilder(
      listenable: view,
      builder: (context, child) => Container(
        color: p.surface,
        // 늘 같은 위젯 구조(데코레이션을 넣고 빼면 입력란이 다시 만들어져 입력 연결이 끊긴다)
            foregroundDecoration: BoxDecoration(border: Border.all(color: view.focusNode.hasFocus ? p.focus : Colors.transparent, width: 2)),
        child: child,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
            alignment: Alignment.centerLeft,
            child: Row(children: [
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: '아웃라인', style: TextStyle(fontWeight: FontWeight.bold, color: p.text, fontSize: 13)),
                    const TextSpan(text: ' 원문 그대로 · 맵과 같은 실행 취소'),
                  ]),
                  style: TextStyle(fontSize: 12, color: p.muted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (onClose != null)
                TextButton(
                  key: const ValueKey('outline-close'),
                  onPressed: onClose,
                  style: TextButton.styleFrom(
                    foregroundColor: p.text,
                    minimumSize: const Size(0, 26),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    textStyle: const TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                  ),
                  child: const Text('닫고 맵으로'),
                ),
            ]),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: view.controller,
              builder: (context, _) {
                final gutter = _gutterWidth(view.controller.text, style);
                return Stack(children: [
                  Positioned.fill(
                    child: CustomPaint(
                      key: view._paintKey,
                      painter: _OutlinePainter(view, p, style, gutter),
                    ),
                  ),
                  Positioned.fill(
                    left: gutter + 6, // CM .cm-line padding-left 6px
                    right: 2,
                    child: TextSelectionTheme(
                      data: TextSelectionThemeData(selectionColor: p.accentWeak, cursorColor: p.text),
                      child: Semantics(
                        label: '아웃라인 — 원문',
                        child: KeyedSubtree(
                          key: view._editorKey,
                          child: TextField(
                            controller: view.controller,
                            focusNode: view.focusNode,
                            scrollController: view.scroll,
                            maxLines: null,
                            expands: true,
                            keyboardType: TextInputType.multiline,
                            textInputAction: TextInputAction.newline,
                            textAlignVertical: TextAlignVertical.top,
                            style: style,
                            cursorColor: p.text,
                            autocorrect: false,
                            enableSuggestions: false,
                            smartDashesType: SmartDashesType.disabled,
                            smartQuotesType: SmartQuotesType.disabled,
                            decoration: const InputDecoration.collapsed(hintText: null),
                          ),
                        ),
                      ),
                    ),
                  ),
                ]);
              },
            ),
          ),
        ],
      ),
    );
  }
}

// CM lineNumbers: 최대 줄 번호 자릿수(최소 2) × 글자 폭 + 안쪽 여백(5px·3px), 최소 20px, 오른쪽 테두리 1px
double _gutterWidth(String doc, TextStyle style) {
  final lines = '\n'.allMatches(doc).length + 1;
  final digits = math.max(2, '$lines'.length);
  final tp = TextPainter(text: TextSpan(text: '9' * digits, style: style), textDirection: TextDirection.ltr)..layout();
  return math.max(20.0, tp.width + 8) + 1;
}

/// TextField 뒤: 줄 번호 열, 선택 노드 제목 줄(accent-weak 배경 + 왼쪽 3px accent), 메모 줄(왼쪽 3px accent 45%)
class _OutlinePainter extends CustomPainter {
  _OutlinePainter(this.view, this.p, this.style, this.gutter)
      : super(repaint: Listenable.merge([view.repaint, view.scroll, view.controller]));
  final OutlineView view;
  final MdPalette p;
  final TextStyle style;
  final double gutter;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Rect.fromLTWH(0, 0, gutter, size.height), Paint()..color = p.surface);
    canvas.drawRect(Rect.fromLTWH(gutter - 1, 0, 1, size.height), Paint()..color = p.line);
    final re = view._editable();
    final me = view._paintKey.currentContext?.findRenderObject() as RenderBox?;
    if (re == null || me == null || !me.attached) return;
    final doc = view.controller.text;
    if (re.text?.toPlainText(includeSemanticsLabels: false) != doc) return; // 레이아웃이 아직 이전 원문
    final origin = re.localToGlobal(Offset.zero) - me.localToGlobal(Offset.zero);
    const lh = OutlineView._lineHeight;
    final top = origin.dy, bottom = origin.dy + re.size.height;
    double cy(int pos) => origin.dy + re.getLocalRectForCaret(TextPosition(offset: pos)).center.dy;
    int lineEnd(int from) {
      final i = doc.indexOf('\n', from);
      return i < 0 ? doc.length : i;
    }

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, top, size.width, bottom));
    void band(List<int> points, void Function(Rect r) f) {
      for (final ls in {for (final pt in points) _lineStartOf(doc, math.min(pt, doc.length))}) {
        final r = Rect.fromLTRB(gutter, cy(ls) - lh / 2, size.width, cy(lineEnd(ls)) + lh / 2);
        if (r.bottom >= top && r.top <= bottom) f(r);
      }
    }

    band(view.titleLines, (r) {
      canvas.drawRect(r, Paint()..color = p.accentWeak);
      canvas.drawRect(Rect.fromLTWH(r.left, r.top, 3, r.height), Paint()..color = p.accent);
    });
    band(view.noteLines, (r) => canvas.drawRect(Rect.fromLTWH(r.left, r.top, 3, r.height), Paint()..color = p.accent.withValues(alpha: 0.45)));

    // 보이는 줄만 번호(첫 줄을 이분 탐색)
    final starts = <int>[0];
    for (var i = doc.indexOf('\n'); i >= 0; i = doc.indexOf('\n', i + 1)) {
      starts.add(i + 1);
    }
    var lo = 0, hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (cy(lineEnd(starts[mid])) + lh / 2 < top) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final numStyle = style.copyWith(color: p.faint, fontWeight: FontWeight.normal);
    for (var i = lo; i < starts.length; i++) {
      final y = cy(starts[i]);
      if (y - lh / 2 > bottom) break;
      final tp = TextPainter(text: TextSpan(text: '${i + 1}', style: numStyle), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(gutter - 1 - 3 - tp.width, y - tp.height / 2));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OutlinePainter old) => old.p != p || old.gutter != gutter || old.view != view;
}
