// 입력 라우터: 맵의 키·포인터를 앱이 먼저 받는다.
// 탐색은 MapController(화면 방향), 데이터 변경은 cmd.*, 제목 입력은 EditSession.
//
// 키 흐름(웹의 맵 capture → document bubble과 같은 순서):
//   맵 Focus(onMapKey, 입력란의 조상) → 앱 루트 Focus(onGlobalKey, 조정자가 단다) → WidgetsApp 기본 단축키 → 플랫폼(입력기·입력란)
//   handled = 웹의 preventDefault+stopPropagation, ignored = 다음으로, skipRemainingHandlers = 앱 단축키는 건너뛰고 플랫폼으로.
//
// 클립보드: 웹은 copy·cut·paste DOM 이벤트. 여기서는 ⌘C·⌘X·⌘V 키를 맵 선택 상태에서 받아 MapClipboard(기본 Flutter Clipboard)로.
//   응답은 비동기라 그동안 문서·선택·입력 상태가 바뀌었으면 뒤따르는 삭제·붙여넣기를 하지 않는다(DOM 이벤트는 한 이벤트 안이라 경합 없음).
// 웹 붙여넣기: 브라우저는 사용자 붙여넣기 동작 안에서만 클립보드를 넘긴다(navigator.clipboard.readText는 권한 창).
//   → ⌘V를 skipRemainingHandlers로 브라우저에 넘기고, 트리 붙여넣기는 실제 DOM paste 이벤트(clipboardData)에서 그 순간 선택에
//   한다(onBrowserPaste. 메뉴 붙여넣기도 같은 경로). 가상 루트(입력란 없음)도 같은 경로.
// 웹 복사·잘라내기: ⌘C·⌘X 키는 위 키 경로, 브라우저 메뉴의 복사·잘라내기는 DOM copy·cut 이벤트(onBrowserCopy).
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' hide Clip, Path, Range;

import '../doc/wh_session.dart';
import '../file/assets.dart' show ImageInput;
import '../map/edit_session.dart';
import '../map/map_view.dart';
import '../map/title_render.dart';
import 'keymap.dart';
import 'web_events_stub.dart' if (dart.library.js_interop) 'web_events_web.dart' as web;

/// 수정 키 = 맥·iOS는 ⌘, 그 밖은 Ctrl. 웹에서도 defaultTargetPlatform은 브라우저가 알려 준 OS(navigator.platform·userAgent)다
bool appleKeys() => defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS;

enum TopBarEdge { first, last }

abstract interface class RouterHost {
  /// 세션이 없으면(첫 화면) null
  DocSession? session();
  MapController get view;
  EditSession get edit;

  /// 선택·범위·접힘만 바뀐 뒤 표시 갱신(투영 다시 하기는 fold일 때만)
  void sync(bool scroll, [bool reproject = false]);
  void toast(String msg);
  void toTopBar(TopBarEdge which);
  void toggleLayout();
  void help();
  void decorate(); // ⇧⌘K 꾸밈 패널
  void toggleGantt(); // 일정 패널
  void toggleBoundary(); // ⇧⌘B 경계 켜기·끄기(범위면 범위 경계)
  void relationKey(); // ⌘L 관계선 잇기 시작
  void editSummary(); // ⇧⌘U 요약을 맵에서 쓰기·고치기
  void editSummaryAt(String decoId); // 요약 상자 누르기(MapController.summaryAt의 id)
  Future<void> relationMenu(String id, Offset global); // 관계선 메뉴(우클릭·⇧F10)
  void insertImage(ImageInput image); // 그림 붙여넣기·그림 넣기

  /// 성능 측정: 키 입력 시각
  void mark(String label);
  void toOutline(); // F6
  void openNote(); // ⌥Enter
  void toggleOutline(); // ⌘\

  /// 포커스가 아웃라인·메모 안(그곳에서는 전역 키 중 ⌘\·⌘/만)
  bool inPanel();

  /// 아웃라인·메모에서 한글 조합 중·파일 전환 잠금(맵 명령 금지)
  bool busy();

  /// 아웃라인에서 미뤄 둔 커서→선택 동기를 지금(맵이 선택을 쓰기 직전)
  void flush();
  void save();
  void saveAs();
  void openFile();

  /// 대화상자·메뉴가 열려 있다 — 전역 키를 받지 않는다
  bool modalOpen();

  /// 맵에 키보드 포커스: 빈 곳 클릭을 뗀 뒤
  void focusMap();

  /// 제목 속 링크 ⌘클릭(safeHref 통과한 주소만)
  void openLink(String url);

  /// 터치 길게 누르기 메뉴를 연다(선택 노드 대상)
  void touchMenu();

  /// 길게 누르기 「링크 열기」: 링크가 여럿이면 고르기 목록(글, 주소)
  void linkChooser(List<(String, String)> links);

  /// 관계선 잇기 중이면 그 키를 가로챈다(방향키는 평소대로 노드 고르기) — 가로챘으면 true
  bool pickKey(KeyEvent e);

  /// 떠 있는 토픽을 끌어 옮긴 뒤 새 위치(맵 좌표, 왼쪽 위)
  void floatMoved(String id, Offset at);
  /// 자유 배치 자리 옮기기(노드별 새 오프셋 — 여러 노드면 실행 취소 한 단계)
  void freeMove(Map<String, Offset> offs);
  void tidy();
  bool freeNudge(NavKey k);
  bool floatAllowed();

  /// 빈 곳 더블클릭(화면 좌표): 떠 있는 토픽 추가(.whmind)
  void floatAt(Offset local);

  /// 꾸밈 패널 글자 칸 초안을 지금 대상에 반영(선택을 바꾸기 전). 반영할 수 없으면 false
  bool decoRelease();

  /// 맵 우클릭 메뉴(노드면 그 노드, 빈 곳이면 맵 메뉴). global = 화면 좌표
  void contextMenu(MapPointer p, Offset global);

  /// 관계선 잇기 중 노드 누르기 = 끝 노드로 확정. 처리했으면 true
  bool relationPick(String id);

  /// 노드 끌어 옮기기: 시작해도 되는가 · 놓으면 parent의 index번째로
  bool dragAllowed(String id);
  void dropNode(String id, DropAt at);

