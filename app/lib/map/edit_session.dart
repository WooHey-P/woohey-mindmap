// 제목 입력 세션: 앱이 가진 TextField 하나. armed(투명) → replace/append(보이는 편집) · pending(새 노드).
// 종료 결과(명령 1회 / 원복 / 임시 노드 제거)는 여기서 판정하고 데이터 변경은 cmd.*로만 한다.
// 한글 조합은 TextEditingValue.composing으로 본다. 조합 중 키는 플랫폼(입력기)으로 보내 조합만 끝내게 한다
// (KeyEventResult.skipRemainingHandlers: 앱 단축키·Tab 포커스 이동은 막고 입력기에는 간다).
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' hide Clip, Path, Range, titleLines;

import '../input/ime_hold.dart';
import 'map_view.dart';
import '../ui/fonts.dart';
import 'title_render.dart';

enum EditMode { armed, replace, append, pending }

enum PendingHow { child, after, before, parent }

enum FinishHow { enter, tab, blur }

/// pending 입력의 대상. parent(⌘Enter): anchorId = 첫 대상, range = 대상 범위(없으면 노드 하나), wrap = 대상 수
class PendingSpec extends Pending {
  final PendingHow how;
  final String anchorId;
  final String prevSel;
  final bool unfolded;
  final RangeSel? range;
  const PendingSpec({
    required super.parentId,
    required super.index,
    super.wrap,
    required this.how,
    required this.anchorId,
    required this.prevSel,
    required this.unfolded,
    this.range,
  });
}

abstract interface class EditHost {
  Session session();

  /// (투영)·선택·입력란 위치 갱신. reproject 기본 true
  void render(bool scroll, [bool reproject = true]);
  void toast(String msg);

  /// 힌트·+ 버튼
  void stateChanged();

  /// 가상 루트(파일명)는 제목 입력 불가
  bool canArm();
}

bool _isEnter(LogicalKeyboardKey k) => k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter;

class EditSession extends ChangeNotifier {
  final EditHost host;
  final controller = TextEditingController();
  final focusNode = FocusNode(debugLabel: 'title-input');
  EditMode mode = EditMode.armed;
  bool composing = false;
  PendingSpec? pending;

  /// 조합을 끝내는 데 쓴 키. 그 키를 뗄 때까지 같은 키의 keydown(반복·늦게 온 keydown)은 명령이 아니다
  final _hold = ImeHold();
  bool _quiet = false; // 우리가 일으킨 포커스 잃음은 종료 처리하지 않는다
  int _pauses = 0; // 모달(도움말·파일 전환 대화상자) 동안 일시 정지: 포커스를 잃어도 확정하지 않는다
  TextSelection? _savedSel;
  String _target = ''; // replace·append 대상
  String _initial = ''; // 입력란에 처음 넣은 글자(그대로면 확정해도 명령 없음 — NBSP 등 원문 보존)
  bool _setting = false;
  bool _typed = false; // armed 입력란에 글자가 들어와 시작한 편집(하드웨어 키보드로 쓰는 중)

  /// 터치 기기에서 화면 키보드를 띄울 편집인가: 도구줄·두 번 탭·Tab·Enter처럼 명시적으로 시작한 편집.
  /// armed와 글자 입력으로 시작한 편집은 띄우지 않는다(하드웨어 키보드 입력·한글 조합은 그대로)
  bool get softKeyboard => editing && !_typed;

  EditSession(this.host) {
    controller.addListener(_onChange);
    focusNode.addListener(_onFocus);
  }

  @override
  void dispose() {
    _hold.dispose();
    controller.dispose();
    focusNode.dispose();
    super.dispose();
  }

  bool get editing => mode != EditMode.armed;

  /// 편집 중인 기존 노드 id(replace·append). 화면 위치·이름은 선택이 아니라 이것을 따른다
  String get target => mode == EditMode.replace || mode == EditMode.append ? _target : host.session().selection;

  void _onFocus() {
    if (focusNode.hasFocus) return;
    _hold.release();
    if (_quiet || _pauses > 0 || mode == EditMode.armed) return;
    finish(FinishHow.blur);
  }

