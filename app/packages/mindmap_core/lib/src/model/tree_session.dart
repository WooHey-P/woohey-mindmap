// 트리 원본 세션: .whmind 문서 하나의 편집 상태. 노드 id는 불변이라 승계 로직이 없다.
// 명령 = 트리를 직접 바꾸고 불변식 확인 → 이력 한 단계(전후 스냅샷 + 전후 선택·범위). 텍스트 패치·재파싱 안전망은 없다.
// 접힘(E1): 사용자가 접고 펼친 것은 문서(파일·dirty)에 들어가지만 실행 취소 이력에는 넣지 않는다.
//   선택 때 숨은 노드를 보이려고 펼치는 것은 화면용 `revealed`(문서 불변).
// dirty: 저장한 문서 글자와 지금 글자 비교 → 실행 취소로 저장 상태에 돌아오면 깨끗. mutationRev는 비동기 무효화용(단조 증가).
import 'dart:math';

import '../doc/commands.dart' show CmdResult, CmdOk, CmdFail, MSG;
import '../doc/session.dart' show RangeSel, currentRange;
import 'doc.dart';
import 'invariants.dart';
import 'json.dart';
import 'ops.dart';

enum TReason { cmd, undo, redo, fold, restore, remote }

class DocChange {
  final int rev;
  final TReason reason;
  final String? focusId;
  const DocChange(this.rev, this.reason, this.focusId);
}

class _Step {
  final String before, after;
  final String selBefore, selAfter;
  final RangeSel? rangeBefore, rangeAfter;
  const _Step(this.before, this.after, this.selBefore, this.selAfter, this.rangeBefore, this.rangeAfter);
}

/// style 안에서 앱이 바꾸는 키 — 나머지는 모르는 키로 보존
const knownStyleKeys = {'fill', 'shape', 'branch'};

/// 떠 있는 토픽 자리(루트의 자식이고 style.float {x, y}가 있을 때만). 없으면 null
({double x, double y})? floatPos(TNode n) {
  if (n.parent == null || n.parent!.parent != null) return null;
  final f = n.style?['float'];
  if (f is! Map) return null;
  final x = f['x'], y = f['y'];
  return x is num && y is num && x.isFinite && y.isFinite ? (x: x.toDouble(), y: y.toDouble()) : null;
}

final _isoDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// 'YYYY-MM-DD'이고 실제 있는 날짜인가(2026-02-30 아님)
bool isIsoDate(String v) {
  final m = _isoDate.firstMatch(v);
  if (m == null) return false;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final t = DateTime.utc(y, mo, d);
  return t.year == y && t.month == mo && t.day == d;
}

/// 일정(날짜만 — style.schedule {start?, end?}, 'YYYY-MM-DD'). 하나만 있어도 된다. 없거나 손상이면 null(손상 값은 보존만)
({String? start, String? end})? scheduleOf(TNode n) {
  final f = n.style?['schedule'];
  if (f is! Map) return null;
  String? d(Object? v) => v is String && isIsoDate(v) ? v : null;
  final s = d(f['start']), e = d(f['end']);
  return s == null && e == null ? null : (start: s, end: e);
}

/// 자유 배치 자리(style.offset {dx, dy} — 자동 배치 자리에서 하위째 옮긴 거리, 루트·떠 있는 토픽 제외). 없거나 손상이면 null
({double dx, double dy})? nodeOffset(TNode n) {
  if (n.parent == null || floatPos(n) != null) return null;
  final f = n.style?['offset'];
  if (f is! Map) return null;
  final dx = f['dx'], dy = f['dy'];
  return dx is num && dy is num && dx.isFinite && dy.isFinite ? (dx: dx.toDouble(), dy: dy.toDouble()) : null;
}

/// 부모가 바뀔 때: 떠 있는 자리·자유 배치 자리를 버린다(옛 자리 부활 막기). 실제로 지웠으면 true
bool _unfloat(TNode n) {
  final st = n.style;
  if (st == null || (st['float'] == null && st['offset'] == null)) return false;
  final s = {...st}
    ..remove('float')
    ..remove('offset');
  n.style = s.isEmpty ? null : s;
  return true;
}

final _blankRe = RegExp(r'^[ \t\r\n]*$');
bool _blank(String s) => _blankRe.hasMatch(s);
const _empty = CmdFail('empty-title', MSG.rejected);
CmdFail _fail(String reason, String msg) => CmdFail(reason, msg);

class TreeSession {
  /// 로컬 백업·최근 파일 키(파일 핸들 단위). 문서 안 documentId와 다르다
  final String docId;
  String get name => _name;
  String _name;
  bool get untitled => _untitled;
  bool _untitled;
  bool readOnly;

  TDoc get doc => _doc;
  TDoc _doc;

  /// 변경 번호(문서가 바뀔 때마다 1씩, 되돌리지 않는다 — 비동기 응답 낡음 판정)
  int get rev => _rev;
  int _rev = 0;

  /// 다른 기기가 접고 펼친 것만 반영한 때는 세지 않는 변경 번호 — 그때는 끌기를 버리거나 화면을 옮기지 않는다
  int get editRev => _rev - _remoteFolds;
  int _remoteFolds = 0;

  String get selection => _selection;
  late String _selection;
  RangeSel? get range => _range;
  RangeSel? _range;

  /// 화면용으로 펼친 접힌 노드(파일·dirty 무관)
  final revealed = <String>{};

  final _undo = <_Step>[];
  final _redo = <_Step>[];
  String _saved;
  ({int rev, String fp})? _fpCache;
  final _listeners = <void Function(DocChange c)>[];

  TreeSession(TDoc doc, {String? docId, required String name, bool untitled = false, this.readOnly = false, bool savedNow = true})
      : docId = docId ?? newId('s_'),
        _doc = doc..migrateFloating(),
        _name = name,
        _untitled = untitled,
        _saved = savedNow ? fingerprint(doc) : '' {
    _selection = doc.root.id;
  }

  // ---------- 조회 ----------
  TNode get tree => _doc.root;
  TNode? nodeOf(String id) => _doc.byId(id);
  String idOf(TNode n) => n.id;
  TNode get selectedNode => nodeOf(_selection) ?? tree;