  /// 토픽을 빈 곳에 놓음 = 떼어서 그 자리에 띄우기(.whmind)
  void detachNode(String id, Offset at);

  /// 맵 선택(배경을 눌러 토픽 선택을 푼 상태): 들어가기 · 지금 그 상태인가 · 직전 토픽 다시 고르기
  void selectMap();
  bool get mapSelected;
  void reselect();

  /// 상자 선택(여러 노드): 개수(2개 이상일 때만 여러 노드), 들어 있나, 풀기, 한 번에 지우기
  int get multiCount;

  /// 상자 선택이 살아 있나(보이는 노드가 1개 이하로 줄었어도 — 키는 그 선택 경로로)
  bool get multiActive;
  bool inMulti(String id);
  void clearMulti();
  void foldMulti(); // 여러 선택·형제 범위 모두 접기·펼치기
  void deleteMulti();
  Set<String> get multiIds;

  /// ⌘A 전체 · ⌥⌘A 형제 · ⇧⌥⌘A 자식을 여러 노드 선택으로
  void selectScope(PickScope k);

  /// 관계선 더블클릭: 그 자리에서 이름 고치기
  void editRelation(String id);

  /// 마우스로 실행한 기능의 단축키 안내(기능 이름, 단축키)
  void keyTip(String what, String key);

  /// 관계선 선택(맵 선택의 한 갈래): 고른 관계선 · 고르기(null = 놓기) · 지우기
  String? get relationSelected;
  void selectRelation(String? id);
  void deleteRelation(String id);

  /// 관계선 몸통 끌기: 놓으면 저장(실행 취소 한 단계) · 지금 끌 수 있는가
  void relationBend(String id, Offset bend);
  bool relationAllowed();

  /// 상자 선택을 시작해도 되나(.whmind, 입력·조합·대화상자·잇기 중이 아님) · 상자가 바뀜(done = 놓음)
  bool marqueeAllowed();

  /// ⌘클릭: 그 노드를 여러 노드 선택에 넣거나 뺀다(처음이면 지금 선택 노드와 함께)
  void toggleMulti(String id);
  void marquee(Set<String> ids, {required bool add, required bool done});

  /// 할 일: id면 그 노드 완료↔미완료(체크 상자 누르기), 없으면 선택 노드를 없음→할 일→완료→없음(⇧⌘X)
  void toggleCheck([String? id]);
}

/// 터치 도구줄·길게 누르기 메뉴: 선택 상태 동작. 각각 같은 키의 경로로 간다
enum TouchAct { child, sibling, edit, note, deco, up, down, left, right, delete, undo, redo, parent, fold, copy, cut, paste, range, link, relation, summary, boundary, todo }

/// 터치 도구줄 — 제목 편집 중 동작: 확정(Enter)·취소(Esc)·줄바꿈(⇧Enter)·확정 후 자식(Tab)
enum TouchEdit { commit, cancel, newline, commitChild }

/// 맵 선택 상태 클립보드(text/plain). 테스트는 가짜로 바꾼다
abstract interface class MapClipboard {
  Future<String?> read();

  /// 클립보드 그림(지원하는 플랫폼만 — 아니면 null)
  Future<ImageInput?> readImage();
  Future<void> write(String text);
}

class SystemMapClipboard implements MapClipboard {
  const SystemMapClipboard();
  @override
  Future<String?> read() async => (await Clipboard.getData(Clipboard.kTextPlain))?.text;
  /// macOS만: 북마크 채널의 clipboardImage(macos/Runner/MainFlutterWindow.swift). 그 밖 플랫폼은 1차 범위 밖(null)
  @override
  Future<ImageInput?> readImage() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return null;
    final b = await const MethodChannel('woohey_mindmap/bookmarks').invokeMethod<Uint8List>('clipboardImage');
    return b == null ? null : ImageInput(b.length, () async => b);
  }
  @override
  Future<void> write(String text) => Clipboard.setData(ClipboardData(text: text));
}

const _copyFailed = '이 노드를 복사하지 못했습니다.';
final _arrows = {
  LogicalKeyboardKey.arrowUp: NavKey.up,
  LogicalKeyboardKey.arrowDown: NavKey.down,
  LogicalKeyboardKey.arrowLeft: NavKey.left,
  LogicalKeyboardKey.arrowRight: NavKey.right,
};
final _modifiers = {
  LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight, LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight, //
  LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight,
};
/// 한꺼번에 고르기 범위: 전체(루트 빼고) · 지금 토픽과 그 형제 · 지금 토픽의 자식
enum PickScope { all, siblings, children }

bool _isModifier(LogicalKeyboardKey k) => _modifiers.contains(k);

bool _isEnter(LogicalKeyboardKey k) => k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter;

class InputRouter {
  final RouterHost h;
  final bool apple;
  final MapClipboard clipboard;

  /// 웹이면 ⌘V를 브라우저 붙여넣기로(armed 입력란 경유). 테스트에서 바꿀 수 있다
  final bool browserPaste;

  /// 맵 컨테이너: 입력란의 조상. 가상 루트처럼 입력란을 걸 수 없으면 이것이 포커스를 갖는다
  final FocusNode mapFocus = FocusNode(debugLabel: 'map');
  bool _emptyDown = false;
  bool _toggleGesture = false; // 지금 누름이 ⌘클릭 넣고 빼기였다

  /// 터치 범위 선택 모드: 노드 탭이 ⇧클릭(같은 부모의 형제까지 범위). 길게 누르기 메뉴·도구줄 「범위 끝」으로 끈다
  bool rangeMode = false;

  InputRouter(this.h, {bool? apple, MapClipboard? clipboard, bool? browserPaste})
    : apple = apple ?? appleKeys(),
      clipboard = clipboard ?? const SystemMapClipboard(),
      browserPaste = browserPaste ?? kIsWeb {
    if (this.browserPaste) {
      web.onPaste(onBrowserPaste);
      web.onCopyCut(onBrowserCopy);
    }
  }

  void dispose() => mapFocus.dispose();