  void _onChange() {
    if (_setting) return;
    final v = controller.value;
    final c = v.isComposingRangeValid;
    if (c && !composing) {
      composing = true;
      _armedToReplace();
      host.stateChanged();
    } else if (!c && composing) {
      composing = false;
      host.stateChanged();
    }
    // 선택 상태에서 글자가 들어오면 기존 제목을 새로 쓰기 시작(입력란은 비어 있으므로 그대로 대체)
    if (mode == EditMode.armed && v.text.isNotEmpty) _armedToReplace();
    notifyListeners();
  }

  void _set(String text) {
    _setting = true;
    controller.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    _setting = false;
    // 새 값에는 조합 구간이 없다(취소·확정이 조합 중에 값을 바꿔도 composing이 남지 않게 — 남으면 맵 탭·도구줄·⌘O가 막힌다)
    if (composing) {
      composing = false;
      host.stateChanged();
    }
    notifyListeners();
  }

  /// 키가 명령이 되면 안 되는가: 조합 중, 조합을 끝낸 키를 아직 누르고 있음(반복 포함), Enter·Tab 길게 누르기.
  /// null이면 명령으로 봐도 된다. 조합 중이면 모든 키를 입력기로(skipRemainingHandlers)
  KeyEventResult? swallow(KeyEvent e) {
    if (e is KeyUpEvent) return null;
    if (composing || controller.value.isComposingRangeValid) {
      if (imeKeys.contains(e.logicalKey)) _hold.hold(e.physicalKey);
      return KeyEventResult.skipRemainingHandlers;
    }
    if (_hold.held(e)) return KeyEventResult.handled;
    if (e is KeyRepeatEvent && (_isEnter(e.logicalKey) || e.logicalKey == LogicalKeyboardKey.tab)) return KeyEventResult.handled;
    return null;
  }

  /// 선택 노드에 투명 입력란을 건다. focus=false면 포커스는 건드리지 않는다(재탈취 금지)
  void arm(bool focus) {
    _setMode(EditMode.armed);
    _set('');
    if (focus) this.focus();
  }

  /// 모달이 포커스를 가져가는 동안 편집을 일시 정지한다: 초안·캐럿·모드(pending 포함)·선택을 그대로 두고 포커스를 잃어도 확정하지 않는다.
  /// 짝 맞춘 resume에서 같은 자리로 돌아온다(겹쳐 불러도 된다)
  void pause() {
    if (_pauses++ > 0) return;
    _savedSel = controller.selection;
  }

  /// focusLeft: 사용자가 모달 뒤 상단 바를 골랐다 — 평소 blur 규칙대로 끝낸다
  void resume({bool focusLeft = false}) {
    if (_pauses == 0 || --_pauses > 0) return;
    final r = _savedSel;
    _savedSel = null;
    if (!editing) return; // 모달 안에서 확정·취소됐다(저장·전환)
    if (focusLeft) {
      finish(FinishHow.blur);
      return;
    }
    focus();
    if (r != null && r.isValid && r.end <= controller.text.length) controller.selection = r;
  }

  void focus() {
    if (!focusNode.hasFocus) focusNode.requestFocus();
    // 캐럿이 없으면 글자가 들어가지 않는다 → 입력란 끝으로
    if (!controller.selection.isValid) controller.selection = TextSelection.collapsed(offset: controller.text.length);
  }

  void _setMode(EditMode m) {
    mode = m;
    notifyListeners();
    host.stateChanged();
  }

  void _armedToReplace() {
    if (mode != EditMode.armed) return;
    _typed = true;
    _target = host.session().selection;
    _initial = '';
    _setMode(EditMode.replace);
    host.render(false, false);
  }

  /// 새 맵: 루트 제목 입력란을 바로 보이게(비어 있는 입력란, 글자는 새로 쓰기)
  void beginReplace() {
    if (!host.canArm()) return;
    _typed = false;
    _target = host.session().selection;
    _initial = '';
    _set('');
    _setMode(EditMode.replace);
    host.render(false, false);
    focus();
  }

  /// 지금 입력란 글자(원문 그대로 — 백업용)
  String get draft => _raw();

  /// 백업에서 복구한 미확정 입력을 넣고 끝에 커서
  void setDraft(String text) => _set(text);

