// 메모 드로어: 연 노드의 메모 원문을 별도 입력란으로 편집하고, Esc·⌘Enter·⌥Enter·적용 버튼으로만
// setNote 1회 적용한다(세션 이력 한 단계). 포커스가 드로어 밖으로 나가도 적용하지 않고 초안을 연 채 둔다(조합 중 클릭·의도치 않은 이력 방지).
// 드로어는 연 노드에 고정된다(맵 선택이 바뀌어도 그대로). 드로어 안의 ⌘Z는 그 입력란만(적용 전 편집). 드로어 전용
// CodeMirror history()를 쓴다: core의 DocState(CM EditorState·history 포팅)에 입력란 변화를 아웃라인과 같은 규칙으로 넣는다.
// Enter·⇧Enter·Tab·⇧Tab·Backspace(목록 기호)·⇧⌘K·⌘[·⌘]는 아웃라인과 같은 CodeMirror 명령 포팅(md_commands.dart), 한글 조합 중에는 키를 처리하지 않는다.
// 아웃라인과 함께 열리면 그 위에 겹친다: 호스트가 같은 자리에 OutlinePanel 위로 NotePanelView를 쌓는다(닫히면 빈 위젯).
library;

import 'package:material_ui/material_ui.dart';
import '../ui/fonts.dart';
import '../ui/help_table.dart' show keyLabel;
import 'package:flutter/services.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' show ChangeSpec, DocState, Sel, DocSession;
// 바렐은 이력 명령을 세션용 cmd.undo·redo로만 내보낸다. 드로어 초안은 세션 밖 DocState라 CM undo·redo를 직접 쓴다
// ignore: implementation_imports
import 'package:mindmap_core/src/doc/cm/history.dart' as cm show redo, undo;

import '../doc/wh_session.dart';
import '../input/ime_hold.dart';
import '../input/keymap.dart';
import '../map/title_render.dart';
import '../outline/md_commands.dart';
import '../outline/outline_view.dart' show inputTransaction, selOfValue;
import '../ui/md_highlight.dart';

enum NoteFrom { map, outline }

/// 앱 조정자가 넘기는 메모 호스트
abstract interface class NoteHost {
  DocSession session();
  void toast(String msg);

  /// 닫힌 뒤 포커스를 연 곳으로(아웃라인이면 열기 직전 커서)
  void closed(NoteFrom from, bool refocus);
  void stateChanged();

  /// 초안이 바뀜(백업 큐)
  void edited();
}

class NotePanel extends ChangeNotifier {
  NotePanel(this.host) {
    controller.addListener(_onValue);
  }

  final NoteHost host;
  NoteFrom from = NoteFrom.map;
  String targetId = '';

  /// 머리말 「메모 — 제목」, 적용 버튼 문구, 입력란 이름(aria-label)
  String title = '메모';

  /// .whmind 문서의 메모인가(목록·제목도 메모로 남는다 — 새 노드를 만들지 않음)
  bool tree = false;
  String button = '적용하고 닫기';
  String label = '';

  final controller = MdTextController();
  late final focusNode = FocusNode(debugLabel: 'note', onKeyEvent: _onKey);
  final _hold = ImeHold();

  String _original = '';
  bool _orphan = false; // 대상 노드가 사라져 적용할 수 없다고 알린 뒤(한 번 더 닫으면 버린다)
  bool _open = false;
  int _serial = 0; // 열 때마다 새 입력란(드로어 안 실행 취소 이력을 새로)
  bool _focusWithin = false;
  bool _focusing = false;
  bool _wasComposing = false;
  DocState _doc = DocState.create('');
  TextEditingValue _synced = TextEditingValue.empty;
  bool _applying = false;

  bool get open => _open;
  bool get composing => _open && controller.value.composing.isValid && !controller.value.composing.isCollapsed;
  bool get hasFocus => _open && (_focusWithin || _focusing);

