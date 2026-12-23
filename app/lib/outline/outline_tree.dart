// .whmind 아웃라인 = 트리 목록 편집기. 행 = 노드 제목, 들여쓰기 = 깊이, 메모는 행 오른쪽 회색 미리보기.
// 명령은 맵과 같은 core 명령(cmd.*) — 같은 실행 취소 이력. 호스트(컨트롤러)와는 원문 아웃라인과 같은 약속(head·focus·mark·sync)을 쓴다:
// head = 커서 행 노드의 제목 줄 끝(투영 원문 좌표 — wh_session.dart가 실제 좌표를 준다), 맵 선택이 바뀌면 mark로 커서를 옮긴다.
//
// 키(목록): ↑↓ 행 이동 · ← 접기/부모 · → 펼치기/첫 자식 · Enter 아래에 새 노드 · F2 제목 고치기 · 글자 = 제목 새로 쓰기 ·
//   Tab·⇧Tab 들여쓰기·내어쓰기 · ⌥↑↓ 옮기기 · ⌫·Delete 지우기 · ⌘Z·⇧⌘Z 실행 취소 · ⌥Enter 메모 · Esc·F6 맵으로
// 키(제목 입력): Enter 확정 · Esc 취소. 한글 조합 중 Enter는 조합이 끝나면 확정(한 번), Tab·Esc는 입력기에 맡긴다(ime_hold.dart)
import 'dart:async' show scheduleMicrotask;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' hide Clip, titleLines;

import '../doc/wh_session.dart';
import '../input/ime_hold.dart';
import '../input/keymap.dart';
import '../map/deco.dart' show splitDeco, joinTitle;
import '../map/map_view.dart' show CheckBoxMark;
import '../map/title_render.dart' show plainTitle, titleLines;
import '../ui/fonts.dart';
import '../ui/md_highlight.dart' show MdPalette;
import 'md_commands.dart' show isEnter, noModifiers, historyKey, HistoryKey;
import 'outline_view.dart' show OutlineHost, OutlineSurface, nodeAtPos;

typedef OutlineRow = ({MNode n, String id, int depth});

class OutlineTree extends ChangeNotifier implements OutlineSurface {
  OutlineTree(this.host, {this.toast, this.onInput}) {
    focusNode.addListener(_onFocus);
    editor.addListener(_onEditor);
  }

  final OutlineHost host;

  /// 명령 거부 안내(맵과 같은 알림)
  final void Function(String message)? toast;

  /// 제목 입력 글자가 바뀜(미확정 입력 백업 — 맵 입력란과 같다)
  final void Function()? onInput;
  String _lastInput = '';
  @override
  late final focusNode = FocusNode(debugLabel: 'outline-tree', onKeyEvent: _onKey);
  final editFocus = FocusNode(debugLabel: 'outline-tree-edit');
  final editor = TextEditingController();
  final scroll = ScrollController();
  final _hold = ImeHold();
  static const rowHeight = 28.0;

  bool _attached = false;
  bool _focusing = false;
  bool _wasFocused = false;
  bool _wasComposing = false;
  bool _enterAfterIme = false; // 조합 중 Enter(⇧ 없이): 조합이 끝나면 확정(Enter 한 번 = 확정)

  /// 커서 행(노드 id)
  String? cursor;

  /// 제목 입력 중: 고치는 노드 id, 또는 새 노드(그 다음에 넣을 노드 id)
  ({String id, bool fresh})? editing;

  DocSession get _s => host.session();

  @override
  void attach(DocSession s) {
    _attached = true;
    editing = null;
    cursor = s.selection;
    notifyListeners();
  }

  /// 보이는 행(접힌 노드의 하위는 빼고)
  List<OutlineRow> rows() {
    if (!_attached) return const [];
    final s = _s;
    final out = <OutlineRow>[];
    void go(MNode n, int d) {
      final id = s.idOf(n);
      if (id == null) return;
      out.add((n: n, id: id, depth: d));
      if (s.isFolded(n)) return;
      for (final c in n.children) {
        go(c, d + 1);
      }
    }

    go(s.tree, 0);
    return out;
  }

  @override
  void sync(Transaction tr) {
    if (!_attached) return;
    if (cursor != null && _s.nodeOf(cursor!) == null) cursor = _s.selection;
    notifyListeners();
  }