  DocSession get _s => h.session()!;
  HardwareKeyboard get _kb => HardwareKeyboard.instance;
  bool get _mod => apple ? _kb.isMetaPressed : _kb.isControlPressed;

  /// 이 키가 부르는 바꿀 수 있는 명령(keymap — 도움말에서 바꾼 키)
  Cmd? _cmd(KeyEvent e, [Iterable<Cmd>? among]) => keymap.match(e, apple: apple, among: among);
  static const _fileCmds = {Cmd.save, Cmd.saveAs, Cmd.open};

  /// 저장·다른 이름으로 저장·열기: 어디서든(제목 입력·아웃라인·메모 안에서도) 전역 키로 간다
  bool _isFileKey(KeyEvent e) => _cmd(e, _fileCmds) != null;
  /// 정렬(⌥⌘0): keymap이 자리(물리 키)로도 본다 — macOS 웹은 ⌥를 누르면 논리 키가 「º」가 된다
  bool _isTidyKey(KeyEvent e) => keymap.hits(Cmd.tidy, e, apple: apple);
  bool _isHelpKey(KeyEvent e) => keymap.hits(Cmd.help, e, apple: apple);

  /// 맵이 키 입력 대상이고 제목 편집 중이 아닌가
  bool _mapActive() => mapFocus.hasFocus && !h.edit.editing && !h.mapSelected; // 맵 선택(숨은 토픽)에는 클립보드·지연 잘라내기를 걸지 않는다

  /// 명령 결과를 반영한다. 원문이 바뀌었으면(거부가 아니면) 참
  bool _run(cmd.CmdResult r) {
    if (r is cmd.CmdFail) h.toast(r.userMessage);
    h.sync(true);
    return r is! cmd.CmdFail;
  }

  /// 범위 모드를 켜거나 끌 때마다 늘린다 — 늦게 끝난 잘라내기가 다른(새) 범위 모드를 끄지 않게
  int _rangeEpoch = 0;

  /// 범위 모드에서 지우거나 잘라내면 모드를 끝낸다(실제로 지워졌을 때만)
  void _endRange() {
    if (!rangeMode) return;
    rangeMode = false;
    _rangeEpoch++;
    h.sync(false);
  }

