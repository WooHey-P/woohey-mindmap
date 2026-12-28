// 토픽 도구 막대(데스크톱·웹): 고른 것(토픽·형제 범위·여러 토픽·관계선)에 할 수 있는 일을 맵 아래 가운데에 보인다.
// 버튼은 단축키·우클릭 메뉴와 같은 controller 경로로 간다. 포커스를 받지 않는다(맵이 키를 지킨다 — + 버튼과 같다).
// 터치 앱은 이 막대 대신 하단 도구줄(touch_bar.dart).
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../doc/wh_session.dart';
import '../input/router.dart' show TouchAct;
import '../map/deco.dart' show Deco;
import '../map/map_view.dart';
import '../ui/help_table.dart' show keyLabel;
import 'controller.dart';
import 'theme.dart';
import 'widgets.dart';

class TopicBar extends StatelessWidget {
  final AppController c;
  const TopicBar({super.key, required this.c});

  static const _height = 44.0, _gap = 12.0, _wide = 640.0, _narrow = 330.0;

  @override
  Widget build(BuildContext context) {
    final mode = c.barMode;
    if (mode == BarMode.hidden) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      final full = box.maxWidth >= _wide + 2 * _gap;
      final bar = _bar(context, mode, full);
      return ListenableBuilder(
        listenable: c.view.geometry,
        child: bar,
        builder: (context, child) {
          final top = _onTop(mode, box.biggest, full ? _wide : _narrow);
          if (top == null) return const SizedBox.shrink();
          return Align(alignment: top ? Alignment.topCenter : Alignment.bottomCenter, child: Padding(padding: const EdgeInsets.all(_gap), child: FittedBox(fit: BoxFit.scaleDown, child: child))); // 패널을 연 좁은 창·큰 글자: 넘치지 않게 줄인다
        },
      );
    });
  }

  /// 방금 누른 토픽(과 + 버튼)을 덮지 않는 자리: false = 아래, true = 위, null = 둘 다 덮으면 숨긴다.
  /// 맵을 움직이지 않는 까닭: 첫 클릭에 맵이 움직이면 더블클릭의 두 번째 클릭이 빗나간다
  bool? _onTop(BarMode mode, Size map, double width) {
    if (mode == BarMode.linking || mode == BarMode.relation) return false;
    final text = mode == BarMode.text;
    final r = text ? c.mapTextRect()?.inflate(12) : c.view.screenRectOf(c.s!.selection)?.inflate(28);
    if (r == null) return false;
    Rect at(double y) => Rect.fromLTWH((map.width - width) / 2, y, width, _height);
    if (!at(map.height - _gap - _height).overlaps(r)) return false;
    return at(_gap).overlaps(r) ? (text ? false : null) : true; // 확정·취소는 숨기지 않는다
  }

  Widget _bar(BuildContext context, BarMode mode, bool full) {
    final col = AppColors.of(context);
    final s = c.s!;
    final wh = s is WhSession;
    // key가 있으면 누른 뒤 단축키를 알려 준다. why = 지금 쓸 수 없는 까닭(흐리게, 올리면 보인다)
    Widget btn(String id, IconData icon, String label, VoidCallback run, {String? key, bool? pressed, String? why, String? tip, bool iconOnly = false}) {
      final name = tip ?? label;
      final text = full && !iconOnly;
      final b = AppButton(
        key: ValueKey('bar-$id'),
        style: BtnStyle.flat,
        height: 34,
        icon: !text,
        pressed: pressed,
        semanticsLabel: why == null ? name : '$name — $why',
        tooltip: why ?? (key == null ? name : '$name  ${keyLabel(key)}'),
        onPressed: why != null
            ? null
            : () {
                run();
                if (key != null) c.keyTip(label, key);
              },
        child: text ? Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 17), const SizedBox(width: 6), Text(label)]) : Icon(icon, size: 18),
      );
      return why == null ? b : Opacity(opacity: 0.45, child: b);
    }

    Widget sep() => Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 4), color: col.line);
    Widget note(String t) => Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(t, style: TextStyle(fontSize: 13, color: col.muted)));
    Widget more() => Builder(
          builder: (context) => btn('more', Icons.more_horiz_rounded, '더 보기', () {
            final box = context.findRenderObject()! as RenderBox;
            c.barMenu(box.localToGlobal(Offset.zero));
          }, tip: '메뉴 더 보기', iconOnly: true),
        );
    final t = switch (mode) {
      BarMode.linking || BarMode.relation || BarMode.text || BarMode.hidden => null,
      BarMode.topic || BarMode.range || BarMode.multi => c.decoTarget(),
    };
    final virtual = s.selectedNode.virtual;
    final d = t?.deco ?? Deco.none;
    Widget summary({String? why, String tip = '자식 묶어 요약'}) =>
        btn('summary', Icons.data_object_rounded, '요약', c.editSummary, key: '⇧⌘U', pressed: d.summary != null && !(t?.root ?? false), why: why, tip: tip);
    Widget boundary(String tip) => btn('boundary', Icons.crop_free_rounded, '경계', c.toggleBoundary, key: '⇧⌘B', pressed: d.boundary != null, why: t?.why, tip: tip);
    Widget todo() => btn('todo', Icons.check_box_outlined, '할 일', c.toggleCheck, key: '⇧⌘X', pressed: s.selectedNode.checked != null);
    Widget deco() => btn('deco', Icons.palette_outlined, '꾸밈', c.toggleDeco, key: '⇧⌘K', pressed: c.decoOpen, tip: '꾸밈 패널');

    final items = switch (mode) {
      BarMode.hidden => const <Widget>[],
      BarMode.text => [
          btn('text-commit', Icons.check_rounded, '확정', c.commitMapText),
          btn('text-cancel', Icons.close_rounded, '취소', c.cancelMapText, tip: '쓰던 글자 버리기'),
        ],
      BarMode.linking => [note('이을 토픽을 누르세요'), btn('link-cancel', Icons.close_rounded, '취소', c.cancelRelation, tip: '관계선 잇기 그만두기')],
      BarMode.relation => [
          btn('rel-edit', Icons.edit_outlined, '이름', () => c.editRelation(c.relationSelected!), tip: '관계선 이름 고치기'),
          if (c.view.relationBendOf(c.relationSelected!) != Offset.zero)
            btn('rel-reset', Icons.restart_alt_rounded, '모양 되돌리기', () => c.relationBend(c.relationSelected!, Offset.zero)),
          btn('rel-delete', Icons.delete_outline_rounded, '삭제', () => c.deleteRelation(c.relationSelected!), tip: '관계선 삭제'),
        ],
      BarMode.range => [note('형제 ${s.rangeNodes()!.length}개'), summary(why: t!.why, tip: '고른 형제 묶어 요약'), boundary('고른 형제 묶어 경계'), sep(), deco()],
      BarMode.multi => [
          note('토픽 ${c.multiCount}개'),
          summary(why: c.multiRun() == null ? '같은 부모의 이어진 형제만 묶을 수 있습니다' : null, tip: '고른 형제 묶어 요약'),
          boundary('고른 토픽마다 경계 켜기·끄기'),
          todo(),
          sep(),
          deco(),
          more(),
        ],
      BarMode.topic => [
          if (wh && !virtual) btn('relation', Icons.timeline_rounded, '관계선', c.relationKey, key: '⌘L', tip: '관계선 잇기'),
          if (!virtual) ...[
            summary(why: t!.root ? '루트에는 요약을 쓸 수 없습니다' : t.why),
            boundary('경계 켜기·끄기'),
            sep(),
          ],
          btn('note', Icons.notes_rounded, '메모', () => c.router.touch(TouchAct.note), key: '⌥Enter', pressed: s.selectedNode.notes.isNotEmpty, tip: '메모 열기'),
          if (wh && !virtual) todo(),
          if (!virtual) deco(),
          sep(),
          more(),
        ],
    };
    final bar = ExcludeFocus(
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: '토픽 도구',
        child: Listener(
          behavior: HitTestBehavior.opaque, // 버튼 사이를 눌러도 맵(빈 곳 누름 = 선택 풀기)으로 가지 않게
          child: Container(
            key: const ValueKey('topic-bar'),
            height: _height,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              color: col.surface,
              border: Border.all(color: col.controlLine),
              borderRadius: BorderRadius.circular(12),
              boxShadow: const [BoxShadow(color: Color(0x26000000), offset: Offset(0, 6), blurRadius: 20)],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: items),
          ),
        ),
      ),
    );
    return mode == BarMode.text ? TextFieldTapRegion(child: bar) : bar; // 「취소」를 누를 때 입력란을 떠난 것으로 보고 먼저 반영하지 않게
  }
}

