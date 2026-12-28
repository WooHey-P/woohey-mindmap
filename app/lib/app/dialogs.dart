// 대화상자. 버튼 규칙(macOS): 왼쪽부터 취소 — 대안 — 기본(오른쪽·파란색·시작 포커스).
// 데이터를 잃는 확인은 취소(시작 포커스) — 위험(빨간 테두리). Esc = 취소(null). 바깥 클릭으로는 닫히지 않는다(네이티브 <dialog>와 같게).
// 닫은 뒤 포커스 복원(열기 직전 요소, 없으면 fallback)은 여는 쪽(AppController._modal)이 한다.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../cloud/cloud_api.dart' show CloudProvider, expiredError, popupBlockedError, rateError, signInFailedError;
import '../file/flow.dart' show Btn, BtnKind;
import '../input/keymap.dart';
import '../input/router.dart' show appleKeys;
import '../ui/brand_logo.dart';
import '../ui/help_table.dart';
import 'map_sketch.dart';
import '../map/map_style.dart' show hexOf, paletteMax, parseHex;
import 'theme.dart';
import 'widgets.dart';

/// 대화상자 틀: 제목·본문을 의미 구조로 잇고(Semantics), Esc면 null로 닫는다
class _Frame extends StatelessWidget {
  final double maxWidth;
  final double maxHeight;
  final Widget child;
  final bool Function()? escBlocked; // 한글 조합 중 Esc는 조합 취소(입력기 몫)
  final KeyEventResult Function(KeyEvent e)? onKey;
  const _Frame({required this.child, this.maxWidth = 460, this.maxHeight = double.infinity, this.escBlocked, this.onKey});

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
          constraints: BoxConstraints(maxWidth: (size.width - 32).clamp(0, maxWidth), maxHeight: math.min(size.height - 48, maxHeight)),
          // 그림자는 Material 바깥(안쪽에 두면 그림자가 대화상자 바탕 위를 덮어 회색으로 보인다)
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              boxShadow: const [BoxShadow(color: Color(0x0f000000), offset: Offset(0, 1), blurRadius: 2), BoxShadow(color: Color(0x14000000), offset: Offset(0, 6), blurRadius: 20)],
            ),
            child: Material(
              color: c.surface,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.controlLine)),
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
          // 낮은 화면: 글만 밀리고 버튼은 늘 보인다
          Flexible(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
          ]))),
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

/// 로그인 실패 안내: 무엇이 잘못됐나(제목) + 무엇을 하면 되나(본문). [name] = AccessError.name, null = 로그인은 됐지만 이 기기에 저장 못 함
({String title, String body}) signInFailure(String? name) => switch (name) {
      null => (title: '이 기기에 로그인을 저장하지 못했습니다', body: '저장 공간을 확인하고 다시 고르세요.'),
      expiredError => (title: '로그인 시간이 지났습니다', body: '아래에서 다시 고르면 새로 시작합니다.'),
      rateError => (title: '시도가 너무 잦습니다', body: '잠시 기다렸다가 다시 고르세요.'),
      signInFailedError => (title: '로그인하지 못했습니다', body: '취소됐거나 실패했습니다. 아래에서 다시 고르세요.'),
      popupBlockedError => (title: '로그인 창이 막혔습니다', body: '브라우저에서 이 사이트의 팝업을 허용한 뒤 다시 고르세요.'),
      _ => (title: '클라우드에 연결하지 못했습니다', body: '인터넷 연결을 확인하고 다시 고르세요.'),
    };

/// 클라우드 로그인: 맵 그림 → 질문 → 방식 버튼(서버가 준 순서) → 계정 안내. 실패하면 그림의 가지가 끊기고 [failure]가 제목·본문이 된다.
/// 고른 방식 id(닫기·Esc면 null)
class SignInDialog extends StatelessWidget {
  final List<CloudProvider> providers;
  final ({String title, String body})? failure;
  const SignInDialog({super.key, required this.providers, this.failure});

  /// 브랜드 규정 색(Apple: 바탕과 반대인 검정·흰색, Google: 흰 바탕·회색 테두리 / 다크 #131314)
  static (Color, Color, Color)? _brand(String id, Brightness b) => switch ((id, b)) {
    ('apple', Brightness.light) => (const Color(0xFF000000), const Color(0xFFFFFFFF), const Color(0xFF000000)),
    ('apple', Brightness.dark) => (const Color(0xFFFFFFFF), const Color(0xFF000000), const Color(0xFFFFFFFF)),
    ('google', Brightness.light) => (const Color(0xFFFFFFFF), const Color(0xFF1F1F1F), const Color(0xFF747775)),
    ('google', Brightness.dark) => (const Color(0xFF131314), const Color(0xFFE3E3E3), const Color(0xFF8E918F)),
    _ => null,
  };

