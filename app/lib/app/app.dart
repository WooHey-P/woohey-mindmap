// 앱 화면(index.html 구조): 미지원 안내 · 다른 창 사용 중 안내 · 첫 화면 · 편집 화면(상단 바 · 맵 | 아웃라인·메모 · 하단 힌트) + 알림·화면 읽기.
// 키 흐름: 맵 Focus(라우터 onMapKey) → 앱 루트 Focus(onGlobalKey, MaterialApp.builder) → 기본 단축키 → 입력란.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../file/access.dart' show unsupportedTitle, unsupportedBody;
import '../file/flow.dart' show BackupState, SaveStatus;
import '../file/instance.dart' show handOverLabel, handOverAsking;
import '../map/map_stage.dart';
import '../note/note_panel.dart';
import '../doc/wh_session.dart';
import '../outline/outline_tree.dart';
import '../outline/outline_view.dart';
import '../ui/help_table.dart' show keyLabel;
import 'controller.dart';
import 'deco_panel.dart';
import 'hints.dart';
import 'theme.dart';
import 'touch_bar.dart';
import 'welcome.dart';
import 'widgets.dart';

class MindmapApp extends StatefulWidget {
  final AppController controller;

  /// false면 start()를 부르지 않는다(테스트가 직접)
  final bool autoStart;
  const MindmapApp({super.key, required this.controller, this.autoStart = true});

  @override
  State<MindmapApp> createState() => _MindmapAppState();
}

class _MindmapAppState extends State<MindmapApp> {
  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    if (widget.autoStart) c.start();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: c.navigatorKey,
    title: 'woohey mindmap',
    debugShowCheckedModeBanner: false,
    theme: appTheme(Brightness.light),
    darkTheme: appTheme(Brightness.dark),
    themeMode: ThemeMode.system,
    builder: (context, child) => Focus(canRequestFocus: false, skipTraversal: true, onKeyEvent: (_, e) => c.router.onGlobalKey(e), child: child!),
    home: _Home(c: c),
  );
}

class _Home extends StatelessWidget {
  final AppController c;
  const _Home({required this.c});

  @override
  Widget build(BuildContext context) => Scaffold(
    // 휴대폰 상태 표시줄·노치 아래로(데스크톱·웹은 여백 0). 아래 여백은 터치 도구줄이 받는다
    body: SafeArea(bottom: false, child: ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final col = AppColors.of(context);
        Widget notice(String h, String p, {bool live = false, List<Widget> extra = const []}) => Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  liveRegion: live,
                  child: Column(
                    children: [
                      Text(
                        h,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: col.text),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        p,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 14, color: col.muted),
                      ),
                    ],
                  ),
                ),
                ...extra,
              ],
            ),
          ),
        );
        // 기다리는 탭: 「이 탭에서 쓰기」 + 상태(버튼과 따로 읽힘)
        List<Widget> handOver() => [
          const SizedBox(height: 20),
          AppButton(style: BtnStyle.primary, autofocus: true, onPressed: c.takeOver, semanticsLabel: c.askingHandOver ? '$handOverLabel — $handOverAsking' : null, child: const Text(handOverLabel)), // 묻는 중에도 포커스는 버튼에(다시 눌러도 한 번만)
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(c.handOverNote ?? '', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: col.muted)),
          ),
        ];
        return switch (c.screen) {
          Screen.loading => const SizedBox.expand(),
          Screen.unsupported => notice(unsupportedTitle, unsupportedBody),
          Screen.busy => notice(c.files.instance.busyTitle, c.files.instance.busyBody, live: true, extra: c.files.instance.canHandOver ? handOver() : const []),
          Screen.welcome => _withToast(c, WelcomeScreen(flow: c.flow, store: c.files.store, request: c.welcomeRequest, storeError: c.ui.storeError, rerender: c.renderWelcome)),
          Screen.editor => _withToast(c, EditorScreen(c: c)),
        };
      },
    )),
  );
}