  @override
  bool get composing => editing != null && editor.value.composing.isValid && !editor.value.composing.isCollapsed;
  @override
  bool get hasFocus => focusNode.hasFocus || _focusing;
  @override
  int get head {
    if (!_attached) return 0;
    final n = cursor == null ? null : _s.nodeOf(cursor!);
    return n == null || n.virtual ? 0 : n.headSpan.end;
  }

  @override
  void focus([int? head]) {
    if (!_attached) return;
    if (head != null) cursor = _s.idOf(nodeAtPos(_s.tree, head)) ?? cursor;
    if (!focusNode.hasFocus) {
      _focusing = true;
      focusNode.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusing = false);
    }
    notifyListeners();
    _reveal();
  }

  /// 맵 선택이 바뀜: 목록에 포커스가 없으면 커서를 그 노드로(포커스가 있으면 사용자가 움직이는 커서가 우선)
  @override
  void mark(MNode? n, bool scroll) {
    if (!_attached || n == null || focusNode.hasFocus) return;
    cursor = _s.idOf(n) ?? cursor;
    notifyListeners();
    if (scroll) _reveal();
  }

  @override
  void measure() {}

  void _onFocus() {
    _focusing = false;
    final f = focusNode.hasFocus;
    if (f == _wasFocused) return;
    _wasFocused = f;
    // 포커스를 떠나도 입력은 확정하지 않는다(대화상자·다른 패널로 갔다 돌아와 이어 쓰게) — 저장·Enter·다른 행 누르기에서 확정,
    // 그 전까지는 미확정 입력으로 저장 확인·백업에 든다
    notifyListeners();
    if (!f) host.blur();
  }

  void _onEditor() {
    if (editing != null && editor.text != _lastInput) {
      _lastInput = editor.text;
      onInput?.call();
    }
    final c = composing;
    if (c == _wasComposing) return;
    _wasComposing = c;
    notifyListeners();
    if (!c && _enterAfterIme) {
      _enterAfterIme = false;
      scheduleMicrotask(() {
        if (editing != null && !composing) _commit();
      });
    }
  }

  // ---------- 커서 ----------
  void _moveTo(String id) {
    cursor = id;
    notifyListeners();
    _reveal();
    host.cursor(false); // 맵 선택도 그 노드로
  }

  /// 행 누름: 커서·포커스. 두 번 누르면 제목 고치기
  void tapRow(String id, {bool edit = false}) {
    if (editing != null && !_commit()) return;
    focus();
    _moveTo(id);
    if (edit) beginEdit();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!scroll.hasClients) return;
      final i = rows().indexWhere((r) => r.id == cursor);
      if (i < 0) return;
      final top = i * rowHeight, view = scroll.position.viewportDimension;
      final off = scroll.offset;
      double? to;
      if (top < off) to = top;
      if (top + rowHeight > off + view) to = top + rowHeight - view;
      if (to != null) scroll.jumpTo(to.clamp(0.0, scroll.position.maxScrollExtent));
    });
  }

  // ---------- 제목 입력 ----------
  /// 커서 노드 제목 고치기. seed면 그 글자로 새로 쓴다
  void beginEdit([String? seed]) {
    final n = cursor == null ? null : _s.nodeOf(cursor!);
    if (n == null) return;
    final t = seed ?? splitDeco(n).visible;
    _openEditor((id: cursor!, fresh: false), t);
  }

  /// 커서 다음에 새 노드(루트면 첫 자식으로)
  void beginNew() {
    if (cursor == null) return;
    _openEditor((id: cursor!, fresh: true), '');
  }

  void _openEditor(({String id, bool fresh}) e, String text) {
    editing = e;
    editor.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => editFocus.requestFocus());
    _reveal();
  }

  /// 미확정 제목이 있으면 확정. 명령이 거부되면 입력을 그대로 두고 false(저장 전 확정 — 맵의 commitTitle과 같은 약속)
  bool commitPending() => editing == null || _commit();

  /// 미확정 제목(없으면 null): 고치는 노드 또는 새 노드를 넣을 기준 노드 + 글
  ({String id, bool fresh, String text})? get draft {
    final e = editing;
    return e == null ? null : (id: e.id, fresh: e.fresh, text: editor.text);
  }

  /// 떠 있는 토픽(루트처럼 Enter = 자식)
  bool isFloat(String id) {
    final s = _s;
    return s is WhSession && s.floatOf(id) != null;
  }

  bool _commit() {
    final e = editing;
    if (e == null) return true;
    editing = null;
    final title = titleLines(editor.text.replaceAll('\r', ''));
    final s = _s;
    cmd.CmdResult? r;
    if (e.fresh) {
      if (title.isNotEmpty) {
        final at = s.nodeOf(e.id);
        r = at == null || at.parent == null || isFloat(e.id) ? cmd.addChild(s, e.id, title) : cmd.addSibling(s, e.id, title, true); // 떠 있는 토픽도 루트처럼 자식(맵과 같게)
      }
    } else {
      final n = s.nodeOf(e.id);
      final d = n == null ? null : splitDeco(n);
      if (n != null && title.isNotEmpty && title != d!.visible) r = cmd.rename(s, e.id, joinTitle(title, d.raw));
    }
    if (r is cmd.CmdFail) {
      editing = e; // 거부되면 입력을 닫지 않는다(입력 보존)
      toast?.call(r.userMessage);
      notifyListeners();
      return false;
    }
    _lastInput = '';
    onInput?.call(); // 입력이 끝났다 — 명령이 없었어도(같은 제목) 백업의 미확정 제목을 정리
    _after(r);
    return true;
  }

  void _cancel() {
    editing = null;
    _lastInput = '';
    onInput?.call(); // 백업한 미확정 제목을 지운다(취소한 글이 복구되지 않게)
    notifyListeners();
    focusNode.requestFocus();
  }

  void _after(cmd.CmdResult? r) {
    if (r is cmd.CmdOk) cursor = r.focusId;
    if (r is cmd.CmdFail) toast?.call(r.userMessage);
    notifyListeners();
    if (focusNode.hasFocus || editFocus.hasFocus) {
      focusNode.requestFocus();
      _reveal();
      host.cursor(false);
    }
  }

  // ---------- 키 ----------
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent || !_attached) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    final plainEnter = isEnter(e) && !k.isAltPressed && !k.isMetaPressed && !k.isControlPressed && !k.isShiftPressed;
    if (composing) {
      if (!imeKeys.contains(e.logicalKey)) return KeyEventResult.ignored;
      _hold.hold(e.physicalKey);
      if (e is KeyDownEvent && plainEnter) _enterAfterIme = true;
      return KeyEventResult.skipRemainingHandlers;
    }
    // 웹: 조합을 끝낸 Enter keydown이 조합이 끝난 뒤에 온다 — 그 Enter가 확정(한 번)
    if (e is KeyDownEvent && plainEnter && editing != null && _hold.held(e)) {
      _enterAfterIme = false;
      _commit();
      return KeyEventResult.handled;
    }
    if (_hold.held(e)) return KeyEventResult.handled;
    final key = e.logicalKey;
    final plain = !k.isAltPressed && !k.isMetaPressed && !k.isControlPressed;
    if (editing != null) {
      if (isEnter(e) && plain && !k.isShiftPressed) {
        _commit();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape) {
        _cancel();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.tab) return KeyEventResult.handled; // 포커스 이동 없이
      return KeyEventResult.ignored; // 입력란 기본 동작
    }
    final s = _s;
    final id = cursor ?? s.selection;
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
      if (noModifiers()) beginNew();
      return KeyEventResult.handled;
    }
    final hk = historyKey(e);
    if (hk != null) {
      final done = switch (hk) {
        HistoryKey.undo => cmd.undo(s),
        HistoryKey.redo => cmd.redo(s),
      };
      if (done) _after(cmd.CmdOk(true, s.selection));
      return KeyEventResult.handled;
    }
    final rs = rows();
    final i = rs.indexWhere((r) => r.id == id);
    final n = s.nodeOf(id);
    if (n == null || i < 0) return KeyEventResult.ignored;
    if (k.isAltPressed && !k.isMetaPressed && !k.isControlPressed && !k.isShiftPressed) {
      if (key == LogicalKeyboardKey.arrowUp) return _did(cmd.moveUp(s, id));
      if (key == LogicalKeyboardKey.arrowDown) return _did(cmd.moveDown(s, id));
    }
    if (key == LogicalKeyboardKey.tab && plain) return _did(k.isShiftPressed ? cmd.outdent(s, id) : cmd.indent(s, id));
    // 글자 = 제목 새로 쓰기(맵의 바로 편집과 같다). ⇧ 글자(대문자·문장부호)도
    final ch = e.character;
    if (plain && ch != null && ch.isNotEmpty && ch.runes.every((r) => r >= 0x20 && r != 0x7f)) {
      beginEdit(ch);
      return KeyEventResult.handled;
    }
    if (!noModifiers()) return KeyEventResult.ignored;
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        if (i > 0) _moveTo(rs[i - 1].id);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        if (i + 1 < rs.length) _moveTo(rs[i + 1].id);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        if (n.children.isNotEmpty && !s.isFolded(n)) {
          s.toggleFold(id);
          host.cursor(false);
          notifyListeners();
        } else if (n.parent != null) {
          _moveTo(s.idOf(n.parent!)!);
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        if (s.isFolded(n)) {
          s.toggleFold(id);
          host.cursor(false);
          notifyListeners();
        } else if (n.children.isNotEmpty) {
          _moveTo(s.idOf(n.children.first)!);
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f2:
        beginEdit();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.backspace || LogicalKeyboardKey.delete:
        if (n.parent == null) return KeyEventResult.handled;
        return _did(cmd.remove(s, id));
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _did(cmd.CmdResult r) {
    _after(r);
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _hold.dispose();
    focusNode.dispose();
    editFocus.dispose();
    editor.dispose();
    scroll.dispose();
    super.dispose();
  }
}

/// 트리 아웃라인 패널: 머리말 + 행 목록. 포커스가 안에 있으면 테두리
class OutlineTreePanel extends StatelessWidget {
  const OutlineTreePanel({super.key, required this.view, this.onClose, this.touch = false});
  final bool touch; // 화면 키보드 「완료」로 확정(하드웨어 Enter는 OutlineTree._onKey)
  final OutlineTree view;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final p = MdPalette.of(context);
    return ListenableBuilder(
      listenable: view,
      builder: (context, _) {
        final rs = view.rows();
        final s = view._attached ? view._s : null;
        return Container(
          color: p.surface,
          foregroundDecoration: BoxDecoration(border: Border.all(color: view.focusNode.hasFocus ? p.focus : Colors.transparent, width: 2)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
                      const TextSpan(text: ' 노드 목록 · 맵과 같은 실행 취소'),
                    ]),
                    style: TextStyle(fontSize: 12, color: p.muted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (onClose != null)
                  TextButton(key: const ValueKey('outline-close'), onPressed: onClose, child: Text('닫고 맵으로', style: TextStyle(color: p.text, fontSize: 13))),
              ]),
            ),
            Expanded(
              child: Focus(
                focusNode: view.focusNode,
                child: Semantics(
                  label: '아웃라인 — 노드 목록',
                  container: true,
                  child: Builder(builder: (context) {
                    // 새 노드 입력 = 커서 행 바로 아래의 임시 행
                    final e = view.editing;
                    // 루트에서 Enter = 마지막 자식으로 들어가므로 목록 끝에 보인다
                    var at = e == null || !e.fresh ? -1 : (rs.isNotEmpty && rs.first.id == e.id ? rs.length - 1 : rs.indexWhere((r) => r.id == e.id));
                    // 떠 있는 토픽도 루트처럼 마지막 자식으로 들어가므로 그 하위 행 끝에
                    if (at > 0 && view.isFloat(e!.id)) {
                      final d = rs[at].depth;
                      while (at + 1 < rs.length && rs[at + 1].depth > d) {
                        at++;
                      }
                    }
                    return ListView.builder(
                      key: const ValueKey('outline-tree'),
                      controller: view.scroll,
                      itemExtent: OutlineTree.rowHeight,
                      itemCount: rs.length + (at >= 0 ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (at >= 0 && i == at + 1) return _fresh(p, rs.firstWhere((r) => r.id == e!.id)); // 깊이는 기준 노드로
                        return _row(context, p, s!, rs[at >= 0 && i > at ? i - 1 : i]);
                      },
                    );
                  }),
                ),
              ),
            ),
          ]),
        );
      },
    );
  }

  ValueChanged<String>? get _submit => !touch ? null : (_) {
        if (!view.commitPending()) view.editFocus.requestFocus(); // 거부되면 입력란에 그대로
      };

  Widget _row(BuildContext context, MdPalette p, DocSession s, OutlineRow r) {
    final isCur = r.id == view.cursor;
    final e = view.editing;
    final editingThis = e != null && !e.fresh && e.id == r.id;
    final title = plainTitle(r.n).replaceAll('\n', ' ');
    final ck = r.n.checked;
    final note = notePreview(s.noteOf(r.n));
    final folded = s.isFolded(r.n);
    final hasKids = r.n.children.isNotEmpty;
    final text = _text(p, r.depth);
    Widget line(Widget child, int depth) => Padding(
          padding: EdgeInsets.only(left: 8.0 + depth * 16, right: 8),
          child: Row(children: [
            SizedBox(width: 14, child: Text(hasKids ? (folded ? '▸' : '▾') : '', style: TextStyle(fontSize: 13, color: p.muted))),
            Expanded(child: child),
          ]),
        );
    final editorField = TextField(
      key: const ValueKey('outline-tree-edit'),
      controller: view.editor,
      focusNode: view.editFocus,
      style: text,
      cursorColor: p.text,
      autocorrect: false,
      enableSuggestions: false,
      onSubmitted: _submit,
      decoration: const InputDecoration.collapsed(hintText: null),
    );
    final rowWidget = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => view.tapRow(r.id),
      onDoubleTap: () => view.tapRow(r.id, edit: true),
      child: Container(
        color: isCur ? p.accentWeak : null,
        alignment: Alignment.centerLeft,
        child: line(
          editingThis
              ? editorField
              : Row(children: [
                  if (ck != null) Padding(padding: const EdgeInsets.only(right: 6), child: CheckBoxMark(checked: ck, size: 13, color: p.muted, fill: p.accent, onFill: p.surface)),
                  Flexible(child: Text(title.isEmpty ? ' ' : title, style: ck == true ? text.copyWith(color: p.muted) : text, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (note.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Flexible(child: Text(note, style: TextStyle(fontSize: 12, color: p.muted), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ],
                ]),
          r.depth,
        ),
      ),
    );
    return Semantics(
      selected: isCur,
      label: '${ck == null ? '' : ck ? '완료한 할 일, ' : '할 일, '}$title, ${r.depth + 1}단계${folded ? ', 접힘' : ''}${note.isNotEmpty ? ', 메모 있음' : ''}',
      excludeSemantics: !editingThis,
      button: !editingThis,
      onTap: editingThis ? null : () => view.tapRow(r.id),
      customSemanticsActions: editingThis ? null : {const CustomSemanticsAction(label: '제목 고치기'): () => view.tapRow(r.id, edit: true)},
      child: rowWidget,
    );
  }

  TextStyle _text(MdPalette p, int depth) =>
      TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 13, color: p.text, fontWeight: depth == 0 ? FontWeight.bold : null);

  /// 새 노드 입력 행(루트 아래면 첫 단계, 아니면 같은 단계)
  Widget _fresh(MdPalette p, OutlineRow after) {
    final depth = after.n.parent == null || view.isFloat(after.id) ? after.depth + 1 : after.depth;
    return Container(
      key: const ValueKey('outline-tree-new'),
      color: p.accentWeak,
      alignment: Alignment.centerLeft,
      padding: EdgeInsets.only(left: 8.0 + depth * 16 + 14, right: 8),
      child: Semantics(
        label: '새 노드 제목',
        child: TextField(
          controller: view.editor,
          focusNode: view.editFocus,
          style: _text(p, depth),
          cursorColor: p.text,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: _submit,
          decoration: const InputDecoration.collapsed(hintText: null),
        ),
      ),
    );
  }
}

/// 메모 미리보기 한 줄: 첫 글 줄, 그림 ![](…)은 「🖼 그림」, 링크 [글](주소)는 글만(원문 주소를 늘어놓지 않는다)
String notePreview(String note) {
  final line = note.split('\n').map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => '');
  return line
      .replaceAllMapped(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), (m) => '🖼 ${m[1]!.isEmpty ? '그림' : m[1]}')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!);
}