  List<int>? pathOf(String id) {
    final n = nodeOf(id);
    if (n == null) return null;
    final p = <int>[];
    for (var x = n; x.parent != null; x = x.parent!) {
      p.insert(0, x.index);
    }
    return p;
  }

  String get fp {
    final c = _fpCache;
    if (c != null && c.rev == _rev) return c.fp;
    final f = fingerprint(_doc);
    _fpCache = (rev: _rev, fp: f);
    return f;
  }

  bool get dirty => fp != _saved;

  /// 화면에서 접혀 보이는 노드(문서 접힘 중 화면용으로 펼친 것 제외)
  Set<String> get folded => {
        for (final n in _doc.nodes)
          if (n.folded && n.children.isNotEmpty && !revealed.contains(n.id)) n.id,
      };

  bool isFolded(TNode n) => n.folded && n.children.isNotEmpty && !revealed.contains(n.id);

  void Function() subscribe(void Function(DocChange c) f) {
    _listeners.add(f);
    return () => _listeners.remove(f);
  }

  void _emit(TReason r, String? focus) {
    if (_quiet > 0) {
      _held = true;
      return;
    }
    for (final f in [..._listeners]) {
      f(DocChange(_rev, r, focus));
    }
  }

  // ---------- 선택·범위·접기 ----------
  bool select(String id) {
    if (nodeOf(id) == null) return false;
    _selection = id;
    _range = null;
    revealPath(id);
    return true;
  }

  List<TNode>? rangeNodes([Object? r = currentRange]) => _rangeNodes(identical(r, currentRange) ? _range : r as RangeSel?);

  List<TNode>? _rangeNodes(RangeSel? r) {
    final a = r == null ? null : nodeOf(r.anchor);
    final b = r == null ? null : nodeOf(r.focus);
    if (a == null || b == null || a.parent == null || !identical(a.parent, b.parent)) return null;
    final sibs = a.parent!.children;
    final x = sibs.indexOf(a), y = sibs.indexOf(b);
    return sibs.sublist(min(x, y), max(x, y) + 1);
  }

  bool setRange(RangeSel? r) {
    if (r == null) {
      _range = null;
      return true;
    }
    if (_rangeNodes(r) == null) return false;
    _range = r.anchor == r.focus ? null : r;
    _selection = r.focus;
    revealPath(r.focus);
    return true;
  }

  /// 사용자 접기·펼치기(문서 변경 — dirty·백업, 이력 밖). 선택이 접힌 하위에 있으면 접힌 노드로
  bool toggleFold(String id) {
    final n = nodeOf(id);
    if (n == null || n.children.isEmpty || readOnly) return false;
    if (isFolded(n)) {
      n.folded = false;
      revealed.remove(id);
    } else {
      n.folded = true;
      revealed.remove(id);
      final sel = nodeOf(_selection);
      if (sel != null && n.isAncestorOf(sel)) _selection = id;
      if (_range != null && _range!.focus != _selection) _range = null;
    }
    _rev++;
    _emit(TReason.fold, id);
    return true;
  }

  /// id를 숨기는 조상을 화면에서만 펼친다
  bool revealPath(String id) {
    var changed = false;
    for (var a = nodeOf(id)?.parent; a != null; a = a.parent) {
      if (a.folded && revealed.add(a.id)) changed = true;
    }
    return changed;
  }

  /// 화면에서만 id를 펼친다(파일의 folded 불변). 펼쳤으면 true
  bool peek(String id) {
    final n = nodeOf(id);
    if (n == null || !isFolded(n)) return false;
    revealed.add(id);
    return true;
  }

  void unpeek(String id) => revealed.remove(id);

  // ---------- 명령 공통 ----------
  /// 트리를 바꾸는 f를 실행: 실패·불변식 위반이면 원래대로. f는 (바뀌었나, 명령 뒤 선택)을 돌려준다
  CmdResult _run(({bool changed, String focus})? Function() f, {RangeSel? keep, String fail = MSG.rejected}) {
    if (readOnly) return _fail('read-only', '읽기 전용 문서입니다.');
    final before = encodeContent(_doc);
    final selB = _selection, rangeB = _range;
    final ({bool changed, String focus})? r;
    try {
      r = f();
    } catch (e) {
      _restore(before);
      return _fail('$e', fail);
    }
    if (r == null) {
      _restore(before);
      return _fail('rejected', fail);
    }
    if (!r.changed) {
      if (keep != null && _rangeNodes(keep) != null) setRange(keep);
      return CmdOk(false, r.focus);
    }
    final revealedB = {...revealed};
    final String after;
    try {
      // 재색인·불변식·직렬화까지 준비 구간 — 어느 단계든 실패하면 문서·선택·범위·화면 펼침을 모두 되돌린다
      _doc.reindex();
      _doc.dropDangling();
      final bad = checkInvariants(_doc);
      if (bad != null) throw ContentError(bad);
      checkJsonDepth(docToJson(_doc));
      after = encodeContent(_doc);
      _selection = nodeOf(r.focus) != null ? r.focus : _doc.root.id;
      _range = keep != null && _rangeNodes(keep) != null && keep.anchor != keep.focus ? keep : null;
      if (_range != null) _selection = _range!.focus;
      revealPath(_selection);
    } catch (e) {
      _restore(before);
      _selection = selB;
      _range = rangeB;
      revealed
        ..clear()
        ..addAll(revealedB);
      return _fail(e is ContentError ? e.message : '$e', fail);
    }
    _undo.add(_Step(before, after, selB, _selection, rangeB, _range));
    _redo.clear();
    _rev++;
    _emit(TReason.cmd, _selection);
    return CmdOk(true, _selection);
  }

  void _restore(String content) {
    _doc = decodeContent(content);
  }

