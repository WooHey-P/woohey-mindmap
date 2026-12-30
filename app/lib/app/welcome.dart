// 첫 화면. 왼쪽 단: 새 맵(시작 포커스, Enter 한 번이면 루트 제목 입력) · 파일 열기 · 클라우드 계정.
// 오른쪽 단: 복구할 수 있는 새 맵 · 손상됐을 수 있는 파일의 원본 사본(앱 플랫폼만) · 최근 파일 · 클라우드 맵, 맵이 적으면 소개.
// 좁은 화면은 한 단(시작 → 목록 → 계정).
// 다시 그리기는 [WelcomeRequest]가 바뀔 때: focusNew면 새 맵에 포커스, missing이면 그 최근 파일 행을
// 「파일을 찾을 수 없습니다」 + [다시 찾기…][목록에서 지우기]로 그리고 그 행의 첫 버튼에 포커스.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mindmap_core/mindmap_core.dart' show UNTITLED;

import '../cloud/cloud_account.dart';
import '../cloud/cloud_api.dart' show CloudMap;
import '../cloud/push.dart' show CloudPush, PushState;
import '../doc/wh_session.dart' show splitDecoText;
import '../file/cloud_access.dart' show CloudFile;
import '../file/flow.dart' show FileFlow, RecentOpen, koWhen;
import '../file/store.dart';
import '../map/deco.dart' show DecoColor;
import '../map/map_view.dart' show MapColors;
import '../ui/help_table.dart' show keyLabel;
import 'context_menu.dart' show MenuEntry;
import 'map_sketch.dart';
import 'theme.dart';
import 'widgets.dart';

/// renderWelcome(focusNew, missing) 한 번
class WelcomeRequest {
  final int serial;
  final bool focusNew;
  final String? missing;
  const WelcomeRequest(this.serial, {this.focusNew = false, this.missing});
}

/// 백업 원문의 첫 제목(없으면 첫 줄). 꾸밈 주석은 뗀다
String firstLine(String t) {
  final m = RegExp(r'^#{1,6}[ \t]+(.+)$', multiLine: true).firstMatch(t)?.group(1);
  final s = splitDecoText((m ?? t.split('\n').firstWhere((l) => l.trim().isNotEmpty, orElse: () => '')).trim()).title.trim(); // 꾸밈 주석(색·일정)은 이름이 아니다
  return s.length > 60 ? s.substring(0, 60) : s;
}

/// 첫 화면 클라우드 구역(클라우드를 켠 빌드만): 계정 상태와 동작
class WelcomeCloud {
  final CloudAccount account;
  final VoidCallback signIn;
  final void Function(CloudMap m) open;
  final void Function(CloudMap m) delete;
  final VoidCallback signOut;
  final VoidCallback deleteAccount;
  final VoidCallback retry;

  /// 「⋯」 메뉴를 [at](화면 좌표)에 띄운다. 고른 키(닫으면 null)
  final Future<String?> Function(Offset at, List<MenuEntry> items) menu;

  /// 마감일 알림(PUSH 빌드만)
  final CloudPush? push;
  const WelcomeCloud({required this.account, required this.signIn, required this.open, required this.delete, required this.signOut, required this.deleteAccount, required this.retry, required this.menu, this.push});
}

class WelcomeScreen extends StatefulWidget {
  final FileFlow flow;
  final Store store;
  final WelcomeRequest request;
  final String storeError;
  final WelcomeCloud? cloud;
  final bool touch; // Tab·Enter 키가 없는 기기: 그림에 키 이름을 쓰지 않는다

  /// 다시 그리기 요청
  final void Function({bool focusNew, String? missing}) rerender;
  const WelcomeScreen({super.key, required this.flow, required this.store, required this.request, required this.storeError, required this.rerender, required this.touch, this.cloud});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _newFocus = FocusNode(debugLabel: 'welcome-new');
  final _missingFocus = FocusNode(debugLabel: 'welcome-missing');
  final _rowFocus = <String, FocusNode>{};
  final _guardFocus = <String, (FocusNode, FocusNode)>{};
  List<Backup> _untitled = [];
  List<WriteGuard> _guards = [];
  List<Recent> _recents = [];
  bool _error = false;
  bool _loaded = false; // 읽기 전에는 「처음 쓰는 사람」으로 보지 않는다(소개가 번쩍이지 않게)
  int _load = 0;