  /// F2·Space·더블클릭: 기존 제목 끝 커서
  void beginAppend() {
    final s = host.session();
    if (!host.canArm()) return;
    _typed = false;
    _target = s.selection;
    _set(s.selectedNode.title);
    _initial = _raw();
    _setMode(EditMode.append);
    host.render(false, false);
    focus();
  }

  /// Tab·Enter·⇧Enter·+ 버튼·⌘Enter(부모): 맵 투영에만 빈 노드를 넣고 입력. 루트의 형제는 자식으로, 루트의 부모는 없음
  void beginPending(PendingHow how) {
    final s = host.session();
    final sel = s.selectedNode;
    final id = s.selection;
    if (how == PendingHow.parent) {
      // 대상: 범위(같은 부모의 연속 형제) 또는 선택 노드. 루트가 들어가면 동작하지 않는다
      final nodes = s.rangeNodes() ?? [sel];
      if (nodes.any((n) => n.parent == null)) return host.toast(cmd.MSG.rootParent);
      final first = nodes[0];
      final range = nodes.length > 1 ? s.range : null;
      pending = PendingSpec(
        parentId: s.idOf(first.parent!)!,
        index: first.parent!.children.indexOf(first),
        wrap: nodes.length,
        how: how,
        anchorId: s.idOf(first)!,
        prevSel: id,
        unfolded: false,
        range: range,
      );
    } else {
      if (sel.parent == null) how = PendingHow.child;
      if (how == PendingHow.child) {
        final unfolded = s.folded.contains(id) && s.toggleFold(id); // 접힌 노드에 자식을 넣으면 펼친다(취소하면 다시 접음)
        pending = PendingSpec(parentId: id, index: sel.children.length, how: how, anchorId: id, prevSel: id, unfolded: unfolded);
      } else {
        final i = sel.parent!.children.indexOf(sel);
        pending = PendingSpec(
          parentId: s.idOf(sel.parent!)!,
          index: how == PendingHow.after ? i + 1 : i,
          how: how,
          anchorId: id,
          prevSel: id,
          unfolded: false,
        );
      }
    }
    s.setRange(null);
    _typed = false;
    _set('');
    _setMode(EditMode.pending);
    host.render(true);
    focus();
  }