  void focus() {
    if (!_open) return;
    _focusing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusing = false;
      if (_open) focusNode.requestFocus();
    });
    focusNode.requestFocus();
  }

  /// 적용 전 초안(열려 있을 때)
  String get draft => _open ? controller.text : '';
  bool get changed => _open && draft != _original;

  /// 백업에서 복구한 초안을 넣는다
  void setDraft(String text) {
    if (!_open) return;
    _apply(_doc.update(changes: ChangeSpec(from: 0, to: _doc.doc.length, insert: text), selection: Sel(text.length)).state);
  }

  /// 연 노드에 고정. 이미 열려 있으면(적용 전 초안) 덮어쓰지 않는다 — 호출부가 그 드로어로 포커스를 보낸다
  bool show(String id, NoteFrom from) {
    if (_open) return false;
    final s = host.session();
    final n = s.nodeOf(id);
    if (n == null) return false;
    targetId = id;
    this.from = from;
    _orphan = false;
    _original = s.noteOf(n);
    tree = s is WhSession;
    button = from == NoteFrom.outline ? '적용하고 아웃라인으로' : '적용하고 닫기';
    final name = plainTitle(n).replaceAll('\n', ' ');
    title = '메모 — $name';
    label = '$name 메모';
    _serial++;
    _doc = DocState.create(_original, selection: Sel(_original.length));
    _set();
    _open = true;
    notifyListeners();
    host.stateChanged();
    focus();
    return true;
  }

  /// 적용하지 않고 닫는다(다른 문서를 열 때만)
  void discard() {
    _close();
    host.stateChanged();
  }

  /// 적용하고 닫기: 바뀌었으면 setNote 1회. 거부되면 드로어를 연 채 알림(입력 보존)
  bool apply(bool refocus) {
    if (!_open) return false;
    final md = controller.text;
    final s = host.session();
    if (md != _original && !_orphan) {
      if (s.nodeOf(targetId) == null) {
        // 맵·아웃라인에서 대상 노드를 지웠다: 적용할 곳이 없다. 내용을 옮길 기회를 주고 한 번 더 닫으면 버린다
        _orphan = true;
        host.toast('메모를 연 노드가 지워져 적용하지 못했습니다. 내용을 복사한 뒤 한 번 더 닫으면 버립니다.');
        return false;
      }
      // 실시간: 여는 사이 다른 기기가 같은 메모를 고쳤다 — 결정대로 나중 것(내 것)이 이기지만 알린다(⌘Z는 내 것만 되돌려 그 메모로)
      final remote = s.noteOf(s.nodeOf(targetId)!) != _original;
      final r = cmd.setNote(s, targetId, md);
      if (r is cmd.CmdFail) {
        host.toast(r.userMessage);
        return false;
      }
      if (remote) host.toast('메모를 여는 사이 다른 기기에서 이 메모를 고쳤습니다. 지금 적용한 메모로 바꿨습니다(${keyLabel('⌘Z')}로 되돌리면 그 메모로).');
    }
    _close();
    host.stateChanged();
    host.closed(from, refocus);
    return true;
  }

  void _close() {
    if (focusNode.hasFocus) focusNode.unfocus();
    _open = false;
    _focusWithin = false;
    _focusing = false;
    notifyListeners();
  }

  void _setFocusWithin(bool f) {
    if (f == _focusWithin) return;
    _focusWithin = f;
    if (f) _focusing = false;
    notifyListeners();
  }

  // 초안 상태 → 입력란
  void _set() {
    final sel = _doc.selection;
    final v = TextEditingValue(text: _doc.doc, selection: TextSelection(baseOffset: sel.anchor, extentOffset: sel.head));
    _applying = true;
    try {
      controller.value = v;
    } finally {
      _applying = false;
    }
    _synced = v;
  }

  // 드로어 명령(Enter·Tab·실행 취소·초안 복구)의 결과 상태
  void _apply(DocState next) {
    final changed = next.doc != _doc.doc;
    _doc = next;
    _set();
    if (changed) host.edited();
  }

  void _onValue() {
    if (!_open || _applying) return;
    final v = controller.value, old = _synced;
    _synced = v;
    if (v.text == old.text) {
      final sel = selOfValue(v);
      if (sel != null && !_doc.selection.eq(sel)) _doc = _doc.update(selection: sel, userEvent: 'select').state;
    } else {
      _doc = inputTransaction(_doc, old, v).state;
      if (_doc.doc != v.text) _set(); // CR 정규화(CM 문서에는 CR이 없다)
      host.edited();
    }
    final c = composing;
    if (c != _wasComposing) {
      _wasComposing = c;
      notifyListeners(); // 호스트 힌트(조합 중 「⌘/」 숨김)·busy
    }
  }

  void _local(TextEditResult r) {
    if (r.changes.isEmpty) return;
    _apply(_doc.update(changes: r.changes, selection: Sel(r.anchor, r.head), userEvent: r.userEvent).state);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent || !_open) return KeyEventResult.ignored;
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
    if ((key == LogicalKeyboardKey.escape && noModifiers()) || (isEnter(e) && modOnly() && !k.isShiftPressed) || keymap.hits(Cmd.note, e)) {
      apply(true);
      return KeyEventResult.handled;
    }
    if (isEnter(e) && noModifiers()) {
      _local(insertNewlineContinueMarkup(doc, a, h) ?? newlineAndIndent(doc, a, h));
      return KeyEventResult.handled;
    }
    if (isEnter(e) && k.isShiftPressed && !k.isAltPressed && !k.isMetaPressed && !k.isControlPressed) {
      _local(newlineAndIndent(doc, a, h));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab && !k.isAltPressed && !k.isMetaPressed && !k.isControlPressed) {
      _local(k.isShiftPressed ? indentLess(doc, a, h) : indentMore(doc, a, h));
      return KeyEventResult.handled;
    }
    // 드로어 안 ⌘Z·⇧⌘Z: 이 입력란 이력만(전역 단축키로 새지 않게 여기서 처리)
    switch (historyKey(e)) {
      case HistoryKey.undo:
        cm.undo(_doc, (tr) => _apply(tr.state));
        return KeyEventResult.handled;
      case HistoryKey.redo:
        cm.redo(_doc, (tr) => _apply(tr.state));
        return KeyEventResult.handled;
      case null:
        final r = editKey(e, doc, a, h);
        if (r == null) return KeyEventResult.ignored;
        _local(r);
        return KeyEventResult.handled;
    }
  }

  @override
  void dispose() {
    _hold.dispose();
    controller.dispose();
    focusNode.dispose();
    super.dispose();
  }
}

