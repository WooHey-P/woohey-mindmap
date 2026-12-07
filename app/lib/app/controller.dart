// 앱 조정자: 부팅(미지원 안내·단일 실행·첫 화면) → 맵·아웃라인·메모 편집 화면.
// 맵(MapController)·제목 입력(EditSession)·라우터·아웃라인·메모·파일 흐름을 잇는다.
//  - 입력란·+ 버튼 위치(place·position·reserve·settle)는 EditField·AddHandles가 맵 변환을 직접 구독한다
//  - EditHost·OutlineHost·NoteHost는 session()이 null이 아니어야 해서 작은 어댑터(_EditHost 등)로 넘긴다(Router·Flow는 null 허용)
import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:mindmap_core/mindmap_core.dart' hide Clip, Path, Range, titleLines;

import '../file/flow.dart';
import '../file/platform.dart';
import '../file/store.dart' show Editing, Recent;
import '../input/router.dart';
import '../map/edit_session.dart';
import '../map/map_view.dart';
import '../map/title_render.dart';
import '../note/note_panel.dart';
import '../outline/outline_view.dart';
import 'dialogs.dart';
import 'touch_bar.dart' show MoreSheet;
import 'hints.dart';
import 'host_platform.dart';
import 'welcome.dart';

enum Screen { loading, unsupported, busy, welcome, editor }

/// 웹은 「브라우저」 문구, 앱 플랫폼은 「브라우저」 대신 「앱 저장소」
class UiWording {
  final bool web;
  const UiWording(this.web);
  String backupLabel(BackupState b) => switch (b) {
        BackupState.pending => web ? '브라우저 백업 중' : '앱 저장소 백업 중',
        BackupState.done => web ? '브라우저 백업됨 — 탭이 닫혀도 여기까지 복구' : '앱 저장소에 백업됨 — 앱이 닫혀도 여기까지 복구',
        BackupState.failed => web ? '브라우저 백업 실패 — 파일에 저장하세요' : '앱 저장소 백업 실패 — 파일에 저장하세요',
      };
  String get backupFailedLive => web ? '브라우저 백업 실패. 파일에 저장하세요.' : '앱 저장소 백업 실패. 파일에 저장하세요.';
  String get storeError => web
      ? '브라우저에 저장한 백업·최근 파일 목록을 읽지 못했습니다. 백업은 그대로 있을 수 있습니다. 다른 탭을 닫고 새로고침해 다시 시도하세요.'
      : '앱 저장소에 저장한 백업·최근 파일 목록을 읽지 못했습니다. 백업은 그대로 있을 수 있습니다. 다른 창을 닫고 앱을 다시 열어 시도하세요.';
  String get orphansBody => web
      ? '노드가 지워졌거나 위치가 바뀌어 자리를 찾지 못했습니다. 아래 글을 복사해 원하는 곳에 붙이세요. 버리기 전까지 브라우저 백업에 남습니다.'
      : '노드가 지워졌거나 위치가 바뀌어 자리를 찾지 못했습니다. 아래 글을 복사해 원하는 곳에 붙이세요. 버리기 전까지 앱 저장소 백업에 남습니다.';
}

int _depth(MNode n) {
  var d = 0;
  for (var p = n.parent; p != null; p = p.parent) {
    d++;
  }
  return d;
}

final _blankDraft = RegExp(r'^[ \t\n]*$');