  /// 제공자가 정한 문구(Apple「Apple로 계속하기」· Google「Google 계정으로 계속하기」)
  static String label(CloudProvider p) => switch (p.id) {
    'apple' => 'Apple로 계속하기',
    _ => '${p.name} 계정으로 계속하기',
  };

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final b = Theme.of(context).brightness;
    final f = failure;
    final (title, body) = f == null ? ('어떤 계정으로 로그인할까요?', '로그인하면 여러 기기와 웹에서 같은 맵을 열고 고칩니다.') : (f.title, f.body);
    // 낮은 화면·큰 글자에서는 그림을 빼 버튼이 먼저 보이게 한다
    final art = MediaQuery.sizeOf(context).height >= 540 && MediaQuery.textScalerOf(context).scale(10) <= 13;
    final narrow = MediaQuery.sizeOf(context).width < 400;
    return _Frame(
      maxWidth: 380,
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        label: '클라우드 로그인: $title',
        hint: body,
        explicitChildNodes: true,
        // 큰 글자·낮은 화면에서는 안을 굴린다
        child: SingleChildScrollView(
          child: Stack(children: [
            Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (art) ...[
                const SizedBox(height: 8),
                Center(child: MapSketch(key: const ValueKey('signin-art'), root: '내 맵', kids: [for (final t in const ['컴퓨터', '휴대폰', '웹']) (t, c.accent)], broken: f != null, width: narrow ? 172 : 234)),
                const SizedBox(height: 18),
              ],
              Column(key: f == null ? null : const ValueKey('signin-note'), children: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: art ? 0 : 36), // 그림이 없으면 닫기 버튼과 같은 줄
                  child: Semantics(header: true, child: Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, height: 1.35, color: f == null ? c.text : c.danger))),
                ),
                const SizedBox(height: 6),
                Text(body, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, height: 1.5, color: c.muted)),
              ]),
              const SizedBox(height: 18),
              for (final (i, p) in providers.indexed) ...[
                if (i > 0) const SizedBox(height: 10),
                AppButton(
                  key: ValueKey('signin-${p.id}'),
                  autofocus: i == 0,
                  height: 48,
                  padding: EdgeInsets.zero,
                  colors: _brand(p.id, b),
                  expand: true,
                  onPressed: () => Navigator.of(context).pop(p.id),
                  // 로고는 왼쪽 같은 자리, 문구는 가운데. 넘치면 자르거나 줄이지 않고 줄을 바꾼다
                  child: Row(children: [
                    SizedBox.square(dimension: 46, child: Center(child: providerLogo(p.id, ink: _brand(p.id, b)?.$2 ?? c.text))),
                    Expanded(child: Text(label(p), maxLines: 4, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
                    SizedBox(width: narrow ? 12 : 46), // 좁으면 가운데보다 글자 크기를 지킨다
                  ]),
                ),
              ],
              const SizedBox(height: 16),
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: '방식이 다르면 다른 계정입니다.', style: TextStyle(color: c.text, fontWeight: FontWeight.w600)),
                  const TextSpan(text: ' 전에 로그인한 적이 있으면 같은 방식을 고르세요.'),
                ]),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: c.muted, height: 1.5),
              ),
              const SizedBox(height: 4),
            ]),
            Positioned(
              top: 0,
              right: 0,
              child: AppButton(
                key: const ValueKey('dlg-cancel'),
                icon: true,
                height: 32,
                style: BtnStyle.flat,
                semanticsLabel: '닫기',
                onPressed: () => Navigator.of(context).pop(),
                child: Icon(Icons.close, size: 18, color: c.muted),
              ),
            ),
          ]),
        ),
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

/// 가지 색 직접 고르기: 색 칸(1~[paletteMax]개)을 골라 막대나 #rrggbb로 바꾼다. 결과는 파일에 쓰는 글(「#a,#b」), 취소면 null
class PaletteDialog extends StatefulWidget {
  final List<Color> colors;
  const PaletteDialog({super.key, required this.colors});

  @override
  State<PaletteDialog> createState() => _PaletteDialogState();
}

class _PaletteDialogState extends State<PaletteDialog> {
  late final _colors = [for (final c in widget.colors) HSVColor.fromColor(c)]; // HSV로 들고 있어야 채도 0에서도 색상이 남는다
  var _at = 0;
  late final _hexCtl = TextEditingController(text: hexOf(widget.colors.first));

  @override
  void dispose() {
    _hexCtl.dispose();
    super.dispose();
  }

  /// 입력란의 색(# 없이 써도 된다). 다 쓰지 않았거나 틀리면 null
  Color? get _typed {
    final v = _hexCtl.text.trim();
    return parseHex(v.startsWith('#') ? v : '#$v');
  }