/// 관계선 잇는 중: 시작 토픽 테두리 + 마우스(또는 방향키로 고른 토픽)까지 점선. 누르기는 아래 맵으로 지나간다
class LinkPreview extends StatefulWidget {
  final AppController c;
  final String from;
  const LinkPreview({super.key, required this.c, required this.from});

  @override
  State<LinkPreview> createState() => _LinkPreviewState();
}

class _LinkPreviewState extends State<LinkPreview> {
  Offset? _mouse;
  late String _sel = widget.c.s!.selection;

  @override
  Widget build(BuildContext context) {
    final view = widget.c.view, sel = widget.c.s!.selection;
    if (sel != _sel) {
      _sel = sel; // 방향키로 고르기 시작하면 멈춘 마우스 대신 그 토픽
      _mouse = null;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerHover: (e) => setState(() => _mouse = e.localPosition),
      child: IgnorePointer(
        child: ClipRect(
          child: ListenableBuilder(
            listenable: view.geometry,
            builder: (context, _) {
              final from = view.screenRectOf(widget.from);
              if (from == null) return const SizedBox.expand();
              final m = _mouse;
              var over = m == null ? sel : view.hitTest(m, 0).nodeId;
              if (over == widget.from) over = null;
              final to = over == null ? null : view.screenRectOf(over);
              return CustomPaint(size: Size.infinite, painter: LinkPainter(from, to, to?.center ?? m, view.colorsFor(context).accent, view.scale));
            },
          ),
        ),
      ),
    );
  }
}