  @override
  void initState() {
    super.initState();
    _render();
  }

  @override
  void didUpdateWidget(WelcomeScreen old) {
    super.didUpdateWidget(old);
    if (old.request.serial != widget.request.serial) _render();
  }

  @override
  void dispose() {
    _newFocus.dispose();
    _missingFocus.dispose();
    for (final f in _rowFocus.values) {
      f.dispose();
    }
    for (final (a, b) in _guardFocus.values) {
      a.dispose();
      b.dispose();
    }
    super.dispose();
  }

  // 새 맵·파일 열기는 저장소 읽기를 기다리지 않는다(저장소가 막혀도 쓸 수 있게)
  Future<void> _render() async {
    final req = widget.request;
    final load = ++_load;
    if (req.focusNew) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _newFocus.requestFocus() : null);
    List<Backup> backups;
    List<Recent> recents;
    try {
      backups = await widget.store.allBackups();
      recents = await widget.store.recent();
    } catch (_) {
      if (mounted && load == _load) setState(() => _error = true);
      return;
    }
    List<WriteGuard> guards;
    try {
      guards = await widget.store.writeGuards();
    } catch (_) {
      guards = const []; // 사본 기록을 읽지 못해도 다른 목록은 그대로(사본 파일은 지우지 않았다 — 다음 실행에서 다시)
    }
    if (!mounted || load != _load) return;
    setState(() {
      _error = false;
      _loaded = true;
      _guards = [...guards]..sort((a, b) => b.at.compareTo(a.at));
      _untitled = backups.where((b) => b['untitled'] == true).toList()
        ..sort((a, b) => (b['savedAt'] as num).compareTo(a['savedAt'] as num));
      _recents = recents;
    });
    if (req.missing != null && recents.any((r) => r.docId == req.missing)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _missingFocus.requestFocus() : null);
    }
  }

  (FocusNode, FocusNode) _guardFocusOf(String id) =>
      _guardFocus.putIfAbsent(id, () => (FocusNode(debugLabel: 'guard-save-$id'), FocusNode(debugLabel: 'guard-discard-$id')));

  // 원본 사본 목록 안에서 ↑↓로 같은 열의 버튼으로 이동
  KeyEventResult _guardKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final down = e.logicalKey == LogicalKeyboardKey.arrowDown, up = e.logicalKey == LogicalKeyboardKey.arrowUp;
    if (!down && !up) return KeyEventResult.ignored;
    final rows = [for (final g in _guards) _guardFocusOf(g.id)];
    for (var i = 0; i < rows.length; i++) {
      final (a, b) = rows[i];
      if (!a.hasPrimaryFocus && !b.hasPrimaryFocus) continue;
      final (na, nb) = rows[(i + (down ? 1 : -1) + rows.length) % rows.length];
      (a.hasPrimaryFocus ? na : nb).requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  FocusNode _focusOf(String docId) => _rowFocus.putIfAbsent(docId, () => FocusNode(debugLabel: 'recent-$docId'));

  // 목록 안에서 ↑↓로 이동
  KeyEventResult _listKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final down = e.logicalKey == LogicalKeyboardKey.arrowDown, up = e.logicalKey == LogicalKeyboardKey.arrowUp;
    if (!down && !up) return KeyEventResult.ignored;
    final rows = [for (final r in _recents) if (r.docId != widget.request.missing) _focusOf(r.docId)];
    final i = rows.indexWhere((f) => f.hasPrimaryFocus);
    if (i < 0) return KeyEventResult.ignored;
    rows[(i + (down ? 1 : -1) + rows.length) % rows.length].requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final cl = widget.cloud;
    return ListenableBuilder(listenable: Listenable.merge([cl?.account, cl?.push]), builder: (context, _) => LayoutBuilder(builder: (context, box) => _layout(context, box, cl)));
  }

  Widget _layout(BuildContext context, BoxConstraints box, WelcomeCloud? cl) {
    final c = AppColors.of(context);
    final wide = box.maxWidth >= 900;
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final big = scale > 1.3;
    _stack = big || box.maxWidth < 560;

    final brand = Row(children: [
      Icon(Icons.account_tree_outlined, size: 18, color: c.accent),
      const SizedBox(width: 8),
      Flexible(child: Semantics(header: true, child: Text('woohey mindmap', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.2)))),
    ]);
    // 시작: 새 맵이 시작 포커스(Enter)이자 이 화면의 하나뿐인 주 버튼
    Widget start(String key, String label, String shortcut, IconData icon, VoidCallback onPressed, {FocusNode? focus}) {
      final primary = focus != null;
      return AppButton(
        key: ValueKey(key),
        focusNode: focus,
        style: primary ? BtnStyle.primary : BtnStyle.normal,
        height: scale > 1 ? 56 : 46,
        fontSize: 15,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        expand: true,
        semanticsLabel: label,
        onPressed: onPressed,
        child: Row(children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
          if (wide) Kbd(keyLabel(shortcut), ink: primary ? c.accentText : null),
        ]),
      );
    }

    final newMap = start('welcome-new', '새 맵', 'Enter', Icons.add, () => widget.flow.newMap(), focus: _newFocus);
    final open = start('welcome-open', '파일 열기…', '⌘O', Icons.folder_open_outlined, () => widget.flow.open());
    // 저장 방식(처음 쓰는 사람이 「저장 안 됨」을 보고 놀라지 않게)
    final note = Text('${FileFlow.whmindDefault ? '.whmind 맵을 열거나 .md를 가져옵니다.' : '.md 파일을 엽니다.'} 맵은 고른 위치의 파일로 저장되고, 한 번 저장한 뒤에는 자동 저장됩니다. 저장 전 편집은 이 기기에 백업됩니다.',
        style: TextStyle(fontSize: 13, color: c.faint, height: 1.6));
    final keys = Wrap(spacing: 14, runSpacing: 8, children: [
      for (final (k, what) in [('Tab', '자식'), ('Enter', '형제'), ('F2', '제목 고치기'), ('⌘/', '모든 단축키')])
        Row(mainAxisSize: MainAxisSize.min, children: [Kbd(keyLabel(k)), const SizedBox(width: 6), Flexible(child: Text(what, style: TextStyle(fontSize: 12, color: c.faint)))]),
    ]);
    final account = cl == null ? null : _account(c, cl);
    final lists = _lists(c, cl, wide: wide);
    const gap = SizedBox(height: 28);

    if (!wide) {
      return ColoredBox(
        color: c.bg,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Semantics(
                label: '홈',
                explicitChildNodes: true,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  brand,
                  const SizedBox(height: 20),
                  if (big) ...[newMap, const SizedBox(height: 10), open] else Row(children: [Expanded(child: newMap), const SizedBox(width: 10), Expanded(child: open)]),
                  gap,
                  for (final w in lists) ...[w, gap],
                  if (account != null) ...[
                    Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(12)), child: account),
                    const SizedBox(height: 20),
                  ],
                  note,
                  const SizedBox(height: 20),
                  keys,
                ]),
              ),
            ),
          ),
        ),
      );
    }

    // 넓은 화면: 두 단이 따로 구르고, 각각 포커스 묶음(Tab은 왼쪽을 다 돈 뒤 오른쪽으로). 짧으면 아래 것(계정·단축키)이 바닥에 붙는다
    Widget pane(EdgeInsets pad, List<Widget> top, Widget? bottom, {double maxWidth = double.infinity}) => FocusTraversalGroup(
          child: SingleChildScrollView(
            padding: pad,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth, minHeight: (box.maxHeight - pad.vertical).clamp(0, double.infinity)),
                child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: top),
                  ?bottom,
                ]),
              ),
            ),
          ),
        );
    return ColoredBox(
      color: c.bg,
      child: Semantics(
        label: '홈',
        explicitChildNodes: true,
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            width: (290 * scale).clamp(290, box.maxWidth * 0.36),
            decoration: BoxDecoration(color: c.surface, border: Border(right: BorderSide(color: c.line))),
            child: pane(const EdgeInsets.fromLTRB(22, 28, 22, 24), [brand, const SizedBox(height: 28), newMap, const SizedBox(height: 10), open, const SizedBox(height: 16), note, gap], account),
          ),
          Expanded(child: pane(const EdgeInsets.fromLTRB(40, 32, 40, 24), [for (final w in lists) ...[w, gap]], Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: keys), maxWidth: 960)),
        ]),
      ),
    );
  }

  bool _stack = false; // 좁거나 글자가 큼: 버튼은 안내 글 아래로, 시각은 이름 아래로

  Widget _head(AppColors c, String t, {int? count, Color? color}) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(t, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color ?? c.muted)))),
          if (count != null) Text('$count', style: TextStyle(fontSize: 13, color: color ?? c.faint, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      );

  /// 먼저 볼 것(복구·원본 사본): 주황 바탕 판
  Widget _warnCard(AppColors c, String title, int count, List<Widget> rows) => Container(
        padding: const EdgeInsets.fromLTRB(6, 14, 6, 8),
        decoration: BoxDecoration(color: c.warnWeak, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_head(c, title, count: count, color: c.warn), ...rows]),
      );

  /// 오른쪽 단의 구역들. 이 기기 저장소를 못 읽어도 클라우드 맵(서버 목록)은 보인다
  List<Widget> _lists(AppColors c, WelcomeCloud? cl, {required bool wide}) {
    final flow = widget.flow;
    final missing = widget.request.missing;
    final signedIn = cl != null && cl.account.signedIn;
    final maps = signedIn ? cl.account.maps?.length ?? 0 : 0;
    // 소개는 맵이 적을 때 빈자리에만(좁은 화면은 아무것도 없을 때만) — 자주 쓰는 사람의 목록을 밀지 않는다
    final first = _recents.isEmpty && maps == 0;
    final hero = _loaded && !_error && _untitled.isEmpty && _guards.isEmpty && (first || wide && _recents.length + maps <= 4);
    return [
      if (_error)
        Semantics(liveRegion: true, child: Text(widget.storeError, style: TextStyle(fontSize: 13, color: c.danger)))
      else ...[
        if (_untitled.isNotEmpty)
          _warnCard(c, '복구할 수 있는 새 맵', _untitled.length, [
            for (final b in _untitled)
              // 제목 = 백업한 맵의 첫 제목(루트), 그 아래 백업 이름 · 시각
              _notice(
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(firstLine(b['text'] as String).isNotEmpty ? firstLine(b['text'] as String) : '${b['name']}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.text, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('${b['name'] == UNTITLED ? '저장 안 한 새 맵' : b['name']} · ${koWhen((b['savedAt'] as num).toInt())} 백업', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.muted)),
                ]),
                [
                  AppButton(style: BtnStyle.primary, onPressed: () => flow.restoreUntitled(b), child: const Text('복구')),
                  AppButton(style: BtnStyle.ghost, onPressed: () => flow.discardUntitled(b), child: const Text('백업 버리기…')),
                ],
              ),
          ]),
        if (_guards.isNotEmpty)
          Focus(
            key: const ValueKey('welcome-guards'),
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _guardKey,
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              child: _warnCard(c, '손상됐을 수 있는 파일의 원본 사본', _guards.length, [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text('저장하다 실패한 파일의 저장 전 내용입니다. 앱이 자동으로 지우지 않습니다.', style: TextStyle(fontSize: 12, color: c.muted)),
                ),
                for (final g in _guards) _guardRow(c, g),
              ]),
            ),
          ),
        if (_recents.isNotEmpty)
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _listKey,
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _head(c, '최근 파일', count: _recents.length),
                for (final r in _recents)
                  if (r.docId == missing)
                    _notice(Text('${r.name} — ${r.handle is CloudFile ? '클라우드에 없습니다' : '파일을 찾을 수 없습니다'}', style: TextStyle(color: c.muted)), [
                      // 클라우드 맵은 로컬 피커로 다시 찾을 수 없다 — 목록에서 지우기만
                      if (r.handle is! CloudFile)
                        AppButton(
                          focusNode: _missingFocus,
                          onPressed: () async {
                            if (await flow.open()) await widget.store.removeRecent(r.docId).catchError((Object _) {});
                          },
                          child: const Text('다시 찾기…'),
                        ),
                      AppButton(
                        focusNode: r.handle is CloudFile ? _missingFocus : null,
                        style: BtnStyle.ghost,
                        onPressed: () async {
                          await widget.store.removeRecent(r.docId).catchError((Object _) {});
                          widget.rerender(focusNew: true);
                        },
                        child: const Text('목록에서 지우기'),
                      ),
                    ])
                  else
                    _RecentRow(
                      key: ValueKey('recent-${r.docId}'),
                      focusNode: _focusOf(r.docId),
                      name: r.name,
                      cloud: r.handle is CloudFile,
                      when: koWhen(r.openedAt),
                      stacked: _stack,
                      onPressed: () async {
                        if (await flow.openRecent(r) != RecentOpen.missing) return;
                        // 백업이 「복구할 수 있는 새 맵」으로 옮겨졌을 수 있어 첫 화면 전체를 다시 그린다(이 행은 안내로)
                        widget.rerender(missing: r.docId);
                      },
                    ),
              ]),
            ),
          ),
        if (hero && first) _hero(c, first: true, wide: wide),
      ],
      if (signedIn) _cloudMaps(c, cl),
      if (hero && !first) _hero(c, first: false, wide: wide), // 목록을 아래로 밀지 않게 맨 끝
    ];
  }

  Widget _hero(AppColors c, {required bool first, required bool wide}) {
    final m = MapColors.of(context);
    return Padding(
      key: const ValueKey('welcome-hero'),
      padding: EdgeInsets.fromLTRB(10, wide ? 40 : 0, 10, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // 소개 페이지와 같은 첫 문장(꾸밈 글 — 같은 뜻을 아래 설명이 말한다)
        ExcludeSemantics(child: Text('떠오르는 대로\n적어 보세요', style: TextStyle(fontSize: wide ? 46 : 32, fontWeight: FontWeight.w800, color: c.text, height: 1.15, letterSpacing: wide ? -1.8 : -1.2))),
        const SizedBox(height: 12),
        Text(first ? '${FileFlow.whmindDefault ? '' : '내 .md 파일을 '}키보드로 펼치는 마인드맵입니다. 최근에 연 파일은 여기에 표시됩니다. 새 맵부터 만들어 보세요.' : '새 맵을 만들고 가지를 늘려 보세요.', style: TextStyle(fontSize: 15, color: c.muted, height: 1.55)),
        const SizedBox(height: 28),
        MapSketch(root: '새 생각', kids: [(widget.touch ? '자식' : 'Tab 자식', m.branchOf(DecoColor.blue)), (widget.touch ? '형제' : 'Enter 형제', m.branchOf(DecoColor.green)), ('', m.branchOf(DecoColor.purple))], width: wide ? 340 : 234),
      ]),
    );
  }

  Widget _guardRow(AppColors c, WriteGuard g) {
    final (save, discard) = _guardFocusOf(g.id);
    return Padding(
      key: ValueKey('guard-${g.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_stack) ...[
          Text(g.name, style: TextStyle(color: c.text)),
          Text('${koWhen(g.at)} 보관', style: TextStyle(fontSize: 12, color: c.muted)),
        ] else
          Row(children: [
            Expanded(child: Text(g.name, style: TextStyle(color: c.text))),
            Text('${koWhen(g.at)} 보관', style: TextStyle(fontSize: 12, color: c.muted)),
          ]),
        // Android content URI는 이름 외에 읽을 정보가 없다. 이름 없는 사본은 위치를 모른다
        if (g.path.isNotEmpty && !g.path.startsWith('content:')) Text(g.path, style: TextStyle(fontSize: 12, color: c.muted)),
        const SizedBox(height: 6),
        Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 6, children: [
          AppButton(focusNode: save, onPressed: () => widget.flow.saveGuardCopy(g), child: const FittedBox(fit: BoxFit.scaleDown, child: Text('원본 사본 다른 이름으로 저장'))),
          AppButton(
            focusNode: discard,
            style: BtnStyle.ghost,
            onPressed: () async {
              if (await widget.flow.discardGuard(g)) widget.rerender(focusNew: true);
            },
            child: const Text('버리기…'),
          ),
        ]),
      ]),
    );
  }

  FocusNode _cloudFocus(String id) => _rowFocus.putIfAbsent('cloud-$id', () => FocusNode(debugLabel: 'cloud-$id'));

  /// 클라우드 계정: 로그아웃이면 로그인 버튼(못 보낸 로그아웃이 있으면 그 안내도), 로그인이면 계정·사용량과 「⋯」(로그아웃·계정 삭제)
  Widget _account(AppColors c, WelcomeCloud cl) {
    final a = cl.account;
    final small = TextStyle(fontSize: 13, color: c.muted, height: 1.5);
    if (!a.signedIn) {
      return Column(key: const ValueKey('welcome-cloud'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(Icons.cloud_outlined, size: 18, color: c.accent),
          const SizedBox(width: 8),
          Expanded(child: Semantics(header: true, child: Text('클라우드', style: TextStyle(fontWeight: FontWeight.w700, color: c.text)))),
        ]),
        const SizedBox(height: 4),
        Text('로그인하면 여러 기기와 웹에서 같은 맵을 열고 고칩니다.', style: small),
        const SizedBox(height: 12),
        AppButton(key: const ValueKey('cloud-signin'), height: 38, expand: true, onPressed: a.canSignIn ? cl.signIn : null, child: const Text('클라우드 로그인…', style: TextStyle(fontWeight: FontWeight.w600))),
        if (a.revoke.isNotEmpty) ...[
          const SizedBox(height: 14),
          Semantics(liveRegion: true, child: Text('로그아웃이 아직 서버에 전달되지 않았습니다. 전달될 때까지 이 기기로 마감일 알림이 올 수 있습니다.', key: const ValueKey('cloud-revoke'), style: small.copyWith(color: c.danger))),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: AppButton(key: const ValueKey('cloud-revoke-retry'), onPressed: a.busy ? null : cl.retry, child: const Text('다시 보내기'))),
        ],
      ]);
    }
    final used = a.maps?.length;
    final full = used != null && used >= a.limit;
    final name = (a.display ?? '').isEmpty ? '클라우드 계정' : a.display!;
    return Column(key: const ValueKey('welcome-cloud'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(Icons.cloud_outlined, size: 18, color: c.accent),
        const SizedBox(width: 8),
        Expanded(child: Text(name, key: const ValueKey('cloud-account'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: c.text))),
        _more(c, cl, 'cloud-menu', '클라우드 계정 메뉴', {'signout': ('로그아웃', cl.signOut), 'delete-account': ('계정 삭제…', cl.deleteAccount)}),
      ]),
      const SizedBox(height: 8),
      ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: LinearProgressIndicator(value: a.limit == 0 ? 0 : ((used ?? 0) / a.limit).clamp(0, 1), minHeight: 4, backgroundColor: c.surface2, color: full ? c.warn : c.accent),
        ),
      ),
      const SizedBox(height: 6),
      Text('${used ?? '-'} / ${a.limit}개 사용', style: TextStyle(fontSize: 12, color: c.faint)),
      if (full) Text('새로 올리려면 클라우드 맵 하나를 지우세요.', style: TextStyle(fontSize: 12, color: c.warn, height: 1.5)),
    ]);
  }

  /// 「⋯」: 자주 쓰지 않거나 되돌릴 수 없는 동작. 요청 중에는 막는다
  Widget _more(AppColors c, WelcomeCloud cl, String key, String label, Map<String, (String, VoidCallback)> acts) => Builder(
        builder: (context) => AppButton(
          key: ValueKey(key),
          icon: true,
          height: 34,
          style: BtnStyle.flat,
          semanticsLabel: label,
          onPressed: cl.account.busy
              ? null
              : () async {
                  final box = context.findRenderObject()! as RenderBox;
                  final pick = await cl.menu(box.localToGlobal(Offset(0, box.size.height + 4)), [for (final MapEntry(:key, :value) in acts.entries) (key, value.$1, '')]);
                  acts[pick]?.$2();
                },
          child: Icon(Icons.more_horiz, size: 18, color: c.muted),
        ),
      );

  /// 클라우드 맵: 못 받음 안내 · 목록(열기, 「⋯」 삭제) · 마감일 알림
  Widget _cloudMaps(AppColors c, WelcomeCloud cl) {
    final a = cl.account;
    final note = TextStyle(fontSize: 13, color: c.muted, height: 1.5);
    final maps = a.maps;
    final push = cl.push;
    final alerting = push != null && a.pushOn;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _head(c, '클라우드 맵', count: maps?.length),
      if (a.listFailed)
        _notice(
          Semantics(liveRegion: true, child: Text(maps == null ? '클라우드 목록을 불러오지 못했습니다.' : '클라우드에 연결하지 못했습니다. 마지막으로 받은 목록입니다.', style: TextStyle(fontSize: 13, color: c.danger))),
          [AppButton(key: const ValueKey('cloud-retry'), onPressed: a.busy ? null : cl.retry, child: const Text('다시 시도'))],
        ),
      if (maps != null && maps.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Text('아직 클라우드 맵이 없습니다. 맵을 연 뒤 파일 메뉴 「클라우드에 저장…」으로 올립니다.', style: note),
        ),
      for (final mp in maps ?? const <CloudMap>[])
        Row(children: [
          Expanded(
            child: _RecentRow(
              key: ValueKey('cloud-${mp.id}'),
              focusNode: _cloudFocus(mp.id),
              name: mp.name,
              cloud: true,
              when: alerting && mp.idx == 'failed' ? '마감일을 읽지 못함 · ${koWhen(mp.updatedAt.millisecondsSinceEpoch)}' : koWhen(mp.updatedAt.millisecondsSinceEpoch),
              stacked: _stack,
              onPressed: () => cl.open(mp),
            ),
          ),
          const SizedBox(width: 4),
          _more(c, cl, 'cloud-more-${mp.id}', '${mp.name} 메뉴', {'delete': ('삭제…', () => cl.delete(mp))}),
        ]),
      ?_pushRow(c, push, note),
    ]);
  }

  /// 마감일 알림 줄: 상태 글 + 버튼(켜기·끄기·다시 확인·다시 시도)
  Widget? _pushRow(AppColors c, CloudPush? p, TextStyle note) {
    if (p == null) return null;
    final busy = p.working;
    final on = AppButton(key: const ValueKey('push-on'), style: BtnStyle.primary, onPressed: busy ? null : p.turnOn, child: const Text('알림 받기'));
    final off = AppButton(key: const ValueKey('push-off'), style: BtnStyle.ghost, onPressed: busy ? null : p.turnOff, child: const Text('알림 끄기'));
    final (String text, List<Widget> buttons, bool bad) = switch (p.state) {
      PushState.idle => ('마감일 알림 상태를 확인하는 중…', const <Widget>[], false),
      PushState.unsupported => ('이 기기는 마감일 알림을 받을 수 없습니다. iPhone·Android 앱에서 켤 수 있습니다.', const <Widget>[], false),
      PushState.off => ('마감일 알림: 클라우드 맵 항목의 마감 하루 전과 당일, 이 기기 시간대 오전 9시에(늦어도 오후 3시까지) 알립니다. 완료한 항목, 이 기기 파일, .md 맵은 알리지 않습니다. 켜면 항목 제목이 Google·Apple 알림 서버를 거쳐 전달됩니다.', [on], false),
      PushState.asking => ('알림 권한을 묻는 중…', const <Widget>[], false),
      PushState.waitingToken => ('이 기기의 알림 토큰을 받는 중…', const <Widget>[], false),
      PushState.registering => ('서버에 알림 기기를 등록하는 중…', const <Widget>[], false),
      PushState.turningOff => ('알림을 끄는 중…', const <Widget>[], false),
      PushState.on => ('마감일 알림 켜짐 · 마감 하루 전·당일 오전 9시(늦어도 오후 3시까지). 끄기·로그아웃·계정 삭제가 서버에 닿은 뒤로는 새 알림이 오지 않지만, 이미 받은 알림은 지워지지 않습니다. 드물게 같은 알림이 두 번 올 수 있습니다.', [off], false),
      PushState.offline => ('마감일 알림 켜짐 · 연결되면 서버 등록을 확인합니다.', [off], false),
      PushState.denied => ('알림이 허용되지 않았습니다. 기기 설정에서 이 앱의 알림을 허용한 뒤 「다시 확인」을 누르세요.', [AppButton(key: const ValueKey('push-recheck'), onPressed: busy ? null : p.sync, child: const Text('다시 확인')), off], true),
      PushState.failed => (
          p.why ?? '마감일 알림을 처리하지 못했습니다.',
          [AppButton(key: const ValueKey('push-retry'), onPressed: busy ? null : p.retry, child: const Text('다시 시도')), if (!p.failedOff) off],
          true,
        ),
    };
    return _notice(Semantics(liveRegion: true, child: Text(text, key: const ValueKey('push-text'), style: bad ? TextStyle(fontSize: 13, color: c.danger, height: 1.5) : note)), buttons);
  }

  /// 글 + 버튼들: 넓으면 한 줄, 좁거나 글자가 크면 버튼이 글 아래로
  Widget _notice(Widget text, List<Widget> buttons) {
    final row = Wrap(spacing: 8, runSpacing: 8, children: buttons);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      child: _stack
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [text, if (buttons.isNotEmpty) ...[const SizedBox(height: 8), row]])
          : Row(children: [Expanded(child: text), if (buttons.isNotEmpty) ...[const SizedBox(width: 12), row]]),
    );
  }
}

