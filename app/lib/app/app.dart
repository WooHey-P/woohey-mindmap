// 앱 화면(index.html 구조): 미지원 안내 · 다른 창 사용 중 안내 · 첫 화면 · 편집 화면(상단 바 · 맵 | 아웃라인·메모 · 하단 힌트) + 알림·화면 읽기.
// 키 흐름: 맵 Focus(라우터 onMapKey) → 앱 루트 Focus(onGlobalKey, MaterialApp.builder) → 기본 단축키 → 입력란.
import 'dart:math' as math;

import '../cloud/live.dart' show LiveState;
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
import '../input/router.dart' show TouchAct;
import '../ui/help_table.dart' show keyLabel;
import 'controller.dart';
import 'deco_panel.dart';
import 'gantt_panel.dart';
import 'hints.dart';
import 'theme.dart';
import 'touch_bar.dart';
import '../file/cloud_access.dart' show CloudFile;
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
          Screen.welcome => _withToast(c, WelcomeScreen(flow: c.flow, store: c.files.store, request: c.welcomeRequest, storeError: c.ui.storeError, rerender: c.renderWelcome, cloud: c.welcomeCloud)),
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
        if (c.keyTipMsg case final tip?)
          Positioned(
            right: 16,
            bottom: 50,
            child: IgnorePointer(
              child: Container(
                key: const ValueKey('key-tip'),
                padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
                decoration: BoxDecoration(
                  color: col.surface,
                  border: Border.all(color: col.line),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: const [BoxShadow(color: Color(0x26000000), offset: Offset(0, 6), blurRadius: 18)],
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.keyboard_outlined, size: 15, color: col.accent),
                  const SizedBox(width: 8),
                  Text('${tip.what} — 단축키 ', style: TextStyle(fontSize: 12, color: col.muted)),
                  Kbd(tip.key),
                ]),
              ),
            ),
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
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  constraints: const BoxConstraints(maxWidth: 560),
                  decoration: BoxDecoration(
                    color: col.text,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: const [BoxShadow(color: Color(0x33000000), offset: Offset(0, 8), blurRadius: 28)],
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
  late final Widget _tree = OutlineTreePanel(view: c.outlineTree, touch: c.touch);
  late final Widget _treePhone = OutlineTreePanel(view: c.outlineTree, onClose: c.toggleOutline, touch: c.touch);
  late final Widget _note = NotePanelView(note: c.note);
  bool _hidden = false; // 휴대폰: 전체 화면 패널이 맵을 덮었다

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final side = c.outlineOpen || c.note.open;
    final phone = c.phone = phoneLayout(context, touch: c.touch);
    c.width = MediaQuery.sizeOf(context).width;
    // 창이 좁아져 넘치는 패널은 이번에 그리지 않고, 그린 뒤 닫는다
    final open = SidePanel.values.where(c.panelOpen).toList();
    final crowd = open.isEmpty ? const <SidePanel>[] : c.crowded(open.first);
    if (crowd.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? c.fitPanels() : null);
    bool show(SidePanel p) => c.panelOpen(p) && !crowd.contains(p);
    final cover = side || c.ganttOpen; // 휴대폰: 맵을 덮는 전체 화면 패널
    final hide = phone && cover;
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
      child: ColoredBox(
        color: col.bg,
        // 관계선 이름 입력란은 맵 Focus 밖(맵 키 라우터가 Enter·글자를 가로채지 않게), 위치는 맵과 같은 좌표
        child: Stack(fit: StackFit.expand, children: [
          _map,
          if (c.relEditing != null) _RelationField(key: ValueKey('rel-edit-${c.relEditing}'), c: c, id: c.relEditing!),
        ]),
      ),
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
    return PopScope(
      canPop: false, // 뒤로 = 앱 나가기가 아니라 한 겹씩 닫고 홈으로(controller.back)
      onPopInvokedWithResult: (did, _) => did ? null : c.back(),
      child: Title(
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
                            ExcludeFocus(excluding: cover, child: ExcludeSemantics(excluding: cover, child: map)),
                            if (c.ganttOpen && !side) GanttPanel(c: c),
                            if (side) Listener(behavior: HitTestBehavior.opaque, child: panel()),
                          ])
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: map),
                              if (show(SidePanel.side)) SizedBox(width: c.panelWidth(SidePanel.side), child: panel()),
                              if (show(SidePanel.deco)) SizedBox(width: c.panelWidth(SidePanel.deco), child: DecoPanel(c: c)),
                              if (show(SidePanel.gantt)) SizedBox(width: c.panelWidth(SidePanel.gantt), child: GanttPanel(c: c)),
                            ],
                          ),
                  ),
                ),
              ),
              // 휴대폰: 꾸밈 패널은 맵 아래·도구줄 위 시트(맵은 보이고 눌러서 대상을 바꾼다, 도구줄도 그대로)
              if (phone && c.decoOpen && !cover)
                IgnorePointer(
                  ignoring: c.locked,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.45),
                    child: DecoPanel(c: c, sheet: true),
                  ),
                ),
              if (c.hintOn) HintBar(state: c.hint),
              if (c.touch && !(phone && cover)) TouchBar(c: c) else if (c.touch) const SafeArea(top: false, child: SizedBox(width: double.infinity)),
            ],
          ),
          if (c.menuOpen) Positioned(left: phone ? 42 : 48, top: 40, child: _FileMenu(c: c)),
          if (c.touchMenuOpen) Positioned.fill(child: TouchMenu(c: c)),
        ],
      ),
      ),
    );
  }
}

