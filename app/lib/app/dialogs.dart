// 대화상자. 버튼 규칙(macOS): 왼쪽부터 취소 — 대안 — 기본(오른쪽·파란색·시작 포커스).
// 데이터를 잃는 확인은 취소(시작 포커스) — 위험(빨간 테두리). Esc = 취소(null). 바깥 클릭으로는 닫히지 않는다(네이티브 <dialog>와 같게).
// 닫은 뒤 포커스 복원(열기 직전 요소, 없으면 fallback)은 여는 쪽(AppController._modal)이 한다.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../file/flow.dart' show Btn, BtnKind;
import '../input/router.dart' show appleKeys;
import '../ui/help_table.dart';
import 'theme.dart';
import 'widgets.dart';

/// 대화상자 틀: 제목·본문을 의미 구조로 잇고(Semantics), Esc면 null로 닫는다
class _Frame extends StatelessWidget {
  final double maxWidth;
  final Widget child;
  final bool Function()? escBlocked; // 한글 조합 중 Esc는 조합 취소(입력기 몫)
  final KeyEventResult Function(KeyEvent e)? onKey;
  const _Frame({required this.child, this.maxWidth = 460, this.escBlocked, this.onKey});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final size = MediaQuery.sizeOf(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, e) {
        if (e is KeyUpEvent) return KeyEventResult.ignored;
        final r = onKey?.call(e);
        if (r != null && r != KeyEventResult.ignored) return r;
        if (e.logicalKey == LogicalKeyboardKey.escape && !(escBlocked?.call() ?? false)) {
          Navigator.of(context).pop();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: (size.width - 32).clamp(0, maxWidth), maxHeight: size.height - 48),
          child: Material(
            color: c.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c.controlLine)),
            shadowColor: Colors.black26,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [BoxShadow(color: Color(0x0f000000), offset: Offset(0, 1), blurRadius: 2), BoxShadow(color: Color(0x14000000), offset: Offset(0, 6), blurRadius: 20)],
              ),
              child: Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 16), child: child),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _title(BuildContext context, String t) =>
    Semantics(header: true, child: Text(t, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.of(context).text)));
Widget _body(BuildContext context, String t) => Text(t, style: TextStyle(fontSize: 13, color: AppColors.of(context).muted, height: 1.5));

BtnStyle _style(BtnKind? k) => switch (k) {
      BtnKind.primary => BtnStyle.primary,
      BtnKind.danger => BtnStyle.danger,
      null => BtnStyle.normal,
    };

/// ask: 고른 버튼의 value(Esc면 null). detail: 복사할 수 있게 보여 줄 긴 글(읽기 전용)
class AskDialog extends StatelessWidget {
  final String title;
  final String body;
  final List<Btn> buttons;
  final String? detail;
  const AskDialog({super.key, required this.title, required this.body, required this.buttons, this.detail});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final start = buttons.indexWhere((b) => b.start);
    return _Frame(
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        label: title,
        hint: body,
        explicitChildNodes: true,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _title(context, title),
          const SizedBox(height: 6),
          _body(context, body),
          const SizedBox(height: 14),
          if (detail != null) ...[
            TextField(
              controller: TextEditingController(text: detail),
              readOnly: true,
              minLines: 8,
              maxLines: 8,
              style: TextStyle(fontFamily: monoFamily, fontFamilyFallback: monoFallback, fontSize: 12, height: 1.6, color: c.text),
              decoration: InputDecoration(
                filled: true,
                fillColor: c.surface2,
                isDense: true,
                contentPadding: const EdgeInsets.all(8),
                enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: c.controlLine), borderRadius: BorderRadius.circular(6)),
                focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: c.focus, width: 2), borderRadius: BorderRadius.circular(6)),
              ),
            ),
            const SizedBox(height: 14),
          ],
          Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < buttons.length; i++)
              AppButton(
                key: ValueKey('dlg-${buttons[i].value}'),
                style: _style(buttons[i].kind),
                autofocus: i == (start < 0 ? 0 : start),
                onPressed: () => Navigator.of(context).pop(buttons[i].value),
                child: Text(buttons[i].label),
              ),
          ]),
        ]),
      ),
    );
  }
}

/// askText: 취소 · okLabel(Enter). 확장자 앞까지 선택해 연다. 취소·Esc면 null
class AskTextDialog extends StatefulWidget {
  final String title;
  final String body;
  final String value;
  final String okLabel;
  const AskTextDialog({super.key, required this.title, required this.body, required this.value, required this.okLabel});

  @override
  State<AskTextDialog> createState() => _AskTextDialogState();
}