  void _pick(int i) => setState(() {
        _at = i;
        _hexCtl.text = hexOf(_colors[i].toColor());
      });

  void _set(HSVColor c) => setState(() {
        _colors[_at] = c;
        _hexCtl.text = hexOf(c.toColor());
      });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final now = _colors[_at];
    Widget bar(String name, double v, double max, HSVColor Function(double) f) => Row(children: [
          SizedBox(width: 44, child: Text(name, style: TextStyle(fontSize: 12, color: c.muted))),
          Expanded(child: Slider(key: ValueKey('palette-$name'), value: v, max: max, activeColor: c.accent, semanticFormatterCallback: (x) => '$name ${(x / max * 100).round()}%', onChanged: (x) => _set(f(x)))),
        ]);
    return _Frame(
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        label: '가지 색 고르기',
        explicitChildNodes: true,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _title(context, '가지 색 고르기'),
                const SizedBox(height: 6),
                _body(context, '왼쪽 색부터 가지에 차례로 씁니다. 글자와 선은 잘 보이게 자동으로 맞춥니다.'),
                const SizedBox(height: 14),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final (i, x) in _colors.indexed)
                    AppButton(
                      key: ValueKey('palette-$i'),
                      icon: true,
                      height: 34,
                      autofocus: i == 0,
                      pressed: i == _at,
                      semanticsLabel: '${i + 1}번째 색 ${hexOf(x.toColor())}',
                      onPressed: () => _pick(i),
                      child: Container(width: 20, height: 20, decoration: BoxDecoration(color: x.toColor(), shape: BoxShape.circle, border: Border.all(color: c.controlLine))),
                    ),
                  if (_colors.length < paletteMax)
                    AppButton(
                      key: const ValueKey('palette-add'),
                      icon: true,
                      height: 34,
                      semanticsLabel: '색 추가',
                      tooltip: '색 추가',
                      onPressed: () {
                        _colors.add(now);
                        _pick(_colors.length - 1);
                      },
                      child: const Icon(Icons.add_rounded, size: 18),
                    ),
                ]),
                const SizedBox(height: 10),
                bar('색상', now.hue, 360, now.withHue),
                bar('채도', now.saturation, 1, now.withSaturation),
                bar('밝기', now.value, 1, now.withValue),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(
                    child: Semantics(
                      label: '색 값',
                      child: TextField(
                        key: const ValueKey('palette-hex'),
                        controller: _hexCtl,
                        autocorrect: false,
                        enableSuggestions: false,
                        style: TextStyle(fontSize: 14, color: c.text),
                        onChanged: (_) => setState(() {
                          final x = _typed;
                          if (x != null) _colors[_at] = HSVColor.fromColor(x); // 다 쓴 값만 반영(쓰는 중인 글자는 그대로)
                        }),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '#rrggbb',
                          errorText: _typed == null ? '#rrggbb 꼴로 적으세요' : null,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                          enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: c.controlLine), borderRadius: BorderRadius.circular(6)),
                          focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: c.focus, width: 2), borderRadius: BorderRadius.circular(6)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppButton(
                    key: const ValueKey('palette-remove'),
                    onPressed: _colors.length < 2
                        ? null
                        : () {
                            _colors.removeAt(_at);
                            _pick(_at.clamp(0, _colors.length - 1));
                          },
                    child: const Text('이 색 빼기'),
                  ),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
            AppButton(key: const ValueKey('dlg-cancel'), onPressed: () => Navigator.of(context).pop(), child: const Text('취소')),
            AppButton(key: const ValueKey('dlg-ok'), style: BtnStyle.primary, onPressed: _typed == null ? null : () => Navigator.of(context).pop([for (final x in _colors) hexOf(x.toColor())].join(',')), child: const Text('쓰기')),
          ]),
        ]),
      ),
    );
  }
}

