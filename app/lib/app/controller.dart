// 앱 조정자: 부팅(미지원 안내·단일 실행·첫 화면) → 맵·아웃라인·메모 편집 화면.
// 맵(MapController)·제목 입력(EditSession)·라우터·아웃라인·메모·파일 흐름을 잇는다.
//  - 입력란·+ 버튼 위치(place·position·reserve·settle)는 EditField·AddHandles가 맵 변환을 직접 구독한다
//  - EditHost·OutlineHost·NoteHost는 session()이 null이 아니어야 해서 작은 어댑터(_EditHost 등)로 넘긴다(Router·Flow는 null 허용)
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart' show GestureBinding, PointerEvent, PointerHoverEvent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show HardwareKeyboard, KeyEvent, LogicalKeyboardKey;
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' hide Clip, Path, Range, titleLines;

import '../file/flow.dart';
import '../file/instance.dart';
import '../file/platform.dart';
import '../file/store.dart' show Editing, Recent;
import '../input/router.dart';
import '../file/access.dart';
import 'package:mindmap_core/model.dart' show TNode, resourceName;

import '../cloud/cloud_account.dart';
import '../cloud/cloud_api.dart';
import '../cloud/push.dart';
import '../cloud/serial.dart';
import '../file/cloud_access.dart';
import '../doc/wh_session.dart';
import '../cloud/live.dart';
import '../cloud/live_socket.dart';
import '../file/assets.dart';
import '../map/deco.dart';
import '../map/map_images.dart';
import '../map/edit_session.dart';
import '../map/layout.dart' show Connector, MapStructure;
import '../map/map_style.dart' show levelOf;
import '../map/map_view.dart';
import '../map/title_render.dart';
import '../note/note_panel.dart';
import '../outline/outline_tree.dart';
import '../outline/outline_view.dart';
import '../ui/help_table.dart' show keyLabel;
import 'context_menu.dart';
import 'deco_panel.dart' show DecoTarget;
import 'designs.dart';
import 'dialogs.dart';
import '../map/schedule.dart' show isoDay;
import 'touch_bar.dart' show MoreSheet;
import 'hints.dart';
import 'host_platform.dart';
import '../input/keymap.dart';
import 'welcome.dart';

/// 토픽 도구 막대의 상태
enum BarMode { hidden, topic, range, multi, linking, relation, text }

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

/// 맵 옆 자리: 아웃라인·메모(한 자리), 꾸밈, 일정
enum SidePanel { side, deco, gantt }