class _AskTextDialogState extends State<AskTextDialog> {
  late final _ctl = TextEditingController(text: widget.value)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.value.replaceFirst(RegExp(r'\.(md|markdown)$', caseSensitive: false), '').length);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  bool get _composing => _ctl.value.composing.isValid && !_ctl.value.composing.isCollapsed;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return _Frame(
      escBlocked: () => _composing,
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        label: widget.title,
        hint: widget.body,
        explicitChildNodes: true,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _title(context, widget.title),
          const SizedBox(height: 6),
          _body(context, widget.body),
          const SizedBox(height: 14),
          Semantics(
            label: widget.title,
            child: TextField(
              key: const ValueKey('dlg-name'),
              controller: _ctl,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              style: TextStyle(fontSize: 14, color: c.text),
              onSubmitted: (v) => Navigator.of(context).pop(v),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: c.controlLine), borderRadius: BorderRadius.circular(6)),
                focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: c.focus, width: 2), borderRadius: BorderRadius.circular(6)),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
            AppButton(key: const ValueKey('dlg-cancel'), onPressed: () => Navigator.of(context).pop(), child: const Text('취소')),
            AppButton(key: const ValueKey('dlg-ok'), style: BtnStyle.primary, onPressed: () => Navigator.of(context).pop(_ctl.text), child: Text(widget.okLabel)),
          ]),
        ]),
      ),
    );
  }
}

final _keyPart = RegExp(r'^[⌘⌥⇧←↑↓→⌫]|^(Tab|Enter|Esc|Space|Delete|F\d|Ctrl|Alt|Shift)');

/// 단축키 도움말: 표는 라우터의 실제 배정(helpTable). Esc·⌘/·닫기로 닫는다. 하단 힌트 바 켜기·끄기 설정
class HelpDialog extends StatefulWidget {
  final bool? hintPref; // 고른 적 없으면 null — 표시는 화면(휴대폰이면 끔)을 따라간다
  final void Function(bool on) onHint;
  final bool touch; // 휴대폰 전체 화면 아웃라인이면 표 문구가 다르다 — 열린 채 화면 크기가 바뀌어도 따라간다
  const HelpDialog({super.key, required this.hintPref, required this.onHint, this.touch = false});

  @override
  State<HelpDialog> createState() => _HelpDialogState();
}

class _HelpDialogState extends State<HelpDialog> {
  late bool? _pref = widget.hintPref;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _keys(BuildContext context, String keys) {
    final c = AppColors.of(context);
    final parts = keys.split(' · ');
    return Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final p in parts) _keyPart.hasMatch(p) ? Kbd(p) : Text(p, style: TextStyle(fontSize: 13, color: c.muted)),
    ]);
  }

  Widget _row(BuildContext context, Widget what, Widget right) {
    final c = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      // 키 열은 행 폭의 60%까지만: 넘으면 Wrap이 줄을 바꾼다(제한이 없으면 한 줄로 넘친다)
      child: LayoutBuilder(
        builder: (context, box) => Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(child: what),
          const SizedBox(width: 12),
          ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6), child: right),
        ]),
      ),
    );
  }

  Widget _h4(BuildContext context, String t) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 3),
        child: Semantics(header: true, child: Text(t, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.of(context).muted))),
      );

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final apple = appleKeys();
    final phone = phoneLayout(context, touch: widget.touch);
    final table = helpTable(apple: apple, phone: phone);
    final on = _pref ?? !phone; // controller.hintOn과 같은 규칙
    List<Widget> group((String, List<(String, String)>) g) => [
          _h4(context, g.$1),
          for (final (k, what) in g.$2) _row(context, Text(what, style: TextStyle(fontSize: 13, color: c.text)), _keys(context, k)),
        ];
    final left = [for (final g in table.take(5)) ...group(g)];
    final right = [
      for (final g in table.skip(5)) ...group(g),
      _h4(context, '설정'),
      _row(
        context,
        Text('하단 힌트 바 (끄면 여기서 다시 켬)', style: TextStyle(fontSize: 13, color: c.text)),
        AppButton(
          key: const ValueKey('help-hint'),
          pressed: on,
          semanticsLabel: '하단 힌트 바',
          onPressed: () {
            setState(() => _pref = !on);
            widget.onHint(!on);
          },
          child: Text(on ? '켜짐' : '꺼짐'),
        ),
      ),
    ];
    final wide = MediaQuery.sizeOf(context).width > 720;
    return _Frame(
      maxWidth: 840,
      onKey: (e) {
        final mod = apple ? HardwareKeyboard.instance.isMetaPressed : HardwareKeyboard.instance.isControlPressed;
        if (mod && e.logicalKey == LogicalKeyboardKey.slash) {
          Navigator.of(context).pop();
          return KeyEventResult.handled; // 라우터의 ⌘/(다시 열기)까지 가지 않게
        }
        return KeyEventResult.ignored;
      },
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        label: '단축키',
        explicitChildNodes: true,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // 닫기는 제목 줄에: 처음 포커스가 표 시작을 가리지 않게
          Row(children: [
            Expanded(child: _title(context, '단축키')),
            AppButton(key: const ValueKey('help-close'), style: BtnStyle.primary, autofocus: true, onPressed: () => Navigator.of(context).pop(), child: const Text('닫기')),
          ]),
          const SizedBox(height: 6),
          _body(context, keyLabel('Esc · ⌘/로 닫기. 대화상자가 열려 있으면 그 대화상자 키만 작동합니다.', apple: apple)),
          const SizedBox(height: 8),
          Flexible(
            child: SingleChildScrollView(
              controller: _scroll,
              child: wide
                  ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left)),
                      const SizedBox(width: 28),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right)),
                    ])
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...left, ...right]),
            ),
          ),
        ]),
      ),
    );
  }
}