/// 관계선 이름을 그 선의 이름 자리에서 고치는 입력란: Enter = 반영, Esc = 그만두기, 밖을 누르면 반영
class _RelationField extends StatefulWidget {
  final AppController c;
  final String id;
  const _RelationField({super.key, required this.c, required this.id});

  @override
  State<_RelationField> createState() => _RelationFieldState();
}

class _RelationFieldState extends State<_RelationField> {
  late final TextEditingController _text;
  final _focus = FocusNode(debugLabel: 'relation-name');
  bool _done = false;

  @override
  void initState() {
    super.initState();
    final s = widget.c.s;
    final r = s is WhSession ? s.relations().where((x) => x.id == widget.id).firstOrNull : null;
    _text = TextEditingController(text: r?.label ?? '')..selection = TextSelection(baseOffset: 0, extentOffset: (r?.label ?? '').length);
    _focus.addListener(() {
      if (!_focus.hasFocus) _finish(_text.text); // 밖을 누르면 반영
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
  }

  void _finish(String? v) {
    if (_done) return;
    _done = true;
    widget.c.finishRelationEdit(v);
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
    return ListenableBuilder(
      listenable: widget.c.view.geometry,
      builder: (context, _) {
        final at = widget.c.view.relationLabelAt(widget.id);
        if (at == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _finish(null)); // 선이 사라짐(접힘·삭제)
          return const SizedBox.shrink();
        }
        const w = 200.0, h = 32.0;
        return Stack(children: [
          Positioned(
            left: at.dx - w / 2,
            top: at.dy - h / 2,
            width: w,
            height: h,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (_, e) {
                if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
                  _finish(null);
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Material(
                type: MaterialType.transparency,
                child: TextField(
                  key: const ValueKey('rel-name'),
                  controller: _text,
                  focusNode: _focus,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: col.text),
                  onSubmitted: _finish,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '관계선 이름',
                    filled: true,
                    fillColor: col.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: col.accent), borderRadius: BorderRadius.circular(6)),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: col.focus, width: 2), borderRadius: BorderRadius.circular(6)),
                  ),
                ),
              ),
            ),
          ),
        ]);
      },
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
    final st = c.saveStatus;
    // 파일에 이어진 문서는 손을 멈추면 자동 저장되므로 경고색 대신 차분한 「자동 저장 대기」. 파일이 없거나 자동 저장이 멈췄을 때만 경고
    final autoOn = AppController.autoSaveDelay != null && c.flow.autoSaves;
    final noFile = st == SaveStatus.dirty && c.flow.handle == null;
    final lv = c.cloudLive;
    var (stText, stFg, stBg) = switch (st) {
      SaveStatus.dirty => autoOn ? ('자동 저장 대기', col.muted, col.surface2) : ('저장 안 됨', col.warn, col.warnWeak),
      SaveStatus.saving => ('저장 중…', col.muted, col.surface2),
      SaveStatus.saved => ('저장됨', col.ok, null),
      SaveStatus.failed => ('저장 실패', col.danger, col.dangerWeak),
    };
    // 실시간 맵: 저장 버튼 없이 항상 서버와 맞추는 중(3단계). 휴대폰은 짧게 — 길면 파일 이름 뒤로 밀려 안 보인다
    final phone = phoneLayout(context, touch: c.touch);
    if (lv != null) {
      (stText, stFg, stBg) = switch (lv.state) {
        LiveState.connecting => ('연결 중…', col.muted, col.surface2),
        LiveState.synced => (phone ? '맞춤' : '클라우드와 맞춤', col.ok, null),
        LiveState.sending => ('보내는 중…', col.muted, col.surface2),
        LiveState.offline => (lv.unsent > 0 ? (phone ? '끊김 · ${lv.unsent}개' : '연결 끊김 · 보낼 편집 ${lv.unsent}개') : (phone ? '끊김' : '연결 끊김'), col.warn, col.warnWeak),
        LiveState.closed => (phone ? '끝남' : '실시간 연결 끝남', col.warn, col.warnWeak),
      };
    }
    final bs = c.backupState;
    const gap = SizedBox(width: 6);
    // 터치 태블릿(큰 글자): 상단 바 전체를 가로로 밀어 본다(넘침 대신). 데스크톱·웹은 그대로.
    // 휴대폰: 파일·이름·저장 상태·아웃라인·⋯만 — 이름·상태 쪽만 밀어 보고 아웃라인·⋯는 늘 화면 안
    // 큰 글자(시스템 글자 크기 확대)에서는 휴대폰의 고정 버튼도 폭을 넘을 수 있어 태블릿처럼 바 전체를 민다
    final touch = c.touch && (!phone || MediaQuery.textScalerOf(context).scale(10) > 10);
    Widget fit(Widget info) => switch ((phone, touch)) {
          (_, true) => info,
          (true, false) => Flexible(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: info)),
          // 데스크톱: 이름·상태 칸이 남는 폭을 모두 차지 — 「저장됨 ↔ 저장 안 됨」처럼 글자가 바뀌어도 오른쪽 버튼이 움직이지 않는다
          (false, false) => Expanded(child: ClipRect(child: SingleChildScrollView(scrollDirection: Axis.horizontal, physics: const NeverScrollableScrollPhysics(), child: info))),
        };
    // 좁은 데스크톱 창: 도구 버튼은 아이콘만(이름·저장 상태·「파일로 저장…」이 잘리지 않게)
    final narrow = !phone && !touch && MediaQuery.sizeOf(context).width < 1100;
    // 아주 좁은 창(옆에 붙인 브라우저 등): 배율·맞춤·도움말은 ⋯로 — 다 두면 바가 넘치고 저장 상태가 안 보인다
    final tight = narrow && MediaQuery.sizeOf(context).width < 800;
    // 도구 버튼: 아이콘 + 이름, 단축키는 올리면 보이는 설명으로(바를 가볍게)
    Widget tool(String key, IconData icon, String label, {String? shortcut, VoidCallback? onPressed, bool? pressed, String? sem, FocusNode? focusNode, bool iconOnly = false}) {
      final bare = iconOnly || narrow;
      return AppButton(
        key: ValueKey(key),
        style: BtnStyle.flat,
        height: 32,
        icon: bare,
        pressed: pressed,
        focusNode: focusNode,
        semanticsLabel: sem ?? (bare ? label : null),
        tooltip: phone ? null : (shortcut == null ? label : '$label  ${keyLabel(shortcut)}'),
        onPressed: onPressed == null || shortcut == null
            ? onPressed
            : () {
                onPressed();
                c.keyTip(sem ?? label, shortcut);
              },
        child: bare ? Icon(icon, size: 18) : Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 17), const SizedBox(width: 6), Text(label)]),
      );
    }

    final status = Semantics(
      liveRegion: true,
      // 끊겼으면 칩 자체가 「다시 연결」 — 좁은 화면은 뒤쪽 표시부터 잘리므로 따로 버튼을 두지 않는다
      child: lv != null && (lv.state == LiveState.offline || lv.state == LiveState.closed)
          ? AppButton(
              key: const ValueKey('btn-live-retry'),
              style: BtnStyle.flat,
              height: 26,
              padding: EdgeInsets.symmetric(horizontal: phone ? 6 : 10),
              tooltip: c.cloud?.signedIn ?? false ? '눌러서 다시 연결' : '눌러서 다시 로그인',
              onPressed: c.resumeLive,
              child: StatusChip(key: const ValueKey('status'), text: stText, fg: stFg, bg: stBg),
            )
          : StatusChip(key: const ValueKey('status'), text: stText, fg: stFg, bg: stBg, hollowDot: lv == null ? st == SaveStatus.saved : lv.state == LiveState.synced),
    );
    // 지금 해야 할 일: 아주 좁은 창에서는 바 아래 한 줄로 — 바 안에 두면 잘려서 누를 수 없다
    final actions = <Widget>[
                        // 새 맵·가져온 .md: 파일 위치를 한 번 정하면 그다음부터 자동 저장
                        if (noFile) ...[
                          const SizedBox(width: 8),
                          AppButton(
                            key: const ValueKey('btn-save-file'),
                            style: BtnStyle.primary,
                            height: 26,
                            fontSize: 12,
                            tooltip: '저장 위치를 정하면 그다음부터 자동 저장  ${keyLabel('⌘S')}',
                            onPressed: () {
                              c.flow.save();
                              c.keyTip('저장', '⌘S');
                            },
                            child: const Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.save_alt_rounded, size: 14), SizedBox(width: 4), Text('파일로 저장…')]),
                          ),
                        ],
                        if (st == SaveStatus.failed) ...[const SizedBox(width: 8), AppButton(onPressed: () => c.flow.save(), child: const Text('다시 시도'))],
                        if (c.warn != null) ...[const SizedBox(width: 8), StatusChip(text: c.warn!, fg: col.danger, bg: col.dangerWeak)],
                        if (c.orphans.isNotEmpty) ...[const SizedBox(width: 8), AppButton(onPressed: () => c.showOrphans(), child: Text('보존한 입력 ${c.orphans.length}'))],
                        if (c.imagesNeedPermission) ...[
                          const SizedBox(width: 8),
                          AppButton(key: const ValueKey('btn-images'), onPressed: c.allowImages, child: const Text('그림 폴더 연결')),
                        ],
    ];
    final outline = tool('btn-outline', Icons.view_sidebar_outlined, '아웃라인', shortcut: '⌘\\', pressed: c.outlineOpen, onPressed: c.toggleOutline);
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
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: col.bg,
            border: Border(bottom: BorderSide(color: col.line)),
          ),
          child: bar(
            [
              tool('btn-home', Icons.home_outlined, '홈', onPressed: c.goWelcome, iconOnly: true),
              if (!phone) gap,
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
                    style: BtnStyle.flat,
                    height: 32,
                    pressed: c.menuOpen ? true : null,
                    onPressed: () => c.menuOpen ? c.closeMenu(true) : c.openMenu(),
                    // 휴대폰은 ▾ 없이 — 저장 상태 칩 자리
                    child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.menu_rounded, size: 18), const SizedBox(width: 6), const Text('파일'), if (!phone) const Icon(Icons.expand_more_rounded, size: 16)]),
                  ),
                ),
              ),
              gap,
              // 좁으면 뒤쪽 표시부터 잘린다(넘침 대신)
              fit(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 휴대폰·좁은 창: 상태를 이름 앞에 — 좁아서 뒤쪽은 밀려 안 보인다
                        if (phone || narrow) ...[status, const SizedBox(width: 4)],
                        const SizedBox(width: 4),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 280),
                          child: Text(
                            c.fileName,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: TextStyle(fontWeight: FontWeight.w700, color: col.text, fontSize: 15),
                          ),
                        ),
                        if (!phone && !narrow) ...[const SizedBox(width: 8), status],
                        if (lv != null && lv.peers.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Tooltip(
                            triggerMode: TooltipTriggerMode.tap, // 눌러서도 기기 목록(터치 화면)
                            message: lv.peers.map((p) => p.device).join(', '),
                            child: Text('${lv.peers.length + 1}개 기기', key: const ValueKey('live-peers'), style: TextStyle(color: col.muted, fontSize: 12)),
                          ),
                        ],
                        if (!narrow) ...actions,
                        if (bs != null) ...[
                          const SizedBox(width: 8),
                          Semantics(
                            label: c.ui.backupLabel(bs),
                            excludeSemantics: true,
                            child: Tooltip(
                              message: c.ui.backupLabel(bs),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                Icon(
                                  switch (bs) {
                                    BackupState.pending => Icons.cloud_upload_outlined,
                                    BackupState.done => Icons.cloud_done_outlined,
                                    BackupState.failed => Icons.cloud_off_outlined,
                                  },
                                  size: 14,
                                  color: bs == BackupState.failed ? col.danger : col.faint,
                                ),
                                // 좁은 창은 아이콘만(실패는 글자까지)
                                if (!narrow || bs == BackupState.failed) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    switch (bs) {
                                      BackupState.pending => '백업 중…',
                                      BackupState.done => '백업됨',
                                      BackupState.failed => '백업 실패',
                                    },
                                    key: const ValueKey('backup-state'),
                                    style: TextStyle(fontSize: 11, color: bs == BackupState.failed ? col.danger : col.muted, fontWeight: bs == BackupState.failed ? FontWeight.w600 : null),
                                  ),
                                ],
                              ]),
                            ),
                          ),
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
                tool('btn-more', Icons.more_horiz_rounded, '더 보기', focusNode: c.helpButton, onPressed: c.moreMenu, iconOnly: true),
              ] else ...[
              touch ? const SizedBox(width: 12) : const SizedBox(width: 8),
              if (!touch && !tight) ...[
                tool('btn-undo', Icons.undo_rounded, '실행 취소', shortcut: '⌘Z', onPressed: () => c.history(TouchAct.undo), iconOnly: true),
                gap,
                tool('btn-redo', Icons.redo_rounded, '다시 실행', shortcut: '⇧⌘Z', onPressed: () => c.history(TouchAct.redo), iconOnly: true),
                const _Sep(),
              ],
              tool('btn-deco', Icons.palette_outlined, '꾸밈', shortcut: '⇧⌘K', sem: '꾸밈 패널', pressed: c.decoOpen, onPressed: c.toggleDeco),
              gap,
              // 구조: 순환이 아니라 꾸밈 패널의 구조 썸네일을 연다(순환은 ⇧⌘L로 남김)
              tool('btn-layout', Icons.account_tree_outlined, c.layoutName, sem: '구조 고르기, 현재 ${c.layoutName}', pressed: c.decoOpen && c.mapSelected, onPressed: c.openStructure),
              gap,
              tool('btn-gantt', Icons.view_timeline_outlined, '일정', shortcut: '⇧⌘G', sem: '일정 간트 패널', pressed: c.ganttOpen, onPressed: c.toggleGantt),
              gap,
              outline,
              if (tight) ...[
                gap,
                tool('btn-more', Icons.more_horiz_rounded, '더 보기', focusNode: c.helpButton, onPressed: c.moreMenu, iconOnly: true),
              ] else ...[
              const _Sep(),
              // 배율: − 지금 배율 +
              Container(
                height: 32,
                decoration: BoxDecoration(color: col.surface2, borderRadius: BorderRadius.circular(8)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  tool('btn-zoom-out', Icons.remove_rounded, '축소', shortcut: '⌘-', onPressed: () => c.view.zoom(-0.1), iconOnly: true),
                  ListenableBuilder(
                    listenable: c.view.transform,
                    builder: (context, _) => SizedBox(
                      width: 44,
                      child: Text('${(c.view.scale * 100).round()}%', key: const ValueKey('zoom-level'), textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: col.muted, fontFeatures: const [FontFeature.tabularFigures()])),
                    ),
                  ),
                  tool('btn-zoom-in', Icons.add_rounded, '확대', shortcut: '⌘=', onPressed: () => c.view.zoom(0.1), iconOnly: true),
                ]),
              ),
              gap,
              tool('btn-fit', Icons.fit_screen_outlined, '전체 맞춤', shortcut: '⌘0', onPressed: c.view.fit, iconOnly: true),
              const _Sep(),
              tool('btn-help', Icons.keyboard_outlined, '단축키 도움말', shortcut: '⌘/', focusNode: c.helpButton, onPressed: c.help, iconOnly: true),
              ],
              ],
            ],
          ),
        ),
        // 좁은 창(Mac 기본 창 800 포함): 「파일로 저장…」이 이름에 밀려 잘리지 않게 아랫줄로
        if (narrow && actions.isNotEmpty)
          Container(
            key: const ValueKey('top-actions'),
            padding: const EdgeInsets.fromLTRB(8, 6, 16, 6),
            decoration: BoxDecoration(color: col.bg, border: Border(bottom: BorderSide(color: col.line))),
            child: Wrap(runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
          ),
        ]),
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

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final flow = c.flow;
    final cloud = c.cloud != null;
    final fixed = <(String, String, VoidCallback)>[
      ('홈', '', () => c.goWelcome()),
      ('새 맵', '', () => flow.newMap()),
      ('열기…', keyLabel('⌘O'), () => flow.open()),
      ('저장', keyLabel('⌘S'), () => flow.save()),
      ('다른 이름으로 저장…', keyLabel('⇧⌘S'), () => c.saveAs()),
      if (cloud) ('클라우드에 저장…', '', () => c.saveToCloud()),
      ('.md로 내보내기…', '', () => c.exportMarkdown()),
    ];
    final nFixed = fixed.length; // 고정 항목 수(그 뒤는 최근 파일)
    final entries = [
      ...fixed,
      for (final r in c.menuRecentItems) (r.handle is CloudFile ? '☁ ${r.name}' : r.name, '', () => c.openMenuRecent(r)),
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
          c.keyTip(label, key);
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
          constraints: BoxConstraints(maxHeight: math.max(0, MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).vertical - 48)), // 낮은 창: 목록을 민다
          decoration: BoxDecoration(
            color: col.surface,
            border: Border.all(color: col.controlLine),
            borderRadius: BorderRadius.circular(8),
            boxShadow: const [
              BoxShadow(color: Color(0x0f000000), offset: Offset(0, 1), blurRadius: 2),
              BoxShadow(color: Color(0x14000000), offset: Offset(0, 6), blurRadius: 20),
            ],
          ),
          child: SingleChildScrollView(padding: const EdgeInsets.all(4), child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < nFixed; i++) item(i),
              if (entries.length > nFixed) ...[
                Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 4), color: col.line),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
                  child: Text('최근 파일', style: TextStyle(fontSize: 11, color: col.muted)),
                ),
                for (var i = nFixed; i < entries.length; i++) item(i),
              ],
            ],
          )),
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
        onFocusChange: (v) {
          setState(() => _on = v);
          if (v) Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.explicit, alignment: 0.5);
        },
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