/// 도움말 찾기의 영어 낱말(한글 낱말이 든 줄을 이 낱말로도 찾는다)
const _english = [
  ('접기', 'fold collapse'), ('펼치기', 'unfold expand'), ('실행 취소', 'undo'), ('다시 실행', 'redo'), ('되돌리기', 'undo revert reset'),
  ('저장', 'save'), ('열기', 'open'), ('도움말', 'help shortcut keyboard'), ('단축키', 'shortcut hotkey keybinding'),
  ('자식', 'child subtopic'), ('형제', 'sibling'), ('부모', 'parent'), ('루트', 'root'), ('토픽', 'topic node'), ('노드', 'node topic'),
  ('추가', 'add new insert create'), ('삽입', 'insert'), ('삭제', 'delete remove'), ('지우기', 'delete remove clear'),
  ('복사', 'copy'), ('잘라내기', 'cut'), ('붙여넣기', 'paste'), ('선택', 'select selection'), ('고르기', 'select pick'), ('전체', 'all'),
  ('이동', 'move navigate'), ('옮기기', 'move drag'), ('순서', 'order reorder'), ('들여쓰기', 'indent'), ('내어쓰기', 'outdent'),
  ('제목', 'title rename edit'), ('고치기', 'edit rename'), ('쓰기', 'write type edit'), ('확정', 'commit confirm'), ('취소', 'cancel'),
  ('줄바꿈', 'newline line break'), ('메모', 'note memo'), ('꾸밈', 'style format decorate'), ('색', 'color'), ('경계', 'boundary'), ('요약', 'summary'),
  ('할 일', 'todo task checkbox'), ('완료', 'done complete'), ('관계선', 'relationship relation link connect'), ('잇기', 'connect link'),
  ('형광펜', 'highlight'), ('그림', 'image picture'), ('일정', 'schedule date gantt calendar'), ('레이아웃', 'layout structure'),
  ('구조', 'structure layout'), ('정렬', 'tidy align arrange'), ('자유 배치', 'free layout position'), ('떠 있는', 'floating'),
  ('확대', 'zoom in'), ('축소', 'zoom out'), ('맞춤', 'fit zoom'), ('화면', 'view screen'), ('아웃라인', 'outline'),
  ('메뉴', 'menu context'), ('클릭', 'click'), ('끌기', 'drag'), ('휠', 'wheel scroll'), ('핀치', 'pinch'), ('상단 바', 'toolbar'),
  ('힌트', 'hint'), ('한글', 'korean ime'), ('파일', 'file'), ('내보내기', 'export'), ('가져오기', 'import'),
];

final _keyPart = RegExp(r'^[⌘⌥⇧←↑↓→⌫]|^(Tab|Enter|Esc|Space|Delete|F\d|Ctrl|Alt|Shift)');
// 수정 키 + 마우스 동작(⌘클릭 · ⌥+끌기 · Ctrl+휠): 키는 자판 모양, 동작은 글로
final _mixed = RegExp(r'^((?:[⌘⌥⇧]|Ctrl\+|Alt\+|Shift\+)+)\+?([가-힣].*)$');