  /// 스냅샷으로 돌아가되, 지금도 있는 노드의 접힘은 지금 값 유지(접기는 이력 밖, E1)
  void _jump(String content, String sel, RangeSel? range, TReason reason) {
    final keepFold = {for (final n in _doc.nodes) n.id: n.folded};
    _doc = decodeContent(content);
    for (final n in _doc.nodes) {
      final f = keepFold[n.id];
      if (f != null) n.folded = f;
    }
    _selection = nodeOf(sel) != null ? sel : _doc.root.id;
    _range = range != null && _rangeNodes(range) != null && range.focus == _selection ? range : null;
    revealPath(_selection);
    _rev++;
    _emit(reason, _selection);
  }

  bool undo() {
    if (_undo.isEmpty || readOnly) return false;
    final s = _undo.removeLast();
    if (selective) {
      // 다시 실행은 원래 편집이 아니라 이번 되돌리기가 실제로 바꾼 만큼만(다른 기기 편집과 겹쳐 건너뛴 칸은 다시 하지 않는다)
      return _selective(s.after, s.before, s.selBefore, s.rangeBefore, TReason.undo,
          (old, now) => _redo.add(_Step(now, old, s.selBefore, s.selAfter, s.rangeBefore, s.rangeAfter)), () => _undo.add(s));
    }
    _redo.add(s);
    _jump(s.before, s.selBefore, s.rangeBefore, TReason.undo);
    return true;
  }

  bool redo() {
    if (_redo.isEmpty || readOnly) return false;
    final s = _redo.removeLast();
    if (selective) {
      return _selective(s.before, s.after, s.selAfter, s.rangeAfter, TReason.redo,
          (old, now) => _undo.add(_Step(old, now, s.selBefore, s.selAfter, s.rangeBefore, s.rangeAfter)), () => _redo.add(s));
    }
    _undo.add(s);
    _jump(s.after, s.selAfter, s.rangeAfter, TReason.redo);
    return true;
  }

  // ---------- 실시간(3단계) ----------
  /// 실시간 맵: 되돌리기는 스냅숏 복원이 아니라 「내 편집 중 아직 살아 있는 칸만」(조건 연산, 판정은 서버 순서에서)
  bool selective = false;

  /// 마지막 선택적 되돌리기·다시 실행의 연산(조건 포함)과 이 기기에서 건너뛴 수. 실시간 층이 diff 대신 이것을 보낸다
  List<Op>? get liveOps => _liveOps;
  List<Op>? _liveOps;
  int liveSkipped = 0;

  /// 그 단계의 from→to 차이를 지금 문서에 조건부로. 접힘·화면 펼침은 지금 것 유지.
  /// 적용되면 실제 효과(전·후 스냅숏)를 effect로 반대쪽 이력에 넣고, 거절되면 keep으로 원래 자리에 되돌린다
  bool _selective(String from, String to, String sel, RangeSel? range, TReason reason, void Function(String old, String now) effect, void Function() keep) {
    final a = decodeContent(from);
    final ops = guarded(a, diffDocs(a, decodeContent(to)));
    final r = applyBatch(_doc, ops);
    _liveOps = r == null ? const [] : ops;
    liveSkipped = r == null ? ops.length : r.skipped;
    if (r == null) {
      keep(); // 지금 문서에선 불변식을 어김(다른 기기 편집과 겹침) — 아무것도 바꾸지 않고 이력도 그대로
      return false;
    }
    effect(encodeContent(_doc), encodeContent(r.doc));
    _replace(r.doc, sel, range, reason);
    return true;
  }

  /// 원격 반영 때 화면에 남길 토픽(앱이 채움 — 입력 중이거나 여럿 고른 것)
  Iterable<String> Function()? remoteKeep;

  /// 다른 기기 편집 반영: 이력은 그대로, 접힘은 원격 그대로(선택·입력 중인 자리만 화면에서 펼쳐 둔다), 선택·범위는 남아 있는 만큼 유지(선택이 지워졌으면 가장 가까운 남은 조상)
  void applyRemote(TDoc next) {
    var sel = _selection;
    for (TNode? n = nodeOf(sel); n != null && next.byId(n.id) == null; n = n.parent) {
      sel = n.parent?.id ?? next.root.id;
    }
    _replace(next, sel, _range, TReason.remote);
  }

  void _replace(TDoc next, String sel, RangeSel? range, TReason reason) {
    final was = {for (final n in _doc.nodes) n.id: n.folded};
    if (reason == TReason.remote && diffDocs(_doc, next).isEmpty) _remoteFolds++;
    _doc = next; // 되돌리기 결과(applyBatch)는 이미 지금 접힘 그대로다
    _selection = nodeOf(sel) != null ? sel : _doc.root.id;
    _range = range != null && _rangeNodes(range) != null && range.focus == _selection ? range : null;
    if (reason == TReason.remote) {
      revealed.removeWhere((id) => was[id] != nodeOf(id)?.folded); // 다른 기기가 접기를 바꾼 토픽은 화면 예외를 거둔다
      [_selection, ...?remoteKeep?.call()].forEach(revealPath);
    } else {
      revealPath(_selection);
    }
    _rev++;
    _emit(reason, _selection);
  }

  int _quiet = 0; // batch 안: 알림을 모았다가 끝에 한 번(실시간 연산 묶음 = 바깥 batch 하나)
  bool _held = false;

  /// 여러 명령을 실행 취소 한 단계로(여러 토픽에 같은 꾸밈·할 일 등). 하나라도 실패하면 모두 되돌리고 그 실패를 돌려준다.
  /// 알림은 끝에 한 번 — 안쪽 명령마다 내면 실시간 맵이 중간 상태를 따로 보낸다
  CmdResult batch(Iterable<CmdResult Function()> cmds) {
    if (readOnly) return _fail('read-only', '읽기 전용 문서입니다.');
    _quiet++;
    try {
      return _batch(cmds);
    } finally {
      if (--_quiet == 0 && _held) {
        _held = false;
        _emit(TReason.cmd, _selection);
      }
    }
  }