class AppController extends ChangeNotifier implements RouterHost, FlowHost {
  AppController({required this.files, HostPlatform? platform, bool? apple, MapClipboard? clipboard, bool? browserPaste, bool? touch})
      : platform = platform ?? createHostPlatform(),
        touch = touch ?? (!kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android)),
        ui = UiWording(files.access.wording.web) {
    edit = EditSession(_EditHost(this));
    router = InputRouter(this, apple: apple, clipboard: clipboard, browserPaste: browserPaste);
    outline = OutlineView(_OutlineHost(this));
    note = NotePanel(_NoteHost(this));
    flow = FileFlow(this, files.access, files.store);
    // 입력란 글자가 바뀌면 미확정 제목도 즉시 백업
    edit.controller.addListener(() {
      final t = edit.controller.text;
      if (t == _lastInput) return;
      _lastInput = t;
      flow.backup();
    });
    // 포커스가 맵 밖(상단 바 등)이면 선택은 링 없이 밑줄로(포커스 링은 실제 입력 대상 하나에만)
    FocusManager.instance.addListener(_focusChanged);
    // 아웃라인·메모의 한글 조합 시작·끝·포커스에 힌트를 다시 그린다(조합 중에는 ⌘/가 작동하지 않으니 「⌘/」를 숨김)
    outline.addListener(chrome);
    note.addListener(chrome);
  }

  final FileServices files;
  final HostPlatform platform;

  /// 터치 기기(iOS·Android 앱): 하단 도구줄·길게 누르기 메뉴·화면 키보드 규칙. 웹·데스크톱은 false
  final bool touch;

  /// 길게 누르기 메뉴가 열려 있다
  bool touchMenuOpen = false;

  /// 길게 누르기 메뉴가 링크 고르기 목록(글, 주소)을 보인다. null이면 노드 메뉴
  List<(String, String)>? touchLinks;

  /// 터치 휴대폰 화면(짧은 변 600 미만, 편집 화면이 그릴 때 정한다): 아웃라인·메모가 맵을 덮는 전체 화면
  bool phone = false;
  final UiWording ui;
  final navigatorKey = GlobalKey<NavigatorState>();

  /// 상단 바 전체(포커스가 그 안인가)·첫(파일)·마지막(도움말) 버튼, 파일 메뉴
  final topFocus = FocusNode(debugLabel: 'top', canRequestFocus: false, skipTraversal: true);
  final fileButton = FocusNode(debugLabel: 'btn-file');
  final helpButton = FocusNode(debugLabel: 'btn-help');
  final menuFocus = FocusNode(debugLabel: 'file-menu', canRequestFocus: false, skipTraversal: true);

  Session? s;
  @override
  final view = MapController();
  @override
  late final EditSession edit;
  late final InputRouter router;
  late final OutlineView outline;
  late final NotePanel note;
  late final FileFlow flow;

  Screen screen = Screen.loading;
  WelcomeRequest welcomeRequest = const WelcomeRequest(0);
  bool outlineOpen = false;
  /// 하단 힌트 바: 고른 값(저장됨)이 있으면 그 값, 없으면 터치 휴대폰만 끔(하드웨어 키 안내라)
  bool? hintPref;
  bool get hintOn => hintPref ?? !phone;
  bool locked = false;
  bool menuOpen = false;
  List<Recent> _menuRecentItems = const [];

  /// 붙일 노드를 잃은 미확정 입력(전체 글). 사용자가 버릴 때까지 백업에 남긴다
  List<String> orphans = [];
  String layoutName = '오른쪽 트리';

  // 상단 바 상태(showStatus)
  SaveStatus saveStatus = SaveStatus.saved;
  String? warn;
  String fileName = '';
  BackupState? backupState;

  /// 화면 읽기(#live polite·#live-assert assertive)
  String live = '';
  String liveAssert = '';
  String? toastMsg;
  HintState hint = const HintState(HintKey.select);

  /// 입력란·맵 이름(화면 읽기 라벨)
  String inputLabel = '';

  int _modals = 0;
  bool _helpOpen = false;
  bool _viewReady = false;
  bool _wasEditing = false;
  String _lastInput = '';
  void Function()? _unsub;
  String _announced = '';
  BackupState? _backupShown;
  Timer? _toastTimer;
  Timer? _debounce;
  bool _outlinePending = false;
  AppLifecycleListener? _exit;
  bool _disposed = false;

  // ---------- 부팅 ----------
  Future<void> start() async {
    hintPref = await platform.loadHint();
    platform.onBeforeUnload(() => unsaved);
    final desktop = !kIsWeb && (defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux);
    if (desktop) _exit = AppLifecycleListener(onExitRequested: _onExitRequested);
    if (!files.access.supported()) return _screen(Screen.unsupported); // 파일 열기 자체를 막고 안내 한 장만
    if (await files.instance.acquireApp()) return _activate();
    // 단일 실행: 다른 인스턴스가 쓰는 동안 파일 기능·저장소 쓰기 없이 안내만. 그쪽이 닫히면 이어서 첫 화면
    _screen(Screen.busy);
    await files.instance.waitApp();
    _activate();
  }

  void _activate() {
    files.store.allowWrites();
    flow.active = true;
    _screen(Screen.welcome);
    renderWelcome(focusNew: true);
  }

  void _screen(Screen x) {
    screen = x;
    _notify();
  }

  /// 첫 화면 다시 그리기
  void renderWelcome({bool focusNew = false, String? missing}) {
    welcomeRequest = WelcomeRequest(welcomeRequest.serial + 1, focusNew: focusNew, missing: missing);
    _notify();
  }

  /// 미저장·열린 입력이 있으면 탭 닫기·창 닫기 경고
  bool get unsaved {
    final s = this.s;
    return s != null && (s.dirty || (s.untitled && s.text.isNotEmpty) || edit.editing || note.open || orphans.isNotEmpty);
  }

  // 데스크톱 창 닫기·앱 종료: 미저장이면 「저장하지 않은 변경이 있습니다」(열기·새 맵과 같은 확인)
  Future<AppExitResponse> _onExitRequested() async {
    if (!unsaved) return AppExitResponse.exit;
    if (modalOpen() || locked) return AppExitResponse.cancel;
    return await flow.confirmLeave() ? AppExitResponse.exit : AppExitResponse.cancel;
  }

  @override
  void dispose() {
    _disposed = true;
    _exit?.dispose();
    _toastTimer?.cancel();
    _debounce?.cancel();
    _unsub?.call();
    FocusManager.instance.removeListener(_focusChanged);
    router.dispose();
    outline.dispose();
    note.dispose();
    edit.dispose();
    topFocus.dispose();
    fileButton.dispose();
    helpButton.dispose();
    menuFocus.dispose();
    super.dispose();
  }

  /// 빌드 중에 불려도 안전하게(그때는 프레임 뒤로)
  void _notify() {
    if (_disposed) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _disposed ? null : notifyListeners());
    } else {
      notifyListeners();
    }
  }

  void _focusChanged() {
    if (s == null || !_viewReady) return;
    _showSelection(false);
    chrome();
  }

  // ---------- 세션 ----------
  /// 세션을 편집 화면에 올린다(파일 열기·새 맵·복구). 이전 세션의 입력란·드로어는 닫는다(떠나기 확인은 flow가 먼저)
  @override
  Future<void> load(Session next) async {
    _unsub?.call();
    if (edit.editing) edit.cancel(false);
    if (note.open) note.discard();
    orphans = [];
    router.rangeMode = false;
    touchMenuOpen = false;
    touchLinks = null;
    s = next;
    screen = Screen.editor;
    outline.attach(next);
    _unsub = next.subscribe((c) {
      outline.sync(c.tr); // 맵 명령·실행 취소를 아웃라인 뷰에(아웃라인 자신의 트랜잭션은 건너뜀)
      // 아웃라인 타이핑은 다시 파싱이 드니 맵 렌더만 미룬다(150ms). 명령·실행 취소는 바로
      if (c.reason == Reason.outline) {
        _debounced();
      } else {
        sync(true, true);
      }
      flow.backup(); // 트랜잭션마다 즉시 백업 큐
      flow.refresh();
    });
    if (_viewReady) {
      view.reset(next);
    } else {
      view.init(next);
      _viewReady = true;
    }
    sync(true);
    focusMap();
    _notify();
  }

  @override
  Session? session() => s;

  // ---------- 아웃라인·메모 ----------
  /// 맵 명령을 받지 않는 때: 아웃라인·메모 한글 조합 중, 파일 전환 중(입력 잠금)
  @override
  bool busy() => locked || outline.composing || note.composing;

  /// ⌘/·「?」: 편집 중이면 초안·캐럿을 그대로 둔 채 일시 정지하고 도움말, 닫으면 편집으로. 한글 조합 중에는 열지 않는다
  @override
  /// returnTo: 닫으면 돌아갈 포커스(⋯ 메뉴에서 열 때 — 그 메뉴를 열기 전 포커스)
  void help({FocusNode? returnTo}) {
    if (edit.composing || outline.composing || note.composing || _helpOpen) return;
    edit.pause();
    _helpOpen = true;
    _modal<void>(
      HelpDialog(hintPref: hintPref, onHint: setHintPref, touch: touch),
      fallback: focusMap,
      returnTo: returnTo,
    ).whenComplete(() {
      _helpOpen = false;
      edit.resume(focusLeft: topFocus.hasFocus);
    });
  }

  /// 하단 힌트 바 켜기·끄기(보는 사람 기기에 저장, 실패해도 이번 화면에는 반영)
  void setHintPref(bool on) {
    hintPref = on;
    platform.saveHint(on);
    _notify();
  }

  /// 문서 전환 중 편집 입력 잠금: 맵·아웃라인·메모·제목 입력란 전부(포커스·포인터 제외) + 상단 바 표시. 성공·실패·취소 때 풀린다
  @override
  void lock(bool on) {
    // 잠그는 동안(파일 전환 대화상자) 제목 입력은 일시 정지 — 포커스를 잃어도 초안을 확정하지 않게
    if (on && !locked) edit.pause();
    final unlock = !on && locked;
    locked = on;
    _notify();
    if (!unlock) return;
    // 잠긴 동안에는 포커스가 놓이지 않는다(ExcludeFocus) → 다시 그린 뒤 맵 입력 대상을 다시 잡는다(상단 바·대화상자에 있으면 그대로)
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      if (s != null && !topFocus.hasFocus && _modals == 0) focusMap();
      edit.resume(focusLeft: topFocus.hasFocus); // 취소면 같은 편집으로(캐럿 포함), 저장·버리기로 끝났으면 아무것도 안 함
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// ⌘\·버튼: 열면 포커스는 그대로(맵), 닫으면 커서 노드를 맵에서 선택하고 맵으로
  @override
  void toggleOutline() {
    final s = this.s;
    if (s == null) return;
    final open = !outlineOpen;
    flushOutline();
    if (!open && outline.hasFocus) {
      outline.focusNode.unfocus(); // 진행 중 조합 확정
      _cursorToMap();
    }
    outlineOpen = open;
    _layoutSide();
    if (open) {
      outline.measure();
      outline.mark(s.selectedNode, true);
    } else if (!note.open || !note.hasFocus) {
      focusMap();
    }
  }

  void _layoutSide() {
    _notify();
    chrome();
  }

  /// F6: 아웃라인으로. 커서가 맵 선택 노드 밖이면 그 노드 제목 줄 끝으로 옮긴다
  @override
  void toOutline() {
    final s = this.s;
    if (!outlineOpen || s == null) return;
    final n = s.selectedNode;
    final inNode = s.idOf(nodeAtPos(s.tree, outline.head)) == s.selection;
    outline.focus(inNode ? null : (n.virtual ? 0 : n.headSpan.end));
  }

  @override
  void openNote() => openNoteFrom(NoteFrom.map);

  /// ⌥Enter: 선택 노드 메모. 연 곳(맵·아웃라인)으로 돌아간다
  void openNoteFrom(NoteFrom from) {
    final s = this.s;
    if (s == null || edit.editing || busy()) return;
    // 적용하지 않은 메모가 열려 있으면 덮어쓰지 않고 그 드로어로(초안 보존)
    if (note.open) {
      note.focus();
      final t = s.nodeOf(note.targetId);
      return toast('열린 메모${t != null ? '(「${plainTitle(t).replaceAll('\n', ' ')}」)' : ''}를 먼저 적용하세요 — Esc·⌥Enter·적용 버튼');
    }
    note.show(s.selection, from);
  }

  void _noteClosed(NoteFrom from, bool refocus) {
    if (!refocus) return;
    if (!outlineOpen) return focusMap();
    // 맵에서 열었어도 휴대폰에서는 맵이 드러난 전체 화면 아웃라인 밑에 가려져 있다 → 그 아웃라인으로
    if (from != NoteFrom.outline) return phone ? toOutline() : focusMap();
    // 아웃라인 커서는 적용 트랜잭션으로 이미 옮겨졌다. 그 자리가 다른 노드면(메모 묶음이 지워짐) 연 노드 제목 줄 끝으로
    final s = this.s!;
    final t = s.nodeOf(note.targetId);
    var head = outline.head;
    if (t != null && s.idOf(nodeAtPos(s.tree, head)) != note.targetId) head = t.virtual ? 0 : t.headSpan.end;
    outline.focus(head);
  }

  // 아웃라인 타이핑 뒤 맵 렌더·커서 동기는 마지막 입력 150ms 뒤 한 번. 맵이 선택을 쓰기 전에는 flushOutline으로 바로
  void _debounced() {
    _outlinePending = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), flushOutline);
  }

  void flushOutline() {
    if (!_outlinePending) return;
    _outlinePending = false;
    _debounce?.cancel();
    _cursorToMap(true);
  }

  /// 아웃라인 커서 줄의 노드를 맵에서 선택(숨은 노드면 조상만 펼침). 포커스는 아웃라인에 남는다
  void _cursorToMap([bool reproject = false]) {
    final s = this.s;
    if (s == null) return;
    final id = s.idOf(nodeAtPos(s.tree, outline.head))!;
    if (!reproject && id == s.selection && s.range == null) return; // 같은 노드 안 이동: 강조·맵 갱신 생략
    final folded = s.folded.length;
    if (id != s.selection || s.range != null) s.select(id);
    sync(true, reproject || folded != s.folded.length);
  }

  // ---------- 파일 ----------
  @override
  void status(SaveStatus st, String? warn, String fileName, BackupState? bs) {
    // 미저장일 때 저장 상태 옆 작은 백업 표시. 복구는 「백업됨」까지 보장(그 뒤 입력은 백업이 끝나야 복구된다)
    if (bs == BackupState.failed && _backupShown != BackupState.failed) live = ui.backupFailedLive;
    _backupShown = bs;
    saveStatus = st;
    this.warn = warn;
    this.fileName = fileName;
    backupState = bs;
    _notify();
  }

  /// 창 제목
  String get windowTitle => '${saveStatus == SaveStatus.saved ? '' : '● '}$fileName — woohey mindmap';

  /// 백업에 넣을 미확정 입력 전부: 메모 초안과 제목 입력란은 동시에 열릴 수 있다. 위치는 노드 시작 + 그 노드 제목(확인용).
  /// 메모 대상 노드가 지워졌으면 전체 글을 orphan으로. 빈 제목 판정은 제목 규칙과 같게(공백·탭·줄바꿈만 빈칸)
  @override
  List<Editing> drafts() {
    final s = this.s;
    if (s == null) return [];
    final out = <Editing>[for (final t in orphans) {'kind': 'orphan', 'text': t}];
    if (note.open && note.changed) {
      final n = s.nodeOf(note.targetId);
      out.add(n != null ? {'kind': 'note', 'pos': n.start, 'check': n.title, 'text': note.draft} : {'kind': 'orphan', 'text': note.draft});
    }
    final ed = edit;
    if (!ed.editing || _blankDraft.hasMatch(ed.draft)) return out;
    final p = ed.pending;
    if (ed.mode == EditMode.pending && p != null) {
      final a = s.nodeOf(p.anchorId);
      // 범위로 연 부모 입력은 범위 양 끝도(복구 때 같은 대상으로). 끝을 잃었으면 전체 글로 보존
      final r = p.range;
      final ra = r == null ? null : s.nodeOf(r.anchor);
      final rf = r == null ? null : s.nodeOf(r.focus);
      if (a == null || (r != null && (ra == null || rf == null))) {
        out.add({'kind': 'orphan', 'text': ed.draft});
      } else {
        out.add({
          'kind': 'pending', 'pos': a.start, 'check': a.title, 'text': ed.draft, 'how': p.how.name, //
          if (ra != null && rf != null) 'range': {'anchor': {'pos': ra.start, 'check': ra.title}, 'focus': {'pos': rf.start, 'check': rf.title}},
        });
      }
      return out;
    }
    final n = s.nodeOf(ed.target);
    if (n == null) {
      out.add({'kind': 'orphan', 'text': ed.draft});
    } else if (ed.draft != n.title) {
      out.add({'kind': 'title', 'pos': n.start, 'check': n.title, 'text': ed.draft});
    }
    return out;
  }

  /// 복구한 미확정 입력을 같은 자리(원문 위치 + 제목 확인)에 다시 연다. 자리를 못 찾은 글은 보존 목록으로(버릴 때까지 백업)
  @override
  void restoreDrafts(List<Editing> list) {
    final s = this.s!;
    String? find(Object? pos, Object? check) {
      String? hit;
      void walk(MNode n) {
        // 가상 루트는 편집 대상이 아니다(파일명 = 첫 노드 제목이면 위치·제목이 겹친다)
        if (hit == null && !n.virtual && n.start == pos && n.title == check) hit = s.idOf(n);
        n.children.forEach(walk);
      }

      walk(s.tree);
      return hit;
    }

    var titleDone = false;
    for (final e in list) {
      final kind = e['kind'];
      final text = (e['text'] as String?) ?? '';
      final hit = kind == 'orphan' ? null : find(e['pos'], e['check']);
      // 제목 입력란은 하나: 두 번째 제목 초안은 보존 목록으로
      // 범위로 연 부모 입력: 양 끝을 찾아 같은 부모의 연속 범위인지 확인(아니면 대상이 달라지므로 보존 목록으로)
      final range = kind == 'pending' && e['range'] is Map ? e['range'] as Map : null;
      final ra = range == null ? null : find((range['anchor'] as Map?)?['pos'], (range['anchor'] as Map?)?['check']);
      final rf = range == null ? null : find((range['focus'] as Map?)?['pos'], (range['focus'] as Map?)?['check']);
      final rsel = ra != null && rf != null ? RangeSel(anchor: ra, focus: rf) : null;
      final nodes = rsel == null ? null : s.rangeNodes(rsel);
      final rangeOk = range == null || (nodes != null && s.idOf(nodes[0]) == hit);
      final how = kind == 'pending' ? PendingHow.values.where((h) => h.name == e['how']).firstOrNull : null;
      if (hit == null || !rangeOk || (kind != 'note' && titleDone) || (kind == 'note' && note.open) || (kind == 'pending' && how == null)) {
        orphans.add(text);
        continue;
      }
      s.select(hit);
      if (rsel != null) s.setRange(rsel);
      sync(true, true);
      if (kind == 'note') {
        note.show(hit, NoteFrom.map);
        note.setDraft(text);
      } else {
        if (how != null) {
          edit.beginPending(how);
        } else {
          edit.beginAppend();
        }
        // 입력란이 열리지 않았으면(거부 등) 초안을 잃지 않게 보존 목록으로
        if (!edit.editing) {
          orphans.add(text);
          continue;
        }
        edit.setDraft(text);
        titleDone = true;
      }
    }
    if (orphans.isNotEmpty) showOrphans();
    flow.backup();
  }

  /// 보존 중인 초안(붙일 노드를 잃은 입력): 전체 글을 복사할 수 있게 보여 주고, 버리기 전까지 백업에 남긴다
  Future<void> showOrphans() async {
    _notify(); // 「보존한 입력 N」 버튼
    if (orphans.isEmpty) return;
    final c = await _modal<String>(AskDialog(
      title: '붙일 곳을 찾지 못한 입력이 있습니다',
      body: ui.orphansBody,
      buttons: const [Btn('버리기…', 'discard', kind: BtnKind.danger), Btn('보존해 두기', 'keep', kind: BtnKind.primary, start: true)],
      detail: orphans.join('\n\n---\n\n'),
    ));
    if (c != 'discard') return;
    final ok = await _modal<String>(const AskDialog(
      title: '보존한 입력을 버릴까요?',
      body: '버리면 되돌릴 수 없습니다.',
      buttons: [Btn('취소', 'cancel', start: true), Btn('버리기', 'ok', kind: BtnKind.danger)],
    ));
    if (ok != 'ok') return;
    orphans = [];
    _notify();
    flow.backup();
  }

  @override
  bool commitTitle() => !edit.editing || edit.finish(FinishHow.enter);
  @override
  bool applyNote() => !note.open || note.apply(false);
  @override
  bool hasDraft() => edit.editing || note.open || orphans.isNotEmpty;
  @override
  void announce(String msg) {
    liveAssert = msg;
    _notify();
  }

  @override
  void beginRootTitle() => edit.beginReplace();
  @override
  void welcomeChanged() {
    if (screen == Screen.welcome) renderWelcome();
  }

  // ---------- 대화상자 ----------
  /// 모달을 열고, 닫으면 열기 직전 포커스로(그 요소가 사라졌거나 포커스를 받을 수 없으면 fallback).
  /// handoff(결과)가 참이면 포커스를 되돌리지 않는다 — 이 모달 위에 다음 모달이 이미 열렸다
  Future<T?> _modal<T>(Widget dialog, {VoidCallback? fallback, FocusNode? returnTo, bool Function(T? result)? handoff}) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return null;
    final before = returnTo ?? FocusManager.instance.primaryFocus;
    _modals++;
    chrome();
    T? result;
    try {
      return result = await showDialog<T>(
        context: ctx,
        barrierDismissible: false,
        barrierColor: const Color(0x610f1114),
        builder: (_) => dialog,
      );
    } finally {
      _modals--;
      final ok = before != null && before.context?.mounted == true && before.canRequestFocus;
      if (handoff?.call(result) ?? false) {
        // 위에 이미 다음 모달이 열려 포커스를 가졌다
      } else if (ok) {
        before.requestFocus();
      } else {
        (fallback ?? focusMap)();
      }
      chrome();
    }
  }

  @override
  Future<String?> ask(String title, String body, List<Btn> buttons) => _modal<String>(AskDialog(title: title, body: body, buttons: buttons));

  @override
  Future<String?> askText(String title, String body, String value, String okLabel) =>
      _modal<String>(AskTextDialog(title: title, body: body, value: value, okLabel: okLabel));

  @override
  bool modalOpen() => _modals > 0 || menuOpen || touchMenuOpen;

  @override
  void touchMenu() {
    touchMenuOpen = true;
    _notify();
  }

  /// 길게 누르기 메뉴를 닫고 고른 동작(없으면 닫기만)
  void closeTouchMenu([TouchAct? act]) {
    touchMenuOpen = false;
    touchLinks = null;
    _notify();
    if (act != null) router.touch(act);
  }

  /// 휴대폰 상단 바 「⋯」: 다른 대화상자처럼 모달(키·편집 차단, Esc·바깥 탭 = 닫기). 편집 중이면 도움말처럼
  /// 초안·캐럿을 둔 채 일시 정지했다가 닫으면 이어서, 그다음 고른 동작. 한글 조합 중에는 열지 않는다
  Future<void> moreMenu() async {
    if (edit.composing || outline.composing || note.composing || modalOpen()) return;
    final before = FocusManager.instance.primaryFocus;
    edit.pause();
    var handed = false;
    // 도움말: ⋯ 목록을 닫지 않은 채 그 위에 열고, 다 그려진 뒤 아래의 목록을 걷는다. 목록을 먼저 닫으면 새 대화상자가
    // 그려지기 전 한 프레임 동안 프레임워크가 뒤 화면(제목 입력 등)에 포커스를 돌려 키·조합이 새어 든다.
    // 닫으면 ⋯를 열기 전 포커스로, 편집 일시 정지는 도움말이 이어받는다(정지 횟수를 센다)
    void onHelp(Route<Object?> sheet) {
      handed = true;
      help(returnTo: before);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (sheet.isActive) sheet.navigator?.removeRoute(sheet);
      });
    }

    final pick = await _modal<String>(MoreSheet(layoutName: layoutName, onHelp: onHelp), fallback: focusMap, handoff: (_) => handed);
    // 레이아웃·맞춤은 곧바로(프레임을 기다리면 그 사이 키가 뒤 화면에 닿는다)
    edit.resume(focusLeft: topFocus.hasFocus);
    switch (pick) {
      case 'layout':
        toggleLayout();
      case 'fit':
        view.fit();
    }
  }

  @override
  void linkChooser(List<(String, String)> links) {
    touchLinks = links;
    touchMenuOpen = true;
    _notify();
  }

  /// 링크 고르기 목록에서 하나: 닫고 연다(⌘클릭과 같은 safeHref 규칙)
  void openTouchLink(String href) {
    closeTouchMenu();
    router.openHref(href);
  }

  // ---------- 파일 메뉴 ----------
  List<Recent> get menuRecentItems => _menuRecentItems;

  Future<void> openMenu() async {
    // 잠금 없는 인스턴스는 저장소도 열지 않는다
    List<Recent> recents = const [];
    if (flow.active) {
      try {
        recents = await files.store.recent();
      } catch (_) {}
    }
    _menuRecentItems = recents;
    menuOpen = true;
    _notify();
  }

  void closeMenu(bool refocus) {
    if (!menuOpen) return;
    menuOpen = false;
    _notify();
    if (refocus) fileButton.requestFocus();
  }

  // ---------- 맵 ----------
  bool canArm() {
    final s = this.s;
    if (s == null) return false;
    return !s.selectedNode.virtual || (s.untitled && s.text.trim().isEmpty);
  }

  /// 맵에 키보드 포커스: 제목을 쓸 수 있는 노드면 armed 입력란, 아니면 맵 컨테이너
  @override
  void focusMap() {
    if (s == null) return;
    if (edit.editing) return edit.focus();
    if (canArm()) {
      edit.arm(true);
    } else {
      router.mapFocus.requestFocus();
    }
  }

  @override
  void toggleLayout() {
    if (s == null) return;
    view.toggleLayout(edit.pending);
    layoutName = view.side ? '양쪽 방사형' : '오른쪽 트리';
    sync(true);
    _notify();
  }

  @override
  void toast(String m) {
    toastMsg = m;
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(seconds: 4), () {
      toastMsg = null;
      _notify();
    });
    _notify();
  }

  /// 마지막 버튼은 데스크톱·태블릿 「?」, 휴대폰 「⋯」(같은 FocusNode)
  @override
  void toTopBar(TopBarEdge which) => (which == TopBarEdge.first ? fileButton : helpButton).requestFocus();

  @override
  void mark(String label) {} // 성능 기록은 하지 않는다(개발 측정용 훅)

  @override
  bool inPanel() => outline.hasFocus || note.hasFocus;
  @override
  void flush() => flushOutline();
  @override
  void save() => flow.save();
  @override
  void saveAs() => flow.saveAs();
  @override
  void openFile() => flow.open();
  @override
  void openLink(String url) => platform.openUrl(url);

  /// 선택 표시. 포커스가 맵 밖이거나 pending이면 링 없는 연동 표시
  void _showSelection(bool scroll) {
    final pending = edit.mode == EditMode.pending;
    view.showSelection(scroll && !pending, linked: pending || !router.mapFocus.hasFocus);
  }

  /// 표시 갱신: (reproject면 투영) → 선택 표시 → 아웃라인 강조 → 입력 대상 → 힌트·읽기 문구
  @override
  void sync(bool scroll, [bool reproject = false]) {
    final s = this.s;
    if (s == null || !_viewReady) return;
    if (reproject) view.render(edit.pending);
    _showSelection(scroll);
    // 맵 선택 → 아웃라인 제목 줄 강조·메모 줄 표시. 아웃라인에 포커스가 없을 때만 그 줄로 스크롤
    if (outlineOpen) outline.mark(s.selectedNode, !outline.hasFocus);
    if (edit.mode == EditMode.pending && scroll) view.scrollIntoView(pendingId);
    // 포커스가 맵 안에 있으면 선택 노드에 맞춰 입력 대상을 고른다(다른 곳에 있으면 건드리지 않음)
    final a = FocusManager.instance.primaryFocus;
    if (!edit.editing && (a == edit.focusNode || a == router.mapFocus)) {
      if (canArm() && a != edit.focusNode) {
        edit.arm(true);
      } else if (!canArm() && a == edit.focusNode) {
        router.mapFocus.requestFocus();
      }
    }
    chrome();
  }

  /// 힌트 바·입력란 이름·화면 읽기 문구
  void chrome() {
    final s = this.s;
    if (s == null || !_viewReady) return _notify();
    final ed = edit;
    // 이름·위치는 실제 입력 대상(편집 중이면 편집 노드)에서 구한다
    final n = s.nodeOf(ed.mode == EditMode.pending ? s.selection : ed.target) ?? s.selectedNode;
    final HintKey? panel = note.hasFocus
        ? ((note.from == NoteFrom.outline || phone) && outlineOpen ? HintKey.memo2 : HintKey.memo) // 휴대폰: 닫으면 드러난 아웃라인으로
        : outline.hasFocus
            ? (phone ? HintKey.outlinePhone : HintKey.outline2)
            : menuFocus.hasFocus
                ? HintKey.menu
                : null;
    final range = (s.rangeNodes()?.length ?? 0) > 1;
    final HintKey key = panel ??
        (ed.composing
            ? HintKey.ime
            : ed.mode == EditMode.pending
                ? HintKey.pending
                : ed.editing
                    ? (n.parent != null ? HintKey.edit : HintKey.rootfirst)
                    : range
                        ? HintKey.range
                        : n.parent == null
                            ? (canArm() ? HintKey.root : HintKey.vroot)
                            : outlineOpen
                                ? HintKey.outline
                                : (view.has(s.selection) && view.isLeft(s.selection) ? HintKey.selectLeft : HintKey.select));
    final noteNode = panel == HintKey.memo ? s.nodeOf(note.targetId) : null;
    // 아웃라인이 열려 있으면 맵 상태 힌트에 F6·⌘\ (루트·범위 선택이어도)
    final extra = outlineOpen && panel == null && !ed.editing && key != HintKey.outline ? const [('F6', '아웃라인으로'), ('⌘\\', '아웃라인 닫기')] : const <HintItem>[];
    hint = HintState(
      key,
      parentTitle: ed.mode == EditMode.pending ? plainTitle(n) : (noteNode != null ? plainTitle(noteNode).replaceAll('\n', ' ') : null),
      extra: extra,
      noHelp: outline.composing || note.composing,
    );
    final level = _depth(n) + 1;
    final title = plainTitle(n).replaceAll('\n', ' ');
    final how = ed.pending?.how;
    final what = ed.mode == EditMode.pending
        ? how == PendingHow.parent
            ? '새 부모 제목 입력, 자식 $title'
            : '새 ${how == PendingHow.child ? '자식' : '형제'} 제목 입력, ${how == PendingHow.child ? '부모' : '기준'} $title'
        : ed.editing
            ? '$title, 제목 편집 중'
            : '$title, $level단계, 선택됨${n.notes.isNotEmpty ? ', 메모 있음' : ''}${s.folded.contains(s.selection) ? ', 접힘' : ''}';
    inputLabel = what;
    if (!ed.editing && what != _announced) live = _announced = what;
    _notify();
  }
}