class LinkPainter extends CustomPainter {
  final Rect from;
  final Rect? to;
  final Offset? end;
  final Color color;
  final double scale;
  const LinkPainter(this.from, this.to, this.end, this.color, this.scale);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = color;
    void ring(Rect r) => canvas.drawRRect(RRect.fromRectAndRadius(r.inflate(4), Radius.circular(10 * scale)), p);
    ring(from);
    if (to != null) ring(to!);
    final e = end;
    if (e == null || from.contains(e)) return;
    // 토픽 위면 실제로 그려질 관계선 모양대로
    final path = to == null ? (Path()..moveTo(from.center.dx, from.center.dy)..lineTo(e.dx, e.dy)) : relationGeom(from, to!).path;
    canvas.save();
    canvas.clipPath(Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addRect(from)));
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 10) {
        canvas.drawPath(metric.extractPath(d, d + 6), p);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LinkPainter o) => o.from != from || o.to != to || o.end != end || o.color != color || o.scale != scale;
}

/// 맵 위 그 자리에서 고치는 한 줄 입력란(관계선 이름·요약). 맵 Focus 밖에 둔다(맵 키 라우터가 Enter·글자를 가로채지 않게).
/// Enter = [onDone], Esc = [onCancel], 포커스를 잃음 = [onLeave]
class MapTextField extends StatefulWidget {
  final MapController view;
  final Key fieldKey;
  final String text, hint;
  final Rect? Function() at; // 화면 좌표. null이면 대상이 안 보임 → onCancel
  final double fontSize;
  final String? error;
  final ValueChanged<TextEditingValue>? onChanged;
  final ValueChanged<String> onDone, onLeave;
  final VoidCallback onCancel;
  final bool Function()? keepsFocus; // 떠났지만 반영하지 못했을 때 포커스를 되찾을까
  const MapTextField({
    super.key,
    required this.view,
    required this.fieldKey,
    required this.text,
    required this.hint,
    required this.at,
    this.fontSize = 12,
    this.error,
    this.onChanged,
    required this.onDone,
    required this.onLeave,
    required this.onCancel,
    this.keepsFocus,
  });

  @override
  State<MapTextField> createState() => _MapTextFieldState();
}

class _MapTextFieldState extends State<MapTextField> {
  late final _text = TextEditingController(text: widget.text)..selection = TextSelection(baseOffset: 0, extentOffset: widget.text.length);
  final _focus = FocusNode(debugLabel: 'map-text');

  @override
  void initState() {
    super.initState();
    _text.addListener(() => widget.onChanged?.call(_text.value));
    _focus.addListener(() {
      if (_focus.hasFocus || !mounted) return;
      widget.onLeave(_text.text); // 밖을 누르면 반영
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _focus.hasFocus) return;
        widget.onLeave(_text.text); // 한글 조합 중이라 못 했으면 조합이 끝난 지금 다시
        if (widget.keepsFocus?.call() ?? false) _focus.requestFocus();
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final error = widget.error;
    return ListenableBuilder(
      listenable: widget.view.geometry,
      builder: (context, _) {
        final r = widget.at();
        if (r == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? widget.onCancel() : null); // 대상이 사라짐(접힘·삭제)
          return const SizedBox.shrink();
        }
        return Stack(children: [
          Positioned.fromRect(
            rect: r,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (_, e) {
                if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
                  widget.onCancel();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Material(
                type: MaterialType.transparency,
                child: TextField(
                  key: widget.fieldKey,
                  controller: _text,
                  focusNode: _focus,
                  selectAllOnFocus: false, // 되찾은 포커스가 쓰던 글자를 모두 골라 다음 글자로 덮지 않게(처음 열 때는 위에서 직접 고른다)
                  textAlign: TextAlign.center,
                  textInputAction: TextInputAction.done,
                  style: TextStyle(fontSize: widget.fontSize, color: col.text),
                  onEditingComplete: () {}, // 반영하지 못하면 포커스를 두고 고치게
                  onSubmitted: widget.onDone,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: widget.hint,
                    filled: true,
                    fillColor: col.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: error == null ? col.accent : col.danger), borderRadius: BorderRadius.circular(6)),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: error == null ? col.focus : col.danger, width: 2), borderRadius: BorderRadius.circular(6)),
                  ),
                ),
              ),
            ),
          ),
          if (error != null)
            Positioned(
              left: r.left,
              // 아래에 자리가 없으면 위로
              top: r.bottom + 60 <= widget.view.viewport.height ? r.bottom + 4 : null,
              bottom: r.bottom + 60 <= widget.view.viewport.height ? null : widget.view.viewport.height - r.top + 4,
              width: r.width,
              child: Semantics(
                liveRegion: true,
                child: Container(
                  key: const ValueKey('map-text-error'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(color: col.dangerWeak, borderRadius: BorderRadius.circular(6)),
                  child: Text(error, style: TextStyle(fontSize: 12, color: col.danger)),
                ),
              ),
            ),
        ]);
      },
    );
  }
}