class AppController extends ChangeNotifier implements RouterHost, FlowHost {
  AppController({required this.files, HostPlatform? platform, bool? apple, MapClipboard? clipboard, bool? browserPaste, bool? touch})
      : platform = platform ?? createHostPlatform(),
        touch = touch ?? (!kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android)),
        ui = UiWording(files.access.wording.web) {
    edit = EditSession(_EditHost(this));
    router = InputRouter(this, apple: apple, clipboard: clipboard, browserPaste: browserPaste);
    outlineText = OutlineView(_OutlineHost(this));
    outlineTree = OutlineTree(_OutlineHost(this), toast: toast, onInput: () => flow.backup());
    note = NotePanel(_NoteHost(this));
    flow = FileFlow(this, files.access, files.store);
    if (files.cloud != null) flow.cloudSignIn = signInCloud;
    flow.liveSaves = (d) => identical(d, _liveOf) && cloudLive != null;
    flow.liveFlush = () async => cloudLive?.flush();
    flow.liveResumes = (fh) async {
      final cl = cloud;
      if (!liveEnabled || cl == null || !cl.signedIn || fh is! CloudFile || fh.id == null || fh.owner != cl.userId) return false;
      try {
        final r = await BackupLiveStore(files.store, fh.id!).read();
        return ((r?['outbox'] as List?)?.isNotEmpty ?? false) || ((r?['pending'] as List?)?.isNotEmpty ?? false);
      } catch (_) {
        return false; // 기록을 못 읽으면 1단계 물음 그대로
      }
    };
    view.images = MapImages(
      onChange: () {
        if (s != null) view.render(edit.pending);
        _notify();
      },
      scope: () => _imageScope(),
      loader: _loadImage,
    );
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
    view.semMenu = (id) {
      final at = view.menuAnchor(id);
      if (at != null) contextMenu(MapPointer(nodeId: id, buttons: 0, position: view.screenRectOf(id)!.center), at);
    };
    view.semTap = (id) {
      final s = this.s;
      if (s == null || s.nodeOf(id) == null || busy() || modalOpen() || edit.editing) return;
      if (!decoRelease()) return; // 꾸밈 패널 초안은 지금 노드에 먼저(검증 실패면 선택 유지)
      clearMulti();
      _leaveMapSel(); // 같은 토픽을 골라도 맵 선택 끝
      s.select(id);
      sync(true);
      focusMap();
    };
    outlineText.addListener(chrome);
    outlineTree.addListener(chrome);
    note.addListener(chrome);
    HardwareKeyboard.instance.addHandler(_onHwKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  // ---------- 자동 저장: 마지막 행동(키·누름·스크롤·편집 반영)에서 autoSaveDelay 동안 조용하면 파일에 저장 ----------
  /// null이면 끔(테스트 기본 — test/flutter_test_config.dart)
  static Duration? autoSaveDelay = const Duration(seconds: 3);
  Timer? _autoTimer;

  void _poke() {
    final d = autoSaveDelay;
    if (d == null || _disposed) return;
    _autoTimer?.cancel();
    _autoTimer = Timer(d, _autoTick);
  }

  bool _onHwKey(KeyEvent _) {
    _poke();
    return false; // 키는 그대로 흘려보낸다
  }

  void _onPointer(PointerEvent e) {
    if (e is! PointerHoverEvent) _poke(); // 마우스를 움직이기만 하는 것은 행동이 아니다
  }

  void _autoTick() {
    _autoTimer = null;
    final s = this.s;
    if (s == null || !s.dirty) return;
    // 입력 중(제목·아웃라인·메모 초안·조합)·대화상자·잇기·파일 작업 중이면 미뤘다가 끝난 뒤 저장
    if (locked || modalOpen() || busy() || flow.working || flow.saving || edit.editing || edit.composing || _outlinePending || outlineTree.editing != null || (note.open && note.changed) || relFrom != null || summaryEdit != null) {
      return _poke();
    }
    flow.autoSave().then((ok) {
      if (ok && identical(this.s, s) && s.dirty) _poke(); // 저장하는 동안 생긴 편집
    });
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

  /// 편집 화면 폭(그릴 때 정한다): 옆 패널을 몇 개까지 나란히 둘지
  double width = double.infinity;
  final UiWording ui;
  final navigatorKey = GlobalKey<NavigatorState>();

  /// 상단 바 전체(포커스가 그 안인가)·첫(파일)·마지막(도움말) 버튼, 파일 메뉴
  final topFocus = FocusNode(debugLabel: 'top', canRequestFocus: false, skipTraversal: true);
  final fileButton = FocusNode(debugLabel: 'btn-file');
  final helpButton = FocusNode(debugLabel: 'btn-help');
  final menuFocus = FocusNode(debugLabel: 'file-menu', canRequestFocus: false, skipTraversal: true);

  DocSession? s;
  @override
  final view = MapController();
  @override
  late final EditSession edit;
  late final InputRouter router;
  late final OutlineView outlineText;
  late final OutlineTree outlineTree;

  /// 지금 문서의 아웃라인: .whmind = 트리 목록, .md = 원문 편집기
  OutlineSurface get outline => s is WhSession ? outlineTree : outlineText;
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
  String get layoutName => view.structure.label;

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

  // 단축키를 바꾸면 저장하고 메뉴·툴팁·힌트의 키 표기를 다시 그린다
  void _keysChanged() {
    platform.saveKeys(keymap.encode());
    chrome();
  }

  // ---------- 부팅 ----------
  Future<void> start() async {
    hintPref = await platform.loadHint();
    keymap.load(await platform.loadKeys());
    keymap.addListener(_keysChanged);
    platform.onBeforeUnload(() => unsaved && !_leaving); // 다른 탭에 넘기고 떠날 때는 묻지 않는다(백업이 넘어감)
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
    handOverNote = null;
    files.store.allowWrites();
    flow.active = true;
    files.instance.serveHandOver(_prepareHandOver, _resumeHandOver);
    files.instance.onLost(_leave);
    _screen(Screen.welcome);
    renderWelcome(focusNew: true);
    _loadDesigns(); // 잠금을 얻은 뒤에 읽는다(기다리는 동안 앞 탭이 바꿨을 수 있다)
    _loadCloud(); // 다른 탭에서 넘겨받았으면 그 사이 로그인·로그아웃이 바뀌었을 수 있다
    files.access.listenIncoming(incoming, onError: toast); // 잠금을 얻은 뒤에만 받는다(두 번째 창은 첫 창이 닫힐 때까지 기다렸다 연다)
  }

  // ---------- 다른 탭에서 넘겨받기·넘기기 ----------
  /// 기다리는 화면의 상태 문구(넘겨받는 중·거절 이유·답 없음)
  String? handOverNote;
  bool _asking = false;
  bool _leaving = false;

  /// 「이 탭에서 쓰기」: 넘겨받으면 waitApp이 끝나 첫 화면으로 이어진다
  Future<void> takeOver() async {
    if (_asking || screen != Screen.busy) return;
    _asking = true;
    handOverNote = handOverAsking;
    _notify();
    final r = await files.instance.askHandOver();
    _asking = false;
    if (_disposed || screen != Screen.busy) return;
    handOverNote = switch (r.answer) {
      HandOver.ok => null,
      HandOver.no => handOverRefused(r.why),
      HandOver.timeout => handOverNoAnswer,
    };
    _notify();
  }

  bool get askingHandOver => _asking;

  /// 넘길 수 없으면 이유(백업에 안 들어가거나 끝나지 않은 작업)
  String? _handOverBlock() {
    if (modalOpen()) return '그 탭에 열린 창(대화상자·메뉴)이 있습니다.';
    if (flow.working || flow.saving) return '그 탭에서 파일 작업 중입니다.';
    if (files.cloud?.busy ?? false) return '그 탭에서 클라우드 작업 중입니다.';
    if (busy() || edit.composing) return '그 탭에서 글자를 입력하는 중입니다.';
    if (_decoDirty) return '그 탭에 적용하지 않은 꾸밈 입력이 있습니다.';
    final td = outlineTree.draft;
    if ((edit.editing && _blankDraft.hasMatch(edit.draft)) || (td != null && _blankDraft.hasMatch(td.text))) return '그 탭에 비어 있는 제목 입력이 있습니다.'; // 비운 입력은 백업에 안 들어간다
    if (backupState == BackupState.failed) return '그 탭의 백업이 실패한 상태입니다.';
    return null;
  }

  Future<String?> _prepareHandOver() async {
    final why = _handOverBlock();
    if (why != null) return why;
    lock(true);
    try {
      await cloudLive?.flush(); // 실시간 기록을 쓰고 연결을 닫는다 — 받는 탭이 같은 기록으로 이어 간다
      if (cloudLive != null) _stopLive();
      if (await flow.quiesce()) return null; // 잠금을 잃으면 _leave, 아니면 _resumeHandOver
    } catch (_) {
      flow.resume();
    }
    lock(false);
    return '그 탭의 저장·백업이 끝나지 않았습니다.';
  }

  void _resumeHandOver() {
    flow.resume();
    lock(false);
    final cur = s;
    if (cloudLive == null && cur != null && screen == Screen.editor) _startLive(cur);
  }

  /// 다른 탭이 잠금을 가져감: 경고 없이 새로 고침(새로 고친 탭은 기다리는 화면)
  void _leave() {
    _leaving = true;
    platform.reload();
  }

  // ---------- OS에서 연 파일 ----------
  final _inbox = <Future<void> Function()>[]; // OS 열기·알림 탭 요청 차례(이벤트마다 첫 파일 하나)
  Timer? _inboxTimer;
  bool _inboxOpening = false;

  /// 한 이벤트에 여러 개면 첫 파일만(안내). 이벤트는 차례대로 하나씩 연다
  void incoming(List<FileHandle> fs) {
    if (fs.isEmpty || _disposed) return;
    if (fs.length > 1) toast('파일 ${fs.length}개 중 첫 파일 「${fs.first.name}」만 엽니다. 나머지는 하나씩 여세요.');
    final fh = fs.first;
    _inbox.add(() => flow.openFromOS(fh));
    _drainInbox();
  }

  /// 대화상자·한글 조합·파일 작업(피커·다른 이름 저장 포함) 중이면 기다렸다가(짧은 간격으로 다시 확인) 연다. 하나가 끝나야 다음.
  /// shortcut: 상태 변화 대신 300ms 간격 확인, 대기가 체감되면 모달 닫힘·조합 끝 알림에 걸어 바로 연다
  void _drainInbox() {
    if (_inbox.isEmpty || _disposed || _inboxOpening) return;
    if (!flow.active || flow.working || busy() || modalOpen() || edit.composing || _helpOpen) {
      _inboxTimer ??= Timer(const Duration(milliseconds: 300), () {
        _inboxTimer = null;
        _drainInbox();
      });
      return;
    }
    final open = _inbox.removeAt(0);
    _inboxOpening = true;
    open().whenComplete(() {
      _inboxOpening = false;
      _drainInbox();
    });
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
    return s != null && (s.dirty || (s.untitled && s.text.isNotEmpty) || edit.editing || outlineTree.editing != null || note.open || orphans.isNotEmpty || _decoDirty);
  }

  // 데스크톱 창 닫기·앱 종료: 미저장이면 「저장하지 않은 변경이 있습니다」(열기·새 맵과 같은 확인)
  Future<AppExitResponse> _onExitRequested() async {
    if (!unsaved) return AppExitResponse.exit;
    if (modalOpen() || locked) return AppExitResponse.cancel;
    return await flow.confirmLeave() ? AppExitResponse.exit : AppExitResponse.cancel;
  }

  @override
  void dispose() {
    _stopLive(); // 소켓·재시도 타이머를 남기지 않는다(모아 둔 기록은 CloudLive.dispose가 쓴다)
    _disposed = true;
    keymap.removeListener(_keysChanged);
    view.images?.dispose();
    _exit?.dispose();
    _cloudLife?.dispose();
    _toastTimer?.cancel();
    _keyTipTimer?.cancel();
    _inboxTimer?.cancel();
    _autoTimer?.cancel();
    decoFocus.dispose();
    HardwareKeyboard.instance.removeHandler(_onHwKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _debounce?.cancel();
    _unsub?.call();
    FocusManager.instance.removeListener(_focusChanged);
    router.dispose();
    outlineText.dispose();
    outlineTree.dispose();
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
  Future<void> load(DocSession next) async {
    _stopLive();
    _unsub?.call();
    if (edit.editing) edit.cancel(false);
    if (note.open) note.discard();
    orphans = [];
    router.rangeMode = false;
    touchMenuOpen = false;
    touchLinks = null;
    s = next;
    _rel = null; // 관계선 잇기는 그 문서에서만
    summaryEdit = null;
    screen = Screen.editor;
    outline.attach(next);
    var editRev = next is WhSession ? next.editRev : 0;
    _unsub = next.subscribe((c) {
      final remoteFold = next is WhSession && next.editRev == editRev; // 다른 기기가 접기만 했다
      if (next is WhSession) editRev = next.editRev;
      outline.sync(c.tr); // 맵 명령·실행 취소를 아웃라인 뷰에(아웃라인 자신의 트랜잭션은 건너뜀)
      // 아웃라인 타이핑은 다시 파싱이 드니 맵 렌더만 미룬다(150ms). 명령·실행 취소는 바로
      if (c.reason == Reason.outline) {
        _debounced();
      } else {
        sync(!remoteFold || edit.editing, true); // 보던 자리를 뺏지 않는다(입력 중이면 입력란을 따라간다)
      }
      flow.backup(); // 트랜잭션마다 즉시 백업 큐
      flow.refresh();
    });
    _multi = {}; // 상자 선택은 그 문서에서만
    _mapSel = false; // 맵 선택도
    _mapSelFrom = null;
    view.hideSelection(false);
    _multiBase = null;
    view.setMulti(const {});
    if (_viewReady) {
      view.reset(next);
    } else {
      view.init(next);
      _viewReady = true;
    }
    sync(true);
    focusMap();
    _startLive(next);
    _notify();
  }

  // ---------- 실시간(3단계) ----------
  /// 지금 클라우드 맵의 실시간 연결(LIVE 빌드·.whmind·이 계정 맵일 때만)
  CloudLive? cloudLive;
  DocSession? _liveOf;
  String? _liveSel;

  static const _peerColors = [Color(0xFF2F80ED), Color(0xFFEB5757), Color(0xFF27AE60), Color(0xFFF2994A), Color(0xFF9B51E0), Color(0xFF00A3A3)];

  /// 다른 기기 선택 → 맵 테두리(연결마다 색, 같은 종류 기기가 둘이면 「웹 2」)
  void _showPeers() {
    if (!_viewReady) return;
    final peers = cloudLive?.peers ?? const <LivePeer>[];
    final seen = <String, int>{};
    view.setPeers([
      for (final (i, p) in peers.indexed)
        for (final id in p.ids) (id, (seen[p.device] = (seen[p.device] ?? 0) + (id == p.ids.first ? 1 : 0)) > 1 ? '${p.device} ${seen[p.device]}' : p.device, _peerColors[i % _peerColors.length]),
    ]);
  }

  /// 다른 이름 저장·클라우드에 저장으로 파일이 바뀐 뒤: 새 파일 기준으로 실시간을 다시 정한다(로컬 파일이 되면 끄고, 내 클라우드 맵이 되면 켠다)
  void _relive() {
    final cur = s;
    if (cur != null && screen == Screen.editor) _startLive(cur);
  }

  void _stopLive() {
    if (_liveOf case final WhSession w) {
      w.t.selective = false;
      w.t.remoteKeep = null;
    }
    cloudLive?.removeListener(_showPeers);
    if (_viewReady) view.setPeers(const []);
    cloudLive?.removeListener(_notify);
    cloudLive?.dispose();
    cloudLive = null;
    _liveOf = null;
    _liveSel = null;
  }

  void _startLive(DocSession next) {
    _stopLive();
    final cl = cloud, fh = flow.handle;
    if (!liveEnabled || cl == null || !cl.signedIn || next is! WhSession || fh is! CloudFile || fh.id == null || fh.owner != cl.userId) return;
    final id = fh.id!;
    String bare(String name) => name.substring('resources/'.length);
    next.t.selective = true;
    final live = CloudLive(
      t: next.t,
      connect: () async {
        final Uri uri;
        try {
          uri = await cl.api.liveUri(id, liveDevice);
        } on AccessError catch (e) {
          // 다시 시도해도 소용없는 거절은 서버 bye처럼(끊긴 동안 로그인이 끝났거나 맵이 지워짐) — 상태 칩이 로그인 입구가 된다
          throw switch (e.name) {
            'NotAllowedError' => const LiveEnded('signed-out'),
            'NotFoundError' => const LiveEnded('deleted'),
            _ => e,
          };
        }
        return (identical(liveOpen, liveOpenDefault) ? WsLiveSocket.open : liveOpen)(uri);
      },
      store: BackupLiveStore(files.store, id),
      resource: (n) => next.resources[n],
      upload: (n, b) => cl.api.putRes(id, bare(n), b),
      fetch: (n) async {
        next.resources[n] = await cl.api.getRes(id, bare(n));
        if (identical(s, next)) sync(false, true);
      },
      notice: toast,
      onBye: _liveBye,
    );
    cloudLive = live;
    _liveOf = next;
    // 다른 기기가 접어도 입력 중이거나 여럿 고른 자리는 내 화면에 남긴다(아웃라인 미확정 제목은 포커스를 떠나도 남아 있다)
    next.t.remoteKeep = () {
      final p = edit.pending;
      if (p != null && p.how == PendingHow.child && next.t.peek(p.parentId)) p.unfolded = true;
      return [
        if (edit.editing) edit.target,
        ?p?.anchorId,
        ?outlineTree.draft?.id,
        if (multiActive) ...multiIds,
        for (final r in next.relations()) if (r.id == relEditing) ...[r.from, r.to],
        ...?summaryEdit?.tops,
      ];
    };
    live.addListener(_notify);
    live.addListener(_showPeers);
    var was = live.state;
    live.addListener(() {
      if (live.state == LiveState.synced && was != LiveState.synced) flow.backup(next); // 다 보냈으면 문서 백업을 지운다(보낼 편집이 있는 동안만 1단계 복구용으로 남김)
      was = live.state;
    });
    live.start().catchError((Object _) {
      if (!identical(cloudLive, live)) return;
      toast('이 기기에 실시간 기록을 읽지 못해 실시간 연결을 끕니다. 저장은 클라우드 파일 저장으로 합니다.');
      _stopLive();
      _notify();
    });
  }

  /// 서버가 연결을 끝냄. 맵이 지워졌을 때만 실시간을 끈다(보내지 못한 편집은 문서 백업 → 1단계 복구).
  /// 그 밖에는 실시간 맵 그대로 닫힌 상태 — 편집은 기록에 모으고, 상태 칩으로 다시 로그인·연결한다(HTTP 저장으로 내려가지 않는다)
  void _liveBye(String reason) {
    switch (reason) {
      case 'deleted':
        toast('다른 기기에서 이 맵을 지웠습니다. 화면의 내용은 그대로 남아 있습니다.');
        final fh = flow.handle;
        if (fh is CloudFile && fh.id != null) unawaited(BackupLiveStore(files.store, fh.id!).delete().catchError((_) {}));
        _stopLive();
      case 'signed-out':
        toast('로그인이 끝났습니다. 편집은 이 기기에 모아 두고, 상태 칩을 눌러 다시 로그인하면 보냅니다.');
        unawaited(cloud?.unauthorized());
      default:
        toast('실시간 연결이 끝났습니다. 편집은 이 기기에 모아 둡니다. 상태 칩을 눌러 다시 연결하세요.');
    }
    _notify();
  }

  /// 상태 칩: 끊겼으면 바로 다시 연결, 연결이 끝났으면(로그인 끝남 등) 로그인부터 한 뒤 기록에서 이어 간다
  Future<void> resumeLive() async {
    final live = cloudLive;
    if (live == null) return;
    if (live.state != LiveState.closed && (cloud?.signedIn ?? false)) return live.reconnect();
    if (!await signInCloud()) return;
    await live.flush();
    _relive();
  }

  @override
  DocSession? session() => s;

  // ---------- 아웃라인·메모 ----------
  /// 맵 명령을 받지 않는 때: 아웃라인·메모 한글 조합 중, 파일 전환 중(입력 잠금)
  @override
  bool busy() => locked || outline.composing || note.composing || _decoComposing;

  /// ⌘/·「?」: 편집 중이면 초안·캐럿을 그대로 둔 채 일시 정지하고 도움말, 닫으면 편집으로. 한글 조합 중에는 열지 않는다
  @override
  /// returnTo: 닫으면 돌아갈 포커스(⋯ 메뉴에서 열 때 — 그 메뉴를 열기 전 포커스)
  void help({FocusNode? returnTo}) {
    if (edit.composing || outline.composing || note.composing || _decoComposing || _helpOpen) return;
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
    if (!outlineOpen && !decoRelease()) return; // 휴대폰은 아웃라인이 꾸밈 시트를 걷는다 — 쓰던 글자를 먼저
    final open = !outlineOpen;
    // 닫으면 입력란이 숨는다 — 쓰던 제목은 먼저 확정(숨은 채 남으면 나중에 맵에서 고친 제목을 덮는다)
    if (!open && s is WhSession && !outlineTree.commitPending()) return;
    if (open && !_makeRoom(SidePanel.side)) return;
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

  /// 옆 패널 폭: 아웃라인·메모는 고정 폭(좁은 창은 40%까지), 일정은 날짜 칸이 보이게 넓게(창의 45%, 320–640)
  double panelWidth(SidePanel p) => switch (p) {
    SidePanel.side => (width * 0.4).clamp(0, 380),
    SidePanel.deco => math.min(300, width),
    SidePanel.gantt => (width * 0.45).clamp(math.min(320, width), 640),
  };

  bool panelOpen(SidePanel p) => switch (p) {
    SidePanel.side => outlineOpen || note.open,
    SidePanel.deco => decoOpen,
    SidePanel.gantt => ganttOpen,
  };

  /// [keep]와 함께 둘 수 없는 열린 패널(닫을 순서). 휴대폰은 하나씩, 그 밖에는 맵이 200px 넘게 남을 때까지
  List<SidePanel> crowded(SidePanel keep) {
    final others = [for (final p in const [SidePanel.gantt, SidePanel.deco, SidePanel.side]) if (p != keep && panelOpen(p)) p];
    if (phone) return [for (final p in others) if (p == SidePanel.gantt || keep == SidePanel.gantt) p]; // 꾸밈 시트와 아웃라인은 원래 서로 비킨다
    var left = width - panelWidth(keep) - others.fold<double>(0, (a, p) => a + panelWidth(p));
    return [for (final p in others) if (left < 200) () { left += panelWidth(p); return p; }()];
  }

  /// [keep]을 열 자리를 만든다. 쓰던 글을 반영할 수 없는 패널이 있으면 false(열지 않는다 — 입력 보존)
  bool _makeRoom(SidePanel keep) {
    for (final p in crowded(keep)) {
      if (!_closePanel(p)) return false;
    }
    return true;
  }

  bool _closePanel(SidePanel p) {
    switch (p) {
      case SidePanel.gantt:
        if (ganttOpen) toggleGantt();
      case SidePanel.deco:
        if (decoOpen) closeDeco();
      case SidePanel.side:
        if (note.open && !note.apply(false)) return false;
        if (outlineOpen) toggleOutline();
    }
    return !panelOpen(p);
  }

  /// 창이 좁아져 나란히 둘 수 없게 됐다: 쓰던 글이 있는 쪽(아웃라인·메모 → 꾸밈)을 남긴다
  void fitPanels() {
    if (s == null) return;
    for (final p in const [SidePanel.side, SidePanel.deco, SidePanel.gantt]) {
      if (!panelOpen(p)) continue;
      _makeRoom(p);
      return;
    }
  }

  /// Android·브라우저 「뒤로」: 메뉴 → 쓰던 제목 → 패널 → 홈 순으로 한 겹씩
  void back() {
    if (locked) return;
    if (touchMenuOpen) return closeTouchMenu();
    if (menuOpen) return closeMenu(false);
    if (edit.editing) {
      edit.finish(FinishHow.blur);
      return;
    }
    if (summaryEdit != null) return finishSummary();
    if (relFrom != null) return cancelRelation();
    if (note.open) {
      note.apply(true);
      return;
    }
    for (final p in phone ? const [SidePanel.side, SidePanel.gantt, SidePanel.deco] : const [SidePanel.gantt, SidePanel.deco, SidePanel.side]) {
      if (!panelOpen(p)) continue;
      _closePanel(p);
      return;
    }
    goWelcome();
  }

  /// 상단 바 실행 취소·다시 실행: ⌘Z·⇧⌘Z와 같은 경로. 쓰던 제목은 먼저 확정한다
  void history(TouchAct a) {
    if (s == null || locked) return;
    if (edit.editing && !edit.finish(FinishHow.blur)) return;
    if (!outlineTree.commitPending()) return;
    router.touch(a);
  }

  /// 옆 패널(아웃라인·메모·꾸밈)이 열리고 닫히면 맵 폭이 바뀐다 — 다시 그린 뒤 선택 노드가 가려졌으면 보이게
  void _layoutSide() {
    _notify();
    chrome();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final s = this.s;
      if (s != null && !_disposed) view.scrollIntoView(s.selection);
    });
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
    if (s == null || edit.editing || busy() || !decoRelease()) return;
    // 적용하지 않은 메모가 열려 있으면 덮어쓰지 않고 그 드로어로(초안 보존)
    if (note.open) {
      note.focus();
      final t = s.nodeOf(note.targetId);
      return toast('열린 메모${t != null ? '(「${plainTitle(t).replaceAll('\n', ' ')}」)' : ''}를 먼저 적용하세요 — Esc·⌥Enter·적용 버튼');
    }
    if (!phone && !outlineOpen && !_makeRoom(SidePanel.side)) return;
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
    if (!decoRelease()) return; // 아웃라인에서 다른 노드로: 꾸밈 패널 초안은 지금 대상에 먼저(반영할 수 없으면 선택을 바꾸지 않는다)
    final s = this.s;
    if (s == null) return;
    final id = s.idOf(nodeAtPos(s.tree, outline.head))!;
    if (_mapSel && outline.hasFocus) {
      _leaveMapSel(); // 아웃라인에서 같은 줄을 눌러도 맵 선택 끝
      reproject = true;
    }
    if (!reproject && id == s.selection && s.range == null) return; // 같은 노드 안 이동: 강조·맵 갱신 생략
    final folded = s.folded.length;
    if (id != s.selection || s.range != null) s.select(id);
    sync(true, reproject || folded != s.folded.length);
  }

  // ---------- 파일 ----------
  // 같은 문서가 파일 없음 → 파일에 이어짐으로 바뀐 순간(새 맵 첫 저장) 한 번 자동 저장을 알린다
  DocSession? _linkSeen;
  bool _linkHad = false;

  @override
  void status(SaveStatus st, String? warn, String fileName, BackupState? bs) {
    final cur = s, linked = flow.handle != null;
    if (identical(cur, _linkSeen) && !_linkHad && linked && autoSaveDelay != null) {
      toast('저장했습니다. 이제부터는 손을 멈추면 ${autoSaveDelay!.inSeconds}초 뒤 자동 저장합니다.');
    }
    _linkSeen = cur;
    _linkHad = linked;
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
    if (_summaryDirty) out.add({'kind': 'orphan', 'text': summaryText});
    if (note.open && note.changed) {
      final n = s.nodeOf(note.targetId);
      out.add(n != null ? {'kind': 'note', 'pos': n.start, 'check': n.title, 'text': note.draft} : {'kind': 'orphan', 'text': note.draft});
    }
    // 트리 아웃라인의 미확정 제목(.whmind)도 같은 꼴로(복구하면 맵 입력란으로 열린다)
    final td = outlineTree.draft;
    if (td != null && !_blankDraft.hasMatch(td.text)) {
      final n = s.nodeOf(td.id);
      if (n == null) {
        out.add({'kind': 'orphan', 'text': td.text});
      } else if (td.fresh) {
        out.add({'kind': 'pending', 'pos': n.start, 'check': n.title, 'text': td.text, 'how': n.parent == null ? 'child' : 'after'});
      } else if (td.text != splitDeco(n).visible) {
        out.add({'kind': 'title', 'pos': n.start, 'check': n.title, 'text': td.text});
      }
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
    } else if (ed.draft != splitDeco(n).visible) {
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
        // 예전 백업 초안은 꾸밈 주석까지 입력란 글이었다 → 떼어 낸다(확정 때 다시 붙는다)
        final target = s.nodeOf(hit);
        edit.setDraft(target == null || how != null ? text : stripDecoSuffix(text, splitDeco(target).raw));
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
  // 꾸밈 초안을 먼저(제목·아웃라인 확정이 선택을 바꾸면 초안의 대상이 사라진다)
  bool commitTitle() => decoRelease() && (!edit.editing || edit.finish(FinishHow.enter)) && outlineTree.commitPending();
  @override
  bool applyNote() => !note.open || note.apply(false);
  @override
  bool hasDraft() => edit.editing || outlineTree.editing != null || note.open || orphans.isNotEmpty || _decoDirty;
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
  Future<T?> _modal<T>(Widget dialog, {VoidCallback? fallback, FocusNode? returnTo, bool Function(T? result)? handoff, bool dim = true}) async {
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
        barrierColor: dim ? const Color(0x610f1114) : const Color(0x00000000),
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

  // ---------- 클라우드 ----------
  CloudAccount? get cloud => files.cloud;

  Future<void> _loadCloud() async {
    final c = cloud;
    if (c == null) return;
    await c.load();
    if (!_cloudLoaded.isCompleted) _cloudLoaded.complete();
    // 재개: 못 보낸 로그아웃(revoke)·목록 다시, 알림 권한·시간대·끄기 대기 다시
    _cloudLife ??= AppLifecycleListener(
      onResume: () async {
        cloudLive?.reconnect();
        await c.refresh();
        push?.sync();
      },
      onHide: () => cloudLive?.flush(), // 뒤로 가면 실시간 기록을 바로 쓴다
    );
    _startPush();
    await c.refresh();
  }

  /// 계정을 이 기기 기록에서 읽음(알림 탭 처리는 이 뒤에)
  final _cloudLoaded = Completer<void>();

  // ---------- 마감일 알림 ----------
  CloudPush? get push => files.push;
  AppLifecycleListener? _cloudLife;

  void _startPush() {
    final p = push;
    if (p == null || p.onOpen != null) return;
    p.onForeground = (m) => toast(m.title ?? m.body ?? '마감 알림');
    p.onOpen = openFromPush;
    p.start();
  }

  /// 알림을 누름: OS 파일 열기와 같은 차례로(대화상자·입력·파일 작업이 끝난 뒤, 계정을 읽은 뒤)
  void openFromPush(PushMessage m) {
    if (_disposed) return;
    _inbox.add(() => _openPush(m.data));
    _drainInbox();
  }

  Future<void> _openPush(Map<String, String> d) async {
    final c = cloud;
    if (c == null) return;
    await _cloudLoaded.future;
    final uid = d['userId'];
    if (!c.signedIn && !await signInCloud()) return;
    if (uid != null && c.userId != uid) {
      final r = await ask('다른 클라우드 계정의 알림입니다', '지금 계정 「${c.display ?? ''}」이 아닌 다른 계정의 마감 알림입니다. 그 계정으로 로그인하면 열 수 있습니다.', const [
        Btn('취소', 'cancel', start: true),
        Btn('다른 계정으로 로그인…', 'switch', kind: BtnKind.primary),
      ]);
      if (r != 'switch' || !await signInCloud(switchAccount: true)) return;
      if (c.userId != uid) return toast('이번에도 다른 계정입니다. 알림을 받은 계정과 같은 방식으로 로그인하세요.');
    }
    final mapId = d['mapId'];
    if (mapId == null) {
      // 묶음 알림: 맵이 여러 개일 수 있어 첫 화면 목록으로(편집 중이면 그대로)
      if (screen == Screen.welcome) return c.refresh();
      return toast('마감 항목이 여러 개입니다. 홈의 클라우드 목록에서 맵을 열고 ${phone ? '⋯ 「일정」' : touch ? '「일정」' : keyLabel('일정(⇧⌘G)')}에서 봅니다.');
    }
    final nodeId = d['nodeId'];
    final cur = flow.handle;
    if (screen == Screen.editor && cur is CloudFile && cur.id == mapId) return _selectPushNode(nodeId);
    final name = c.maps?.where((m) => m.id == mapId).firstOrNull?.name ?? '클라우드 맵';
    switch (await flow.openCloud(CloudFile(mapId, name, c.userId!))) {
      case CloudOpen.opened:
        _selectPushNode(nodeId);
      case CloudOpen.failed:
        c.refresh();
      case CloudOpen.fallbackCopy || CloudOpen.cancelled:
        break; // 백업 사본은 클라우드 맵이 아니라 노드를 고르지 않는다
    }
  }

  void _selectPushNode(String? id) {
    final s = this.s;
    if (s == null || id == null) return;
    if (s.nodeOf(id) == null) return toast('알림의 항목이 이 맵에 없어 맵만 열었습니다. 지웠거나 다른 기기에서 바꿨을 수 있습니다.');
    if (s.nodeOf(id)?.checked == true) return toast('알림의 항목은 이미 완료해 맵만 열었습니다.');
    ganttSelect(id);
  }

  /// 첫 화면 클라우드 구역(클라우드를 켠 빌드만)
  WelcomeCloud? get welcomeCloud {
    final c = cloud;
    if (c == null) return null;
    return WelcomeCloud(account: c, signIn: signInCloud, open: openCloudMap, delete: deleteCloudMap, signOut: signOutCloud, deleteAccount: deleteCloudAccount, retry: c.refresh, menu: (at, items) => _modal<String>(ContextMenu(at: at, items: items), dim: false), push: push);
  }

  /// 로그인 대화상자: 로그인 방식 → 브라우저. 로그인하면 true(취소·실패면 false, 화면은 그대로).
  /// [switchAccount]면 확인 뒤 지금 계정에서 로그아웃하고 다른 방식으로(편집은 그대로)
  Future<bool> signInCloud({bool switchAccount = false}) async {
    final c = cloud;
    if (c == null) return false;
    if (c.signedIn && !switchAccount) return true;
    if (c.signedIn) {
      final ok = await ask('다른 계정으로 로그인할까요?', '지금 계정 「${c.display ?? ''}」에서 로그아웃하고 다른 계정으로 로그인합니다. 편집 내용과 이 기기의 파일은 그대로 있습니다.', const [
        Btn('취소', 'cancel', start: true),
        Btn('로그아웃하고 계속', 'ok', kind: BtnKind.primary),
      ]);
      if (ok != 'ok') return false;
      await signOutCloud();
    }
    ({String title, String body})? failure;
    for (;;) {
      final List<CloudProvider> ps;
      try {
        ps = await c.providers();
      } on AccessError catch (_) {
        final r = await ask('클라우드에 연결하지 못했습니다', '인터넷 연결을 확인하고 다시 시도하세요.', const [
          Btn('취소', 'cancel'),
          Btn('다시 시도', 'retry', kind: BtnKind.primary, start: true),
        ]);
        if (r != 'retry') return false;
        continue;
      }
      if (ps.isEmpty) {
        toast('지금은 클라우드에 로그인할 수 없습니다. 잠시 뒤에 다시 시도하세요.');
        return false;
      }
      final pick = await _modal<String>(SignInDialog(providers: ps, failure: failure));
      if (pick == null) return false;
      toast('브라우저에서 로그인을 마치세요…');
      try {
        await c.signIn(pick);
        toast('클라우드에 로그인했습니다 · ${c.display ?? ''}');
        if (screen == Screen.welcome) renderWelcome();
        return true;
      } on AccessError catch (e) {
        if (e.name == cancelledError) return false; // 로그인 창을 닫음: 원래 화면 그대로
        failure = signInFailure(e.name);
      } catch (_) {
        // 이 기기에 로그인을 남기지 못함(세션은 서버에서 폐기했다)
        failure = signInFailure(null);
      }
    }
  }

  /// 파일 메뉴 「클라우드에 저장…」: 로그인하지 않았으면 로그인부터(편집은 그대로), 이어서 이름을 묻고 클라우드 새 맵으로
  Future<void> saveToCloud() async {
    final c = cloud;
    if (c == null || s == null) return;
    if (!await signInCloud()) return;
    if (cloudLive case final live? when !await live.imagesReady()) {
      toast('다른 기기에서 넣은 그림을 아직 받지 못했습니다. 연결을 확인한 뒤 다시 시도하세요.');
      return;
    }
    if (!await flow.saveAsCloud()) return;
    c.refresh();
    _relive();
  }

  /// 상단 바·파일 메뉴 「홈」: 저장 안 된 변경을 확인한 뒤 첫 화면으로(클라우드 목록·계정 관리)
  Future<void> goWelcome() async {
    if (screen != Screen.editor) return;
    if (!await flow.leaveToWelcome()) return;
    _stopLive();
    _unsub?.call();
    _unsub = null;
    if (edit.editing) edit.cancel(false);
    if (note.open) note.discard();
    s = null;
    _screen(Screen.welcome);
    renderWelcome(focusNew: true);
    cloud?.refresh();
  }

  Future<void> openCloudMap(CloudMap m) async {
    final uid = cloud?.userId;
    if (uid == null) return;
    if (await flow.openCloud(CloudFile(m.id, m.name, uid)) == CloudOpen.failed) cloud?.refresh(); // 지워진 맵 행을 목록에서 빼게
  }

  /// 파일 메뉴의 최근 파일: 첫 화면과 달리 없는 행을 그려 줄 곳이 없어 안내로
  Future<void> openMenuRecent(Recent r) async {
    if (await flow.openRecent(r) != RecentOpen.missing) return;
    final where = r.handle is CloudFile ? '클라우드에 없습니다' : '찾을 수 없습니다';
    toast('「${r.name}」이(가) $where. 이 기기의 편집 백업은 홈의 「복구할 수 있는 새 맵」에 있습니다.');
  }

  /// 클라우드 계정 작업 실패 안내 — 401이면 계정이 이미 로그아웃 상태로 바뀌어 있다
  static String _cloudFail(AccessError e, String what) => switch (e.name) {
    'NotAllowedError' => '$what 못했습니다. 로그인이 끝났습니다. 홈에서 다시 로그인하세요.',
    'NotFoundError' => '이미 지워졌습니다.',
    _ => '$what 못했습니다. 인터넷 연결을 확인하고 다시 시도하세요.',
  };

  Future<void> deleteCloudMap(CloudMap m) async {
    final c = cloud;
    if (c == null) return;
    final ok = await ask('클라우드 맵을 지울까요?', '「${m.name}」이(가) 클라우드에서 지워져 다른 기기에서도 사라지고 되돌릴 수 없습니다. 이 기기의 파일과 백업은 남습니다.', const [
      Btn('취소', 'cancel', start: true),
      Btn('지우기', 'ok', kind: BtnKind.danger),
    ]);
    if (ok != 'ok') return;
    try {
      await c.deleteMap(m.id);
      toast('「${m.name}」을(를) 클라우드에서 지웠습니다.');
    } on AccessError catch (e) {
      toast(_cloudFail(e, '지우지'));
      c.refresh();
    }
  }

  Future<void> signOutCloud() async {
    final c = cloud;
    if (c == null) return;
    final alerting = push != null && c.pushOn;
    final reached = await c.signOut();
    toast('클라우드에서 로그아웃했습니다. 이 기기의 파일과 백업은 그대로입니다.${!reached && alerting ? ' 서버에 연결하지 못해 마감일 알림은 서버에 닿을 때 멈춥니다.' : ''}');
  }

  Future<void> deleteCloudAccount() async {
    final c = cloud;
    if (c == null || !c.signedIn) return;
    final n = c.maps?.length;
    final first = await ask('클라우드 계정을 삭제할까요?', '계정과 클라우드 맵${n == null ? '' : ' $n개'}가 모두 지워지고 되돌릴 수 없습니다. 이 기기의 파일과 백업은 남습니다.', const [
      Btn('취소', 'cancel', start: true),
      Btn('계정 삭제…', 'next', kind: BtnKind.danger),
    ]);
    if (first != 'next') return;
    final second = await ask('정말 삭제할까요?', '「${c.display ?? ''}」 계정과 클라우드 맵이 지금 지워집니다.', const [
      Btn('취소', 'cancel', start: true),
      Btn('삭제', 'ok', kind: BtnKind.danger),
    ]);
    if (second != 'ok') return;
    try {
      await c.deleteAccount();
      toast('클라우드 계정을 삭제했습니다.');
    } on AccessError catch (e) {
      toast(_cloudFail(e, '계정을 삭제하지'));
    }
  }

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

    final pick = await _modal<String>(MoreSheet(layoutName: layoutName, onHelp: onHelp, touch: touch), fallback: focusMap, handoff: (_) => handed);
    // 레이아웃·맞춤은 곧바로(프레임을 기다리면 그 사이 키가 뒤 화면에 닿는다)
    edit.resume(focusLeft: topFocus.hasFocus);
    switch (pick) {
      case 'layout':
        toggleLayout();
      case 'design':
        openStructure();
      case 'gantt':
        toggleGantt();
      case 'undo':
        history(TouchAct.undo);
      case 'redo':
        history(TouchAct.redo);
      case 'zoom-in':
        view.zoom(0.1);
      case 'zoom-out':
        view.zoom(-0.1);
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
    if (mapSelected) return router.mapFocus.requestFocus(); // 맵 선택: 토픽 입력란을 걸지 않는다(글자가 토픽에 들어가지 않게)
    if (canArm()) {
      edit.arm(true);
    } else {
      router.mapFocus.requestFocus();
    }
  }

  bool get _decoBlocked => locked || edit.editing || edit.composing || outline.composing || note.composing || modalOpen();

  // ---------- 꾸밈 패널(오른쪽, XMind식 상시 패널) ----------
  // 열려 있으면 선택을 따라 내용이 바뀌고, 누르면 바로 반영(누를 때마다 실행 취소 한 단계). 마우스로 눌러도 맵이 키 입력을 지킨다.
  // 휴대폰은 같은 패널을 맵 아래쪽 시트로.
  bool decoOpen = false;
  final decoFocus = FocusNode(debugLabel: 'deco-panel', skipTraversal: true);

  /// 패널 글자 칸(경계 제목·요약) 초안 — 패널이 단다. commit = 지금 대상에 반영(검증 실패·조합 중이면 false),
  /// dirty = 반영하지 않은 글자가 있다. 저장·전환·종료 확인·선택 바꾸기 전에 먼저 반영한다
  /// reload = 요약 칸을 파일 값으로(맵에서 요약을 고친 직후 — 옛 글자를 다시 저장하지 않게)
  ({bool Function() commit, bool Function() dirty, bool Function() composing, VoidCallback reload})? decoDraft;
  bool get _decoDirty => _summaryDirty || (decoDraft?.dirty() ?? false);
  bool get _decoComposing => (summaryEdit != null && summaryComposing) || (decoDraft?.composing() ?? false);

  /// 패널 초안을 지금 대상에 반영. 반영할 수 없으면(검증 실패·조합 중) false — 선택을 바꾸지 않는다
  @override
  bool decoRelease() => (decoDraft?.commit() ?? true) && _commitSummary();

  /// ⇧⌘K: 닫혀 있으면 열고 패널로 포커스, 패널 안이면 닫고 맵으로, 열려 있는데 포커스가 밖이면 패널로
  @override
  Future<void> decorate() async {
    if (s == null) return;
    if (touch) return toggleDeco(); // 터치 도구줄 「꾸밈」
    if (decoOpen && decoFocus.hasFocus) return closeDeco();
    if (!decoOpen && (locked || !_makeRoom(SidePanel.deco))) return;
    decoOpen = true;
    _layoutSide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (decoOpen && decoFocus.context != null) decoFocus.requestFocus();
    });
  }

  /// 상단 「꾸밈」 버튼·터치 도구줄: 열기·닫기만(포커스는 그대로 — 맵이 키를 지킨다)
  // ---------- 일정: 토픽 시작·종료 날짜 + 간트 패널 ----------
  /// 오른쪽 간트 패널(.whmind만)
  bool ganttOpen = false;

  @override
  void toggleGantt() {
    if (s is! WhSession) return toast('일정은 .whmind 맵에서만 됩니다.');
    if (!ganttOpen && (!decoRelease() || !_makeRoom(SidePanel.gantt))) return;
    ganttOpen = !ganttOpen;
    _layoutSide();
  }

  /// 간트 줄 누르기: 맵에서 그 토픽 고르기(접혀 있으면 펼쳐 보이게)
  void ganttSelect(String id) {
    final s = this.s;
    if (s == null || s.nodeOf(id) == null || locked || modalOpen() || busy()) return;
    if (edit.editing && !edit.finish(FinishHow.blur)) return;
    if (!decoRelease()) return;
    if (phone && ganttOpen) toggleGantt(); // 일정이 맵을 덮고 있다
    _leaveMapSel();
    clearMulti();
    s.select(id);
    sync(true, true);
    focusMap();
  }

  /// 꾸밈 패널 「일정」: 시작(start) 또는 종료 날짜를 달력으로. 고른 날이 다른 쪽을 넘으면 다른 쪽도 그날로(시작 ≤ 종료)
  Future<void> pickSchedule(String id, {required bool start}) async {
    final s = this.s;
    if (s is! WhSession || s.nodeOf(id) == null) return;
    final cur = s.scheduleOf(id);
    final mine = start ? cur?.start : cur?.end, other = start ? cur?.end : cur?.start;
    final now = DateTime.now();
    final init = isoDay(mine) ?? isoDay(other) ?? DateTime(now.year, now.month, now.day);
    final r = await _modal<String>(DatePickDialog(title: start ? '시작 날짜' : '종료 날짜', initial: init, clearable: mine != null));
    if (r == null || !identical(s, this.s) || s.nodeOf(id) == null) return;
    final v = r.isEmpty ? null : r;
    // 여러 토픽 선택 중이고 그 안의 토픽이면 고른 토픽 모두의 같은 쪽 날짜를(각자의 다른 쪽은 그대로, 넘으면 맞춤)
    final ids = multiActive && multiIds.contains(id) ? [...multiIds] : [id];
    _cmdResult(s.t.batch([
      for (final x in ids)
        () {
          final c = s.scheduleOf(x);
          var st = start ? v : c?.start, en = start ? c?.end : v;
          if (st != null && en != null && st.compareTo(en) > 0) start ? en = st : st = en;
          return s.setSchedule(x, st, en);
        },
    ]));
  }

  /// 간트 막대 끌기를 놓음: 그 날짜로(한 번 = 실행 취소 한 단계)
  void setScheduleDates(String id, String? start, String? end) {
    final s = this.s;
    if (s is! WhSession || locked || busy()) return;
    _cmdResult(s.setSchedule(id, start, end));
  }

  void clearSchedule(String id) {
    final s = this.s;
    if (s is! WhSession) return;
    final ids = multiActive && multiIds.contains(id) ? [...multiIds] : [id];
    _cmdResult(s.t.batch([for (final x in ids) () => s.setSchedule(x, null, null)]));
  }

  void toggleDeco() {
    if (s == null) return;
    if (decoOpen) return closeDeco();
    if (locked || !_makeRoom(SidePanel.deco)) return;
    decoOpen = true;
    _layoutSide();
  }

  /// 휴대폰 「더 보기 → 맵 디자인」: 맵을 고르고 꾸밈 패널(맵 탭)을 연다. 이미 그 상태면 닫는다.
  /// ⇧⌘L(나무형 5종 순환)과 달리 11종을 보고 고른다
  void openStructure() {
    if (s == null || locked) return;
    if (decoOpen && _mapSel) return closeDeco();
    selectMap();
    if (!_mapSel) return; // 제목 편집 중 등 맵을 고를 수 없는 때
    _mapSelByPanel = true;
    if (!decoOpen) toggleDeco();
  }

  /// 꾸밈 패널 탭: 맵 = 맵 선택, 스타일 = 직전 토픽. 이미 그 탭이면 아무 일도 하지 않는다(다시 고르면 선택·쓰던 글자가 바뀐다)
  void decoTab({required bool map}) {
    if (map == _mapSel || !canStyleMap) return;
    final keep = decoFocus.hasFocus; // 키보드로 누르면 패널에 남는다
    map ? selectMap() : reselect();
    _mapSelByPanel = _mapSel;
    if (keep) decoFocus.requestFocus();
  }

  /// 레벨 꾸밈·맵 설정을 바꿀 수 있는가(토픽 하나의 꾸밈이 막힌 상태와 상관없다)
  bool get canStyleMap => s != null && !locked && !edit.editing && !edit.composing && relFrom == null;

  /// 지금 토픽의 레벨(0 = 메인 … 3 = 레벨 3 이하)
  int get selectedLevel => levelOf(_depth(s!.selectedNode));

  /// 그 레벨에서 채우기·모양을 따로 준 토픽(접힌 하위·떠 있는 토픽 포함)
  List<TNode> _ownStyled(WhSession s, int level) {
    final out = <TNode>[];
    void walk(TNode n, int depth) {
      final st = n.style ?? const {};
      if (levelOf(depth) == level && (DecoColor.values.any((x) => x.name == st['fill']) || DecoShape.values.any((x) => x != DecoShape.rect && x.name == st['shape']))) out.add(n);
      for (final c in n.children) {
        walk(c, depth + 1);
      }
    }

    walk(s.t.doc.root, 0);
    return out;
  }

  int ownStyledCount(int level) => switch (s) { final WhSession s => _ownStyled(s, level).length, _ => 0 };

  /// 따로 준 채우기·모양을 지워 레벨을 따르게(실행 취소 한 단계). 제목은 건드리지 않는다
  void clearOwnStyle(int level) {
    final s = this.s;
    if (s is! WhSession || !canStyleMap) return;
    _cmdResult(s.t.batch([for (final n in _ownStyled(s, level)) () => s.t.decorate(n.id, style: {...?n.style, 'fill': null, 'shape': null})]));
  }

  void closeDeco() {
    if (!decoRelease()) return; // 쓰다 만 글자(검증 실패·조합 중)를 버리지 않는다
    final back = decoFocus.hasFocus;
    decoOpen = false;
    _layoutSide();
    if (_mapSel && _mapSelByPanel) return reselect(); // 패널 때문에 고른 맵 선택도 끝내고 직전 토픽으로
    if (back) focusMap();
  }

  /// 패널 대상(선택이 바뀔 때마다 다시 계산). 꾸밀 수 없으면 why. 맵 선택이면 맵 설정
  DecoTarget decoTarget() {
    final s = this.s!;
    final wh = s is WhSession;
    if (_mapSel) return DecoTarget(key: '${s.docId}:map', name: '맵', visible: '', deco: Deco.none, map: true, tree: wh);
    const floats = <(String, String)>[];
    // 파일 전환 잠금은 패널 전체가 입력을 막는다(app.dart IgnorePointer) — 저장 전 초안 반영은 잠금 중에도 해야 해서 why에 넣지 않는다
    final busyWhy = edit.editing || edit.composing ? '제목 편집 중입니다 — 확정(Enter)하면 꾸밀 수 있습니다' : null;
    final rn = s.rangeNodes();
    if (rn != null && rn.length > 1) {
      if (s is! WhSession) return DecoTarget.blocked('여러 형제를 묶는 범위·요약은 .whmind 문서에서 쓸 수 있습니다 — 노드 하나를 고르세요', floats);
      if (rn.any((n) => s.floatOf(s.idOf(n)!) != null)) return DecoTarget.blocked('떠 있는 토픽이 섞인 범위는 묶을 수 없습니다 — 떠 있는 토픽을 빼고 고르세요', floats);
      final parent = s.idOf(rn.first.parent!)!, from = s.idOf(rn.first)!, to = s.idOf(rn.last)!;
      final now = s.rangeDecoOf(parent, from, to);
      return DecoTarget(
          key: '${s.docId}:r:$parent:$from:$to',
          name: '형제 ${rn.length}개',
          visible: ' ',
          deco: Deco(boundary: now.boundary, summary: now.summary),
          range: true,
          tree: true,
          why: busyWhy,
          floats: floats);
    }
    if (router.rangeMode) return DecoTarget.blocked('범위 선택 중에는 꾸밀 수 없습니다 — 노드 하나를 고르세요', floats);
    if (multiActive && multiCount == 0) return DecoTarget.blocked('고른 토픽이 모두 접혀 있습니다 — 펼치거나 다시 고르세요', floats);
    final n = s.selectedNode;
    if (n.virtual) return DecoTarget.blocked('파일 이름 루트는 꾸밀 수 없습니다 — 맨 위에 # 제목을 두면 꾸밀 수 있습니다', floats);
    final sp = splitDeco(n);
    final d = parseDeco(sp.raw);
    final name = plainTitle(n).replaceAll('\n', ' ');
    // 깨진 꾸밈 주석이어도 그림은 넣을 수 있게(C16)
    if (d.broken) return DecoTarget.blocked('이 노드의 꾸밈 주석(<!-- mm: … -->)을 해석할 수 없습니다 — 아웃라인에서 직접 고쳐 주세요', floats, name: name, images: files.access.imagesSupported);
    final id = s.selection;
    // 여러 선택의 요약은 도구 막대와 같이 이어진 형제를 하나로 묶는 것
    final run = multiActive ? multiRun() : null;
    final bound = run == null ? null : (s as WhSession).rangeDecoOf(s.idOf(s.nodeOf(run.anchor)!.parent!)!, run.anchor, run.focus).summary;
    return DecoTarget(
      key: '${s.docId}:n:$id${multiActive ? ':m:${run?.anchor}:${run?.focus}' : ''}',
      nodeId: id,
      multi: multiActive,
      run: run,
      checked: n.checked,
      name: multiActive ? '고른 토픽 $multiCount개' : name, // 여러 선택이면 바꾼 꾸밈이 모두에(decoApply)
      visible: sp.visible,
      deco: multiActive ? d.copyWith(summary: () => bound) : d,
      root: n.parent == null,
      images: files.access.imagesSupported,
      tree: wh,
      why: busyWhy,
      relations: wh
          ? [
              for (final x in s.relations())
                if (x.from == id || x.to == id)
                  (x.id, '${x.from == id ? '→' : '←'} ${_titleOf(s, x.from == id ? x.to : x.from)}${x.label == null ? '' : ' (${x.label})'}'),
            ]
          : const [],
      floats: floats,
    );
  }

  /// 패널에서 바꾼 꾸밈을 바로 반영(제목 바꾸기·범위 꾸밈 한 번 = 실행 취소 한 단계). 거부 사유를 돌려준다(null = 반영·바뀐 것 없음)
  /// [each] = 누른 버튼의 꾸밈. 여러 토픽이면 고른 토픽마다 적용한다(지금 토픽이 이미 그 값이어도). 없으면 지금 토픽에서 바뀐 것만 나머지에
  String? decoApply(DecoTarget t, Deco next, String visible, {Deco Function(Deco d)? each}) {
    final s = this.s;
    if (s == null || t.why != null) return null;
    if (decoTarget().key != t.key) return null; // 그 사이 대상이 바뀜
    // 이번에 쓸 값만 검사(꺼진 경계·루트 요약은 쓰지 않으므로 거부하지 않는다)
    if ((next.boundary != null && next.boundary != t.deco.boundary && !decoTextOk(next.boundary!)) ||
        (next.summary != null && next.summary != t.deco.summary && !decoTextOk(next.summary!))) {
      return '경계 제목·요약에는 --, >, 줄바꿈을 쓸 수 없습니다(파일 주석이 깨집니다).';
    }
    if (t.range) {
      if (s is! WhSession) return null;
      final rn = s.rangeNodes()!;
      _cmdResult(s.t.setRangeDeco(s.idOf(rn.first.parent!)!, s.idOf(rn.first)!, s.idOf(rn.last)!, boundary: () => next.boundary, summary: () => next.summary));
      return null;
    }
    if (visible.trim().isEmpty) return '마커만 남은 제목은 만들 수 없습니다.';
    final n = s.selectedNode;
    if (next == t.deco && visible == t.visible && !(multiActive && each != null)) return null; // 바꾼 것 없음 — 원문 공백도 그대로
    // 여러 토픽 선택: 이번에 바꾼 꾸밈(색·모양·가지 색·경계)만 고른 토픽마다, 요약은 묶은 구간 하나에. 제목 글자는 지금 토픽만
    if (multiActive && s is WhSession) {
      final was = t.deco;
      Deco apply(Deco d) => each != null ? each(d) : d.copyWith(
            fill: next.fill != was.fill ? () => next.fill : null,
            shape: next.shape != was.shape ? next.shape : null,
            branch: next.branch != was.branch ? () => next.branch : null,
            boundary: next.boundary != was.boundary ? () => next.boundary : null,
          );
      final cur = s.selection, run = t.run;
      final raw = splitDeco(n).raw, own = parseDeco(raw);
      _cmdResult(s.t.batch([
        if (apply(own) != own || visible != t.visible)
          if (joinTitle(visible, writeDeco(raw, apply(own))) case final t2 when t2 != n.title) () => cmd.rename(s, cur, t2),
        for (final (id, m, sp, d) in _multiDecos(s))
          if (id != cur && apply(d) != d) // 바뀌지 않는 토픽은 원문 공백도 그대로
            if (joinTitle(sp.visible, writeDeco(sp.raw, apply(d))) case final t2 when t2 != m.title) () => cmd.rename(s, id, t2),
        if (run != null && next.summary != was.summary)
          () => s.t.setRangeDeco(s.idOf(s.nodeOf(run.anchor)!.parent!)!, run.anchor, run.focus, summary: () => next.summary),
      ]));
      return null;
    }
    final title = joinTitle(visible, writeDeco(splitDeco(n).raw, next));
    if (title == n.title) return null;
    _cmdResult(cmd.rename(s, s.selection, title));
    return null;
  }

  /// 패널 「그림 넣기…」: 누른 시점의 대상으로
  Future<void> decoImage() async {
    if (s == null || _decoBlocked) return;
    await pickImageFile(at: _imageTarget());
  }

  void decoAddFloat() {
    final s = this.s;
    if (s is WhSession && !_decoBlocked) _addFloat(s);
  }


  void decoUnrel(String id) {
    final s = this.s;
    if (s is WhSession && !_decoBlocked) _cmdResult(s.t.removeRelationship(id));
  }

  /// ⇧⌘B 경계 켜기·끄기: 노드 하나면 그 노드(하위 포함) 경계, 형제 범위면(.whmind) 범위 경계. 끄면 경계 제목도 지운다. 한 번 = 실행 취소 한 단계
  @override
  void toggleBoundary() {
    final s = this.s;
    if (s == null || _decoBlocked) return;
    // 여러 토픽 선택: 하나라도 경계가 없으면 모두 켜고, 모두 있으면 모두 끈다(실행 취소 한 단계)
    if (multiActive && s is WhSession) return _decoMulti((d) => d.boundary == null, (d, on) => d.copyWith(boundary: () => on ? (d.boundary ?? '') : null));
    final rn = s.rangeNodes();
    if (rn != null && rn.length > 1) {
      if (s is! WhSession) return toast('여러 형제를 묶는 경계는 .whmind 문서에서 쓸 수 있습니다 — 노드 하나를 고르세요');
      if (rn.any((n) => s.floatOf(s.idOf(n)!) != null)) return toast('떠 있는 토픽이 섞인 범위는 묶을 수 없습니다.');
      final parent = s.idOf(rn.first.parent!)!, from = s.idOf(rn.first)!, to = s.idOf(rn.last)!;
      final on = s.rangeDecoOf(parent, from, to).boundary != null;
      return _cmdResult(s.t.setRangeDeco(parent, from, to, boundary: () => on ? null : ''));
    }
    if (router.rangeMode) return toast('범위 선택 중에는 꾸밀 수 없습니다 — 노드 하나를 고르세요');
    final n = s.selectedNode;
    if (n.virtual) return toast('파일 이름 루트는 꾸밀 수 없습니다 — 맨 위에 # 제목을 두면 꾸밀 수 있습니다');
    final sp = splitDeco(n);
    final d = parseDeco(sp.raw);
    if (d.broken) return toast('이 노드의 꾸밈 주석(<!-- mm: … -->)을 해석할 수 없습니다 — 아웃라인에서 직접 고쳐 주세요');
    final next = d.copyWith(boundary: () => d.boundary == null ? '' : null);
    _cmdResult(cmd.rename(s, s.selection, joinTitle(sp.visible, writeDeco(sp.raw, next))));
  }

  // ---------- 여러 토픽 선택에 한꺼번에(고른 토픽 전부에 적용) ----------
  /// 꾸밈 주석을 고칠 수 있는 고른 토픽(파일 이름 루트·깨진 주석은 뺀다)
  List<(String, MNode, ({String visible, String? raw}), Deco)> _multiDecos(WhSession s) => [
        for (final id in multiIds)
          if (s.nodeOf(id) case final n? when !n.virtual)
            if (splitDeco(n) case final sp when !parseDeco(sp.raw).broken) (id, n, sp, parseDeco(sp.raw)),
      ];

  /// 고른 토픽 모두의 꾸밈을 한 번에: [anyOff]가 참인 토픽이 하나라도 있으면 켜기(on = true)
  void _decoMulti(bool Function(Deco d) anyOff, Deco Function(Deco d, bool on) next) {
    final s = this.s;
    if (s is! WhSession) return;
    final xs = _multiDecos(s);
    if (xs.isEmpty) return toast('꾸밀 수 있는 토픽이 없습니다');
    final on = xs.any((x) => anyOff(x.$4));
    _cmdResult(s.t.batch([
      for (final (id, n, sp, d) in xs)
        if (joinTitle(sp.visible, writeDeco(sp.raw, next(d, on))) case final t when t != n.title) () => cmd.rename(s, id, t),
    ]));
  }

  /// 접기·펼치기 대상: 여러 선택 → 형제 범위 → 지금 토픽 중 하위가 있는 것
  List<String> get _foldIds {
    final s = this.s;
    if (s == null) return const [];
    final ids = multiActive ? multiIds : [for (final n in s.rangeNodes() ?? [s.selectedNode]) s.idOf(n)!];
    return [for (final id in ids) if (s.nodeOf(id) case final n? when n.children.isNotEmpty) id];
  }

  /// 다음 접기 명령이 펼치기인가(대상이 모두 접혀 있음) — 메뉴 이름
  bool get foldOpens {
    final ids = _foldIds;
    return ids.isNotEmpty && ids.every((id) => s!.isFolded(s!.nodeOf(id)!));
  }

  /// 여러 선택·형제 범위 접기·펼치기: 하위가 있는 토픽 중 하나라도 펼쳐져 있으면 모두 접고, 모두 접혀 있으면 모두 편다
  @override
  void foldMulti() {
    final s = this.s;
    if (s == null || _decoBlocked) return;
    final ids = _foldIds;
    if (ids.isEmpty) return toast('고른 토픽에 접을 하위가 없습니다');
    final fold = ids.any((id) => !s.isFolded(s.nodeOf(id)!));
    for (final id in ids) {
      if (s.isFolded(s.nodeOf(id)!) != fold) s.toggleFold(id);
    }
    sync(true, true);
  }

  // ---------- 우클릭 메뉴 ----------
  /// 관계선 메뉴: 그 선을 고른 뒤(우클릭·고른 관계선에서 ⇧F10)
  @override
  Future<void> relationMenu(String relId, Offset global) async {
    final s = this.s;
    selectRelation(relId);
    if (relationSelected != relId) return;
    final bent = view.relationBendOf(relId) != Offset.zero;
    final pick = await _modal<String>(
        ContextMenu(at: global, items: [
          ('rel-edit', '이름 고치기', 'Enter'),
          if (bent) ('rel-reset', '모양 되돌리기', ''),
          null,
          ('rel-delete', '삭제', '⌫'),
        ]),
        dim: false,
        fallback: focusMap);
    if (s != this.s || relationSelected != relId) return;
    focusMap();
    if (pick != null) keyTip(pick == 'rel-delete' ? '관계선 삭제' : '관계선 이름 고치기', switch (pick) { 'rel-delete' => '⌫', 'rel-edit' => 'Enter', _ => '' });
    switch (pick) {
      case 'rel-edit':
        editRelation(relId);
      case 'rel-reset':
        relationBend(relId, Offset.zero);
      case 'rel-delete':
        deleteRelation(relId);
    }
  }

  /// 노드면 그 노드를 고른 뒤 노드 메뉴, 빈 곳이면 맵 메뉴. 고른 동작은 키·터치 도구줄과 같은 경로
  @override
  Future<void> contextMenu(MapPointer p, Offset global) async {
    final s = this.s;
    if (s == null || locked || edit.composing || busy() || modalOpen() || relFrom != null) return;
    if (edit.editing && !edit.finish(FinishHow.blur)) return;
    if (!decoRelease()) return;
    flushOutline(); // 아웃라인 타이핑 직후: 미뤄 둔 커서→선택 동기를 지금(메뉴가 포커스를 가져갈 때 뒤늦게 선택을 바꾸지 않게)
    final id = p.nodeId;
    // 관계선 위(토픽 밖): 그 관계선을 고르고 관계선 메뉴
    final relId = id == null && s is WhSession ? view.relationAt(p.position) : null;
    if (relId != null) return relationMenu(relId, global);
    // 상자 선택 안의 노드: 선택한 노드 모두에 대한 메뉴
    if (id != null && multiCount > 1 && inMulti(id)) {
      final n = multiCount;
      final targets = {...multiIds}; // 메뉴를 연 때의 대상(닫은 뒤 다시 확인)
      final pick = await _modal<String>(
          ContextMenu(at: global, items: [
            ('fold-multi', '모두 접기 · 펼치기', keyLabel('⌥.')),
            if (s is WhSession) ('check-multi', '모두 할 일 바꾸기', keyLabel('⇧⌘X')),
            ('boundary-multi', '모두 경계 켜기 · 끄기', keyLabel('⇧⌘B')),
            if (multiRun() != null) ('summary-multi', '묶어서 요약…', keyLabel('⇧⌘U')),
            ('deco', '꾸밈 패널 — 고른 토픽 모두에', keyLabel('⇧⌘K')),
            null,
            ('delete-multi', '선택한 노드 $n개 삭제', '⌫'),
            if (view.freeActive) ('tidy-multi', '선택한 가지 정렬', keyLabel('⌥⌘0')),
            ('clear-multi', '선택 해제', 'Esc'),
          ]),
          dim: false,
          fallback: focusMap);
      if (s != this.s) return;
      focusMap();
      if (pick == 'delete-multi') {
        keyTip('선택한 노드 삭제', '⌫');
        deleteMulti();
      }
      if (pick == 'clear-multi') clearMulti();
      switch (pick) {
        case 'fold-multi':
          foldMulti();
        case 'check-multi':
          toggleCheck();
        case 'boundary-multi':
          toggleBoundary();
        case 'summary-multi':
          editSummary();
        case 'deco':
          if (!decoOpen) toggleDeco();
      }
      if (pick == 'tidy-multi') tidyIds({for (final x in targets) if (s.nodeOf(x) != null) x});
      return;
    }
    clearMulti();
    if (id != null) _leaveMapSel(); // 토픽 메뉴 = 그 토픽 고르기(같은 토픽이어도)
    if (id != null && s.selection != id) {
      s.select(id);
      sync(false);
    }
    final sel = s.selection, range = s.range; // 메뉴 대상(닫은 뒤 그대로일 때만 실행)
    final wh = s is WhSession;
    final n = s.selectedNode;
    String k(String x) => keyLabel(x);
    final items = <MenuEntry>[
      if (id != null) ...[
        ('child', '자식 추가', 'Tab'),
        if (n.parent != null && !view.isFloatRoot(id)) ('sibling', '형제 추가', 'Enter'), // 떠 있는 토픽은 루트처럼(형제·부모 없음)
        if (n.parent != null && !view.isFloatRoot(id)) ('parent', '부모 삽입', k('⌘Enter')),
        null,
        if (canArm()) ('edit', '제목 편집', 'F2'),
        ('note', '메모', k('⌥Enter')),
        if (wh && !n.virtual) ('check', switch (n.checked) { null => '할 일로 만들기', false => '완료로 표시', true => '할 일 표시 지우기' }, k('⇧⌘X')),
        if (!n.virtual && n.parent != null) ('summary', '요약 쓰기 · 고치기…', k('⇧⌘U')),
        if (!n.virtual) ('boundary', '경계 켜기·끄기', k('⇧⌘B')),
        if (wh && !n.virtual) ('relation', '관계선 잇기…', k('⌘L')),
        ('deco', '꾸밈 패널', k('⇧⌘K')),
        if (wh && n.parent != null && !view.isFloatRoot(id)) ('detach', '떼어서 띄우기', view.freeActive ? k('⌥ + 빈 곳에 끌기') : '빈 곳에 끌기'),
        if (wh && view.freeActive) ('tidy', '이 가지 정렬', k('⌥⌘0')), // 이 토픽과 하위의 옮긴 자리를 자동 자리로
        if (wh && view.freeActive && view.offsetOf(id) != null) ('reset-offset', '자리 되돌리기', '이 토픽만'), // 자기 오프셋만(조상이 옮긴 만큼은 남는다)
        if (wh && view.isFloatRoot(id)) ('attach', '맵에 붙이기', '토픽에 끌기'),
        if (_foldIds.isNotEmpty && n.parent != null) ('fold', foldOpens ? '펼치기' : '접기', k('⌥.')),
        null,
        if (wh && n.parent != null) ('pick-siblings', '형제 모두 선택', k('⌥⌘A')),
        if (wh && n.children.isNotEmpty) ('pick-children', '자식 모두 선택', k('⇧⌥⌘A')),
        if (wh) ...[('pick-all', '전체 선택', k('⌘A')), null],
        ('copy', '복사', k('⌘C')),
        if (n.parent != null) ('cut', '잘라내기', k('⌘X')),
        if (!router.browserPaste) ('paste', '붙여넣기', k('⌘V')), // 웹은 브라우저 붙여넣기 동작 안에서만 클립보드를 준다 — ⌘V로
        if (n.parent != null) ...[null, ('delete', '삭제', '⌫')],
      ] else ...[
        if (wh) ('float', '여기에 떠 있는 토픽…', '더블클릭'),
        if (wh) ('pick-all', '전체 선택', k('⌘A')),
        ('fit', '전체 맞춤', k('⌘0')),
        if (wh && view.freeActive) ('tidy-all', '전체 정렬', k('⌥⌘0')),
        ('layout', '레이아웃 전환', k('⇧⌘L')),
        ('outline', outlineOpen ? '아웃라인 닫기' : '아웃라인 열기', k('⌘\\')),
      ],
    ];
    final pick = await _modal<String>(ContextMenu(at: global, items: items), dim: false, fallback: focusMap);
    if (pick == null || s != this.s) return;
    _menuTip(items, pick);
    // 메뉴 동작은 맵 선택 상태 경로(클립보드 등은 맵 포커스를 본다). 포커스는 마이크로태스크에서 적용되므로 기다렸다가 다시 확인
    focusMap();
    await Future<void>.delayed(Duration.zero);
    if (s != this.s || modalOpen() || locked || (id != null && s.nodeOf(id) == null)) return;
    if (s.selection != sel || s.range != range) return toast('메뉴를 연 뒤 선택이 바뀌어 실행하지 않았습니다.');
    switch (pick) {
      case 'child':
        router.touch(TouchAct.child);
      case 'sibling':
        router.touch(TouchAct.sibling);
      case 'parent':
        router.touch(TouchAct.parent);
      case 'edit':
        router.touch(TouchAct.edit);
      case 'note':
        router.touch(TouchAct.note);
      case 'check':
        toggleCheck();
      case 'summary':
        editSummary();
      case 'boundary':
        toggleBoundary();
      case 'relation':
        relationKey();
      case 'deco':
        if (!decoOpen) toggleDeco();
      case 'reset-offset':
        resetOffset(id!);
      case 'tidy':
        tidyIds({id!});
      case 'tidy-all':
        tidyAll();
      case 'detach':
        final r = view.rectOf(id!);
        if (r != null) detachNode(id, r.topLeft + const Offset(40, 40)); // 조금 옆으로 떼어 보이게
      case 'attach':
        if (s is WhSession && dragAllowed(id!)) _cmdResult(s.t.attach(id));
      case 'fold':
        router.touch(TouchAct.fold);
      case 'copy':
        router.touch(TouchAct.copy);
      case 'cut':
        router.touch(TouchAct.cut);
      case 'paste':
        router.touch(TouchAct.paste);
      case 'delete':
        router.touch(TouchAct.delete);
      case 'float':
        floatAt(p.position);
      case 'fit':
        view.fit();
      case 'layout':
        toggleLayout();
      case 'outline':
        toggleOutline();
      case 'pick-all':
        selectScope(PickScope.all);
      case 'pick-siblings':
        selectScope(PickScope.siblings);
      case 'pick-children':
        selectScope(PickScope.children);
    }
  }

  /// 노드 끌어 옮기기(.whmind): 루트·편집·조합·대화상자·잇기·터치 범위 모드 중에는 시작하지 않는다
  @override
  bool dragAllowed(String id) {
    final s = this.s;
    return s is WhSession && !_decoBlocked && !busy() && !_decoDirty && relFrom == null && !router.rangeMode && s.nodeOf(id)?.parent != null;
  }

  /// 놓기: 하나면 parent의 index번째로, 상자 선택 안의 노드면 선택한 노드 모두를 가리킨 자리로(하위 포함). 한 번 = 실행 취소 한 단계
  @override
  void dropNode(String id, DropAt at) {
    final s = this.s;
    if (s is! WhSession || !dragAllowed(id)) return;
    if (multiCount > 1 && inMulti(id)) {
      final ids = multiIds;
      final r = at.child
          ? s.t.moveMany(ids, at.parent)
          : at.before
              ? s.t.moveMany(ids, at.parent, beforeId: at.near)
              : s.t.moveMany(ids, at.parent, afterId: at.near);
      _cmdResult(r);
      _setMulti({for (final i in ids) if (s.nodeOf(i) != null) i}); // 옮긴 뒤에도 같은 노드들을 선택한 채
      return;
    }
    // 화면 형제 번호는 떠 있는 토픽을 뺀 것이라 core 번호와 다르다 — 가리킨 노드 앞뒤로
    _cmdResult(at.child
        ? s.t.moveTo(id, at.parent, 1 << 30)
        : at.before
            ? s.t.moveMany([id], at.parent, beforeId: at.near)
            : s.t.moveMany([id], at.parent, afterId: at.near));
  }

  /// 떼어서 띄우기(빈 곳에 놓기·우클릭): 하위째 루트의 자식으로 옮기고 그 자리에. 한 번 = 실행 취소 한 단계
  @override
  void detachNode(String id, Offset at) {
    final s = this.s;
    if (s is! WhSession || !dragAllowed(id)) return;
    clearMulti();
    _cmdResult(s.t.detach(id, at.dx, at.dy));
  }

  // ---------- 맵 선택(배경을 누르면 토픽 선택 해제, 그때 꾸밈 패널은 맵 설정) ----------
  bool _mapSel = false;
  bool _mapSelByPanel = false; // 배경이 아니라 패널의 맵 탭·「맵 디자인」으로 골랐다
  String? _mapSelFrom; // 맵 선택에 들어갈 때의 토픽(다시 고를 대상)
  @override
  bool get mapSelected => _mapSel;

  @override
  void selectMap() {
    final s = this.s;
    if (s == null || _mapSel || locked || edit.editing || edit.composing || relFrom != null) return;
    if (!decoRelease()) return;
    clearMulti();
    s.setRange(null);
    _mapSel = true;
    _mapSelByPanel = false;
    _mapSelFrom = s.selection;
    view.hideSelection(true);
    router.mapFocus.requestFocus();
    chrome();
  }

  /// 맵 선택을 풀고 직전 토픽을 다시 고른다(키 동작은 하지 않는다)
  @override
  void reselect() {
    final s = this.s;
    _leaveMapSel();
    if (s == null) return;
    final back = _mapSelFrom;
    if (back != null && s.nodeOf(back) != null && s.selection != back) s.select(back);
    sync(true);
    focusMap();
  }

  void _leaveMapSel() {
    if (!_mapSel) return;
    _mapSel = false;
    _relSel = null;
    view.setRelationSelected(null);
    view.hideSelection(false);
    _layoutSide(); // 꾸밈 패널이 토픽 꾸밈으로
  }

  // ---------- 상자 선택(바탕화면처럼 빈 곳을 끌어 여러 노드를 골라 지우거나 옮기기) ----------
  Set<String> _multi = {};
  Set<String>? _multiBase; // 상자를 그리기 시작할 때의 선택(⇧로 더하기·취소의 기준) — null = 그리는 중이 아님

  @override
  Set<String> get multiIds => {for (final i in _multi) if (s?.nodeOf(i) != null && view.has(i)) i}; // 접혀 숨은 노드는 빼고
  @override
  int get multiCount => multiIds.length;
  @override
  bool inMulti(String id) => _multi.contains(id);
  // 상자로 둘 이상 골랐던 선택이 남아 있다 — 접어서 보이는 것이 줄어도 ⌫는 그 선택(보이는 것)만 지운다
  @override
  bool get multiActive => _multi.length > 1;

  /// 여러 선택이 남았는데 지금 토픽이 그 밖으로 옮겨 갔으면(다른 기기가 지움·실행 취소·접기) 남은 것 중 하나로 —
  /// 꾸밈·할 일은 지금 토픽에도 쓰므로 고르지 않은 토픽이 바뀐다
  void _keepInMulti(DocSession s) {
    if (!multiActive || edit.editing) return;
    final ids = multiIds;
    if (ids.isNotEmpty && !ids.contains(s.selection)) s.select(ids.first);
  }

  void _setMulti(Set<String> ids) {
    _multi = ids;
    view.setMulti(ids.length > 1 ? ids : const {});
    if (ids.length > 1) announce('노드 ${ids.length}개 선택. 지우기는 ⌫, 해제는 Esc'); // 화면 읽기
    chrome();
  }

  @override
  void clearMulti() {
    if (_multi.isEmpty) return;
    _setMulti({});
  }

  @override
  bool marqueeAllowed() {
    final s = this.s;
    return s is WhSession && !_decoBlocked && !busy() && relFrom == null && !router.rangeMode;
  }

  @override
  void marquee(Set<String> ids, {required bool add, required bool done}) {
    final s = this.s;
    if (s == null) return;
    if (ids.isNotEmpty) _leaveMapSel(); // 상자로 고른 것은 보이게
    final base = _multiBase ??= add ? {...multiIds} : <String>{}; // 처음 한 번만
    final all = {...base, ...ids};
    if (!done) {
      _multi = all;
      view.setMulti(all.length > 1 ? all : const {});
      return;
    }
    _multiBase = null;
    if (!decoRelease()) return _setMulti({});
    if (all.isEmpty) return _setMulti({});
    // 키보드 대상은 문서 순서로 첫 노드(하나면 그 노드만 고른 것과 같다)
    String? first;
    void walk(MNode n) {
      if (first != null) return;
      final id = s.idOf(n);
      if (id != null && all.contains(id)) {
        first = id;
        return;
      }
      for (final c in n.children) {
        walk(c);
      }
    }

    walk(s.tree);
    s.setRange(null); // 키보드 형제 범위가 남아 상자 밖 노드까지 지우지 않게
    if (first != null) s.select(first!);
    _setMulti(all.length > 1 ? all : {});
    sync(false);
    focusMap();
  }

  @override
  void selectScope(PickScope k) {
    final s = this.s;
    if (s == null) return;
    if (s is! WhSession) return toast('여러 토픽 선택은 .whmind 맵에서만 됩니다.');
    if (!marqueeAllowed()) return;
    final cur = s.nodeOf(s.selection);
    if (cur == null) return;
    final all = <MNode>[];
    void walk(MNode n) {
      if (n.parent != null) all.add(n);
      n.children.forEach(walk);
    }

    if (k == PickScope.all) walk(s.tree);
    final nodes = switch (k) {
      PickScope.all => all,
      PickScope.siblings => cur.parent?.children ?? const <MNode>[],
      PickScope.children => cur.children,
    };
    // 접혀 숨은 토픽은 빼고(상자 선택과 같다 — 접힌 토픽은 하위째 따라간다)
    final ids = {for (final n in nodes) if (s.idOf(n) case final id? when view.has(id)) id};
    if (ids.isEmpty) {
      return toast(switch (k) {
        PickScope.all => '고를 토픽이 없습니다.',
        PickScope.siblings => '루트에는 형제가 없습니다.',
        PickScope.children => cur.children.isEmpty ? '자식 토픽이 없습니다.' : '자식이 접혀 있습니다. 펼친 뒤 고르세요.',
      });
    }
    marquee(ids, add: false, done: true); // 상자 선택이 끝난 것과 같은 길(맵 선택 풀기·꾸밈 초안 반영·첫 토픽에 키보드)
  }

  @override
  void toggleMulti(String id) {
    final s = this.s;
    if (s == null || s.nodeOf(id)?.parent == null) return; // 루트는 여러 노드 선택에 넣지 않는다
    if (_mapSel) {
      _leaveMapSel(); // 맵 선택에서 ⌘클릭 = 그 토픽부터(숨어 있던 직전 토픽은 넣지 않음)
      clearMulti();
      s.select(id);
      sync(false);
      return focusMap(); // 꾸밈 패널에서 ⌘클릭해도 키는 맵으로
    }
    final set = multiActive ? {...multiIds} : {if (s.nodeOf(s.selection)?.parent != null && view.has(s.selection)) s.selection};
    final adding = !set.remove(id);
    if (adding) set.add(id);
    s.setRange(null);
    // 키보드 대상: 넣었으면 그 노드, 뺐으면 남은 것 중 하나
    final focus = adding ? id : (set.isEmpty ? s.selection : (set.contains(s.selection) ? s.selection : set.first));
    if (s.nodeOf(focus) != null) s.select(focus);
    _setMulti(set.length > 1 ? set : {});
    sync(false);
    focusMap();
  }

  /// 상자 선택한 노드를 모두 지운다(하위 포함, 루트는 빼고). 한 번 = 실행 취소 한 단계
  @override
  void deleteMulti() {
    final s = this.s;
    if (s is! WhSession || _decoBlocked || busy()) return;
    final ids = multiIds;
    _setMulti({});
    if (ids.isEmpty) return sync(false); // 남은(보이는) 선택이 없으면 아무것도 지우지 않는다
    _cmdResult(s.t.removeMany(ids));
  }

  /// 관계선 잇기 중 노드 누르기(마우스·터치) = 그 노드로 잇기
  @override
  bool relationPick(String id) {
    final from = relFrom;
    final s = this.s;
    if (from == null || s == null) return false;
    s.select(id);
    sync(false);
    _finishRelation(from);
    return true;
  }

  /// 할 일(.whmind): id면 그 노드 완료↔미완료(맵 체크 상자), 없으면 선택 노드 없음→할 일→완료→없음(⇧⌘X)
  @override
  void toggleCheck([String? id]) {
    final s = this.s;
    if (s == null || _decoBlocked) return;
    // 여러 토픽 선택(키·메뉴): 지금 토픽의 다음 상태를 고른 토픽 모두에(실행 취소 한 단계)
    if (id == null && multiActive && s is WhSession) {
      final next = switch (s.selectedNode.checked) { null => false, false => true, true => null };
      _cmdResult(s.t.batch([for (final x in multiIds) if (!(s.nodeOf(x)?.virtual ?? true)) () => s.t.setChecked(x, next)]));
      return;
    }
    final n = s.nodeOf(id ?? s.selection);
    if (n == null || n.virtual) return;
    setCheck(id ?? s.selection, id != null ? !(n.checked ?? false) : switch (n.checked) { null => false, false => true, true => null });
  }

  /// 할 일 상태 바꾸기(null = 체크 상자 없음). 한 번 = 실행 취소 한 단계
  void setCheck(String id, bool? v) {
    final s = this.s;
    if (s == null || _decoBlocked) return;
    if (s is! WhSession) return toast('할 일 체크는 .whmind 문서에서 쓸 수 있습니다');
    _cmdResult(s.t.setChecked(id, v));
  }

  /// ⌘L 관계선 잇기 시작(선택 노드에서) — 꾸밈 패널 「관계선」과 같다
  @override
  void relationKey() {
    final s = this.s;
    if (s == null || _decoBlocked || relFrom != null || !_commitSummary()) return;
    if (s is! WhSession) return toast('관계선은 .whmind 문서에서 쓸 수 있습니다');
    if (s.selectedNode.virtual) return toast('파일 이름 루트에서는 관계선을 이을 수 없습니다');
    _startRelation(s.selection);
  }

  /// 빈 곳 더블클릭: 그 자리에 떠 있는 토픽(.whmind만, 맵 노드와 같은 입력 조건)
  @override
  void floatAt(Offset local) {
    final s = this.s;
    if (s is! WhSession || !_floatInputOk) return;
    _addFloat(s, view.toMap(local));
  }

  String _titleOf(DocSession s, String id) {
    final n = s.nodeOf(id);
    return n == null ? '?' : plainTitle(n).replaceAll('\n', ' ');
  }

  void _cmdResult(cmd.CmdResult r) {
    if (r is cmd.CmdFail) toast(r.userMessage);
    sync(true, true);
  }

  // ---------- 관계선 잇기: 시작 노드 → 방향키로 고른 노드에서 Enter ----------
  /// 관계선 잇기 중인 시작 노드(그 문서에서만 — 문서가 바뀌거나 시작 노드가 사라지면 그만)
  ({DocSession s, String id})? _rel;
  String? get relFrom {
    final r = _rel;
    if (r == null) return null;
    if (!identical(r.s, s) || r.s.nodeOf(r.id) == null) {
      _rel = null;
      return null;
    }
    return r.id;
  }

  void _startRelation(String from) {
    _rel = (s: s!, id: from);
    toast(touch ? '이을 노드를 누르세요 — 처음 노드를 다시 누르면 그만둡니다' : '이을 노드를 누르거나 방향키로 고르고 Enter — Esc는 그만두기');
    focusMap();
    chrome();
  }

  @override
  bool pickKey(KeyEvent e) {
    final from = relFrom;
    if (from == null) return false;
    final k = e.logicalKey;
    final kb = HardwareKeyboard.instance;
    final mods = kb.isAltPressed || kb.isShiftPressed || kb.isMetaPressed || kb.isControlPressed;
    // 수정 키 없는 방향키만 평소대로(노드 고르기). ⌥방향키(옮기기)·⇧방향키(범위) 등은 막는다
    if (!mods && {LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight}.contains(k)) return false;
    if (k == LogicalKeyboardKey.escape) {
      cancelRelation();
      return true;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      _finishRelation(from);
      return true;
    }
    return true; // 고르는 동안 다른 편집 키는 받지 않는다
  }

  void cancelRelation() {
    _rel = null;
    toast('관계선 잇기를 그만뒀습니다');
    chrome();
  }

  Future<void> _finishRelation(String from) async {
    final s = this.s;
    _rel = null;
    chrome();
    if (s is! WhSession || s.nodeOf(from) == null) return;
    final to = s.selection;
    if (to == from) return toast('관계선 잇기를 그만뒀습니다'); // 처음 노드를 다시 누름 = 그만두기
    // 이름은 묻지 않는다 — 선을 더블클릭하면 그 자리에서 붙인다. 이미 이어졌으면 그대로(이름을 지우지 않게)
    if (s.relations().any((r) => r.from == from && r.to == to)) return toast('이미 이어진 관계선입니다. 선을 더블클릭하면 이름을 바꿉니다.');
    final r = s.t.addRelationship(from, to);
    _cmdResult(r);
    if (r is! cmd.CmdOk) return;
    selectRelation(s.t.lastRelationship); // 이름·삭제가 바로 보이게
    toast('관계선을 이었습니다');
  }

  // ---------- 요약을 맵에서 쓰기 ----------
  /// 쓰는 중인 요약. key = 꾸밈 대상(decoTarget), tops = 묶는 토픽(범위면 형제들), deco = 이미 있는 요약 상자 id
  ({String key, List<String> tops, bool range, String? deco, String was})? summaryEdit;
  String summaryText = '';
  bool summaryComposing = false;
  String? summaryError;
  bool get _summaryDirty => summaryEdit != null && summaryText.trim() != summaryEdit!.was;

  /// 여러 선택이 같은 부모의 이어진 형제면 그 범위(떠 있는 토픽이 섞이거나 떨어져 있으면 null)
  RangeSel? multiRun() {
    final s = this.s, ids = multiIds;
    if (s is! WhSession || ids.length < 2) return null;
    final parent = s.nodeOf(ids.first)!.parent;
    if (parent == null) return null;
    final kids = [for (final n in parent.children) s.idOf(n)!];
    final at = [for (var i = 0; i < kids.length; i++) if (ids.contains(kids[i])) i];
    if (at.length != ids.length || at.last - at.first != at.length - 1 || ids.any((id) => s.floatOf(id) != null)) return null;
    return RangeSel(anchor: kids[at.first], focus: kids[at.last]);
  }

  /// ⇧⌘U·도구 막대·메뉴: 고른 토픽(또는 형제 범위)의 요약 입력란을 맵에 연다. 여러 선택은 이어진 형제일 때만 그 범위로 바꿔서
  @override
  void editSummary() {
    final s = this.s;
    if (s == null || _decoBlocked || busy() || relFrom != null || _mapSel || summaryEdit != null || !decoRelease()) return;
    if (multiActive) {
      final run = multiRun();
      if (run == null) return toast('같은 부모의 이어진 형제만 하나로 묶을 수 있습니다');
      clearMulti();
      _pickRange(run);
    }
    final t = decoTarget();
    if (t.why != null) return toast(t.why!);
    if (t.root) return toast('루트에는 요약을 쓸 수 없습니다');
    final rn = t.range ? s.rangeNodes()! : [s.selectedNode];
    final tops = [for (final n in rn) s.idOf(n)!];
    final deco = !t.range
        ? tops.first
        : (s as WhSession).ranges().where((g) => g.summary && g.from == tops.first && g.to == tops.last).firstOrNull?.id;
    final was = t.deco.summary ?? '';
    summaryEdit = (key: t.key, tops: tops, range: t.range, deco: deco, was: was);
    summaryText = was;
    summaryComposing = false;
    summaryError = null;
    chrome();
  }

  void _pickRange(RangeSel r) {
    s!.select(r.focus);
    s!.setRange(r);
    sync(false);
  }

  /// 요약 상자 누르기: 그 주인(토픽 또는 형제 범위)을 고르고 고친다
  @override
  void editSummaryAt(String decoId) {
    final s = this.s;
    if (s == null || _decoBlocked || busy() || relFrom != null || !decoRelease()) return;
    clearMulti();
    _leaveMapSel();
    final g = s is WhSession ? s.ranges().where((g) => g.id == decoId).firstOrNull : null;
    if (g != null) {
      _pickRange(RangeSel(anchor: g.from, focus: g.to));
    } else {
      if (s.nodeOf(decoId) == null) return;
      s.select(decoId);
      s.setRange(null);
      sync(false);
    }
    editSummary();
  }

  /// 입력란이 알려 주는 지금 글자. 터치 키보드는 거의 늘 조합 중이라 조합을 따지지 않는다(따지면 다른 토픽 누르기가 막힌다)
  void summaryChanged(TextEditingValue v) {
    final edited = v.text != summaryText;
    summaryText = v.text;
    summaryComposing = !touch && v.composing.isValid && !v.composing.isCollapsed;
    if (edited && summaryError != null) {
      summaryError = null;
      _notify();
    }
    if (edited) flow.backup();
  }

  /// 반영. 조합 중이거나 쓸 수 없는 글자면 false(입력란은 그대로)
  bool _commitSummary() {
    final e = summaryEdit;
    if (e == null) return true;
    if (summaryComposing) return false;
    final t = decoTarget();
    if (!_summaryHolds(e.key, e.tops)) {
      _loseSummary();
      return true;
    }
    if (t.why != null) return false;
    if (_summaryDirty) {
      final v = summaryText.trim();
      final err = decoApply(t, t.deco.copyWith(summary: () => v.isEmpty ? null : v), t.visible);
      if (err != null) {
        summaryError = err;
        _notify();
        return false;
      }
    }
    _closeSummary();
    return true;
  }

  /// 쓰기 시작한 그 토픽(구간이면 그 형제들 그대로)이 아직 대상인가 — 구간 가운데가 빠지거나 끼어들어도 아니다
  bool _summaryHolds(String key, List<String> tops) {
    final s = this.s!;
    final now = [for (final n in s.rangeNodes() ?? [s.selectedNode]) s.idOf(n)!];
    return decoTarget().key == key && listEquals(now, tops);
  }

  void _closeSummary() {
    summaryEdit = null;
    summaryError = null;
    summaryComposing = false;
    decoDraft?.reload();
    flow.backup(); // 쓰던 글자를 백업에서 뺀다
    chrome();
  }

  /// Enter·「확정」·뒤로 = 조합 중인 글자까지 반영. 입력란을 떠남([leave])은 새 포커스를 빼앗지 않고, 조합 중이면 끝난 뒤에
  void finishSummary({bool leave = false}) {
    if (summaryEdit == null) return;
    if (!leave) summaryComposing = false;
    if (_commitSummary() && !leave) focusMap();
  }

  /// 반영하지 못한 채 맵을 눌렀으면 입력란이 포커스를 되찾는다(Esc·글자가 계속 듣게). 다른 패널·창으로 갔으면 그대로
  bool get summaryKeepsFocus =>
      summaryEdit != null && !modalOpen() && !decoFocus.hasFocus && !note.hasFocus && !outline.hasFocus && !menuFocus.hasFocus;

  /// Esc·도구줄 「취소」: 원래 요약 그대로
  void cancelSummary() {
    if (summaryEdit == null) return;
    _closeSummary();
    focusMap();
  }

  /// 쓰는 사이 대상이 사라짐(다른 기기에서 지움·옮김 등): 글자는 「보존한 입력」으로
  void _loseSummary() {
    final keep = _summaryDirty && summaryText.trim().isNotEmpty;
    if (keep) orphans.add(summaryText);
    _closeSummary();
    if (keep) toast('요약을 쓰던 토픽이 바뀌어 글자를 「보존한 입력」에 남겼습니다');
  }

  // 맵 위 글자 칸(요약·관계선 이름)의 확정·취소 버튼 — 키보드가 없는 기기의 Enter·Esc
  bool get mapTexting => summaryEdit != null || relEditing != null;
  void commitMapText() => relEditing != null ? finishRelationEdit(relText) : finishSummary();
  void cancelMapText() => relEditing != null ? finishRelationEdit(null) : cancelSummary();

  /// 그 글자 칸의 자리(화면 좌표). 대상이 안 보이면 null
  Rect? mapTextRect() => switch ((relEditing, summaryEdit)) {
        (final id?, _) => switch (view.relationLabelAt(id)) {
            final at? => view.intoView(Rect.fromCenter(center: at, width: 200, height: 32)),
            null => null,
          },
        (_, final e?) => view.summaryFieldRect(e.deco, e.tops, e.range, const Size(220, 36)),
        _ => null,
      };

  /// 터치 도구줄 「범위 해제」: 외장 키보드·요약 상자로 고른 형제 범위를 푼다(범위 모드가 아닐 때)
  void clearRange() {
    s?.setRange(null);
    sync(false);
    focusMap();
  }

  // ---------- 토픽 도구 막대 ----------
  /// 지금 고른 것에 맞는 막대. 데스크톱·웹은 맵 아래 막대(TopicBar), 터치는 하단 도구줄이 함께 본다
  BarMode get barMode {
    final s = this.s;
    if (s == null || screen != Screen.editor || locked || edit.editing || edit.composing) return BarMode.hidden;
    if (mapTexting) return BarMode.text;
    if (relFrom != null) return BarMode.linking;
    if (relationSelected != null) return BarMode.relation;
    if (_mapSel) return BarMode.hidden;
    if (multiActive) return multiCount > 0 ? BarMode.multi : BarMode.hidden; // 접혀 줄어도 명령은 여러 선택 경로
    if ((s.rangeNodes()?.length ?? 0) > 1) return s is WhSession ? BarMode.range : BarMode.hidden;
    return BarMode.topic;
  }

  /// 막대 「⋯」: 우클릭과 같은 메뉴
  void barMenu(Offset global) {
    final s = this.s, ids = multiIds;
    if (s == null) return;
    final id = ids.isNotEmpty && !ids.contains(s.selection) ? ids.first : s.selection;
    contextMenu(MapPointer(nodeId: id, buttons: 0, position: view.screenRectOf(id)?.center ?? Offset.zero), global);
  }

  // ---------- 관계선 선택: 맵 선택 + 고른 관계선. 토픽처럼 ⌫·Enter·⌘C·⌘X, 아무 키는 직전 토픽으로 ----------
  String? _relSel;

  /// 고른 관계선(맵 선택일 때만, 실행 취소 등으로 사라졌으면 null)
  @override
  String? get relationSelected {
    final s = this.s, id = _relSel;
    if (!_mapSel || id == null || s is! WhSession || !s.relations().any((r) => r.id == id)) return null;
    return id;
  }

  /// 관계선 고르기(null = 맵 선택은 두고 관계선만 놓기)
  @override
  void selectRelation(String? id) {
    final s = this.s;
    if (id == null) {
      if (_relSel == null) return;
      _relSel = null;
      view.setRelationSelected(null);
      return chrome();
    }
    if (s is! WhSession || !s.relations().any((r) => r.id == id)) return;
    if (!_mapSel) selectMap();
    if (!_mapSel) return; // 편집·조합·잇기 중
    _relSel = id;
    view.setRelationSelected(id);
    focusMap();
    chrome();
  }

  @override
  void deleteRelation(String id) {
    final s = this.s;
    if (s is! WhSession || !relationAllowed()) return;
    _cmdResult(s.t.removeRelationship(id));
    selectRelation(null);
  }

  @override
  bool relationAllowed() => s is WhSession && !locked && !modalOpen() && !busy() && !edit.editing && relFrom == null && relEditing == null;

  @override
  void relationBend(String id, Offset bend) {
    final s = this.s;
    if (s is! WhSession || !relationAllowed()) return;
    _cmdResult(s.setRelationBend(id, bend));
    selectRelation(id); // 고르지 않은 선을 끌어 옮겨도 그 선을 고른다
  }

  /// 이름을 고치는 중인 관계선(그 자리 입력란 — app.dart)
  String? relEditing;
  String relText = ''; // 쓰는 중인 이름

  @override
  void editRelation(String id) {
    final s = this.s;
    if (s is! WhSession || locked || modalOpen() || busy() || edit.editing || relFrom != null) return;
    if (!s.relations().any((r) => r.id == id)) return;
    relEditing = id;
    relText = s.relations().firstWhere((r) => r.id == id).label ?? '';
    _notify();
  }

  /// 입력란 끝: text = 새 이름(비우면 이름 없음), null = 그만두기. 이름 바꾸기 한 번 = 실행 취소 한 단계
  // shortcut: 쓰는 중인 이름은 백업에 넣지 않는다 — 탭이 닫히면 그 글자만 잃는다(선은 남음). 잃으면 안 되는 글이 되면 drafts()에
  void finishRelationEdit(String? text) {
    final id = relEditing;
    if (id == null) return;
    relEditing = null;
    final s = this.s;
    final r = s is WhSession ? s.relations().where((x) => x.id == id).firstOrNull : null;
    if (text != null && r != null && (r.label ?? '') != text.trim()) _cmdResult((s as WhSession).t.addRelationship(r.from, r.to, text));
    _notify();
    focusMap();
  }

  // ---------- 떠 있는 토픽 ----------
  // 떠 있는 토픽도 다른 토픽처럼(누르면 고르기, Tab·Enter로 토픽 추가 등) — 루트의 자식 + 자기 자리(core floatPos)
  /// at = 놓을 맵 좌표(왼쪽 위). 없으면 맵 오른쪽 위. 만들고 고른 뒤 바로 제목 쓰기(글자를 치면 「떠 있는 토픽」을 바꾼다)
  void _addFloat(WhSession s, [Offset? at]) {
    if (!_floatInputOk) return;
    final b = view.layout?.bounds ?? Rect.zero;
    final p = at ?? Offset(b.right + 40, b.top);
    final r = s.t.addFloatingTopic('떠 있는 토픽', p.dx, p.dy);
    _cmdResult(r);
    if (r is cmd.CmdOk && identical(s, this.s)) edit.beginReplace();
  }

  /// 떠 있는 토픽 누르기·끌기도 맵 노드와 같은 입력 조건(조합·편집·대화상자·파일 작업 중이면 받지 않음)
  bool get _floatInputOk => !locked && !modalOpen() && !busy() && !edit.editing && !edit.composing && relFrom == null;

  @override
  bool floatAllowed() => s is WhSession && _floatInputOk;

  @override
  void floatMoved(String id, Offset at) {
    final s = this.s;
    if (s is! WhSession) return;
    if (!_floatInputOk) return view.render(edit.pending); // 받지 않으면 화면 위치도 파일 위치로 되돌린다
    _cmdResult(s.t.setFloatPos(id, at.dx, at.dy));
  }

  // ---------- 그림 ----------
  late final _assets = Assets(files.access);
  bool _imaging = false; // 한 번에 하나(C6)

  static const _imageTypes = fs.XTypeGroup(
    label: '그림',
    extensions: ['png', 'jpg', 'jpeg', 'gif', 'webp'],
    mimeTypes: ['image/png', 'image/jpeg', 'image/gif', 'image/webp'],
    uniformTypeIdentifiers: ['public.png', 'public.jpeg', 'com.compuserve.gif', 'org.webmproject.webp'],
  );

  /// 그림 대상: 시작 시점의 문서·노드·파일 연결(필수 4 — 끝날 때 바뀌었으면 넣지 않는다)
  ({DocSession s, String id, FileHandle? fh})? _imageTarget() {
    final s0 = s;
    return s0 == null ? null : (s: s0, id: s0.selection, fh: flow.handle);
  }

  /// 꾸밈 패널 「그림 넣기…」: 누른 시점의 대상으로 그림 파일 고르기 → [insertImage]
  Future<void> pickImageFile({({DocSession s, String id, FileHandle? fh})? at}) async {
    final t = at ?? _imageTarget();
    if (t == null || s != t.s || !identical(flow.handle, t.fh)) return; // 시트가 열린 사이 문서·연결이 바뀌었으면 그만
    final fs.XFile? x;
    try {
      x = await fs.openFile(acceptedTypeGroups: const [_imageTypes]);
    } catch (e) {
      return toast('그림 파일을 열지 못했습니다(${errName(e)})');
    }
    if (x == null) return;
    final size = await x.length();
    await insertImage(ImageInput(size, x.readAsBytes), at: t);
  }

  // 파일 연결 번호: 핸들 객체마다 늘어나는 번호(identityHashCode는 겹칠 수 있다 — 권장 6)
  final _linkIds = Expando<int>();
  int _nextLink = 0;

  /// 썸네일·폴더 기억의 범위(문서 + 파일 연결). 그림 미지원 플랫폼·파일 없는 문서는 null(권장 10)
  String? _imageScope() {
    final s0 = s, fh = flow.handle;
    if (s0 is WhSession) return 'wh|${s0.docId}'; // 그림이 파일 안 — 폴더·권한 없음
    if (s0 == null || fh == null || !files.access.imagesSupported) return null;
    return '${s0.docId}|${_linkIds[fh] ??= ++_nextLink}';
  }

  final _dirs = <String, DirHandle>{}; // 범위별 폴더 후보(기록·부모) — 상단 버튼이 I/O 없이 바로 권한 요청(권장 7)
  final _verified = <String, DirHandle>{}; // 범위별 「이 문서가 들어 있음」을 확인한 폴더(필수 3)

  /// 이 문서의 그림 폴더 후보: 저장된 기록 → 경로로 아는 부모(Windows·Linux). 이 문서 폴더인지는 [_verify]
  Future<DirHandle?> _docDir(DocSession s0, FileHandle fh) async {
    final fa = files.access;
    final sc0 = _imageScope();
    final mem = sc0 == null ? null : _dirs[sc0];
    if (mem != null) return mem; // 이번 실행에서 이 연결로 고른·확인한 폴더(기록 실패해도 유지 — 권장 2). 쓰기 전 _verify는 그대로
    DirHandle? d;
    try {
      d = fa.dirFromRecord(await files.store.docDir(s0.docId));
    } catch (_) {}
    d ??= fa.knownParent(fh);
    final sc = _imageScope();
    if (d != null && sc != null && _sameDoc(s0, fh)) _dirs[sc] = d;
    return d;
  }

  /// 그 폴더에 이 문서가 정말 있는가 — 다른 이름 저장 뒤 남은 옛 기록·다른 문서의 기록을 쓰지 않게(필수 3). 읽기 권한이 있어야 한다
  Future<bool> _verify(DirHandle d, FileHandle fh) async {
    final sc = _imageScope();
    if (sc != null && identical(_verified[sc], d)) return true;
    try {
      final fa = files.access;
      final ex = await fa.existing(d, fh.name);
      if (ex == null || await fa.sameEntry(ex, fh) != true) return false;
    } catch (_) {
      return false;
    }
    if (sc != null && sc == _imageScope()) _verified[sc] = d;
    return true;
  }

  bool _sameDoc(DocSession s0, FileHandle fh) => s == s0 && identical(flow.handle, fh);

  /// 문서 폴더 고르기: 안내 대화상자의 버튼 클릭 뒤 곧바로 피커(C7 — 다른 I/O보다 먼저), 그 폴더에 이 문서가 있는지 확인, 기록
  Future<DirHandle?> _chooseDocDir(DocSession s0, FileHandle fh) async {
    final a = await ask('그림 폴더 연결', '그림은 이 문서가 있는 폴더의 assets 폴더에 저장하고 거기서 읽습니다. 「${fh.name}」이 들어 있는 폴더를 골라 주세요.',
        const [Btn('취소', 'cancel'), Btn('폴더 고르기', 'pick', kind: BtnKind.primary, start: true)]);
    if (a != 'pick') return null;
    final fa = files.access;
    final DirHandle? d;
    try {
      d = await fa.pickDir();
    } catch (e) {
      toast('폴더를 고르지 못했습니다(${errName(e)})');
      return null;
    }
    if (d == null || !_sameDoc(s0, fh)) return null;
    if (!await _verify(d, fh)) {
      toast('「${d.name}」 폴더에는 이 문서(${fh.name})가 없습니다 — 문서가 있는 폴더를 골라 주세요');
      return null;
    }
    if (!_sameDoc(s0, fh)) return null; // 늦은 요청이 바뀐 문서에 옛 폴더를 기록하지 않게(C4)
    final sc = _imageScope();
    if (sc != null) _dirs[sc] = d;
    final rec = fa.dirToRecord(d);
    if (rec != null) {
      try {
        await files.store.putDocDir(s0.docId, rec);
      } catch (_) {} // 기록 실패: 이번 실행에서는 쓸 수 있다(다음 실행에 다시 묻는다)
    }
    view.images?.reset();
    return d;
  }

  /// 그림 넣기(붙여넣기·그림 넣기…): 저장 확인 → 폴더 확보 → assets/에 쓰기 → 노드 메모에 단락(실행 취소 1단계).
  /// 대상(문서·노드·파일 연결)은 시작 시점 것 — await마다 그대로인지 확인한다(C6·필수 4). 그림 쓰기가 실패하면 메모를 바꾸지 않는다
  @override
  Future<void> insertImage(ImageInput img, {({DocSession s, String id, FileHandle? fh})? at}) async {
    final t = at ?? _imageTarget();
    if (t == null || _imaging || modalOpen() || edit.editing || edit.composing) return;
    final s0 = t.s, id = t.id;
    if (!files.access.imagesSupported) return toast('이 기기에서는 아직 그림을 넣을 수 없습니다');
    if (note.open) return toast('열린 메모를 먼저 적용하세요 — 그림은 메모에 들어갑니다');
    if (router.rangeMode || (s0.rangeNodes()?.length ?? 0) > 1) return toast('범위 선택 중에는 그림을 넣을 수 없습니다 — 노드 하나를 고르세요');
    if (s0.nodeOf(id)?.virtual ?? true) return toast('파일 이름 루트에는 그림을 넣을 수 없습니다 — 맨 위에 # 제목을 두면 넣을 수 있습니다');
    if (img.size > maxImageBytes) return toast('그림이 너무 큽니다 — 20MB까지 넣을 수 있습니다');
    var fh = t.fh;
    bool alive() => s == s0 && s0.nodeOf(id) != null && !locked && identical(flow.handle, fh);
    if (!alive()) return;
    _imaging = true;
    try {
      final bytes = await img.read();
      if (bytes.length > maxImageBytes) return toast('그림이 너무 큽니다 — 20MB까지 넣을 수 있습니다');
      final ext = sniffImage(bytes);
      if (ext == null || await imageSize(bytes) == null) return toast('PNG·JPEG·GIF·WebP 그림만 넣을 수 있습니다(4천만 화소까지)');
      if (!alive()) return;
      // .whmind: 그림은 파일 안 resources/ — 폴더·저장 선행 없음
      if (s0 is WhSession) {
        final name = resourceName(bytes, ext);
        s0.resources[name] = bytes;
        final n = s0.t.nodeOf(id);
        if (n == null) return;
        final r = cmd.setNote(s0, id, joinNote(n.note, imageMarkdown(name)));
        if (r is cmd.CmdFail) toast(r.userMessage);
        sync(true, true);
        return;
      }
      if (fh == null) {
        final a = await ask('먼저 저장하세요', '그림은 이 맵 파일 옆 assets 폴더에 저장합니다. 맵을 먼저 파일로 저장할까요?',
            const [Btn('취소', 'cancel'), Btn('저장…', 'save', kind: BtnKind.primary, start: true)]);
        if (a != 'save' || !alive()) return;
        if (!await flow.saveAs() || s != s0 || s0.nodeOf(id) == null || locked) return;
        fh = flow.handle; // 새 맵 저장으로 생긴 연결만 승계
        if (fh == null) return;
      }
      final doc = fh;
      if (!flow.active) return toast('다른 탭이 이 앱을 쓰는 중이라 그림을 저장하지 않습니다');
      var dir = await _docDir(s0, doc);
      if (!alive()) return;
      if (dir != null && await files.access.dirPermission(dir, write: true, request: false) != Perm.granted) {
        final a = await ask('폴더 쓰기 허용', '그림을 저장하려면 「${dir.name}」 폴더에 쓸 권한이 필요합니다.',
            const [Btn('취소', 'cancel'), Btn('허용…', 'allow', kind: BtnKind.primary, start: true)]);
        if (a != 'allow' || !alive()) return;
        if (await files.access.dirPermission(dir, write: true, request: true) != Perm.granted) dir = null; // 다시 고르게
        view.images?.reset();
      }
      if (dir != null && !await _verify(dir, doc)) dir = null; // 옛 기록(다른 이름 저장 뒤 등) — 다시 고르게
      if (!alive()) return;
      dir ??= await _chooseDocDir(s0, doc);
      if (dir == null || !alive()) return;
      final String rel;
      try {
        rel = await _assets.save(dir, bytes, ext);
      } catch (e) {
        return toast('그림을 저장하지 못했습니다(${errName(e)}) — 맵은 바뀌지 않았습니다');
      }
      final n = s0.nodeOf(id);
      if (!alive() || n == null || edit.editing || note.open) {
        return toast('그림 파일은 저장했지만 그 사이 대상이 바뀌어 메모에 넣지 않았습니다($rel)');
      }
      final r = cmd.setNote(s0, id, joinNote(noteText(s0.text, n), imageMarkdown(rel)));
      if (r is cmd.CmdFail) toast(r.userMessage);
      sync(true, true);
    } catch (e) {
      toast('그림을 넣지 못했습니다(${errName(e)})');
    } finally {
      _imaging = false;
    }
  }

  /// 맵 썸네일 로더: 문서 폴더 → 읽기 권한(확인만, 요청하지 않음) → 이 문서 폴더인지 확인 → 읽기
  Future<ImageLoad> _loadImage(List<String> segs) async {
    final s0 = s, fh = flow.handle;
    if (s0 is WhSession) {
      final b = s0.resources[segs.join('/')];
      return b == null ? const ImageMissing() : ImageBytes(b);
    }
    if (s0 == null || fh == null) return const ImageNeedsPermission();
    final dir = await _docDir(s0, fh);
    if (dir == null) return const ImageNeedsPermission();
    if (await files.access.dirPermission(dir, write: false, request: false) != Perm.granted) return const ImageNeedsPermission();
    if (!await _verify(dir, fh)) return const ImageNeedsPermission(); // 옛 기록 — 다시 연결
    final b = await _assets.read(dir, segs);
    return b == null ? const ImageMissing() : ImageBytes(b);
  }

  /// 상단 바 「그림 폴더 연결」(사용자 동작 안): 알고 있는 폴더면 다른 I/O 없이 곧바로 읽기 권한 요청(권장 7), 아니면 폴더 고르기
  Future<void> allowImages() async {
    final s0 = s, fh = flow.handle, sc = _imageScope();
    if (s0 == null || fh == null || sc == null) return;
    final known = _dirs[sc];
    if (known != null && await files.access.dirPermission(known, write: false, request: true) == Perm.granted && await _verify(known, fh)) {
      view.images?.reset();
      return;
    }
    if (_sameDoc(s0, fh)) await _chooseDocDir(s0, fh);
  }

  bool get imagesNeedPermission => view.images?.needsPermission ?? false;

  /// 맵 패널의 레이아웃 고르기(⇧⌘L 순환과 같은 저장 경로)
  void setLayout(MapStructure st) {
    final s = this.s;
    if (s == null || st == view.structure || locked) return;
    if (s is WhSession) {
      final r = s.setStructure(st);
      if (r is cmd.CmdFail) return toast(r.userMessage);
      view.relayoutCentered(edit.pending);
    } else {
      view.setStructure(st, edit.pending);
    }
    sync(true);
    _notify();
  }

  /// 맵 패널의 선 모양 고르기(.whmind = 파일에 저장, 실행 취소 한 단계 · .md = 화면만)
  void setConnector(Connector k) {
    final s = this.s;
    if (s == null || locked) return;
    if (s is WhSession) {
      if (s.connector == k) return;
      final r = s.setConnector(k);
      if (r is cmd.CmdFail) return toast(r.userMessage);
    } else {
      view.setConnector(k, edit.pending);
    }
    sync(true);
    _notify();
  }

  // ---------- 자유 배치 ----------
  /// 자유 끌기를 놓음: 겹쳐 놓기 허용이 꺼져 있으면 빈 자리로(여러 노드면 모두 같은 만큼) 밀고, 못 찾으면 옮기지 않는다
  @override
  void freeMove(Map<String, Offset> offs) {
    final s = this.s;
    if (s is! WhSession || !view.freeActive || !_floatInputOk || offs.isEmpty) return view.render(edit.pending);
    final to = view.style.overlap ? offs : view.resolveOverlap(offs);
    if (to == null) {
      toast('빈 자리를 찾지 못해 옮기지 않았습니다. 「겹쳐 놓기 허용」을 켜면 그 자리에 둡니다.');
      return view.render(edit.pending);
    }
    final one = to.length == 1 ? to.entries.first : null;
    _cmdResult(one != null ? s.t.setOffset(one.key, one.value.dx, one.value.dy) : s.t.setOffsets({for (final e in to.entries) e.key: (dx: e.value.dx, dy: e.value.dy)}));
  }

  /// ⌥⇧+방향키: 자유 배치로 20px 옮기기(키보드 경로) — 여러 노드를 골랐으면 함께. 자유 배치가 아니거나 옮길 노드가 없으면 false(지금 키 동작)
  @override
  bool freeNudge(NavKey k) {
    final s = this.s;
    if (s is! WhSession || !view.freeActive) return false;
    final ids = view.freeMovable(multiActive ? multiIds : {s.selection});
    if (ids.isEmpty) return false;
    final d = switch (k) { NavKey.up => const Offset(0, -20), NavKey.down => const Offset(0, 20), NavKey.left => const Offset(-20, 0), NavKey.right => const Offset(20, 0) };
    freeMove({for (final id in ids) id: (view.offsetOf(id) ?? Offset.zero) + d});
    return true;
  }

  /// ⌥⌘0 정렬: 대상 = 맵 선택이면 전체, 여러 노드 선택이면 그것들, 형제 범위면 그 형제들, 아니면 지금 선택(각각 하위까지).
  /// 메뉴·패널은 tidyIds·tidyAll로 대상을 직접 넘긴다
  @override
  void tidy() {
    final s = this.s;
    if (s is! WhSession) return;
    if (mapSelected) return tidyAll();
    if (multiActive) return tidyIds(multiIds);
    final range = s.rangeNodes();
    if (range != null && range.length > 1) return tidyIds({for (final n in range) s.idOf(n)!});
    tidyIds({s.selection});
  }

  void tidyIds(Set<String> ids) => _tidy(ids);
  void tidyAll() => _tidy(null);

  void _tidy(Set<String>? ids) {
    final s = this.s;
    if (s is! WhSession || !_floatInputOk) return; // 잠금·대화상자·편집·조합·관계선 잇기 중에는 하지 않는다
    if (!view.freeActive) return toast('지금 배치에서는 정렬할 것이 없습니다(자유 배치가 꺼져 있거나 이 구조·문서에서는 쓰지 않음).');
    final r = ids == null ? s.t.clearOffsets() : s.t.clearOffsetsUnder(ids);
    if (r is cmd.CmdOk && !r.changed) return toast('이미 정렬되어 있습니다.');
    _cmdResult(r);
  }

  void resetOffset(String id) {
    final s = this.s;
    if (s is! WhSession || !view.freeActive) return;
    _cmdResult(s.t.setOffset(id, 0, 0));
  }

  void resetAllOffsets() {
    final s = this.s;
    if (s is! WhSession || !view.freeActive) return;
    _cmdResult(s.t.clearOffsets());
  }

  /// 맵 패널의 맵 설정(테마·바탕·글꼴·선 굵기·켜고 끄기). value = 이름(enum) 또는 불리언
  void setMapOption(String key, Object value) {
    final s = this.s;
    if (s == null || locked || view.style.valueOf(key) == value) return; // 이미 그 값(기본값 포함)이면 실행 취소 단계를 만들지 않는다
    if (s is! WhSession && (key == 'freeLayout' || key == 'overlap')) return; // .md에는 노드 자리를 저장할 곳이 없다
    if (s is WhSession) {
      final r = s.setLayoutValue(key, value);
      if (r is cmd.CmdFail) return toast(r.userMessage);
    } else {
      view.setMdOption(key, value, edit.pending);
    }
    sync(true);
    _notify();
  }

  /// 가지 색 직접 고르기
  Future<void> pickPalette(List<Color> now) async {
    final v = await _modal<String>(PaletteDialog(colors: now));
    if (v != null) setMapOption('palette', v);
  }

  // ---------- 내 디자인 ----------
  List<Design> designs = [];

  /// 새 맵: 「새 맵에 쓰기」로 고른 디자인, 없으면 기본. 무지개 가지는 옛 앱(기본이 꺼짐)에서도 보이게 적어 둔다
  @override
  Map<String, Object?> newMapLayout() => {
        'rainbow': true,
        for (final MapEntry(:key, :value) in (designs.where((d) => d.forNew).firstOrNull?.values ?? const <String, Object?>{}).entries)
          key: ?value,
      };

  final _designsSerial = Serial();

  Future<void> _loadDesigns() async {
    try {
      designs = decodeDesigns(await platform.loadDesigns());
    } catch (_) {} // 못 읽으면 지금 목록 그대로, 바꿀 때 다시 읽는다
    if (!_disposed) _notify();
  }

  /// 목록 바꾸기: 저장된 것을 다시 읽어 그 위에, 하나씩 차례로(겹치면 앞의 변경이 사라진다). 실패하면 알리고 그대로
  Future<void> _editDesigns(List<Design> Function(List<Design>) f) => _designsSerial.run(() => _writeDesigns(f));

  Future<void> _writeDesigns(List<Design> Function(List<Design>) f) async {
    try {
      final next = f(decodeDesigns(await platform.loadDesigns()));
      await platform.saveDesigns(encodeDesigns(next));
      designs = next;
    } catch (_) {
      toast('디자인을 이 기기에 저장하지 못했습니다. 저장 공간을 확인하고 다시 시도하세요.');
    }
    if (!_disposed) _notify();
  }

  /// 지금 맵의 디자인 값
  Map<String, Object?> _designNow() => {for (final k in designKeys) k: view.style.valueOf(k), 'connector': view.pickedConnector?.name};

  Future<void> saveDesign() async {
    if (s == null || locked) return;
    final values = _designNow(); // 이름을 쓰는 동안 바뀌지 않게 먼저
    final name = await _designName('디자인 저장', '지금 맵의 색·선·모양·글꼴을 이 기기에 저장합니다.', '내 디자인 ${designs.length + 1}', '저장');
    if (name == null) return;
    if (designs.any((d) => d.name == name) && !await _confirmReplace(name)) return;
    await _editDesigns((l) {
      final i = l.indexWhere((d) => d.name == name);
      return i < 0 ? [...l, Design(name, values)] : ([...l]..[i] = Design(name, values, forNew: l[i].forNew));
    });
  }

  Future<void> renameDesign(String old) async {
    final name = await _designName('디자인 이름 바꾸기', '새 이름을 적으세요.', old, '바꾸기');
    if (name == null || name == old) return;
    if (designs.any((d) => d.name == name) && !await _confirmReplace(name)) return;
    await _editDesigns((l) => !l.any((d) => d.name == old) ? l : [for (final d in l) if (d.name == old) d.copyWith(name: name) else if (d.name != name) d]);
  }

  Future<void> deleteDesign(String name) async {
    final a = await ask('「$name」 디자인을 지울까요?', '이미 이 디자인을 쓴 맵의 모습은 바뀌지 않습니다.', const [Btn('취소', 'cancel', start: true), Btn('지우기', 'delete', kind: BtnKind.danger)]);
    if (a == 'delete') await _editDesigns((l) => [for (final d in l) if (d.name != name) d]);
  }

  /// 새 맵에 쓰기(하나만 — 켜면 다른 것은 꺼진다)
  Future<void> toggleDesignForNew(String name) => _editDesigns((l) => [for (final d in l) d.copyWith(forNew: d.name == name && !d.forNew)]);

  Future<String?> _designName(String title, String body, String value, String ok) async {
    final n = (await askText(title, body, value, ok))?.trim();
    if (n == null || n.isEmpty) return null;
    await _loadDesigns(); // 같은 이름이 있는지는 저장된 최신 목록으로 묻는다
    return n;
  }

  Future<bool> _confirmReplace(String name) async =>
      await ask('「$name」 디자인이 이미 있습니다', '바꾸면 예전 디자인은 사라집니다.', const [Btn('취소', 'cancel', start: true), Btn('바꾸기', 'replace', kind: BtnKind.danger)]) == 'replace';

  /// 지금 맵에 적용(.whmind = 실행 취소 한 단계)
  void applyDesign(Design d) {
    final s = this.s;
    if (s == null || locked) return;
    final now = _designNow();
    if (s is WhSession) {
      final r = s.t.batch([for (final k in designKeys) if (now[k] != d.values[k]) () => s.t.setLayout(k, d.values[k])]); // 바뀌는 것만(명령마다 문서 전체를 적는다)
      if (r is cmd.CmdFail) return toast(r.userMessage);
    } else {
      view.setConnector(Connector.byName(d.values['connector']), edit.pending);
      for (final MapEntry(:key, :value) in d.values.entries) {
        if (value != now[key] && value != null && key != 'connector') view.setMdOption(key, value, edit.pending);
      }
    }
    sync(true);
    _notify();
  }

  @override
  void toggleLayout() {
    final s = this.s;
    if (s == null) return;
    final next = view.structure.next;
    if (s is WhSession) {
      // .whmind: 파일에 저장(실행 취소 대상) — 바뀌면 구독이 다시 그린다
      final r = s.setStructure(next);
      if (r is cmd.CmdFail) return toast(r.userMessage);
      view.relayoutCentered(edit.pending);
    } else {
      view.setStructure(next, edit.pending);
    }
    sync(true);
    _notify();
  }

  /// 단축키 안내(마우스로 실행한 기능에 단축키가 있으면 오른쪽 아래에 잠깐): (기능 이름, 단축키 표기). 터치 기기는 띄우지 않는다
  ({String what, String key})? keyTipMsg;
  Timer? _keyTipTimer;
  final _keyTipCount = <String, int>{};
  static final _hangul = RegExp('[가-힣]');

  /// [key]는 표기 그대로(⌘L 또는 keyLabel을 거친 Ctrl+L). 키가 아닌 안내(「더블클릭」·「빈 곳에 끌기」)·빈 값은 띄우지 않는다.
  /// 같은 단축키는 한 세션에 두 번까지(익힌 사람을 귀찮게 하지 않게)
  @override
  void keyTip(String what, String key) {
    if (touch || key.trim().isEmpty || _hangul.hasMatch(key)) return;
    final label = keyLabel(key);
    final n = _keyTipCount[label] ?? 0;
    if (n >= 2) return;
    _keyTipCount[label] = n + 1;
    keyTipMsg = (what: what.replaceAll('…', ''), key: label); // 메뉴 이름의 「…」(창이 뜬다는 표시)은 안내에서 뺀다
    _keyTipTimer?.cancel();
    _keyTipTimer = Timer(const Duration(seconds: 3), () {
      keyTipMsg = null;
      _notify();
    });
    _notify();
  }

  /// 메뉴에서 고른 항목의 단축키 안내(항목 표의 셋째 칸)
  void _menuTip(List<MenuEntry> items, String pick) {
    for (final e in items) {
      if (e != null && e.$1 == pick) return keyTip(e.$2, e.$3);
    }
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
  bool inPanel() => outline.hasFocus || note.hasFocus || decoFocus.hasFocus; // 꾸밈 패널 글자 칸의 ⌘Z는 그 칸 몫
  @override
  void flush() => flushOutline();
  @override
  void save() => flow.save();
  @override
  void saveAs() => _copyOut(() => flow.saveAs().then((ok) => ok ? _relive() : null));

  /// 실시간 맵의 사본(다른 이름 저장·클라우드에 저장·.md 내보내기): 다른 기기의 그림을 다 받은 뒤에만 — 그림 없는 사본을 성공으로 만들지 않는다
  Future<void> _copyOut(Future<void> Function() then) async {
    final live = cloudLive;
    if (live != null && !await live.imagesReady()) {
      toast('다른 기기에서 넣은 그림을 아직 받지 못했습니다. 연결을 확인한 뒤 다시 시도하세요.');
      return;
    }
    await then();
  }

  Future<void> exportMarkdown() => _copyOut(() async => flow.exportMarkdown());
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
    _poke();
    final s = this.s;
    if (_mapSel && s != null && (s.selection != _mapSelFrom || edit.editing)) _leaveMapSel(); // 다른 경로로 토픽을 고르면 맵 선택 끝
    if (s == null || !_viewReady) return;
    if (reproject) view.render(edit.pending);
    _keepInMulti(s);
    final cl = cloudLive;
    if (cl != null && s.selection != _liveSel) cl.selected([_liveSel = s.selection]); // 다른 기기 화면에 테두리
    _showSelection(scroll);
    // 맵 선택 → 아웃라인 제목 줄 강조·메모 줄 표시. 아웃라인에 포커스가 없을 때만 그 줄로 스크롤
    if (outlineOpen) outline.mark(s.selectedNode, !outline.hasFocus);
    if (edit.mode == EditMode.pending && scroll) view.scrollIntoView(pendingId);
    // 포커스가 맵 안에 있으면 선택 노드에 맞춰 입력 대상을 고른다(다른 곳에 있으면 건드리지 않음)
    final a = FocusManager.instance.primaryFocus;
    if (_mapSel) {
      if (a == edit.focusNode) router.mapFocus.requestFocus(); // 맵 선택: 글자가 숨은 토픽에 들어가지 않게
    } else if (!edit.editing && (a == edit.focusNode || a == router.mapFocus)) {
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
    if (summaryEdit case final e? when !_summaryHolds(e.key, e.tops)) _loseSummary();
    final ed = edit;
    // 이름·위치는 실제 입력 대상(편집 중이면 편집 노드)에서 구한다
    final n = s.nodeOf(ed.mode == EditMode.pending ? s.selection : ed.target) ?? s.selectedNode;
    final HintKey? panel = relFrom != null
        ? HintKey.relation
        : summaryEdit != null
        ? HintKey.summary
        : multiCount > 1
        ? HintKey.multi
        : decoFocus.hasFocus
        ? HintKey.deco
        : note.hasFocus
        ? ((note.from == NoteFrom.outline || phone) && outlineOpen ? HintKey.memo2 : HintKey.memo) // 휴대폰: 닫으면 드러난 아웃라인으로
        : outline.hasFocus
            ? (s is WhSession ? HintKey.outlineTree : (phone ? HintKey.outlinePhone : HintKey.outline2))
            : menuFocus.hasFocus
                ? HintKey.menu
                : _mapSel
                ? (relationSelected != null ? HintKey.relsel : HintKey.map)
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
      noHelp: outline.composing || note.composing || _decoComposing,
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
            : _mapSel
            ? '맵 선택됨, 아무 키나 누르면 $title${ro(title)} 돌아감'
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
  bool isFloatRoot(String id) {
    final s = a.s;
    return s is WhSession && s.floatOf(id) != null;
  }
  @override
  DocSession session() => a.s!;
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
  DocSession session() => a.s!;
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
  DocSession session() => a.s!;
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