  // ---------- 키 ----------
  /// 맵 Focus의 onKeyEvent
  KeyEventResult onMapKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final edit = h.edit;
    if (h.session() == null || _isFileKey(e)) return KeyEventResult.ignored; // 전역 처리로(입력란 안이어도)
    if (edit.editing) {
      // 제목 편집 중 ⌘/: 초안을 확정하지 않고 도움말(닫으면 같은 편집으로). 한글 조합 중에는 무시
      if (_isHelpKey(e)) {
        if (!edit.composing && !h.modalOpen()) h.help();
        return KeyEventResult.handled;
      }
      if (_isEnter(e.logicalKey) && !_kb.isShiftPressed && e is! KeyRepeatEvent && !edit.composing) h.mark('commit');
      return edit.onKeyDown(e);
    }
    // 대화상자·메뉴가 열려 있으면 맵 키 없음. 포커스를 가져가지 않는 터치 메뉴가 열린 동안 armed 입력란에 글자도 안 들어가게 handled
    if (h.modalOpen()) return KeyEventResult.handled;
    if (e.logicalKey == LogicalKeyboardKey.escape && (h.view.cancelDrag?.call() ?? false)) return KeyEventResult.handled; // 끄는 중 Esc = 끌기 취소
    if (h.pickKey(e)) return KeyEventResult.handled;
    // armed 입력란의 한글 조합은 입력란이 받는다(첫 글자 = 제목 새로 쓰기). 조합을 끝낸 키를 누르고 있는 동안·
    // Enter·Tab 길게 누르기(반복)는 명령이 아니다(확정 직후 빈 형제 입력란이 열리지 않게)
    final sw = edit.swallow(e);
    if (sw != null) return sw;
    if (h.busy()) return KeyEventResult.ignored; // 아웃라인·메모 조합 중 맵 명령 금지
    // ⌥⌘0 정렬: 맵 선택 다시 고르기·여러 선택 풀기보다 먼저. 편집·대화상자·관계선 잇기·조합은 위에서 걸렀다
    if (_isTidyKey(e)) {
      if (e is! KeyRepeatEvent) h.tidy();
      return KeyEventResult.handled;
    }
    // 맵 선택 상태: 토픽에 작동하는 키는 직전 토픽을 다시 고르기만(그 키 동작은 하지 않는다).
    // 실행 취소·저장·확대·도움말·아웃라인·레이아웃·꾸밈 패널 같은 전역 키는 그대로
    if (h.mapSelected && !_isModifier(e.logicalKey)) {
      // 관계선을 골랐으면: ⌫·Delete 삭제, Enter·F2 이름. 붙일 자리가 정해지지 않아 복사·잘라내기는 없다. 그 밖의 키는 아래 규칙(직전 토픽으로)
      final rel = h.relationSelected, k = e.logicalKey;
      if (rel != null) {
        if (_isMenuKey(e)) {
          final at = h.view.relationLabelAt(rel);
          if (at != null && e is KeyDownEvent) h.relationMenu(rel, h.view.toGlobal?.call(at) ?? at);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
          if (e is! KeyRepeatEvent) h.deleteRelation(rel);
          return KeyEventResult.handled;
        }
        if (!_mod && (_isEnter(k) || k == LogicalKeyboardKey.f2)) {
          if (e is! KeyRepeatEvent) h.editRelation(rel);
          return KeyEventResult.handled;
        }
      }
      if (_cmd(e, Cmd.mapWide) != null) return KeyEventResult.ignored;
      h.reselect();
      return KeyEventResult.handled;
    }
    return _mapKey(e);
  }

  /// ⇧F10·메뉴 키
  bool _isMenuKey(KeyEvent e) =>
      e.logicalKey == LogicalKeyboardKey.contextMenu || (e.logicalKey == LogicalKeyboardKey.f10 && _kb.isShiftPressed && !_mod && !_kb.isAltPressed);

  /// 선택 상태 키
  KeyEventResult _mapKey(KeyEvent e) {
    const done = KeyEventResult.handled;
    final s = _s;
    final mod = _mod, alt = _kb.isAltPressed, shift = _kb.isShiftPressed;
    final key = e.logicalKey;
    final range = s.range != null && (s.rangeNodes()?.length ?? 0) > 1 ? s.range : null;
    final c = _cmd(e, const {Cmd.selectAll, Cmd.selectSiblings, Cmd.selectChildren, Cmd.insertParent, Cmd.note, Cmd.fold});
    // ⇧F10·메뉴 키 = 선택 토픽 메뉴(우클릭과 같다 — 떼어서 띄우기·맵에 붙이기의 키보드 경로). 여러 선택이면 여러 선택 메뉴(풀기 전에)
    if (_isMenuKey(e)) {
      final ids = h.multiIds;
      final id = ids.isNotEmpty && !ids.contains(s.selection) ? ids.first : s.selection; // 접어서 다 숨었으면 지금 선택
      final at = h.view.menuAnchor(id);
      if (at != null && e is KeyDownEvent) h.contextMenu(MapPointer(nodeId: id, buttons: 0, position: h.view.screenRectOf(id)!.center), at);
      return done;
    }
    // ⌘A 전체 · ⌥⌘A 형제 · ⇧⌥⌘A 자식(⇧⌘A는 브라우저 탭 검색이라 쓰지 않는다)
    final scope = switch (c) { Cmd.selectAll => PickScope.all, Cmd.selectSiblings => PickScope.siblings, Cmd.selectChildren => PickScope.children, _ => null };
    if (scope != null) {
      if (e is! KeyRepeatEvent) h.selectScope(scope);
      return done;
    }
    // 상자 선택: ⌫·Delete = 모두 지우기, ⌘C·⌘X = 모두 복사·잘라내기(선택 유지), Esc = 풀기, 그 밖의 키는 풀고 지금 노드에(꾸밈 등은 한 노드)
    if (h.multiActive && !_isModifier(key)) {
      if (key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) {
        if (e is! KeyRepeatEvent) h.deleteMulti();
        return done;
      }
      if (mod && !alt && !shift && (key == LogicalKeyboardKey.keyC || key == LogicalKeyboardKey.keyX)) {
        if (e is KeyRepeatEvent) return done;
        key == LogicalKeyboardKey.keyC ? _copy() : _cutMulti();
        return done;
      }
      // 고른 토픽 모두에: 접기, 전역 키(할 일·경계·꾸밈 패널·실행 취소·확대…)는 선택을 둔 채로 앱 루트가 받는다
      final all = _cmd(e);
      if (all == Cmd.fold) {
        if (e is! KeyRepeatEvent) h.foldMulti();
        return done;
      }
      if (all != null && Cmd.global.contains(all)) return KeyEventResult.ignored;
      // 자유 배치 ⌥⇧+방향키 = 고른 토픽 모두 20px(선택 유지). 자유 배치가 아니면 아래 평소 동작(선택을 풀고 지금 노드에)
      final nudge = _arrows[key];
      if (nudge != null && alt && shift && !mod) {
        if (!h.decoRelease()) return done;
        h.mark('move');
        if (h.freeNudge(nudge)) return done;
      }
      h.clearMulti();
      if (key == LogicalKeyboardKey.escape) return done;
    }
    final arrow = _arrows[key];
    if (arrow != null && !mod) {
      if (!h.decoRelease()) return done; // 꾸밈 패널에 반영하지 못한 글자가 있으면 대상을 바꾸지 않는다
      h.mark(
        alt
            ? 'move'
            : shift
            ? 'range'
            : 'nav',
      );
      if (alt && shift && h.freeNudge(arrow)) return done; // 자유 배치: ⌥⇧+방향키 = 20px 옮기기
      if (alt) {
        _structure(arrow, range);
        return done;
      }
      if (shift) {
        if (arrow == NavKey.up || arrow == NavKey.down) {
          final r = extendRange(s, arrow == NavKey.up ? -1 : 1);
          if (r != null) s.setRange(r);
          h.sync(true);
        }
        return done;
      }
      final id = h.view.nav(arrow);
      if (id != null) {
        s.select(id);
      } else if (s.range != null) {
        s.setRange(null);
      }
      h.sync(true);
      return done;
    }
    if (c == Cmd.insertParent) {
      h.mark('add');
      h.edit.beginPending(PendingHow.parent); // ⌘Enter 부모 삽입(XMind)
      return done;
    }
    if (c == Cmd.note) {
      h.openNote(); // ⌥Enter 메모
      return done;
    }
    // ⌥. 접기·펼치기(맥에서 ⌥.는 '≥' 글자라 keymap이 자리로도 본다)
    if (c == Cmd.fold) {
      if (range != null) {
        if (e is! KeyRepeatEvent) h.foldMulti();
        return done;
      }
      if (!s.toggleFold(s.selection)) return done;
      h.sync(true, true);
      return done;
    }
    if (mod && !alt) {
      if (_isEnter(key)) return done;
      if (key == LogicalKeyboardKey.keyC) {
        _copy();
        return done;
      }
      if (key == LogicalKeyboardKey.keyX && !shift) {
        _cut(); // ⇧⌘X는 할 일(전역 키)
        return done;
      }
      if (key == LogicalKeyboardKey.keyV) return _paste();
      return KeyEventResult.ignored; // ⌘Z·줌·레이아웃 등 전역 키는 onGlobalKey
    }
    if (key == LogicalKeyboardKey.tab) {
      if (shift) {
        h.toTopBar(TopBarEdge.last);
        return done;
      }
      h.mark('add');
      h.edit.beginPending(PendingHow.child);
      return done;
    }
    if (key == LogicalKeyboardKey.f6) {
      h.toOutline();
      return done;
    }
    if (_isEnter(key)) {
      final meta = _kb.isMetaPressed, ctrl = _kb.isControlPressed;
      if (alt || meta || ctrl) return done;
      h.mark('add');
      h.edit.beginPending(shift ? PendingHow.before : PendingHow.after);
      return done;
    }
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.f2) {
      if (!_canEdit()) return done;
      h.edit.beginAppend();
      return done;
    }
    if (key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) {
      if (e is KeyRepeatEvent) return done; // 길게 눌러도 삭제 1회
      h.mark('delete');
      _run(range != null ? cmd.removeRange(s, range) : cmd.remove(s, s.selection));
      return done;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (s.range != null) {
        s.setRange(null);
        h.sync(false);
        return done;
      }
      h.toTopBar(TopBarEdge.first);
      return done;
    }
    // 글자: 가상 루트(파일명)는 제목을 쓸 수 없다
    final ch = e.character;
    if (ch != null && ch.length == 1 && !alt && !_canEdit()) return done;
    return KeyEventResult.ignored;
  }

  bool _canEdit() {
    final s = _s;
    final n = s.selectedNode;
    if (n.virtual && !(s.untitled && s.text.trim().isEmpty)) {
      h.toast(cmd.MSG.virtualRoot);
      return false;
    }
    return true;
  }

  // ⌥↑↓ 순서, ⌥←→ 화면 방향 기준 꺼내기·넣기(왼쪽 가지는 반대)
  void _structure(NavKey key, RangeSel? range) {
    final s = _s;
    final left = h.view.has(s.selection) && h.view.isLeft(s.selection);
    final k = left && (key == NavKey.left || key == NavKey.right) ? (key == NavKey.left ? NavKey.right : NavKey.left) : key;
    final r = range != null
        ? switch (k) {
            NavKey.up => cmd.moveRangeUp(s, range),
            NavKey.down => cmd.moveRangeDown(s, range),
            NavKey.left => cmd.outdentRange(s, range),
            NavKey.right => cmd.indentRange(s, range),
          }
        : switch (k) {
            NavKey.up => cmd.moveUp(s, s.selection),
            NavKey.down => cmd.moveDown(s, s.selection),
            NavKey.left => cmd.outdent(s, s.selection),
            NavKey.right => cmd.indent(s, s.selection),
          };
    _run(r);
  }

  /// 앱 루트 Focus의 onKeyEvent(맵 밖 상단 바에서도): 실행 취소·레이아웃·줌·도움말·파일. 편집 세션 안의 ⌘Z는 입력란 몫
  KeyEventResult onGlobalKey(KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final edit = h.edit;
    if (_isFileKey(e)) {
      // 기본 동작(브라우저 페이지 저장·열기)은 늘 막는다
      if (e is KeyRepeatEvent || h.modalOpen() || edit.composing || h.busy()) return KeyEventResult.handled;
      final f = _cmd(e, _fileCmds);
      if (f == Cmd.open) {
        h.openFile();
      } else if (h.session() != null) {
        f == Cmd.saveAs ? h.saveAs() : h.save();
      }
      return KeyEventResult.handled;
    }
    final s = h.session();
    if (s == null || h.modalOpen()) return KeyEventResult.ignored;
    if (edit.editing || edit.composing || h.busy()) return KeyEventResult.ignored;
    final c = _cmd(e, Cmd.global);
    if (c == null) return KeyEventResult.ignored;
    // 아웃라인·메모 안: 실행 취소는 그 편집기가, 그 밖 전역 키는 아웃라인·도움말만
    if (h.inPanel() && c != Cmd.outline && c != Cmd.help) return KeyEventResult.ignored;
    switch (c) {
      case Cmd.outline:
        h.toggleOutline();
      case Cmd.undo || Cmd.redo:
        final redo = c == Cmd.redo;
        h.mark(redo ? 'redo' : 'undo');
        if (redo ? cmd.redo(s) : cmd.undo(s)) h.sync(true);
      case Cmd.layout:
        h.toggleLayout();
      case Cmd.relation:
        h.relationKey();
      case Cmd.boundary:
        h.toggleBoundary();
      case Cmd.summary:
        if (e is! KeyRepeatEvent) h.editSummary();
      case Cmd.todo:
        h.toggleCheck();
      case Cmd.deco:
        h.decorate();
      case Cmd.gantt:
        h.toggleGantt();
      case Cmd.zoomIn:
        h.view.zoom(0.1);
      case Cmd.zoomOut:
        h.view.zoom(-0.1);
      case Cmd.fit:
        h.view.fit();
      case Cmd.help:
        h.help();
      case Cmd.save || Cmd.saveAs || Cmd.open || Cmd.note || Cmd.insertParent || Cmd.fold || Cmd.selectAll || Cmd.selectSiblings || Cmd.selectChildren || Cmd.tidy:
        return KeyEventResult.ignored; // 위(파일 키)·맵 키가 받는다
    }
    return KeyEventResult.handled;
  }

  // ---------- 포인터(MapView 콜백) ----------
  /// 누름. true면 MapView가 빈 곳 드래그로 화면을 옮긴다
  bool onPointerDown(MapPointer p) {
    h.flush(); // 아웃라인 타이핑 직후 클릭: 그 커서 노드를 먼저 선택에 반영(이 클릭이 그 뒤에 선택을 바꾼다)
    _emptyDown = false;
    final edit = h.edit;
    // 한글 조합 중(제목 입력란·아웃라인·메모)에는 맵 클릭을 받지 않는다: 미확정 글자를 확정하거나 같은 입력란을
    // 다른 노드에 쓰지 않게, 아웃라인 조합 중 맵 명령이 끼지 않게
    if (h.session() == null || edit.composing || h.busy()) return false;
    if ((p.buttons & kSecondaryButton) != 0) return false; // 우클릭: 메뉴·박스 선택 없음
    final id = p.nodeId;
    // ⌘클릭(제목 속 링크 글자가 아닌 곳): 그 노드를 여러 노드 선택에 넣고 빼기. 링크 글자 위 ⌘클릭은 지금처럼 링크 열기(onClick)
    _toggleGesture = false;
    final toggle = id != null && p.link == null && p.check == null && _mod && !_kb.isShiftPressed && !_kb.isAltPressed;
    if (toggle) {
      // 편집 중이면 먼저 끝낸다(그 뒤에 받을 수 있는지 본다)
      if (edit.editing && !edit.finish(FinishHow.blur)) return false;
      if (h.marqueeAllowed()) {
        if (!h.decoRelease()) return false;
        h.toggleMulti(id);
        _toggleGesture = true; // 이 누름의 뗌·클릭·더블클릭도 넣고 빼기로(⌘를 먼저 놓아도)
        return false;
      }
    }
    // 상자 선택: 빈 곳 누름(⇧ 없이)·밖의 노드 누름이면 푼다. 안의 노드를 누르면 끌어서 함께 옮길 수 있게 둔다(떼면 onClick이 푼다)
    if (id == null ? !_kb.isShiftPressed : !h.inMulti(id)) h.clearMulti();
    if (id == null) {
      // 빈 곳(확장 버튼 포함): 브라우저에서는 맵 컨테이너가 포커스를 가져가 입력란이 blur된다 → 같은 규칙으로 끝내고,
      // 뗀 뒤 맵 입력 대상으로(onPointerUp)
      if (edit.editing) edit.finish(FinishHow.blur);
      _emptyDown = true;
      return true;
    }
    if ((p.buttons & kPrimaryButton) == 0) return false;
    if (edit.editing && !edit.finish(FinishHow.blur)) return false; // 진행 중 편집은 blur 규칙으로 종료(거부되면 그대로)
    if (!h.decoRelease()) return false; // 꾸밈 패널에 쓰던 글자는 지금 노드에 먼저(검증 실패면 선택 유지)
    if (h.relationPick(id)) return false; // 관계선 잇기: 누른 노드로 잇는다(마우스·터치)
    final s = _s;
    if (h.mapSelected) h.reselect(); // 맵 선택 중 토픽 누르기 = 그 토픽 고르기(아래에서)
    h.mark('click');
    final r = _kb.isShiftPressed || rangeMode ? rangeTo(s, id) : null;
    if (r != null) {
      s.setRange(r);
    } else {
      s.select(id);
    }
    h.sync(false);
    final n = s.nodeOf(s.selection);
    if (n != null && n.virtual && !(s.untitled && s.text.trim().isEmpty)) {
      mapFocus.requestFocus();
    } else {
      edit.arm(true);
    }
    return false;
  }

  void onPointerUp(MapPointer p) {
    if (!_emptyDown) return;
    _emptyDown = false;
    h.focusMap();
  }

  /// 움직이지 않은 클릭: 확장 버튼·링크
  void onClick(MapPointer p) {
    // 빈 배경 클릭(끌지 않음) = 토픽 선택 풀기(맵 선택). 터치 탭도 같다
    if (p.nodeId == null && p.expander == null && p.check == null && h.session() != null && !h.edit.composing && !h.busy() && !h.modalOpen()) {
      // 관계선 위면 그 관계선 고르기(토픽처럼), 아니면 맵 선택
      final rel = (p.buttons & kPrimaryButton) != 0 || p.buttons == 0 ? h.view.relationAt(p.position) : null;
      final sum = rel == null ? h.view.summaryAt(p.position) : null;
      if (sum != null) return h.editSummaryAt(sum); // 요약 상자 = 그 자리에서 고치기
      if (rel != null) {
        h.selectRelation(rel);
      } else {
        h.selectMap();
        h.selectRelation(null);
      }
    }
    if (p.nodeId != null && p.check == null && !_mod && !_toggleGesture) h.clearMulti(); // 상자 선택 안의 노드를 끌지 않고 누르기만 하면 그 노드 하나로(⌘클릭은 넣고 빼기)
    final edit = h.edit;
    // 조합 중(제목 입력란·아웃라인·메모)에는 펼치기·링크 열기도 받지 않는다
    if (h.session() == null || edit.composing || h.busy()) return;
    final ck = p.check;
    if (ck != null) {
      if (edit.editing && !edit.finish(FinishHow.blur)) return;
      h.toggleCheck(ck);
      return;
    }
    final ex = p.expander;
    if (ex != null) {
      // 편집 중이면 먼저 확정(blur 규칙). 거부되면 접지 않는다(편집 대상이 숨거나 입력이 다른 노드에 붙지 않게)
      if (edit.editing && !edit.finish(FinishHow.blur)) return;
      if (ex != pendingId && _s.toggleFold(ex)) h.sync(false, true);
      return;
    }
    // 제목 속 링크: 클릭은 선택, ⌘클릭만 연다(http·https·mailto)
    final link = p.link;
    if (link == null || !_mod) return;
    openHref(link);
  }

  /// 제목 속 링크 주소를 연다: safeHref를 통과한 주소만(⌘클릭·터치 「링크 열기」 같은 규칙)
  void openHref(String link) {
    final url = safeHref(link);
    if (url != null) {
      h.openLink(url);
    } else {
      h.toast('이 링크는 열 수 없습니다. http·https·mailto 주소만 엽니다.');
    }
  }

  void onDoubleClick(MapPointer p) {
    if (_mod || _toggleGesture) return; // ⌘클릭 두 번은 넣고 빼기(편집·떠 있는 토픽 아님)
    if (!h.decoRelease()) return; // 꾸밈 패널 글자를 반영할 수 없으면 다른 노드 편집을 시작하지 않는다
    final id = p.nodeId;
    // 관계선 위 더블클릭: 그 선 이름을 그 자리에서(대화상자 없이). 토픽 위면 위에 그려진 이름 상자만
    final rel = p.expander == null && (p.buttons & kPrimaryButton) != 0 ? h.view.relationAt(p.position, labelOnly: id != null) : null;
    if (rel != null) return h.editRelation(rel);
    if (id == null) {
      if (h.view.summaryAt(p.position) != null) return; // 요약 상자: 첫 클릭이 입력란을 연다
      // 빈 곳(확장 버튼 밖) 주 버튼 더블클릭: 떠 있는 토픽
      if (p.expander == null && (p.buttons & kPrimaryButton) != 0) h.floatAt(p.position);
      return;
    }
    // 앞의 누름이 편집을 끝내지 못했으면(거부·조합 중) 그 입력을 그대로 둔다. 아웃라인·메모 조합 중에도 편집 시작 안 함
    final edit = h.edit;
    if (h.session() == null || edit.editing || edit.composing || h.busy()) return;
    _s.select(id);
    h.sync(false);
    if (_canEdit()) edit.beginAppend();
  }

  /// 터치 길게 누르기: 누름(onPointerDown)이 그 노드를 선택(범위 모드면 범위 끝으로)한 뒤에만 메뉴
  void onLongPress(MapPointer p) {
    final s = h.session(), edit = h.edit;
    if (s == null || p.nodeId == null || s.selection != p.nodeId || edit.editing || edit.composing || h.busy() || h.modalOpen()) return;
    h.touchMenu();
  }

  /// 터치 도구줄·메뉴의 선택 상태 동작: 키와 같은 명령·거부 알림(루트 삭제 등). 편집·조합 중·대화상자·잠금이면 무시
  void touch(TouchAct a) {
    final s = h.session(), edit = h.edit;
    if (s == null || edit.editing || edit.composing || h.modalOpen() || h.busy()) return;
    if (h.mapSelected && a != TouchAct.undo && a != TouchAct.redo && a != TouchAct.deco) return h.reselect(); // 키와 같다
    h.flush(); // 아웃라인 타이핑 직후라도 커서 노드 기준으로(+ 버튼과 같다)
    final range = s.range != null && (s.rangeNodes()?.length ?? 0) > 1 ? s.range : null;
    switch (a) {
      case TouchAct.child:
        edit.beginPending(PendingHow.child); // Tab
      case TouchAct.sibling:
        edit.beginPending(PendingHow.after); // Enter(루트면 자식)
      case TouchAct.parent:
        edit.beginPending(PendingHow.parent); // ⌘Enter(범위면 범위째)
      case TouchAct.edit:
        if (_canEdit()) edit.beginAppend(); // Space·F2
      case TouchAct.note:
        h.openNote(); // ⌥Enter
      case TouchAct.deco:
        h.decorate(); // ⇧⌘K
      case TouchAct.up:
        _structure(NavKey.up, range); // ⌥↑
      case TouchAct.down:
        _structure(NavKey.down, range);
      case TouchAct.left:
        _structure(NavKey.left, range); // ⌥← 화면 방향(왼쪽 가지는 반대)
      case TouchAct.right:
        _structure(NavKey.right, range);
      case TouchAct.delete:
        // 지우면 범위 모드 끝(연달아 누른 삭제가 다음 노드를 범위처럼 지우지 않게). 거부(루트 등)면 그대로
        if (_run(range != null ? cmd.removeRange(s, range) : cmd.remove(s, s.selection))) _endRange(); // Delete
      case TouchAct.undo:
        if (cmd.undo(s)) h.sync(true); // ⌘Z
      case TouchAct.redo:
        if (cmd.redo(s)) h.sync(true); // ⇧⌘Z
      case TouchAct.fold:
        if (h.multiActive || range != null) return h.foldMulti();
        if (s.toggleFold(s.selection)) h.sync(true, true); // ⌥.
      case TouchAct.copy:
        _copy();
      case TouchAct.cut:
        // 범위 모드에서 시작한 잘라내기가 실제로 지웠을 때만, 그 범위 모드가 그대로면 끝
        final epoch = rangeMode ? _rangeEpoch : null;
        _cut(() {
          if (epoch == _rangeEpoch) _endRange();
        });
      case TouchAct.paste:
        _paste();
      case TouchAct.range:
        rangeMode = !rangeMode;
        _rangeEpoch++;
        if (rangeMode) h.toast('범위 선택: 같은 부모의 형제를 탭하면 범위가 늘어납니다.');
        h.sync(false);
      case TouchAct.relation:
        h.relationKey(); // ⌘L — 그다음 이을 노드를 누른다
      case TouchAct.summary:
        h.editSummary();
      case TouchAct.boundary:
        h.toggleBoundary();
      case TouchAct.todo:
        h.toggleCheck();
      case TouchAct.link:
        // 하드웨어는 ⌘클릭(onClick). 터치는 링크 하나면 바로, 여럿이면 고르기
        final links = titleLinks(s.selectedNode);
        if (links.length == 1) {
          openHref(links.single.$2);
        } else if (links.length > 1) {
          h.linkChooser(links);
        }
    }
  }

  /// 터치 도구줄의 편집 중 동작
  void touchEdit(TouchEdit a) {
    final edit = h.edit;
    if (h.session() == null || !edit.editing || h.modalOpen()) return;
    switch (a) {
      case TouchEdit.commit:
        edit.endComposing(); // 외장 Shift를 누르고 있어도 줄바꿈이 아니라 확정(⇧Enter 특례는 입력기 완료 동작만)
        edit.finish(FinishHow.enter);
      case TouchEdit.cancel:
        edit.cancel();
      case TouchEdit.newline:
        edit.newline();
      case TouchEdit.commitChild:
        edit.endComposing();
        edit.finish(FinishHow.tab);
    }
  }

  /// + 버튼(AddHandles 콜백): Tab·Enter와 같은 pending 경로
  void addFromHandle(PendingHow how) {
    if (h.busy()) return; // 아웃라인·메모 조합 중 맵 명령 금지
    h.flush(); // 아웃라인 타이핑 직후라도 커서 노드 기준으로
    final edit = h.edit;
    if (edit.editing && !edit.finish(FinishHow.blur)) return;
    if (!h.decoRelease()) return; // 쓰던 요약·꾸밈 글자는 지금 토픽에 먼저(걸리면 그대로)
    edit.beginPending(how);
    switch (how) {
      case PendingHow.child:
        h.keyTip('자식 추가', 'Tab');
      case PendingHow.after:
        h.keyTip('형제 추가', 'Enter');
      case PendingHow.before:
        h.keyTip('위 형제 추가', '⇧Enter');
      case PendingHow.parent:
        h.keyTip('부모 삽입', '⌘Enter');
    }
  }

  // ---------- 클립보드: 맵 선택 상태에서만. 편집 중이면 입력란 기본 ----------
  String? _copyText() {
    final s = _s;
    if (s is WhSession && !s.exact) return null; // 원문 좌표가 없는 투영: 복사·잘라내기 거부(지우지 않는다)
    if (h.multiActive) return _multiText(s);
    final range = s.range != null && (s.rangeNodes()?.length ?? 0) > 1 ? s.range : null;
    try {
      return range != null ? cmd.copyRange(s, range) : cmd.copy(s, s.selection);
    } catch (_) {
      return null;
    }
  }

  /// 여러 선택: 골라진 토픽마다 하위·메모·꾸밈째 원문(조상과 함께 골라진 것은 조상 안에), 문서 순서로 잇는다.
  /// 다시 읽어 최상위 개수가 다르면(깊이가 섞여 계층이 바뀌는 경우) null — 다른 모양으로 붙지 않게
  String? _multiText(DocSession s) {
    final ids = h.multiIds;
    final tops = <String>[];
    void walk(MNode n) {
      final id = s.idOf(n);
      if (id != null && ids.contains(id)) return tops.add(id);
      n.children.forEach(walk);
    }

    walk(s.tree);
    final out = StringBuffer();
    for (final id in tops) {
      final t = cmd.copy(s, id);
      if (t == null) return null;
      out.write(t);
    }
    final text = out.toString();
    final back = readClip(text);
    return back is ClipNodes && back.nodes.length == tops.length ? text : null;
  }

  /// 여러 선택 잘라내기: 클립보드에 넣은 뒤 선택이 그대로면 모두 지운다(실행 취소 1회)
  void _cutMulti() {
    if (!_mapActive() || h.busy()) return;
    final t = _copyText();
    if (t == null) return h.toast(_copyFailed);
    final s = _s, rev = s.rev, ids = h.multiIds;
    clipboard.write(t).then((_) {
      if (h.session() == s && s.rev == rev && setEquals(h.multiIds, ids) && _mapActive() && !h.busy() && !h.modalOpen()) h.deleteMulti();
    }, onError: (Object _) => h.toast(_copyFailed));
  }

  /// 선택(범위면 범위째)을 클립보드에
  void _copy() {
    if (!_mapActive() || h.busy()) return;
    final t = _copyText();
    if (t == null) return h.toast(_copyFailed);
    clipboard.write(t).catchError((Object _) => h.toast(_copyFailed));
  }

  /// 지금 상태(세션·원문 rev·선택·범위)를 기억하고, 비동기 클립보드 응답 뒤 그대로이며 맵 선택 상태인지 확인하는 함수
  bool Function() _unchanged() {
    final s = _s, rev = s.rev, id = s.selection, range = s.range;
    return () =>
        h.session() == s && s.rev == rev && s.selection == id && s.range == range && _mapActive() && !h.edit.composing && !h.busy() && !h.modalOpen();
  }

  // 잘라내기 = 복사 + 삭제(실행 취소 1회). 클립보드에 넣지 못했으면 지우지 않는다. 기다리는 동안 상태가 바뀌었으면 지우지 않는다(복사는 됨)
  void _cut([VoidCallback? removed]) {
    if (!_mapActive() || h.busy()) return;
    final t = _copyText();
    if (t == null) return h.toast(_copyFailed);
    final s = _s;
    final range = s.range != null && (s.rangeNodes()?.length ?? 0) > 1 ? s.range : null;
    final id = s.selection;
    final same = _unchanged();
    clipboard.write(t).then((_) {
      if (!same()) return;
      h.mark('delete');
      if (_run(range != null ? cmd.removeRange(s, range) : cmd.remove(s, id))) removed?.call();
    }, onError: (Object _) => h.toast(_copyFailed));
  }

  KeyEventResult _paste() {
    if (!_mapActive() || h.busy()) return KeyEventResult.handled;
    // 웹: 입력란(armed)이든 가상 루트(맵 컨테이너)든 브라우저 paste 이벤트로 → onBrowserPaste(Clipboard API 권한 창 없음)
    if (browserPaste) return KeyEventResult.skipRemainingHandlers;
    final s = _s;
    final id = s.selection;
    final same = _unchanged();
    void into(String? t) {
      if (same()) _pasteInto(s, id, t ?? '');
    }

    // 그림이 있으면 그림(글자보다 우선), 없으면 글자
    clipboard.readImage().then((img) {
      if (img == null) return clipboard.read().then(into, onError: (Object _) => into(''));
      if (same()) h.insertImage(img);
    }, onError: (Object _) => clipboard.read().then(into, onError: (Object _) => into('')));
    return KeyEventResult.handled;
  }

  /// 웹 DOM paste 이벤트: 맵 선택 상태면 그 순간 선택에 붙이고 true(브라우저 기본 붙여넣기를 막는다).
  /// 편집 중·아웃라인·메모·대화상자면 false(포커스된 입력란 기본 동작)
  bool onBrowserPaste(String text, [ImageInput? image]) {
    if (!_clipActive()) return false;
    if (image != null) {
      h.insertImage(image);
    } else {
      _pasteInto(_s, _s.selection, text);
    }
    return true;
  }

  /// DOM 클립보드 이벤트를 맵이 받을 때: 키와 같은 조건(맵 선택 상태·조합 아님·대화상자 없음·잠금 없음)
  bool _clipActive() => h.session() != null && _mapActive() && !h.edit.composing && !h.busy() && !h.modalOpen();

  /// 웹 DOM copy·cut 이벤트(브라우저 메뉴의 복사·잘라내기). 맵 선택 상태가 아니면 false(브라우저 기본 동작).
  /// 맞으면 true(기본 동작을 막는다): setData로 하위 트리 원문을 넣고, cut은 넣었을 때만 지운다(실행 취소 1회).
  /// ⌘C·⌘X 키는 _mapKey가 처리해 keydown 기본 동작이 막히므로 이 이벤트가 따로 오지 않는다(중복 없음)
  bool onBrowserCopy(bool cut, bool Function(String text) setData) {
    if (!_clipActive()) return false;
    final t = _copyText();
    if (t == null || !setData(t)) {
      h.toast(_copyFailed);
      return true;
    }
    if (!cut) return true;
    if (h.multiActive) {
      h.deleteMulti(); // 브라우저 메뉴 잘라내기도 여러 선택째
      return true;
    }
    final s = _s;
    final range = s.range != null && (s.rangeNodes()?.length ?? 0) > 1 ? s.range : null;
    h.mark('delete');
    _run(range != null ? cmd.removeRange(s, range) : cmd.remove(s, s.selection));
    return true;
  }

  void _pasteInto(DocSession s, String id, String text) {
    h.mark('paste');
    _run(cmd.paste(s, id, text));
  }
}