  /// 편집 중 키. 편집 중이 아니면 ignored. 처리 안 한 키(글자·⌘Z·방향키·⇧Enter 줄바꿈)는 ignored로 입력란 기본 동작에 맡긴다
  KeyEventResult onKeyDown(KeyEvent e) {
    if (!editing) return KeyEventResult.ignored;
    // 조합 중 Enter·Tab·Esc는 조합만(앱 명령 없음). 조합을 끝낸 키는 뗄 때까지 무시 — 타이머로 판정하지 않는다
    final sw = swallow(e);
    if (sw != null) return sw;
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    final key = e.logicalKey;
    if (_isEnter(key)) {
      if (k.isShiftPressed) return KeyEventResult.ignored; // 제목 안 줄바꿈(입력란 기본 동작)
      if (k.isMetaPressed || k.isControlPressed || k.isAltPressed) return KeyEventResult.handled;
      finish(FinishHow.enter);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      if (!k.isShiftPressed) finish(FinishHow.tab);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      cancel();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 입력기의 조합 중 글자를 확정한다(화면 키보드 완료·도구줄 버튼은 키가 아니라 조합을 끝내지 않는다)
  void endComposing() {
    if (controller.value.isComposingRangeValid) controller.clearComposing();
  }

  /// 제목 안 줄바꿈(⇧Enter와 같은 글자). 화면 키보드의 리턴은 확정이라 도구줄 [줄바꿈]이 부른다
  void newline() {
    if (!editing) return;
    final v = controller.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    controller.value = TextEditingValue(text: v.text.replaceRange(sel.start, sel.end, '\n'), selection: TextSelection.collapsed(offset: sel.start + 1));
  }

  /// 화면 키보드 완료(TextInputAction.done) = Enter 확정. 줄바꿈은 넣지 않는다.
  /// iPad 하드웨어 ⇧Enter도 완료로 온다(입력 동작이 done이면 iOS는 "\n" 대신 완료를 보낸다) → 그때는 제목 안 줄바꿈.
  /// 입력기 완료 동작 전용 — 도구줄 [확정]은 Shift와 상관없이 확정(InputRouter.touchEdit)
  void submit() {
    if (!editing) return;
    if (HardwareKeyboard.instance.isShiftPressed) return newline();
    endComposing();
    finish(FinishHow.enter);
  }

  String _raw() => controller.text.replaceAll('\r', '');

  /// 입력란 글자: 줄마다 앞뒤 공백·탭만 자르고 맨 앞·끝 빈 줄만 뺀다(core 제목 규칙과 같게 — NBSP는 글자로 둔다)
  String read() => titleLines(_raw());

  /// Enter·Tab·blur 종료. 명령이 거부되면 입력란을 연 채 알림(입력 보존)
  bool finish(FinishHow how) {
    final s = host.session();
    final title = read();
    cmd.CmdResult? r;
    if (mode == EditMode.pending) {
      final p = pending!;
      if (title.isEmpty) return cancel(how != FinishHow.blur);
      pending = null; // 명령의 다시 그리기에 임시 노드를 넣지 않게
      // 범위 부모 삽입: 명령 직전 범위를 되살려 둔다(실행 취소가 명령 전 선택으로 이 범위를 기록·복원)
      if (p.how == PendingHow.parent && p.range != null) s.setRange(p.range);
      r = switch (p.how) {
        PendingHow.parent => cmd.addParent(s, p.anchorId, title, p.range),
        PendingHow.child => cmd.addChild(s, p.parentId, title),
        PendingHow.after => cmd.addSibling(s, p.anchorId, title, true),
        PendingHow.before => cmd.addSibling(s, p.anchorId, title, false),
      };
      if (!r.ok) {
        pending = p;
        if (p.range != null) s.setRange(null); // 입력란은 열린 채(범위 표시는 pending 동안 끈다)
      }
    } else if (mode == EditMode.replace || mode == EditMode.append) {
      final n = s.nodeOf(_target);
      final untouched = mode == EditMode.append && _raw() == _initial;
      if (n != null && title.isNotEmpty && !untouched && title != n.title) r = cmd.rename(s, _target, title);
    }
    if (r is cmd.CmdFail) {
      host.toast(r.userMessage);
      return false;
    }
    // 명령이 원문을 바꿨으면 구독이 이미 다시 그렸다(임시 노드 없이) → 투영을 한 번 더 하지 않는다
    _close(how != FinishHow.blur, !(r is cmd.CmdOk && r.changed));
    if (how == FinishHow.tab) beginPending(PendingHow.child);
    return true;
  }

  /// Esc: 기존 노드는 원복, pending은 임시 노드 제거·직전 선택 복원
  bool cancel([bool refocus = true]) {
    final p = pending;
    pending = null;
    if (p != null) {
      final s = host.session();
      if (p.unfolded && !s.folded.contains(p.parentId)) s.toggleFold(p.parentId);
      s.select(p.prevSel);
      if (p.range != null) s.setRange(p.range); // 부모 삽입을 취소하면 범위도 그대로
    }
    _close(refocus, true);
    return true;
  }

  void _close(bool refocus, bool reproject) {
    final wasFocused = focusNode.hasFocus;
    _quiet = true;
    _set('');
    _setMode(EditMode.armed);
    _quiet = false;
    host.render(true, reproject);
    if (refocus || wasFocused) focus();
  }
}

/// 입력란 위젯: 편집 대상 노드 위에 맵 좌표로 겹친다(armed는 투명·포인터 통과). 편집 중 입력란이 노드보다 커지면
/// 그 크기를 맵에 예약한다
class EditField extends StatefulWidget {
  final EditSession edit;
  final MapController view;

  /// 터치 기기: 리턴 = 완료(확정), armed에서는 화면 키보드를 띄우지 않는다
  final bool touch;
  const EditField({super.key, required this.edit, required this.view, this.touch = false});

  @override
  State<EditField> createState() => _EditFieldState();
}

class _EditFieldState extends State<EditField> {
  final _key = GlobalKey();
  Rect _last = Rect.zero;
  bool _scheduled = false;
  bool? _soft;
  bool _detach = false; // 터치: 화면 키보드 종류를 바꾸려고 입력 연결을 한 프레임 끊는다(iOS는 연결 중 종류 변경을 반영하지 않는다)

  EditSession get edit => widget.edit;

  void _keyboard() {
    final soft = edit.softKeyboard;
    if (_soft != null && soft != _soft && !_detach) {
      _detach = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _detach = false);
      });
    }
    _soft = soft;
  }

  @override
  void initState() {
    super.initState();
    edit.addListener(_changed);
  }

  @override
  void dispose() {
    edit.removeListener(_changed);
    super.dispose();
  }

  String get _targetId => edit.mode == EditMode.pending ? pendingId : edit.target;

  void _changed() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _reserve();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  // 입력란 크기(맵 좌표): 최소 = max(140, 노드), 최대 35em(border-box), 높이는 글자 줄 수
  Size? _inputSize() {
    final v = widget.view.viewOf(_targetId);
    if (v == null) return null;
    final fs = v.fontSize;
    final minW = math.max(140.0, v.natural.width);
    final maxW = math.max(35 * fs, minW);
    final t = edit.controller.text;
    final tp = TextPainter(
      text: TextSpan(text: t.isEmpty || t.endsWith('\n') ? '$t ' : t, style: _style(fs, null)),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout(maxWidth: maxW - 22);
    final size = Size(math.min(maxW, math.max(minW, tp.width + 22 + 2)), math.max(tp.height + 12, v.natural.height));
    tp.dispose();
    return size;
  }

  void _reserve() {
    if (!edit.editing) return widget.view.reserve(null);
    final size = _inputSize();
    widget.view.reserve(size == null ? null : _targetId, size);
  }

  TextStyle _style(double fs, MapColors? c) => TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: fs, height: lineHeight, fontWeight: FontWeight.w400, color: c?.text);

  @override
  Widget build(BuildContext context) {
    final c = MapColors.of(context);
    return ListenableBuilder(listenable: edit, builder: (context, _) => MapLayer(
      controller: widget.view,
      builder: (context, place) {
        final armed = !edit.editing;
        final id = _targetId;
        final r = widget.view.rectOf(id);
        if (r != null) _last = r;
        final v = widget.view.viewOf(id);
        final fs = v?.fontSize ?? 14;
        final at = place(_last);
        final size = armed ? null : _inputSize();
        final touch = widget.touch;
        if (touch) _keyboard();
        Widget field = TextField(
          key: _key,
          controller: edit.controller,
          focusNode: edit.focusNode,
          maxLines: null,
          readOnly: _detach,
          keyboardType: touch && !edit.softKeyboard ? TextInputType.none : TextInputType.multiline,
          textInputAction: touch ? TextInputAction.done : TextInputAction.newline,
          onEditingComplete: touch ? edit.submit : null,
          style: _style(fs, c),
          cursorColor: armed ? const Color(0x00000000) : c.text,
          decoration: const InputDecoration.collapsed(hintText: null),
          autocorrect: false,
          enableSuggestions: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          textCapitalization: TextCapitalization.none,
          onTapOutside: (_) {}, // 포커스는 앱이 정한다(바깥 클릭은 라우터 규칙)
        );
        field = armed
            ? SizedBox(width: 1, child: field)
            : Container(
                width: size?.width ?? math.max(140, _last.width),
                constraints: BoxConstraints(minHeight: v?.natural.height ?? _last.height),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(7),
                  border: edit.mode == EditMode.pending ? null : Border.all(color: c.accent),
                ),
                child: field,
              );
        if (!armed) {
          if (edit.mode == EditMode.pending) field = CustomPaint(foregroundPainter: DashedBorderPainter(c.accent, 7), child: field);
          // 포커스 링(2.5px, 2px 띄움)
          field = Stack(clipBehavior: Clip.none, children: [
            field,
            Positioned(
              left: -4.5,
              top: -4.5,
              right: -4.5,
              bottom: -4.5,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(border: Border.all(color: c.focus, width: 2.5), borderRadius: BorderRadius.circular(11.5)),
                ),
              ),
            ),
          ]);
        }
        return [
          Positioned(
            left: at.left,
            top: at.top,
            child: IgnorePointer(
              ignoring: armed,
              child: Opacity(opacity: armed ? 0 : 1, child: Material(type: MaterialType.transparency, child: field)),
            ),
          ),
        ];
      },
    ));
  }
}
