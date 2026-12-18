// 첫 화면: 새 맵(시작 포커스, Enter 한 번이면 루트 제목 입력) · 파일 열기 · 복구할 수 있는 새 맵 ·
// 손상됐을 수 있는 파일의 원본 사본(앱 플랫폼만) · 최근 파일.
// 다시 그리기는 [WelcomeRequest]가 바뀔 때: focusNew면 새 맵에 포커스, missing이면 그 최근 파일 행을
// 「파일을 찾을 수 없습니다」 + [다시 찾기…][목록에서 지우기]로 그리고 그 행의 첫 버튼에 포커스.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mindmap_core/mindmap_core.dart' show UNTITLED;

import '../doc/wh_session.dart' show splitDecoText;
import '../file/flow.dart' show FileFlow, RecentOpen, koWhen;
import '../file/store.dart';
import '../ui/help_table.dart' show keyLabel;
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

class WelcomeScreen extends StatefulWidget {
  final FileFlow flow;
  final Store store;
  final WelcomeRequest request;
  final String storeError;

  /// 다시 그리기 요청
  final void Function({bool focusNew, String? missing}) rerender;
  const WelcomeScreen({super.key, required this.flow, required this.store, required this.request, required this.storeError, required this.rerender});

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
    final c = AppColors.of(context);
    final flow = widget.flow;
    Widget listH(String t, [Color? color, IconData? icon]) => Padding(
          padding: const EdgeInsets.only(bottom: 8, left: 2),
          child: Row(children: [
            if (icon != null) ...[Icon(icon, size: 15, color: color ?? c.muted), const SizedBox(width: 6)],
            Flexible(child: Text(t, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color ?? c.muted, letterSpacing: 0.2))),
          ]),
        );
    // 목록 묶음 카드(최근 파일·복구): 옅은 바탕 + 테두리, 경고 묶음은 왼쪽 강조 띠
    Widget card(Widget child, {Color? accent, Key? key}) => Container(
          key: key,
          margin: const EdgeInsets.only(bottom: 22),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border.all(color: c.line),
            borderRadius: BorderRadius.circular(12),
          ),
          foregroundDecoration: accent == null
              ? null
              : BoxDecoration(border: Border(left: BorderSide(color: accent, width: 3)), borderRadius: BorderRadius.circular(12)),
          child: child,
        );
    final missing = widget.request.missing;
    return Container(
      color: c.bg,
      alignment: Alignment.center,
      child: SingleChildScrollView(
        child: Semantics(
          label: '첫 화면',
          explicitChildNodes: true,
          child: Container(
            width: (MediaQuery.sizeOf(context).width - 32).clamp(0, 640),
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(11)),
                  child: Icon(Icons.account_tree_rounded, size: 22, color: c.accentText),
                ),
                const SizedBox(width: 12),
                Flexible(child: Semantics(header: true, child: Text('woohey mindmap', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.3)))),
              ]),
              const SizedBox(height: 10),
              Text(FileFlow.whmindDefault ? '키보드로 펼치는 마인드맵 — 그림·꾸밈까지 .whmind 파일 하나에, .md는 가져오기·내보내기' : '내 .md 파일을 키보드로 펼치는 마인드맵',
                  style: TextStyle(fontSize: 14, color: c.muted, height: 1.5)),
              const SizedBox(height: 28),
              // 시작 카드 둘: 넓으면 나란히, 좁으면 위아래(Enter = 새 맵이 시작 포커스)
              LayoutBuilder(builder: (context, box) {
                final wide = box.maxWidth >= 480;
                final w = wide ? (box.maxWidth - 12) / 2 : box.maxWidth;
                Widget start(Key key, {FocusNode? focus, bool primary = false, required IconData icon, required String title, required String desc, required String kb, required VoidCallback run}) {
                  final fg = primary ? c.accentText : c.text;
                  return SizedBox(
                    width: w,
                    child: AppButton(
                      key: key,
                      focusNode: focus,
                      style: primary ? BtnStyle.primary : BtnStyle.normal,
                      height: 76,
                      fontSize: 15,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      onPressed: run,
                      child: Row(children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(color: primary ? c.accentText.withValues(alpha: 0.14) : c.surface2, borderRadius: BorderRadius.circular(10)),
                          child: Icon(icon, size: 22, color: fg),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: fg)),
                            const SizedBox(height: 3),
                            Text(desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: primary ? fg.withValues(alpha: 0.8) : c.muted)),
                          ]),
                        ),
                        const SizedBox(width: 8),
                        Text(kb, style: TextStyle(fontSize: 11, color: primary ? fg.withValues(alpha: 0.7) : c.faint)),
                      ]),
                    ),
                  );
                }

                return Wrap(spacing: 12, runSpacing: 12, children: [
                  start(const ValueKey('welcome-new'), focus: _newFocus, primary: true, icon: Icons.add_rounded, title: '새 맵', desc: '빈 맵에서 시작 — 바로 제목 입력', kb: 'Enter', run: () => flow.newMap()),
                  start(const ValueKey('welcome-open'), icon: Icons.folder_open_outlined, title: '파일 열기…', desc: FileFlow.whmindDefault ? '.whmind 맵 열기 · .md 가져오기' : '.md 파일 열기', kb: keyLabel('⌘O'), run: () => flow.open()),
                ]);
              }),
              const SizedBox(height: 28),
              if (_error)
                Semantics(liveRegion: true, child: Text(widget.storeError, style: TextStyle(fontSize: 13, color: c.danger)))
              else ...[
                if (_untitled.isNotEmpty) ...[
                  listH('복구할 수 있는 새 맵', c.warn, Icons.history_rounded),
                  card(
                    accent: c.warn,
                    Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final b in _untitled)
                        // 제목 = 백업한 맵의 첫 제목(루트), 그 아래 백업 이름 · 시각
                        _row(c, [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(firstLine(b['text'] as String).isNotEmpty ? firstLine(b['text'] as String) : '${b['name']}',
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.text, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 2),
                              Text('${b['name'] == UNTITLED ? '저장 안 한 새 맵' : b['name']} · ${koWhen((b['savedAt'] as num).toInt())} 백업', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.faint)),
                            ]),
                          ),
                          const SizedBox(width: 10),
                          AppButton(style: BtnStyle.primary, onPressed: () => flow.restoreUntitled(b), child: const Text('복구')),
                          const SizedBox(width: 6),
                          AppButton(style: BtnStyle.ghost, onPressed: () => flow.discardUntitled(b), child: const Text('백업 버리기…')),
                        ]),
                    ]),
                  ),
                ],
                if (_guards.isNotEmpty)
                  Container(
                    key: const ValueKey('welcome-guards'),
                    margin: const EdgeInsets.only(bottom: 22),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(color: c.warnWeak, border: Border.all(color: c.warn), borderRadius: BorderRadius.circular(8)),
                    child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: _guardKey,
                      child: Semantics(
                        container: true,
                        explicitChildNodes: true,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          listH('손상됐을 수 있는 파일의 원본 사본', c.warn),
                          Text('저장하다 실패한 파일의 저장 전 내용입니다. 앱이 자동으로 지우지 않습니다.', style: TextStyle(fontSize: 12, color: c.muted)),
                          for (final g in _guards) _guardRow(c, g),
                        ]),
                      ),
                    ),
                  ),
                if (_recents.isNotEmpty) ...[
                  listH('최근 파일', null, Icons.schedule_rounded),
                  card(Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _listKey,
                    child: Semantics(
                      container: true,
                      explicitChildNodes: true,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (final r in _recents)
                          if (r.docId == missing)
                            _row(c, [
                              Expanded(child: Text('${r.name} — 파일을 찾을 수 없습니다', style: TextStyle(color: c.muted))),
                              AppButton(
                                focusNode: _missingFocus,
                                onPressed: () async {
                                  if (await flow.open()) await widget.store.removeRecent(r.docId).catchError((Object _) {});
                                },
                                child: const Text('다시 찾기…'),
                              ),
                              const SizedBox(width: 10),
                              AppButton(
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
                              when: koWhen(r.openedAt),
                              onPressed: () async {
                                if (await flow.openRecent(r) != RecentOpen.missing) return;
                                // 백업이 「복구할 수 있는 새 맵」으로 옮겨졌을 수 있어 첫 화면 전체를 다시 그린다(이 행은 안내로)
                                widget.rerender(missing: r.docId);
                              },
                            ),
                      ]),
                    ),
                  )),
                ],
              ],
              // 저장 방식 한 줄(처음 쓰는 사람이 「저장 안 됨」을 보고 놀라지 않게)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  Icon(Icons.info_outline_rounded, size: 14, color: c.faint),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('맵은 고른 위치의 파일로 저장되고, 한 번 저장한 뒤에는 손을 멈추면 자동 저장됩니다. 저장 전 편집은 이 기기에 백업됩니다.',
                        style: TextStyle(fontSize: 12, color: c.faint, height: 1.5)),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _guardRow(AppColors c, WriteGuard g) {
    final (save, discard) = _guardFocusOf(g.id);
    return Padding(
      key: ValueKey('guard-${g.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(g.name, style: TextStyle(color: c.text))),
          Text('${koWhen(g.at)} 보관', style: TextStyle(fontSize: 12, color: c.faint)),
        ]),
        // Android content URI는 이름 외에 읽을 정보가 없다. 이름 없는 사본은 위치를 모른다
        if (g.path.isNotEmpty && !g.path.startsWith('content:')) Text(g.path, style: TextStyle(fontSize: 12, color: c.faint)),
        const SizedBox(height: 6),
        Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 6, children: [
          AppButton(focusNode: save, onPressed: () => widget.flow.saveGuardCopy(g), child: const Text('원본 사본 다른 이름으로 저장')),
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

  Widget _row(AppColors c, List<Widget> kids) =>
      Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9), child: Row(children: kids));
}

/// 최근 파일 행(button.row): 포커스·마우스 올림일 때만 강조(왼쪽 3px accent)
class _RecentRow extends StatefulWidget {
  final FocusNode focusNode;
  final String name;
  final String when;
  final VoidCallback onPressed;
  const _RecentRow({super.key, required this.focusNode, required this.name, required this.when, required this.onPressed});

  @override
  State<_RecentRow> createState() => _RecentRowState();
}

class _RecentRowState extends State<_RecentRow> {
  bool _focus = false, _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final on = _focus || _hover;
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
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: on ? c.accentWeak : null,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _focus ? c.accent : Colors.transparent, width: 1.5),
            ),
            child: Row(children: [
              Icon(Icons.description_outlined, size: 18, color: on ? c.accent : c.faint),
              const SizedBox(width: 10),
              Expanded(child: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.text, fontWeight: FontWeight.w500))),
              Text(widget.when, style: TextStyle(fontSize: 12, color: c.faint)),
            ]),
          ),
        ),
      ),
    );
  }
}