/// 단축키 도움말: 찾기(글자 · 키를 직접 눌러서) · 묶음 고르기 · 바꿀 수 있는 키는 ✎로 내 키로(keymap, 기기에 저장).
/// 표는 라우터의 실제 배정(helpTable). Esc·도움말 키·닫기로 닫는다. 하단 힌트 바 켜기·끄기 설정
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
  final _q = TextEditingController(); // 글자로 찾기
  final _searchFocus = FocusNode(debugLabel: 'help-search');
  final _recFocus = FocusNode(debugLabel: 'help-record', skipTraversal: true);
  String? _group; // 고른 묶음(null = 전체)
  bool _hunt = false; // 키를 눌러 찾는 중
  String? _huntKey; // 눌러서 찾는 키(기호 표기)
  Cmd? _editing; // 키를 바꾸는 중인 명령
  String? _err; // 바꾸려던 키를 쓸 수 없는 까닭
  String? _notice; // 방금 바꾼 결과

  @override
  void initState() {
    super.initState();
    keymap.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    keymap.removeListener(_changed);
    _scroll.dispose();
    _q.dispose();
    _searchFocus.dispose();
    _recFocus.dispose();
    super.dispose();
  }

  bool get _composing => _q.value.composing.isValid && !_q.value.composing.isCollapsed;
  bool get _recording => _hunt || _editing != null;

  /// 찾는 말: 묶음 제목·이름·덧붙임·키 어디든(대소문자 무시). cmd·opt·shift 등 영어 이름은 기호로도 찾는다
  static bool _hit(String q, String title, HelpRow r) {
    final ko = '$title ${r.what} ${r.detail ?? ''} ${r.keys} ${r.cmd?.title ?? ''}';
    // 영어 이름으로도(fold · undo · zoom …): 줄에 든 한글 낱말의 영어 낱말을 덧붙여 찾는다
    final hay = '$ko ${[for (final (k, en) in _english) if (ko.contains(k)) en].join(' ')}'.toLowerCase();
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    return words.every(
      (w) =>
          hay.contains(w) ||
          hay.contains(switch (w) {
            'cmd' || 'command' => '⌘',
            'opt' || 'option' => '⌥',
            'shift' => '⇧',
            'del' || 'backspace' => '⌫',
            'up' => '↑',
            'down' => '↓',
            'left' => '←',
            'right' => '→',
            _ => w,
          }),
    );
  }

  void _stopRecording() {
    setState(() {
      _hunt = false;
      _editing = null;
    });
    if (!phoneLayout(context, touch: widget.touch)) _searchFocus.requestFocus();
  }

  void _startEdit(Cmd c) {
    setState(() {
      _editing = c;
      _hunt = false;
      _err = null;
      _notice = null;
    });
    _recFocus.requestFocus();
  }

  void _startHunt() {
    setState(() {
      _hunt = true;
      _editing = null;
      _notice = null;
    });
    _recFocus.requestFocus();
  }

  /// 키 받기(바꾸기·눌러서 찾기): 수정 키만 누른 동안은 기다리고, Esc는 그만
  KeyEventResult _onRecKey(FocusNode node, KeyEvent e) {
    if (!_recording || !node.hasPrimaryFocus) return KeyEventResult.ignored;
    if (e is KeyUpEvent) return KeyEventResult.handled;
    final kb = HardwareKeyboard.instance;
    final mods = kb.isShiftPressed || kb.isAltPressed || kb.isMetaPressed || kb.isControlPressed;
    if (e.logicalKey == LogicalKeyboardKey.escape && !mods) {
      _stopRecording();
      return KeyEventResult.handled;
    }
    final modifierKeys = {
      LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight, //
      LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight,
    };
    if (modifierKeys.contains(e.logicalKey) || e is KeyRepeatEvent) return KeyEventResult.handled;
    final apple = appleKeys();
    final label = Keymap.labelOf(e, apple: apple);
    if (_hunt) {
      setState(() => _huntKey = label ?? '');
      _stopRecording();
      return KeyEventResult.handled;
    }
    final c = _editing!;
    final problem = label == null ? '이 키는 단축키로 쓸 수 없습니다' : Keymap.problem(label);
    if (problem != null) {
      setState(() => _err = platformKeys(problem, apple: apple));
      return KeyEventResult.handled;
    }
    final other = keymap.assign(c, label!);
    final now = platformKeys(label, apple: apple);
    _notice = other == null ? '「${c.title}」 키를 $now(으)로 바꿨습니다' : '「${c.title}」 = $now · 이 키를 쓰던 「${other.title}」은 ${platformKeys(keymap.of(other), apple: apple)}(으)로 맞바꿨습니다';
    _stopRecording();
    return KeyEventResult.handled;
  }

  Widget _cap(BuildContext context, String t, {bool on = false}) {
    final c = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: on ? c.accentWeak : c.surface2,
        borderRadius: BorderRadius.circular(5),
        border: Border(
          top: BorderSide(color: on ? c.accent : c.controlLine),
          left: BorderSide(color: on ? c.accent : c.controlLine),
          right: BorderSide(color: on ? c.accent : c.controlLine),
          bottom: BorderSide(color: on ? c.accent : c.controlLine, width: 2), // 자판 모양
        ),
      ),
      child: Text(
        t,
        style: TextStyle(fontFamily: monoFamily, fontFamilyFallback: monoFallback, fontSize: 12, color: on ? c.accent : c.text, height: 1.35),
      ),
    );
  }

  Widget _keys(BuildContext context, String keys, {bool custom = false}) {
    final c = AppColors.of(context);
    if (keys.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final p in keys.split(' · '))
          if (_mixed.firstMatch(p) case final m?) ...[
            _cap(context, m[1]!.replaceAll(RegExp(r'\+$'), ''), on: custom),
            Text(m[2]!, style: TextStyle(fontSize: 12, color: c.muted)),
          ] else if (_keyPart.hasMatch(p))
            _cap(context, p, on: custom)
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: c.line.withValues(alpha: 0.5)),
              child: Text(p, style: TextStyle(fontSize: 12, color: c.muted, height: 1.35)),
            ),
      ],
    );
  }

  Widget _row(BuildContext context, HelpRow r, {required bool first, required bool editable}) {
    final c = AppColors.of(context);
    final cmd = r.cmd;
    final editing = cmd != null && _editing == cmd;
    final custom = cmd != null && keymap.isCustom(cmd);
    return Container(
      key: cmd == null ? null : ValueKey('help-row-${cmd.name}'),
      padding: const EdgeInsets.fromLTRB(12, 7, 6, 7),
      decoration: BoxDecoration(
        color: editing ? c.accentWeak.withValues(alpha: 0.5) : null,
        border: first ? null : Border(top: BorderSide(color: c.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.what,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.text, height: 1.35),
                ),
                if (r.detail != null) Text(r.detail!, style: TextStyle(fontSize: 12, color: c.muted, height: 1.4)),
                if (editing && _err != null)
                  Text(
                    _err!,
                    key: const ValueKey('help-key-error'),
                    style: TextStyle(fontSize: 12, color: c.danger, height: 1.4),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 250),
            child: editing
                ? Container(
                    key: const ValueKey('help-recording'),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: c.accent, width: 1.5),
                    ),
                    child: Text('새 키를 누르세요 · Esc 취소', style: TextStyle(fontSize: 12, color: c.accent)),
                  )
                : _keys(context, r.keys, custom: custom),
          ),
          if (editable)
            SizedBox(
              width: 64,
              child: cmd == null
                  ? null
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (custom)
                          AppButton(
                            key: ValueKey('help-reset-${cmd.name}'),
                            icon: true,
                            style: BtnStyle.flat,
                            semanticsLabel: '${cmd.title} 기본 키로',
                            tooltip: '기본 키(${platformKeys(cmd.def)})로',
                            onPressed: () {
                              final other = keymap.reset(cmd);
                              setState(() => _notice = '「${cmd.title}」 키를 기본값으로 되돌렸습니다${other == null ? '' : ' · 「${other.title}」은 ${platformKeys(keymap.of(other))}'}');
                            },
                            child: Icon(Icons.restart_alt, size: 16, color: c.muted),
                          ),
                        AppButton(
                          key: ValueKey('help-edit-${cmd.name}'),
                          icon: true,
                          style: BtnStyle.flat,
                          semanticsLabel: '${cmd.title} 키 바꾸기',
                          tooltip: '키 바꾸기',
                          onPressed: () => editing ? _stopRecording() : _startEdit(cmd),
                          child: Icon(editing ? Icons.close : Icons.edit_outlined, size: 16, color: editing ? c.accent : c.muted),
                        ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, String label, bool on, VoidCallback tap, {Key? key}) {
    final c = AppColors.of(context);
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(14),
        onTap: tap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: on ? c.accent : null,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? c.accent : c.controlLine),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: on ? c.accentText : c.text, fontWeight: on ? FontWeight.w600 : FontWeight.w400),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final apple = appleKeys();
    final phone = phoneLayout(context, touch: widget.touch);
    final editable = !phone; // 화면 자판·터치에는 키 바꾸기·눌러서 찾기를 두지 않는다
    final q = _q.text.trim();
    final hunt = _huntKey == null || _huntKey!.isEmpty ? null : platformKeys(_huntKey!, apple: apple);
    final all = helpTable(apple: apple, phone: phone);
    final table = [
      for (final (title, rows) in all)
        if (_group == null || _group == title)
          (
            title,
            [
              for (final r in rows)
                if ((q.isEmpty || _hit(q, title, r)) && (hunt == null || r.keys.split(' · ').contains(hunt))) r,
            ],
          ),
    ].where((g) => g.$2.isNotEmpty).toList();
    final on = _pref ?? !phone; // controller.hintOn과 같은 규칙
    final empty = hunt != null
        ? '$hunt 키는 아직 아무 기능에도 쓰지 않습니다 — ✎로 원하는 기능에 줄 수 있습니다'
        : _huntKey == ''
        ? '이 키는 단축키로 쓸 수 없습니다'
        : q.isNotEmpty
        ? '「$q」에 맞는 단축키가 없습니다'
        : '단축키가 없습니다';
    return _Frame(
      maxWidth: 720,
      maxHeight: 860,
      escBlocked: () => _composing,
      onKey: (e) {
        if (_recording) return KeyEventResult.ignored; // 키 받기 Focus가 먼저 받는다
        // 찾는 말·눌러 찾은 키가 있으면 Esc는 먼저 지운다(한 번 더 누르면 닫기)
        if (e.logicalKey == LogicalKeyboardKey.escape && !_composing && (_q.text.isNotEmpty || _huntKey != null)) {
          setState(() {
            _q.clear();
            _huntKey = null;
          });
          return KeyEventResult.handled;
        }
        if (keymap.hits(Cmd.help, e, apple: apple)) {
          Navigator.of(context).pop();
          return KeyEventResult.handled; // 라우터의 도움말 키(다시 열기)까지 가지 않게
        }
        return KeyEventResult.ignored;
      },
      child: Focus(
        focusNode: _recFocus,
        onKeyEvent: _onRecKey,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          label: '단축키',
          explicitChildNodes: true,
          child: Column(
            mainAxisSize: MainAxisSize.max, // 높이 고정: 찾거나 묶음을 골라 줄이 줄어도 대화상자가 출렁이지 않게
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 닫기는 제목 줄에: 처음 포커스가 표 시작을 가리지 않게
              Row(
                children: [
                  Expanded(child: _title(context, '단축키')),
                  AppButton(key: const ValueKey('help-close'), style: BtnStyle.primary, autofocus: phone, onPressed: () => Navigator.of(context).pop(), child: const Text('닫기')),
                ],
              ),
              const SizedBox(height: 4),
              _body(context, keyLabel(editable ? '찾거나, 키를 직접 눌러 찾거나, ✎로 내 키로 바꿀 수 있습니다. Esc · ⌘/로 닫기.' : 'Esc · ⌘/로 닫기.', apple: apple)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      label: '단축키 찾기',
                      textField: true,
                      child: TextField(
                        key: const ValueKey('help-search'),
                        controller: _q,
                        focusNode: _searchFocus,
                        autofocus: !phone, // 휴대폰은 화면 키보드가 표를 가리지 않게 닫기 버튼에
                        autocorrect: false,
                        enableSuggestions: false,
                        onChanged: (_) => setState(() {}),
                        onTapOutside: (_) {}, // 대화상자 안 다른 곳을 눌러도 포커스를 놓지 않는다(놓으면 Esc·⌘/가 대화상자에 오지 않음)
                        style: TextStyle(fontSize: 14, color: c.text),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '기능 이름으로 찾기 — 예: 복사, 관계선, cmd shift',
                          hintStyle: TextStyle(fontSize: 13, color: c.muted),
                          prefixIcon: Icon(Icons.search, size: 18, color: c.muted),
                          prefixIconConstraints: const BoxConstraints(minWidth: 34),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                          enabledBorder: OutlineInputBorder(
                            borderSide: BorderSide(color: c.controlLine),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderSide: BorderSide(color: c.focus, width: 2),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (editable) ...[
                    const SizedBox(width: 8),
                    AppButton(
                      key: const ValueKey('help-hunt'),
                      pressed: _hunt,
                      tooltip: '누른 키가 어떤 기능인지 찾기',
                      onPressed: () => _hunt ? _stopRecording() : _startHunt(),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.keyboard_outlined, size: 16, color: _hunt ? c.accent : c.text),
                          const SizedBox(width: 6),
                          Text(_hunt ? '키를 누르세요…' : '키로 찾기'),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              if (hunt != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('누른 키 ', style: TextStyle(fontSize: 12, color: c.muted)),
                    _cap(context, hunt, on: true),
                    const SizedBox(width: 6),
                    AppButton(
                      key: const ValueKey('help-hunt-clear'),
                      icon: true,
                      style: BtnStyle.flat,
                      semanticsLabel: '누른 키 지우기',
                      onPressed: () => setState(() => _huntKey = null),
                      child: Icon(Icons.close, size: 14, color: c.muted),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _chip(context, '전체', _group == null, () => setState(() => _group = null), key: const ValueKey('help-group-all')),
                  for (final (title, _) in all) _chip(context, title, _group == title, () => setState(() => _group = _group == title ? null : title), key: ValueKey('help-group-$title')),
                ],
              ),
              if (_notice != null) ...[
                const SizedBox(height: 10),
                Container(
                  key: const ValueKey('help-notice'),
                  padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                  decoration: BoxDecoration(color: c.accentWeak, borderRadius: BorderRadius.circular(6)),
                  child: Row(
                    children: [
                      Icon(Icons.check_circle_outline, size: 16, color: c.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_notice!, style: TextStyle(fontSize: 12.5, color: c.text)),
                      ),
                      AppButton(
                        icon: true,
                        style: BtnStyle.flat,
                        semanticsLabel: '알림 닫기',
                        onPressed: () => setState(() => _notice = null),
                        child: Icon(Icons.close, size: 14, color: c.muted),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Expanded(
                child: SingleChildScrollView(
                  controller: _scroll,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (table.isEmpty)
                        Padding(
                          key: const ValueKey('help-none'),
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            empty,
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, color: c.muted),
                          ),
                        ),
                      for (final (title, rows) in table) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 6, left: 2),
                          child: Semantics(
                            header: true,
                            child: Text(
                              title,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.muted, letterSpacing: 0.2),
                            ),
                          ),
                        ),
                        Container(
                          decoration: BoxDecoration(
                            color: c.bg,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: c.line),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [for (var i = 0; i < rows.length; i++) _row(context, rows[i], first: i == 0, editable: editable)],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text('하단 힌트 바', style: TextStyle(fontSize: 13, color: c.text)),
                  const SizedBox(width: 8),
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
                  const Spacer(),
                  if (keymap.customCount > 0)
                    AppButton(
                      key: const ValueKey('help-reset-all'),
                      style: BtnStyle.flat,
                      onPressed: () {
                        keymap.reset();
                        setState(() => _notice = '모든 키를 기본값으로 되돌렸습니다');
                      },
                      child: Text('바꾼 키 ${keymap.customCount}개 · 모두 기본값으로'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 날짜 고르기(달력 한 달): 날짜를 누르거나 방향키로 옮겨 Enter = 그 날('YYYY-MM-DD'), 「날짜 지우기」 = '', Esc·취소 = null.
/// 방향키 ←→ 하루 · ↑↓ 한 주 · PageUp·PageDown 한 달. 주는 일요일부터(국내 달력)
class DatePickDialog extends StatefulWidget {
  final String title;
  final DateTime initial;
  final bool clearable;
  const DatePickDialog({super.key, required this.title, required this.initial, this.clearable = false});

  @override
  State<DatePickDialog> createState() => _DatePickDialogState();
}

class _DatePickDialogState extends State<DatePickDialog> {
  late DateTime _cur = widget.initial;
  final _focus = FocusNode(debugLabel: 'date-pick');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  void _move(int days) => setState(() => _cur = DateTime(_cur.year, _cur.month, _cur.day + days));

  void _month(int k) => setState(() {
    final last = DateTime(_cur.year, _cur.month + k + 1, 0).day; // 그 달 마지막 날
    _cur = DateTime(_cur.year, _cur.month + k, _cur.day.clamp(1, last));
  });

  KeyEventResult _key(KeyEvent e) {
    final k = e.logicalKey;
    switch (k) {
      case LogicalKeyboardKey.arrowLeft:
        _move(-1);
      case LogicalKeyboardKey.arrowRight:
        _move(1);
      case LogicalKeyboardKey.arrowUp:
        _move(-7);
      case LogicalKeyboardKey.arrowDown:
        _move(7);
      case LogicalKeyboardKey.pageUp:
        _month(-1);
      case LogicalKeyboardKey.pageDown:
        _month(1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        Navigator.of(context).pop(_iso(_cur));
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final first = DateTime(_cur.year, _cur.month, 1);
    final lead = first.weekday % 7; // 일요일 = 0
    final days = DateTime(_cur.year, _cur.month + 1, 0).day;
    Widget cell(int day) {
      final d = DateTime(_cur.year, _cur.month, day);
      final on = d == _cur, isToday = d == today, sun = d.weekday == DateTime.sunday;
      return GestureDetector(
        key: ValueKey('date-${_iso(d)}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).pop(_iso(d)),
        child: Container(
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? c.accent : null,
            border: isToday && !on ? Border.all(color: c.accent) : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '$day',
            style: TextStyle(fontSize: 13, color: on ? c.accentText : (sun ? c.danger : c.text), fontWeight: on || isToday ? FontWeight.w700 : null),
          ),
        ),
      );
    }

    return _Frame(
      maxWidth: 320,
      onKey: _key,
      child: Focus(
        focusNode: _focus,
        child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _title(context, widget.title),
            const SizedBox(height: 10),
            Row(
              children: [
                AppButton(
                  key: const ValueKey('date-prev'),
                  icon: true,
                  style: BtnStyle.flat,
                  semanticsLabel: '이전 달',
                  onPressed: () => _month(-1),
                  child: const Icon(Icons.chevron_left_rounded, size: 18),
                ),
                Expanded(
                  child: Text(
                    '${_cur.year}년 ${_cur.month}월',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text),
                  ),
                ),
                AppButton(
                  key: const ValueKey('date-next'),
                  icon: true,
                  style: BtnStyle.flat,
                  semanticsLabel: '다음 달',
                  onPressed: () => _month(1),
                  child: const Icon(Icons.chevron_right_rounded, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 6),
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 1.25,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
              children: [
                for (final (i, w) in const ['일', '월', '화', '수', '목', '금', '토'].indexed)
                  Center(
                    child: Text(w, style: TextStyle(fontSize: 11, color: i == 0 ? c.danger : c.muted)),
                  ),
                for (var i = 0; i < lead; i++) const SizedBox.shrink(),
                for (var d = 1; d <= days; d++) cell(d),
              ],
            ),
            const SizedBox(height: 6),
            Text('←→ 하루 · ↑↓ 한 주 · PageUp·PageDown 한 달 · Enter 고르기', style: TextStyle(fontSize: 11, color: c.faint)),
            const SizedBox(height: 12),
            Row(
              children: [
                AppButton(key: const ValueKey('date-today'), style: BtnStyle.ghost, onPressed: () => Navigator.of(context).pop(_iso(today)), child: const Text('오늘')),
                if (widget.clearable) ...[
                  const SizedBox(width: 6),
                  AppButton(key: const ValueKey('date-clear'), style: BtnStyle.ghost, onPressed: () => Navigator.of(context).pop(''), child: const Text('날짜 지우기')),
                ],
                const Spacer(),
                AppButton(key: const ValueKey('date-cancel'), onPressed: () => Navigator.of(context).pop(), child: const Text('취소')),
              ],
            ),
          ],
        )),
      ),
    );
  }
}