/// 알림(하단 가운데 4초)·화면 읽기 문구(#live polite·#live-assert)
Widget _withToast(AppController c, Widget child) => Builder(
  builder: (context) {
    final col = AppColors.of(context);
    final msg = c.toastMsg;
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          left: 0,
          top: 0,
          width: 1,
          height: 1,
          child: Semantics(liveRegion: true, label: c.live, child: const SizedBox.shrink()),
        ),
        Positioned(
          left: 0,
          top: 0,
          width: 1,
          height: 1,
          child: Semantics(liveRegion: true, label: c.liveAssert, child: const SizedBox.shrink()),
        ),
        if (msg != null)
          Positioned(
            left: 16,
            right: 16,
            bottom: 50,
            child: Center(
              child: Semantics(
                liveRegion: true,
                child: Container(
                  key: const ValueKey('toast'),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: col.text,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: const [BoxShadow(color: Color(0x14000000), offset: Offset(0, 6), blurRadius: 20)],
                  ),
                  child: Text(msg, style: TextStyle(color: col.bg, fontSize: 13)),
                ),
              ),
            ),
          ),
      ],
    );
  },
);

class EditorScreen extends StatefulWidget {
  final AppController c;
  const EditorScreen({super.key, required this.c});

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  AppController get c => widget.c;

  // 맵·패널은 한 번 만든 위젯을 그대로 쓴다(상단 바·힌트가 바뀔 때 노드 층을 다시 짓지 않게)
  late final Widget _map = MapStage(view: c.view, edit: c.edit, router: c.router, touch: c.touch);
  late final Widget _outline = OutlinePanel(view: c.outlineText);
  late final Widget _outlinePhone = OutlinePanel(view: c.outlineText, onClose: c.toggleOutline);
  late final Widget _tree = OutlineTreePanel(view: c.outlineTree);
  late final Widget _treePhone = OutlineTreePanel(view: c.outlineTree, onClose: c.toggleOutline);
  late final Widget _note = NotePanelView(note: c.note);
  bool _hidden = false; // 휴대폰: 전체 화면 패널이 맵을 덮었다

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final side = c.outlineOpen || c.note.open;
    final phone = c.phone = phoneLayout(context, touch: c.touch);
    final hide = phone && side;
    // 대화상자가 열린 동안 크기가 바뀌면 포커스 이동을 미뤘다가 닫힌 뒤 다시 그릴 때 한다(닫으면 가려진 맵으로 돌아가 키를 잃던 결함)
    if (hide != _hidden && !c.modalOpen()) {
      _hidden = hide;
      // 패널이 맵을 덮으면 포커스는 패널로(가려진 맵은 ExcludeFocus로 키를 받지 않는다), 걷히면 맵으로.
      // 닫는 순간의 focusMap은 아직 ExcludeFocus 안이라 실패하므로 다시 그린 뒤 한 번 더
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || c.s == null || c.modalOpen() || c.topFocus.hasFocus) return;
        if (!hide) return c.focusMap();
        if (c.note.open) {
          c.note.focus();
        } else if (!c.outline.hasFocus) {
          c.toOutline();
        }
      });
    }
    final map = Semantics(
      container: true,
      label: '마인드맵',
      value: c.inputLabel,
      child: ColoredBox(color: col.bg, child: _map),
    );
    Widget panel() => DecoratedBox(
          decoration: BoxDecoration(
            color: col.surface,
            border: phone ? null : Border(left: BorderSide(color: col.line)),
          ),
          child: Stack(fit: StackFit.expand, children: [
            if (c.outlineOpen) c.s is WhSession ? (phone ? _treePhone : _tree) : (phone ? _outlinePhone : _outline),
            _note,
          ]),
        );
    return Title(
      title: c.windowTitle,
      color: col.accent,
      child: Stack(
        children: [
          Column(
            children: [
              _TopBar(c: c),
              Expanded(
                // 문서 전환 중 편집 입력 잠금
                child: IgnorePointer(
                  ignoring: c.locked,
                  child: ExcludeFocus(
                    excluding: c.locked,
                    // 휴대폰: 맵은 그대로 두고(상태·포커스 유지) 패널이 위를 덮는다
                    child: phone
                        ? Stack(fit: StackFit.expand, children: [
                            ExcludeFocus(excluding: side, child: ExcludeSemantics(excluding: side, child: map)),
                            if (side) Listener(behavior: HitTestBehavior.opaque, child: panel()),
                          ])
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: map),
                              // 아웃라인·메모: 고정 폭(넓은 창에서 맵을 40%씩 가리지 않게), 좁은 창은 화면의 40%까지
                              if (side) SizedBox(width: (MediaQuery.sizeOf(context).width * 0.4).clamp(0, 380), child: panel()),
                              if (c.decoOpen) SizedBox(width: 300, child: DecoPanel(c: c)),
                            ],
                          ),
                  ),
                ),
              ),
              // 휴대폰: 꾸밈 패널은 맵 아래·도구줄 위 시트(맵은 보이고 눌러서 대상을 바꾼다, 도구줄도 그대로)
              if (phone && c.decoOpen && !side)
                IgnorePointer(
                  ignoring: c.locked,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
                    child: DecoPanel(c: c, sheet: true),
                  ),
                ),
              if (c.hintOn) HintBar(state: c.hint),
              if (c.touch && !(phone && side)) TouchBar(c: c) else if (c.touch) const SafeArea(top: false, child: SizedBox(width: double.infinity)),
            ],
          ),
          if (c.menuOpen) Positioned(left: 10, top: 40, child: _FileMenu(c: c)),
          if (c.touchMenuOpen) Positioned.fill(child: TouchMenu(c: c)),
        ],
      ),
    );
  }
}