// EditHost·OutlineHost·NoteHost는 session()이 null이 아니다(편집 화면에서만 쓰인다)
class _EditHost implements EditHost {
  final AppController a;
  _EditHost(this.a);
  @override
  Session session() => a.s!;
  @override
  void render(bool scroll, [bool reproject = true]) => a.sync(scroll, reproject);
  @override
  void toast(String msg) => a.toast(msg);
  @override
  void stateChanged() {
    a.chrome();
    // 입력을 확정·취소하면 백업의 미확정 입력도 갱신(취소한 초안이 복구 때 다시 나오지 않게)
    if (a._wasEditing && !a.edit.editing) a.flow.backup();
    a._wasEditing = a.edit.editing;
  }

  @override
  bool canArm() => a.canArm();
}

class _OutlineHost implements OutlineHost {
  final AppController a;
  _OutlineHost(this.a);
  @override
  Session session() => a.s!;
  @override
  void cursor(bool docChanged) => docChanged ? a._debounced() : a._cursorToMap();
  // 맵으로 넘기기 직전에 최신 원문·커서로 선택을 맞춘다(150ms 지연 반영 전이어도).
  // 휴대폰 전체 화면: 맵이 가려져 있어 「닫고 맵으로」와 같다(⌘\ — 커서 노드 선택). F6도 이 경로
  @override
  void escape() {
    if (a.phone) return a.toggleOutline();
    a.flushOutline();
    a.focusMap();
  }

  @override
  void f6() => escape();
  @override
  void blur() => a.flushOutline();
  @override
  MNode current() => a.s!.selectedNode;
  @override
  void openNote() {
    a.flushOutline();
    a._cursorToMap();
    a.openNoteFrom(NoteFrom.outline);
  }
}

class _NoteHost implements NoteHost {
  final AppController a;
  _NoteHost(this.a);
  @override
  Session session() => a.s!;
  @override
  void toast(String msg) => a.toast(msg);
  @override
  void stateChanged() {
    a._layoutSide();
    a.flow.backup(); // 메모를 열고 닫을 때(적용·취소) 백업의 초안도 갱신
  }

  @override
  void edited() => a.flow.backup(); // 미확정 메모도 즉시 백업
  @override
  void closed(NoteFrom from, bool refocus) => a._noteClosed(from, refocus);
}