/// 최근 파일 행(button.row): 올리면 맵 노드처럼 떠오르고, 키보드 포커스는 강조색 테두리
class _RecentRow extends StatefulWidget {
  final FocusNode focusNode;
  final String name;
  final String when;
  final VoidCallback onPressed;

  /// 클라우드 맵(이름 앞 구름 표시, 읽기 이름 「클라우드」)
  final bool cloud;

  /// 시각을 이름 아래로
  final bool stacked;
  const _RecentRow({super.key, this.stacked = false, required this.focusNode, required this.name, required this.when, required this.onPressed, this.cloud = false});

  @override
  State<_RecentRow> createState() => _RecentRowState();
}

class _RecentRowState extends State<_RecentRow> {
  bool _focus = false, _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final on = _focus || _hover;
    final name = Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.text, fontWeight: FontWeight.w500));
    final when = Text(widget.when, style: TextStyle(fontSize: 12.5, color: c.faint, fontFeatures: const [FontFeature.tabularFigures()]));
    return Semantics(
      button: true,
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        actions: activateActions(widget.onPressed),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
            decoration: BoxDecoration(
              color: on ? c.surface2 : null,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _focus ? c.focus : (on ? c.line : Colors.transparent), width: _focus ? 2 : 1),
            ),
            child: Row(children: [
              Icon(widget.cloud ? Icons.cloud_outlined : Icons.description_outlined, size: 17, color: on ? c.accent : c.faint, semanticLabel: widget.cloud ? '클라우드' : null),
              const SizedBox(width: 10),
              Expanded(child: widget.stacked ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, when]) : name),
              if (!widget.stacked) ...[const SizedBox(width: 12), when],
            ]),
          ),
        ),
      ),
    );
  }
}