/// 메모 드로어(index.html `#note`). 닫혀 있으면 빈 위젯 — 아웃라인 위에 겹쳐 둔다
class NotePanelView extends StatelessWidget {
  const NotePanelView({super.key, required this.note});
  final NotePanel note;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: note,
      builder: (context, _) {
        if (!note.open) return const SizedBox.shrink();
        final p = MdPalette.of(context);
        final mono = TextStyle(fontFamily: 'Menlo', fontFamilyFallback: const ['SF Mono', 'Consolas', 'Roboto Mono', 'monospace', ...monoKoFallback], fontSize: 11, color: p.muted);
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: note._setFocusWithin,
          child: Container(
            color: p.surface,
            // 늘 같은 위젯 구조(데코레이션을 넣고 빼면 입력란이 다시 만들어져 입력 연결이 끊긴다)
            foregroundDecoration: BoxDecoration(border: Border.all(color: note._focusWithin ? p.focus : Colors.transparent, width: 2)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
                  child: Row(children: [
                    Flexible(
                      child: Text(note.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: p.text)),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => note.apply(true),
                      style: TextButton.styleFrom(
                        foregroundColor: p.text,
                        minimumSize: const Size(0, 26),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        textStyle: const TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 13), // 버튼 textStyle은 테마 글꼴을 물려받지 않는다
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                      ),
                      child: Text(note.button),
                    ),
                    const SizedBox(width: 8),
                    Text('Esc', style: TextStyle(fontSize: 11, color: p.faint)),
                  ]),
                ),
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.all(12),
                    decoration: BoxDecoration(border: Border.all(color: p.focus, width: 2), borderRadius: BorderRadius.circular(8)),
                    clipBehavior: Clip.antiAlias,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: TextSelectionTheme(
                      data: TextSelectionThemeData(selectionColor: p.accentWeak, cursorColor: p.text),
                      child: Semantics(
                        label: note.label,
                        child: TextField(
                          key: ValueKey(note._serial),
                          controller: note.controller,
                          focusNode: note.focusNode,
                          maxLines: null,
                          expands: true,
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.newline,
                          textAlignVertical: TextAlignVertical.top,
                          style: mdEditorStyle(p),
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Text.rich(
                    TextSpan(children: [
                      const TextSpan(text: '마크다운 그대로 · 표·코드블록 가능 · '),
                      TextSpan(text: '- 항목', style: mono),
                      const TextSpan(text: '·'),
                      TextSpan(text: '## 제목', style: mono),
                      TextSpan(text: note.tree ? '도 메모로 남음(노드는 맵에서 Tab)' : '은 닫을 때 새 노드'),
                    ]),
                    style: TextStyle(fontSize: 12, color: p.muted),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