  CmdResult _batch(Iterable<CmdResult Function()> cmds) {
    final n0 = _undo.length;
    final before = encodeContent(_doc);
    final selB = _selection, rangeB = _range;
    final redoB = [..._redo]; // 실패하면 다시 실행 이력도 그대로
    for (final c in cmds) {
      final r = c();
      if (r is! CmdFail) continue;
      if (_undo.length > n0) {
        _undo.removeRange(n0, _undo.length);
        _jump(before, selB, rangeB, TReason.cmd);
      }
      _redo
        ..clear()
        ..addAll(redoB);
      return r;
    }
    if (_undo.length == n0) return CmdOk(false, _selection);
    final after = _undo.last.after;
    _undo.removeRange(n0, _undo.length);
    // 안쪽 명령은 저마다 고친 노드로 선택을 옮긴다 — 묶음은 고르던 토픽 그대로(다시 실행도)
    if (nodeOf(selB) != null) {
      _selection = selB;
      _range = rangeB != null && _rangeNodes(rangeB) != null ? rangeB : null;
    }
    _undo.add(_Step(before, after, selB, _selection, rangeB, _range));
    return CmdOk(true, _selection);
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  // ---------- 명령 ----------
  CmdResult rename(String id, String title) {
    final n = nodeOf(id);
    if (n == null) return _fail('unknown-node', MSG.unknown);
    if (_blank(title)) return _empty;
    final t = title.replaceAll('\r', '');
    return _run(() {
      if (n.title == t) return (changed: false, focus: id);
      nodeOf(id)!.title = t;
      return (changed: true, focus: id);
    });
  }

  CmdResult setNote(String id, String md) {
    if (nodeOf(id) == null) return _fail('unknown-node', MSG.unknown);
    final t = md.replaceAll('\r', '').replaceFirst(RegExp(r'\n+$'), '');
    return _run(() {
      final n = nodeOf(id)!;
      if (n.note == t) return (changed: false, focus: id);
      n.note = t;
      return (changed: true, focus: id);
    }, fail: MSG.note);
  }

  CmdResult setChecked(String id, bool? checked) {
    if (nodeOf(id) == null) return _fail('unknown-node', MSG.unknown);
    return _run(() {
      final n = nodeOf(id)!;
      if (n.checked == checked) return (changed: false, focus: id);
      n.checked = checked;
      return (changed: true, focus: id);
    });
  }

  /// 일정 바꾸기(둘 다 null = 지우기). 시작이 종료보다 늦으면 거부. 한 번 = 실행 취소 한 단계
  CmdResult setSchedule(String id, String? start, String? end) {
    if (nodeOf(id) == null) return _fail('unknown-node', MSG.unknown);
    if ((start != null && !isIsoDate(start)) || (end != null && !isIsoDate(end))) return _fail('bad-date', '날짜 형식이 맞지 않습니다(YYYY-MM-DD).');
    if (start != null && end != null && start.compareTo(end) > 0) return _fail('bad-range', '시작 날짜가 종료 날짜보다 늦습니다.');
    return _run(() {
      final n = nodeOf(id)!;
      final old = scheduleOf(n);
      if (old?.start == start && old?.end == end && (old != null || n.style?['schedule'] == null)) return (changed: false, focus: id);
      final rest = {for (final e in (n.style ?? const <String, Object?>{}).entries) if (e.key != 'schedule') e.key: e.value};
      final next = start == null && end == null ? null : {'start': ?start, 'end': ?end};
      n.style = next == null && rest.isEmpty ? null : {...rest, 'schedule': ?next};
      return (changed: true, focus: id);
    });
  }

  /// 노드 꾸밈 한 번(제목·스타일·경계·요약을 함께 — 꾸밈 시트 적용 = 실행 취소 한 단계)
  CmdResult decorate(String id, {String? title, Map<String, Object?>? style, String? Function()? boundary, String? Function()? summary}) {
    if (nodeOf(id) == null) return _fail('unknown-node', MSG.unknown);
    if (title != null && _blank(title)) return _empty;
    return _run(() {
      final n = nodeOf(id)!;
      final before = encodeContent(_doc);
      if (title != null) n.title = title.replaceAll('\r', '');
      if (style != null) {
        // 알려진 키(fill·shape·branch)만 style 인자로 바꾸고, 같은 맵의 모르는 키는 그대로
        final next = {for (final e in (n.style ?? const {}).entries) if (!knownStyleKeys.contains(e.key)) e.key: e.value};
        for (final e in style.entries) {
          if (knownStyleKeys.contains(e.key) && e.value != null) next[e.key] = e.value;
        }
        n.style = next.isEmpty ? null : next;
      }
      if (boundary != null) {
        final label = boundary();
        final old = _doc.boundaryOf(id);
        if (label == null) {
          _doc.boundaries.removeWhere((b) => b['node'] == id);
        } else if (old != null) {
          old['label'] = label; // 같은 객체·id 유지(모르는 키 보존)
        } else {
          _doc.boundaries.add({'id': newId('b_'), 'node': id, 'label': label});
        }
      }
      if (summary != null) {
        final label = summary();
        final old = _doc.summaryOf(id);
        if (label == null) {
          _doc.summaries.removeWhere((s) => s['parent'] == id);
        } else if (old != null) {
          old['label'] = label;
        } else {
          _doc.summaries.add({'id': newId('s_'), 'parent': id, 'label': label});
        }
      }
      return (changed: encodeContent(_doc) != before, focus: id);
    });
  }

  /// 문서 배치 설정(layout 맵의 한 키) 바꾸기 — 실행 취소 대상. 같은 값이면 바뀐 것 없음
  CmdResult setLayout(String key, Object? value) => _run(() {
        if (_doc.layout[key] == value) return (changed: false, focus: _selection);
        _doc.layout = {..._doc.layout, key: value};
        return (changed: true, focus: _selection);
      });

  // ---------- 형제 구간 요약·범위, 관계선, 떠 있는 토픽(모두 실행 취소 대상) ----------
  /// 같은 부모의 형제 구간 from..to에 범위(boundary)·요약(summary)을 두거나 지운다. 함수가 null을 주면 지움, 함수 자체가 null이면 그대로
  CmdResult setRangeDeco(String parentId, String fromId, String toId, {String? Function()? boundary, String? Function()? summary}) {
    final probe = {'parent': parentId, 'from': fromId, 'to': toId};
    if (_doc.rangeOf(probe) == null) return _fail('bad-range', '같은 부모의 이어진 형제만 묶을 수 있습니다.');
    bool same(Map<String, Object?> e) => TDoc.isRange(e) && e['parent'] == parentId && e['from'] == fromId && e['to'] == toId;
    return _run(() {
      var changed = false;
      void apply(List<Map<String, Object?>> list, String prefix, String? Function()? want) {
        if (want == null) return;
        final v = want();
        final i = list.indexWhere(same);
        if (v == null) {
          if (i >= 0) {
            list.removeAt(i);
            changed = true;
          }
          return;
        }
        if (i >= 0) {
          if (list[i]['label'] == v) return;
          list[i] = {...list[i], 'label': v};
        } else {
          list.add({'id': newId(prefix), ...probe, 'label': v});
        }
        changed = true;
      }

      apply(_doc.boundaries, 'b_', boundary);
      apply(_doc.summaries, 's_', summary);
      return (changed: changed, focus: _selection);
    }, keep: _range); // 범위는 고른 채로(⇧⌘B를 한 번 더 누르면 끄도록)
  }

  /// 관계선 잇기(같은 두 노드의 같은 방향 선이 있으면 이름만 바꾼다). 새 선 id는 결과의 focus가 아니라 [lastRelationship]
  String? lastRelationship;
  CmdResult addRelationship(String fromId, String toId, [String? label]) {
    if (nodeOf(fromId) == null || nodeOf(toId) == null) return _fail('unknown-node', MSG.unknown);
    if (fromId == toId) return _fail('self', '같은 노드끼리는 이을 수 없습니다.');
    return _run(() {
      final i = _doc.relationships.indexWhere((r) => r['from'] == fromId && r['to'] == toId);
      final lb = label == null || label.trim().isEmpty ? null : label.trim();
      if (i >= 0) {
        if (_doc.relationships[i]['label'] == lb) return (changed: false, focus: _selection);
        _doc.relationships[i] = {..._doc.relationships[i], 'label': lb};
        lastRelationship = _doc.relationships[i]['id'] as String;
      } else {
        final id = newId('r_');
        _doc.relationships.add({'id': id, 'from': fromId, 'to': toId, 'label': lb});
        lastRelationship = id;
      }
      return (changed: true, focus: _selection);
    });
  }

  /// 관계선 몸통 옮기기: 곡선 가운데를 기본 자리에서 (dx, dy)만큼(맵 좌표, 양 끝은 그대로). 0, 0이면 기본 모양으로
  CmdResult setRelationshipBend(String id, double dx, double dy) {
    final i = _doc.relationships.indexWhere((r) => r['id'] == id);
    if (i < 0) return _fail('unknown-relation', MSG.unknown);
    if (!dx.isFinite || !dy.isFinite) return _fail('bad-pos', MSG.unchanged);
    return _run(() {
      final r = _doc.relationships[i], old = r['bend'];
      final next = dx == 0 && dy == 0 ? null : {'x': dx, 'y': dy};
      if (old is Map && next != null ? old['x'] == dx && old['y'] == dy : old == next) return (changed: false, focus: _selection);
      _doc.relationships[i] = {for (final e in r.entries) if (e.key != 'bend') e.key: e.value, 'bend': ?next};
      return (changed: true, focus: _selection);
    });
  }

  CmdResult removeRelationship(String id) => _run(() {
        final n = _doc.relationships.length;
        _doc.relationships.removeWhere((r) => r['id'] == id);
        return (changed: _doc.relationships.length != n, focus: _selection);
      });

  /// 떠 있는 토픽 추가(제목 필수)
  /// 떠 있는 토픽: 루트의 자식으로 두되 자리는 x·y(맵 좌표, 왼쪽 위) — 이어진 선 없이 그 자리에 그린다. 새 노드 선택
  CmdResult addFloatingTopic(String title, double x, double y) {
    if (!x.isFinite || !y.isFinite) return _fail('bad-pos', MSG.unchanged);
    if (_blank(title)) return _empty;
    final n = TNode(title: title.replaceAll('\r', ''), style: {'float': {'x': x, 'y': y}});
    return _run(() {
      _doc.root.children.add(n);
      return (changed: true, focus: n.id);
    });
  }

  /// 떠 있는 토픽 자리 옮기기(끌기). 떠 있는 토픽이 아니면 거부
  /// 자유 배치 자리(0,0이면 지움). 루트·떠 있는 토픽은 안 됨. 실행 취소 한 단계
  CmdResult setOffset(String id, double dx, double dy) {
    final n = nodeOf(id);
    if (n == null || n.parent == null || floatPos(n) != null) return _fail('unknown-node', MSG.unknown);
    if (!dx.isFinite || !dy.isFinite) return _fail('bad-pos', MSG.unchanged);
    return _run(() {
      final old = nodeOffset(n) ?? (dx: 0.0, dy: 0.0);
      if (old.dx == dx && old.dy == dy) return (changed: false, focus: id);
      final s = {...?n.style}..remove('offset');
      if (dx != 0 || dy != 0) s['offset'] = {'dx': dx, 'dy': dy};
      n.style = s.isEmpty ? null : s;
      return (changed: true, focus: id);
    });
  }

  /// 자유 배치 자리 여러 개를 한 번에(여러 노드 함께 끌기) — 실행 취소 한 단계, 선택·범위 유지.
  /// 하나라도 받을 수 없는 노드(루트·떠 있는 토픽·없는 노드)나 잘못된 수가 있으면 전체 거부. 값 규칙은 [setOffset]과 같다
  CmdResult setOffsets(Map<String, ({double dx, double dy})> offs) {
    final ns = <TNode, ({double dx, double dy})>{};
    for (final e in offs.entries) {
      final n = nodeOf(e.key);
      if (n == null || n.parent == null || floatPos(n) != null) return _fail('unknown-node', MSG.unknown);
      if (!e.value.dx.isFinite || !e.value.dy.isFinite) return _fail('bad-pos', MSG.unchanged);
      ns[n] = e.value;
    }
    return _run(() {
      var any = false;
      ns.forEach((n, o) {
        final old = nodeOffset(n) ?? (dx: 0.0, dy: 0.0);
        if (old.dx == o.dx && old.dy == o.dy) return;
        final s = {...?n.style}..remove('offset');
        if (o.dx != 0 || o.dy != 0) s['offset'] = {'dx': o.dx, 'dy': o.dy};
        n.style = s.isEmpty ? null : s;
        any = true;
      });
      return (changed: any, focus: _selection);
    }, keep: _range);
  }

  /// 가지 정렬: ids 각각과 그 하위 전체(접힌 하위 포함)의 자유 배치 자리를 지운다 — 한 단계, 선택·범위 유지, 다른 style 키·떠 있는 자리 보존.
  /// 루트 id = 문서 전체(떠 있는 하위 포함). 없는 id는 건너뛴다. 지울 것이 없으면 바뀐 것 없음
  CmdResult clearOffsetsUnder(Iterable<String> ids) {
    final roots = [for (final id in ids.toSet()) ?nodeOf(id)];
    return _run(() {
      var any = false;
      for (final r in roots) {
        r.walk((n) {
          final st = n.style;
          if (st == null || st['offset'] == null) return;
          final s = {...st}..remove('offset');
          n.style = s.isEmpty ? null : s;
          any = true;
        });
      }
      return (changed: any, focus: _selection);
    }, keep: _range);
  }

  /// 자유 배치 자리 모두 지우기(접힌 하위·떠 있는 하위 포함 문서 전체). 없으면 바뀐 것 없음
  CmdResult clearOffsets() => _run(() {
        var any = false;
        _doc.root.walk((n) {
          final st = n.style;
          if (st == null || st['offset'] == null) return;
          final s = {...st}..remove('offset');
          n.style = s.isEmpty ? null : s;
          any = true;
        });
        return (changed: any, focus: _selection);
      });

  CmdResult setFloatPos(String id, double x, double y) {
    final n = nodeOf(id);
    if (n == null || floatPos(n) == null) return _fail('unknown-node', MSG.unknown);
    if (!x.isFinite || !y.isFinite) return _fail('bad-pos', MSG.unchanged);
    return _run(() {
      final old = floatPos(n)!;
      if (old.x == x && old.y == y) return (changed: false, focus: id);
      n.style = {...?n.style, 'float': {'x': x, 'y': y}};
      return (changed: true, focus: id);
    });
  }

  /// 떼어서 띄우기: 노드(하위 포함)를 루트의 자식으로 옮기고 x·y 자리에 둔다. 이미 떠 있으면 자리만
  CmdResult detach(String id, double x, double y) {
    final n = nodeOf(id);
    if (n == null) return _fail('unknown-node', MSG.unknown);
    if (n.parent == null) return _fail('root', MSG.rootMove);
    if (!x.isFinite || !y.isFinite) return _fail('bad-pos', MSG.unchanged);
    return _run(() {
      final root = _doc.root;
      if (!identical(n.parent, root)) {
        n.parent!.children.remove(n);
        root.children.add(n);
      }
      n.style = {...?n.style, 'float': {'x': x, 'y': y}}..remove('offset'); // 떠 있는 토픽은 자유 배치 자리 없음
      return (changed: true, focus: id);
    });
  }

  /// 맵에 붙이기: 떠 있는 토픽을 루트의 보통 가지로(자리 정보를 버린다)
  CmdResult attach(String id) {
    final n = nodeOf(id);
    if (n == null || floatPos(n) == null) return _fail('unknown-node', MSG.unknown);
    return _run(() {
      _unfloat(n);
      return (changed: true, focus: id);
    });
  }

  CmdResult addFloating(String title, double x, double y) {
    if (_blank(title)) return _empty;
    return _run(() {
      _doc.floating.add({'id': newId('f_'), 'title': title.replaceAll('\r', ''), 'x': x, 'y': y});
      return (changed: true, focus: _selection);
    });
  }

  /// 떠 있는 토픽 고치기(바꿀 것만). 빈 제목은 거부
  CmdResult updateFloating(String id, {String? title, double? x, double? y}) {
    final i = _doc.floating.indexWhere((f) => f['id'] == id);
    if (i < 0) return _fail('unknown-floating', MSG.unknown);
    if (title != null && _blank(title)) return _empty;
    return _run(() {
      final f = _doc.floating[i];
      final next = {...f, if (title != null) 'title': title.replaceAll('\r', ''), 'x': ?x, 'y': ?y};
      if (next['title'] == f['title'] && next['x'] == f['x'] && next['y'] == f['y']) return (changed: false, focus: _selection);
      _doc.floating[i] = next;
      return (changed: true, focus: _selection);
    });
  }

  CmdResult removeFloating(String id) => _run(() {
        final n = _doc.floating.length;
        _doc.floating.removeWhere((f) => f['id'] == id);
        return (changed: _doc.floating.length != n, focus: _selection);
      });

  CmdResult setImage(String id, Map<String, Object?>? image) {
    if (nodeOf(id) == null) return _fail('unknown-node', MSG.unknown);
    return _run(() {
      nodeOf(id)!.image = image;
      return (changed: true, focus: id);
    });
  }

  CmdResult addChild(String parentId, String title) {
    if (nodeOf(parentId) == null) return _fail('unknown-node', MSG.unknown);
    if (_blank(title)) return _empty;
    return _run(() {
      final c = TNode(title: title.replaceAll('\r', ''));
      nodeOf(parentId)!.children.add(c);
      return (changed: true, focus: c.id);
    });
  }

  /// 루트에서는 자식
  CmdResult addSibling(String id, String title, [bool? after]) {
    final n = nodeOf(id);
    if (n == null) return _fail('unknown-node', MSG.unknown);
    if (n.parent == null) return addChild(id, title);
    if (_blank(title)) return _empty;
    return _run(() {
      final x = nodeOf(id)!;
      final c = TNode(title: title.replaceAll('\r', ''));
      x.parent!.children.insert(x.index + (after == false ? 0 : 1), c);
      return (changed: true, focus: c.id);
    });
  }

  /// 형제 묶음(첫 노드 id, 개수). 같은 부모의 연속 형제가 아니면 null
  ({TNode first, int count})? _group(List<String> ids) {
    if (ids.isEmpty) return null;
    final ns = [for (final i in ids) nodeOf(i)];
    if (ns.any((n) => n == null || n.parent == null)) return null;
    final p = ns.first!.parent!;
    if (ns.any((n) => !identical(n!.parent, p))) return null;
    final idx = [for (final n in ns) n!.index]..sort();
    for (var k = 1; k < idx.length; k++) {
      if (idx[k] != idx[k - 1] + 1) return null;
    }
    return (first: p.children[idx.first], count: idx.length);
  }

  List<String> _ids(String id, RangeSel? r) {
    final rn = r == null ? null : _rangeNodes(r);
    return rn != null ? [for (final n in rn) n.id] : [id];
  }

  CmdResult remove(String id) => _remove([id]);
  CmdResult removeRange(RangeSel r) {
    final rn = _rangeNodes(r);
    return rn == null ? _fail('unknown-node', MSG.unknown) : _remove([for (final n in rn) n.id]);
  }

  CmdResult _remove(List<String> ids) {
    if (ids.length == 1 && nodeOf(ids[0])?.parent == null) {
      return nodeOf(ids[0]) == null ? _fail('unknown-node', MSG.unknown) : _fail('root', MSG.rootDelete);
    }
    final g = _group(ids);
    if (g == null) return _fail('unknown-node', MSG.unknown);
    return _run(() {
      final p = g.first.parent!;
      final i = g.first.index;
      p.children.removeRange(i, i + g.count);
      // 다음 선택: 뒤 형제 → 앞 형제 → 부모
      final focus = i < p.children.length ? p.children[i] : (i > 0 ? p.children[i - 1] : p);
      return (changed: true, focus: focus.id);
    }, fail: MSG.unchanged);
  }

  CmdResult _moveGroup(String id, RangeSel? r, bool Function(TNode first, int count) f) {
    final n = nodeOf(id);
    if (n == null) return _fail('unknown-node', MSG.unknown);
    if (n.parent == null) return _fail('root', MSG.rootMove);
    final g = _group(_ids(id, r));
    if (g == null) return _fail('unknown-node', MSG.unknown);
    return _run(() => (changed: f(g.first, g.count), focus: id), keep: r, fail: MSG.unchanged);
  }

  List<TNode> _cut(TNode first, int count) {
    final p = first.parent!;
    final i = first.index;
    final block = p.children.sublist(i, i + count);
    p.children.removeRange(i, i + count);
    return block;
  }

  CmdResult moveUp(String id, [RangeSel? r]) => _moveGroup(id, r, (f, k) {
        final p = f.parent!, i = f.index;
        if (i == 0) return false;
        final b = _cut(f, k);
        p.children.insertAll(i - 1, b);
        return true;
      });

  CmdResult moveDown(String id, [RangeSel? r]) => _moveGroup(id, r, (f, k) {
        final p = f.parent!, i = f.index;
        if (i + k >= p.children.length) return false;
        final b = _cut(f, k);
        p.children.insertAll(i + 1, b);
        return true;
      });

  /// 바로 위 형제의 마지막 자식들로
  CmdResult indent(String id, [RangeSel? r]) => _moveGroup(id, r, (f, k) {
        final p = f.parent!, i = f.index;
        if (i == 0) return false;
        final target = p.children[i - 1];
        final b = _cut(f, k);
        target.children.addAll(b);
        b.forEach(_unfloat); // 부모가 바뀌면 보통 토픽(내어써도 옛 자리가 되살아나지 않게)
        return true;
      });

  /// 부모의 다음 형제들로(루트의 자식은 그대로)
  CmdResult outdent(String id, [RangeSel? r]) => _moveGroup(id, r, (f, k) {
        final p = f.parent!;
        final gp = p.parent;
        if (gp == null) return false;
        final b = _cut(f, k);
        gp.children.insertAll(p.index + 1, b);
        b.forEach(_unfloat);
        return true;
      });

  /// 끌어 옮기기: 노드(하위 포함)를 parentId의 index번째로(index는 빼낸 뒤 기준, 넘치면 끝). 자기·하위 아래로는 안 된다
  CmdResult moveTo(String id, String parentId, int index) {
    final n = nodeOf(id), p = nodeOf(parentId);
    if (n == null || p == null) return _fail('unknown-node', MSG.unknown);
    if (n.parent == null) return _fail('root', MSG.rootMove);
    for (TNode? x = p; x != null; x = x.parent) {
      if (identical(x, n)) return _fail('cycle', '자기 자신이나 하위 노드 아래로는 옮길 수 없습니다.');
    }
    return _run(() {
      final from = n.parent!, i = n.index;

      from.children.removeAt(i);
      final j = index.clamp(0, p.children.length);
      p.children.insert(j, n);
      final dropped = _unfloat(n); // 끌어 놓은 자리에 붙는다 — 떠 있던 토픽·자유 배치 자리도 버림(루트에 붙여도)
      return (changed: !identical(from, p) || i != j || dropped, focus: id); // 자리만 버려도 바뀜(실행 취소·저장)
    }, fail: MSG.unchanged);
  }

  /// 여러 노드(상자 선택): 조상이 함께 골라진 노드는 빼고(그 조상과 함께 간다) 문서 순서로. 루트는 뺀다
  List<TNode> _tops(Iterable<String> ids) {
    final set = ids.toSet()..remove(_doc.root.id); // 루트는 빼고 나머지로(루트가 섞여도 다른 노드는 처리)
    final out = <TNode>[];
    _doc.root.walk((n) {
      if (n.parent == null || !set.contains(n.id)) return;
      for (var p = n.parent; p != null; p = p.parent) {
        if (set.contains(p.id)) return;
      }
      out.add(n);
    });
    return out;
  }

  /// 여러 노드 삭제(하위 포함) — 한 번 = 실행 취소 한 단계. 다음 선택: 첫 노드의 뒤 형제 → 앞 형제 → 부모(남은 것 중)
  CmdResult removeMany(Iterable<String> ids) {
    final tops = _tops(ids);
    if (tops.isEmpty) return ids.any((id) => nodeOf(id)?.parent == null) ? _fail('root', MSG.rootDelete) : _fail('unknown-node', MSG.unknown);
    return _run(() {
      final first = tops.first;
      final p = first.parent!;
      final gone = tops.toSet();
      final i = first.index;
      final after = p.children.skip(i).where((c) => !gone.contains(c)).firstOrNull;
      final before = p.children.take(i).lastOrNull;
      for (final n in tops) {
        n.parent!.children.remove(n);
      }
      return (changed: true, focus: (after ?? before ?? p).id);
    }, fail: MSG.unchanged);
  }

  /// 여러 노드를 parentId 아래로 옮긴다(끌어 옮기기): beforeId 앞 / afterId 뒤 / 둘 다 없으면 끝. 문서 순서 유지.
  /// 옮기는 노드나 그 하위 아래로는 안 된다. 한 번 = 실행 취소 한 단계, 선택은 첫 노드
  CmdResult moveMany(Iterable<String> ids, String parentId, {String? beforeId, String? afterId}) {
    final tops = _tops(ids);
    final p = nodeOf(parentId);
    if (tops.isEmpty || p == null) return _fail('unknown-node', MSG.unknown);
    final moving = tops.toSet();
    for (TNode? x = p; x != null; x = x.parent) {
      if (moving.contains(x)) return _fail('cycle', '옮기는 노드나 그 하위 아래로는 옮길 수 없습니다.');
    }
    final anchor = beforeId ?? afterId;
    final a = anchor == null ? null : nodeOf(anchor);
    if (anchor != null && (a == null || a.parent != p || moving.contains(a))) return _fail('bad-anchor', MSG.unchanged);
    return _run(() {
      final before = encodeContent(_doc);
      for (final n in tops) {
        n.parent!.children.remove(n);
      }
      final at = a == null ? p.children.length : p.children.indexOf(a) + (afterId != null ? 1 : 0);
      p.children.insertAll(at, tops);
      tops.forEach(_unfloat); // 끌어서 다른 자리에 놓으면 보통 토픽
      return (changed: encodeContent(_doc) != before, focus: tops.first.id);
    }, fail: MSG.unchanged);
  }

  CmdResult moveRangeUp(RangeSel r) => moveUp(r.focus, r);
  CmdResult moveRangeDown(RangeSel r) => moveDown(r.focus, r);
  CmdResult indentRange(RangeSel r) => indent(r.focus, r);
  CmdResult outdentRange(RangeSel r) => outdent(r.focus, r);

  /// 대상(또는 형제 범위) 자리에 새 노드, 대상들은 그 자식. 새 부모 선택
  CmdResult addParent(String id, String title, [RangeSel? r]) {
    final n = nodeOf(id);
    if (n == null) return _fail('unknown-node', MSG.unknown);
    final g = _group(r != null && _rangeNodes(r) != null ? _ids(id, r) : [id]);
    if (n.parent == null || g == null) return n.parent == null ? _fail('root', MSG.rootParent) : _fail('unknown-node', MSG.unknown);
    if (_blank(title)) return _empty;
    return _run(() {
      final p = g.first.parent!, i = g.first.index;
      final b = _cut(g.first, g.count);
      b.forEach(_unfloat); // 새 부모 아래로: 자유 배치 자리는 버린다
      final np = TNode(title: title.replaceAll('\r', ''), children: b);
      p.children.insert(i, np);
      return (changed: true, focus: np.id);
    });
  }

  /// 붙여넣기: nodes를 parent의 마지막 자식들로(id는 새로 — E4). 첫 노드 선택
  CmdResult paste(String parentId, List<TNode> nodes, {List<Map<String, Object?>> boundaries = const [], List<Map<String, Object?>> summaries = const []}) {
    if (nodeOf(parentId) == null) return _fail('unknown-node', MSG.unknown);
    if (nodes.isEmpty) return _fail('empty', MSG.pasteEmpty);
    return _run(() {
      final map = <String, String>{};
      TNode copy(TNode x) {
        final c = TNode(
          title: x.title,
          note: x.note,
          checked: x.checked,
          style: x.style == null ? null : Map.of(x.style!),
          image: x.image == null ? null : Map.of(x.image!),
          folded: x.folded,
          children: [for (final k in x.children) copy(k)],
          extra: Map.of(x.extra),
        );
        map[x.id] = c.id;
        return c;
      }

      final made = [for (final x in nodes) copy(x)];
      made.forEach(_unfloat); // 붙여 넣은 최상위는 새 부모 기준 — 떠 있는·자유 배치 자리 버림(하위의 자기 자리는 유지)
      nodeOf(parentId)!.children.addAll(made);
      for (final b in boundaries) {
        final to = map[b['node']];
        if (to != null) _doc.boundaries.add({...b, 'id': newId('b_'), 'node': to});
      }
      for (final x in summaries) {
        final to = map[x['parent']];
        if (to != null) _doc.summaries.add({...x, 'id': newId('s_'), 'parent': to});
      }
      return (changed: true, focus: made.first.id);
    }, fail: MSG.paste);
  }

  // ---------- 저장 ----------
  ({int rev, String content}) snapshot() => (rev: _rev, content: fp);

  /// 쓰기 성공: 그때의 문서 글자를 저장 기준으로(이후 dirty는 이것과 비교)
  void markSaved(String content) {
    _saved = content;
    _untitled = false;
  }

  void rename_(String name) => _name = name;

  /// 백업 복원 같은 통째 교체 — 이력 한 단계(실행 취소로 되돌릴 수 있게)
  bool replaceAll(TDoc next) {
    next.migrateFloating();
    if (readOnly || checkInvariants(next) != null) return false;
    try {
      checkJsonDepth(docToJson(next));
    } on ContentError {
      return false;
    }
    final before = encodeContent(_doc);
    final selB = _selection, rangeB = _range;
    _doc = next;
    _selection = nodeOf(selB) != null ? selB : _doc.root.id;
    _range = null;
    _undo.add(_Step(before, encodeContent(_doc), selB, _selection, rangeB, null));
    _redo.clear();
    _rev++;
    _emit(TReason.restore, _selection);
    return true;
  }
}
