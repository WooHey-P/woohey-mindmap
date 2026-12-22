// 앱 바탕 공용 위젯(버튼·키 표기·상태). 버튼은 누를 때 포커스를 가져가지 않는다(제목 입력란이 클릭만으로
// blur 확정되지 않게). 키보드 포커스일 때만 링(:focus-visible).
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// flat = 상단 바 도구 버튼(테두리 없음, 올리면 옅은 바탕, 켜짐은 강조색 바탕)
enum BtnStyle { normal, primary, danger, ghost, flat }

/// 버튼처럼 눌리는 위젯의 Enter·Space. 웹 기본 단축키는 Enter를 ButtonActivateIntent로 보내므로(Space만 ActivateIntent) 둘 다 받는다
Map<Type, Action<Intent>> activateActions(VoidCallback? onPressed) => {
      ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => onPressed?.call()),
      ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(onInvoke: (_) => onPressed?.call()),
    };

class AppButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onPressed;
  final BtnStyle style;
  final bool icon; // 30×30 정사각
  final bool? pressed; // aria-pressed
  final String? semanticsLabel; // aria-label(없으면 글자)
  final String? tooltip; // 올리면 보이는 설명(단축키 등)
  final FocusNode? focusNode;
  final bool autofocus;
  final double height;
  final double fontSize;
  final EdgeInsets padding;
  final (Color bg, Color fg, Color border)? colors; // 정해진 색(로그인 제공자 버튼 등) — style보다 앞선다
  final bool expand; // 가로 꽉 채움(로그인 제공자·첫 화면 시작 버튼)
  const AppButton({
    super.key,
    required this.child,
    this.onPressed,
    this.style = BtnStyle.normal,
    this.icon = false,
    this.pressed,
    this.semanticsLabel,
    this.tooltip,
    this.focusNode,
    this.autofocus = false,
    this.height = 30,
    this.fontSize = 13,
    this.padding = const EdgeInsets.symmetric(horizontal: 10),
    this.colors,
    this.expand = false,
  });

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  bool _ring = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final w = widget;
    final (bg, fg, border) = w.colors ?? switch (w.style) {
      BtnStyle.primary => (c.accent, c.accentText, c.accent),
      BtnStyle.danger => (c.surface, c.danger, c.danger),
      BtnStyle.ghost => (Colors.transparent, c.text, _hover ? c.controlLine : Colors.transparent),
      BtnStyle.flat => w.pressed == true ? (c.accentWeak, c.accent, Colors.transparent) : (_hover ? c.surface2 : Colors.transparent, c.text, Colors.transparent),
      BtnStyle.normal => w.pressed == true ? (c.accentWeak, c.text, c.accent) : (c.surface, c.text, c.controlLine),
    };
    final box = Container(
      height: w.expand ? null : (w.style == BtnStyle.ghost && w.height == 30 ? 26 : w.height),
      constraints: w.expand ? BoxConstraints(minHeight: w.height) : null, // 큰 글자에서 줄이 바뀌면 높이가 는다
      width: w.icon ? w.height : (w.expand ? double.infinity : null),
      padding: w.icon ? EdgeInsets.zero : w.padding,
      decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(8)),
      child: Center(
        widthFactor: w.expand ? null : 1,
        heightFactor: w.expand ? 1 : null,
        child: DefaultTextStyle.merge(
        style: TextStyle(color: fg, fontSize: w.fontSize, fontWeight: w.style == BtnStyle.primary ? FontWeight.w600 : FontWeight.w400, height: 1.2),
        maxLines: 1,
        child: IconTheme.merge(data: IconThemeData(color: fg, size: 16), child: w.child),
        ),
      ),
    );
    final ringed = Stack(clipBehavior: Clip.none, children: [
      box,
      if (_ring)
        Positioned(
          left: -4.5,
          top: -4.5,
          right: -4.5,
          bottom: -4.5,
          child: IgnorePointer(
            child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: c.focus, width: 2.5), borderRadius: BorderRadius.circular(12))),
          ),
        ),
    ]);
    final tip = w.tooltip;
    return Semantics(
      button: true,
      enabled: w.onPressed != null,
      toggled: w.pressed,
      label: w.semanticsLabel,
      excludeSemantics: w.semanticsLabel != null,
      onTap: w.semanticsLabel != null ? w.onPressed : null, // 라벨로 자식 의미를 덮으면 탭 동작도 사라지므로 직접 단다
      child: FocusableActionDetector(
        focusNode: w.focusNode,
        autofocus: w.autofocus,
        enabled: w.onPressed != null,
        mouseCursor: w.onPressed != null ? SystemMouseCursors.click : MouseCursor.defer,
        onShowFocusHighlight: (v) => setState(() => _ring = v),
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        actions: activateActions(w.onPressed),
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: w.onPressed, child: tip == null ? ringed : Tooltip(message: tip, excludeFromSemantics: true, child: ringed)),
      ),
    );
  }
}

/// 키 표시(kbd)
class Kbd extends StatelessWidget {
  final String text;
  final Color? ink; // 색 있는 버튼 위: 바탕 없이 이 색으로
  const Kbd(this.text, {super.key, this.ink});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: ink == null ? c.surface2 : null,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ink ?? c.line),
        boxShadow: ink != null ? null : [BoxShadow(color: c.line, offset: const Offset(0, 1))], // 아래 테두리 2px(소개 페이지 kbd)
      ),
      child: Text(text, style: TextStyle(fontFamily: monoFamily, fontFamilyFallback: monoFallback, fontSize: 11, color: ink ?? c.text, height: 1.3)),
    );
  }
}

/// 둥근 상태 표시(.status): 점 + 글자
class StatusChip extends StatelessWidget {
  final String text;
  final Color fg;
  final Color? bg;
  final bool hollowDot;
  final bool dot;
  const StatusChip({super.key, required this.text, required this.fg, this.bg, this.hollowDot = false, this.dot = true});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (dot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: hollowDot ? null : fg,
                border: hollowDot ? Border.all(color: fg, width: 1.5) : null,
              ),
            ),
            const SizedBox(width: 5),
          ],
          Text(text, style: TextStyle(fontSize: 12, color: fg)),
        ]),
      );
}