class _Sep extends StatelessWidget {
  const _Sep();
  @override
  Widget build(BuildContext context) => Container(width: 1, height: 20, margin: const EdgeInsets.symmetric(horizontal: 4), color: AppColors.of(context).line);
}

class _TopBar extends StatelessWidget {
  final AppController c;
  const _TopBar({required this.c});

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final k = TextStyle(fontSize: 11, color: col.faint);
    final st = c.saveStatus;
    final (stText, stFg, stBg) = switch (st) {
      SaveStatus.dirty => ('저장 안 됨', col.warn, col.warnWeak),
      SaveStatus.saving => ('저장 중…', col.muted, col.surface2),
      SaveStatus.saved => ('저장됨', col.ok, null),
      SaveStatus.failed => ('저장 실패', col.danger, col.dangerWeak),
    };
    final bs = c.backupState;
    const gap = SizedBox(width: 6);
    // 터치 태블릿(큰 글자): 상단 바 전체를 가로로 밀어 본다(넘침 대신). 데스크톱·웹은 그대로.
    // 휴대폰: 파일·이름·저장 상태·아웃라인·⋯만 — 이름·상태 쪽만 밀어 보고 아웃라인·⋯는 늘 화면 안
    // 큰 글자(시스템 글자 크기 확대)에서는 휴대폰의 고정 버튼도 폭을 넘을 수 있어 태블릿처럼 바 전체를 민다
    final phone = phoneLayout(context, touch: c.touch);
    final touch = c.touch && (!phone || MediaQuery.textScalerOf(context).scale(10) > 10);
    Widget fit(Widget info) => switch ((phone, touch)) {
          (_, true) => info,
          (true, false) => Flexible(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: info)),
          // 데스크톱: 이름·상태 칸이 남는 폭을 모두 차지 — 「저장됨 ↔ 저장 안 됨」처럼 글자가 바뀌어도 오른쪽 버튼이 움직이지 않는다
          (false, false) => Expanded(child: ClipRect(child: SingleChildScrollView(scrollDirection: Axis.horizontal, physics: const NeverScrollableScrollPhysics(), child: info))),
        };
    final outline = AppButton(
      key: const ValueKey('btn-outline'),
      pressed: c.outlineOpen,
      onPressed: c.toggleOutline,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('☰ 아웃라인 '),
          if (!phone) Text(keyLabel('⌘\\'), style: k),
        ],
      ),
    );
    Widget bar(List<Widget> kids) => touch ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(mainAxisSize: MainAxisSize.min, children: kids)) : Row(children: kids);
    return Focus(
      focusNode: c.topFocus,
      // 상단 바에서 Esc → 맵의 마지막 선택 노드
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
          c.focusMap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: FocusTraversalGroup(
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: col.surface,
            border: Border(bottom: BorderSide(color: col.line)),
          ),
          child: bar(
            [
              Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, e) {
                  if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowDown && !c.menuOpen) {
                    c.openMenu();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                // 메뉴 열림 상태를 화면 읽기에 알린다
                child: Semantics(
                  expanded: c.menuOpen,
                  child: AppButton(
                    key: const ValueKey('btn-file'),
                    focusNode: c.fileButton,
                    style: BtnStyle.ghost,
                    onPressed: () => c.menuOpen ? c.closeMenu(true) : c.openMenu(),
                    child: const Text('≡ 파일 ▾'),
                  ),
                ),
              ),
              gap,
              // 좁으면 뒤쪽 표시부터 잘린다(넘침 대신)
              fit(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(width: 4),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 280),
                          child: Text(
                            c.fileName,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: TextStyle(fontWeight: FontWeight.w600, color: col.text, fontSize: 14),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Semantics(
                          liveRegion: true,
                          child: StatusChip(key: const ValueKey('status'), text: stText, fg: stFg, bg: stBg, hollowDot: st == SaveStatus.saved),
                        ),
                        if (bs != null) ...[
                          const SizedBox(width: 8),
                          Semantics(
                            label: c.ui.backupLabel(bs),
                            excludeSemantics: true,
                            child: Text(
                              switch (bs) {
                                BackupState.pending => '백업 중…',
                                BackupState.done => '백업됨',
                                BackupState.failed => '백업 실패',
                              },
                              key: const ValueKey('backup-state'),
                              style: TextStyle(fontSize: 11, color: bs == BackupState.failed ? col.danger : col.muted, fontWeight: bs == BackupState.failed ? FontWeight.w600 : null),
                            ),
                          ),
                        ],
                        if (st == SaveStatus.failed) ...[const SizedBox(width: 8), AppButton(onPressed: () => c.flow.save(), child: const Text('다시 시도'))],
                        if (c.warn != null) ...[const SizedBox(width: 8), StatusChip(text: c.warn!, fg: col.danger, bg: col.dangerWeak)],
                        if (c.orphans.isNotEmpty) ...[const SizedBox(width: 8), AppButton(onPressed: () => c.showOrphans(), child: Text('보존한 입력 ${c.orphans.length}'))],
                        if (c.imagesNeedPermission) ...[
                          const SizedBox(width: 8),
                          AppButton(key: const ValueKey('btn-images'), onPressed: c.allowImages, child: const Text('그림 폴더 연결')),
                        ],
                        if (c.locked) ...[
                          const SizedBox(width: 8),
                          Semantics(
                            liveRegion: true,
                            child: StatusChip(text: '파일 전환 중… 입력을 잠시 막습니다', fg: col.muted, bg: col.surface2),
                          ),
                        ],
                      ],
                    ),
              ),
              if (phone) ...[
                const SizedBox(width: 8),
                outline,
                gap,
                AppButton(key: const ValueKey('btn-more'), focusNode: c.helpButton, icon: true, semanticsLabel: '더 보기', onPressed: c.moreMenu, child: const Text('⋯')),
              ] else ...[
              touch ? const SizedBox(width: 12) : const SizedBox(width: 8),
              AppButton(
                key: const ValueKey('btn-deco'),
                semanticsLabel: '꾸밈 패널',
                pressed: c.decoOpen,
                onPressed: c.toggleDeco,
                child: Row(mainAxisSize: MainAxisSize.min, children: [const Text('꾸밈 '), Text(keyLabel('⇧⌘K'), style: k)]),
              ),
              gap,
              AppButton(
                key: const ValueKey('btn-layout'),
                semanticsLabel: '레이아웃 전환, 현재 ${c.layoutName}',
                onPressed: c.toggleLayout,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('⇄ ${c.layoutName} '),
                    Text(keyLabel('⇧⌘L'), style: k),
                  ],
                ),
              ),
              gap,
              outline,
              const _Sep(),
              AppButton(key: const ValueKey('btn-zoom-out'), icon: true, semanticsLabel: '축소', onPressed: () => c.view.zoom(-0.1), child: const Text('−')),
              gap,
              AppButton(key: const ValueKey('btn-zoom-in'), icon: true, semanticsLabel: '확대', onPressed: () => c.view.zoom(0.1), child: const Text('+')),
              gap,
              AppButton(key: const ValueKey('btn-fit'), semanticsLabel: '전체 맞춤', onPressed: c.view.fit, child: const Text('⤢ 맞춤')),
              const _Sep(),
              AppButton(key: const ValueKey('btn-help'), focusNode: c.helpButton, icon: true, semanticsLabel: '단축키 도움말', onPressed: c.help, child: const Text('?')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 파일 메뉴: 열면 첫 항목, ↑↓ 이동, Enter 실행, Esc → 「파일」 버튼(한 번 더 Esc → 맵). 포커스가 메뉴 밖으로 나가면 닫는다
class _FileMenu extends StatefulWidget {
  final AppController c;
  const _FileMenu({required this.c});

  @override
  State<_FileMenu> createState() => _FileMenuState();
}

class _FileMenuState extends State<_FileMenu> {
  final _items = <FocusNode>[];

  AppController get c => widget.c;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _items.isNotEmpty && mounted ? _items.first.requestFocus() : null);
  }

  @override
  void dispose() {
    for (final f in _items) {
      f.dispose();
    }
    super.dispose();
  }

  FocusNode _node(int i) {
    while (_items.length <= i) {
      _items.add(FocusNode(debugLabel: 'mi$i'));
    }
    return _items[i];
  }

  static const _fixed = 5; // 고정 항목 수(그 뒤는 최근 파일)

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final flow = c.flow;
    final entries = <(String, String, VoidCallback)>[
      ('새 맵', '', () => flow.newMap()),
      ('열기…', keyLabel('⌘O'), () => flow.open()),
      ('저장', keyLabel('⌘S'), () => flow.save()),
      ('다른 이름으로 저장…', keyLabel('⇧⌘S'), () => flow.saveAs()),
      ('.md로 내보내기…', '', () => flow.exportMarkdown()),
      for (final r in c.menuRecentItems) (r.name, '', () => flow.openRecent(r)),
    ];
    Widget item(int i) {
      final (label, key, run) = entries[i];
      return _MenuItem(
        focusNode: _node(i),
        label: label,
        shortcut: key,
        onPressed: () {
          c.closeMenu(false);
          run();
        },
      );
    }

    return Focus(
      focusNode: c.menuFocus,
      onFocusChange: (f) {
        if (!f && !c.fileButton.hasFocus) c.closeMenu(false);
      },
      onKeyEvent: (_, e) {
        if (e is KeyUpEvent) return KeyEventResult.ignored;
        if (e.logicalKey == LogicalKeyboardKey.escape) {
          c.closeMenu(true); // 상단 바 Esc(→ 맵)까지 가지 않게: 메뉴 → 파일 버튼 → 맵
          return KeyEventResult.handled;
        }
        final down = e.logicalKey == LogicalKeyboardKey.arrowDown, up = e.logicalKey == LogicalKeyboardKey.arrowUp;
        if (!down && !up) return KeyEventResult.ignored;
        final n = entries.length;
        final i = _items.indexWhere((f) => f.hasPrimaryFocus);
        _items[((i < 0 ? (down ? -1 : 0) : i) + (down ? 1 : -1) + n) % n].requestFocus();
        return KeyEventResult.handled;
      },
      child: Semantics(
        label: '파일',
        explicitChildNodes: true,
        child: Container(
          width: 260,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: col.surface,
            border: Border.all(color: col.controlLine),
            borderRadius: BorderRadius.circular(8),
            boxShadow: const [
              BoxShadow(color: Color(0x0f000000), offset: Offset(0, 1), blurRadius: 2),
              BoxShadow(color: Color(0x14000000), offset: Offset(0, 6), blurRadius: 20),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _fixed; i++) item(i),
              if (entries.length > _fixed) ...[
                Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 4), color: col.line),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
                  child: Text('최근 파일', style: TextStyle(fontSize: 11, color: col.muted)),
                ),
                for (var i = _fixed; i < entries.length; i++) item(i),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MenuItem extends StatefulWidget {
  final FocusNode focusNode;
  final String label;
  final String shortcut;
  final VoidCallback onPressed;
  const _MenuItem({required this.focusNode, required this.label, required this.shortcut, required this.onPressed});

  @override
  State<_MenuItem> createState() => _MenuItemState();
}

class _MenuItemState extends State<_MenuItem> {
  bool _on = false, _hover = false;

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final hi = _on || _hover;
    return Semantics(
      button: true,
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        mouseCursor: SystemMouseCursors.click,
        onFocusChange: (v) => setState(() => _on = v),
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        actions: activateActions(widget.onPressed),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: hi ? col.accentWeak : null,
              border: hi ? Border(left: BorderSide(color: col.accent, width: 3)) : null,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: col.text),
                  ),
                ),
                if (widget.shortcut.isNotEmpty) Text(widget.shortcut, style: TextStyle(fontSize: 12, color: col.faint)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
