// 문서 세션: md 텍스트(DocState, LF)가 유일한 원본. 트리는 revision에 묶어 필요할 때 다시 파싱하고,
// 노드 id는 트랜잭션의 위치 매핑으로 이어 준다. 파일 API·백업 큐는 여기 없다(순수 부분만).
//
// 구현 메모
//   - Dart DocState(cm/history.dart)에는 changeFilter·transactionFilter·transactionExtender가 없다.
//     prepare()의 "kept" 검사(확장이 맵 명령 트랜잭션을 바꿨는가)는 구조만 남겼고 늘 통과한다.
//   - 노드 id는 crypto.randomUUID 대신 Random.secure로 만든 UUID v4 모양 문자열(불투명 값).
//   - Exec·Change는 판별 유니온 대신 sealed 클래스·클래스.
// ignore_for_file: constant_identifier_names (원래 이름 그대로)
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../core/clip.dart';
import '../core/errors.dart';
import '../core/expect.dart';
import '../core/js.dart';
import '../core/ops.dart';
import '../core/parse.dart';
import '../core/text.dart';
import '../core/tree.dart';
import '../core/verify.dart';
import '../note/note_text.dart';
import 'cm/change_set.dart';
import 'cm/history.dart';
import 'cm/history.dart' as cmh show undo, redo;
import 'doc_session.dart';

enum Reason { cmd, outline, undo, redo }

/// tr: 원본 트랜잭션(뷰 동기화용). focusId: 맵 명령·실행 취소·다시 실행 뒤 선택(아웃라인 편집이면 null)
class Change {
  final int rev;
  final Reason reason;
  final String? focusId;
  final Transaction tr;
  const Change(this.rev, this.reason, this.focusId, this.tr);
}

/// { ok: true; changed; focusId } | { ok: false; reason }
sealed class Exec {
  const Exec();
  bool get ok;
  Map<String, Object?> toJson();
}

final class ExecOk extends Exec {
  final bool changed;
  final String focusId;
  const ExecOk(this.changed, this.focusId);
  @override
  bool get ok => true;
  @override
  Map<String, Object?> toJson() => {'ok': true, 'changed': changed, 'focusId': focusId};
}

final class ExecFail extends Exec {
  final String reason;
  const ExecFail(this.reason);
  @override
  bool get ok => false;
  @override
  Map<String, Object?> toJson() => {'ok': false, 'reason': reason};
}

/// 형제 범위 선택: 고정 끝 anchor와 움직이는 끝 focus. 같은 부모의 형제끼리만, focus = selection
/// rangeNodes·extendRange·rangeTo의 「인자 생략 = 현재 범위」 표식(null은 「범위 없음」)
const Object currentRange = Object();

class RangeSel {
  final String anchor;
  final String focus;
  const RangeSel({required this.anchor, required this.focus});
  @override
  bool operator ==(Object other) => other is RangeSel && other.anchor == anchor && other.focus == focus;
  @override
  int get hashCode => Object.hash(anchor, focus);
  Map<String, Object?> toJson() => {'anchor': anchor, 'focus': focus};
  @override
  String toString() => 'RangeSel($anchor, $focus)';
}

// ---------- 이력 안의 선택·id: 명령 전후의 선택과 id 표(전위 순서)를 효과로 남긴다 ----------
// 실행 취소·다시 실행은 문서를 그 명령 전·후 텍스트로 정확히 되돌리므로 같은 트리에 id를 그대로 다시 붙일 수 있다
// 이 가정은 모든 텍스트 변경이 이력에 들어갈 때만 성립한다 → dispatch가 addToHistory:false 텍스트 변경을 받지 않는다.
// folded: 그 시점 접힘. 실행 취소·다시 실행으로 되살아난 노드에만 다시 적용한다(계속 있던 노드의 접힘은 그대로)
// hash·len: id 표가 대응하는 원문. 복원 대상 원문이 같을 때만 표를 쓴다(조합 입력이 명령 이력에 합쳐진 경우 등은 위치 승계)
// range: 그 시점 범위 선택(실행 취소 = 명령 전, 다시 실행 = 명령 뒤 범위로 되돌린다)
class _Anchor {
  final String sel;
  final RangeSel? range;
  final List<String> ids;
  final int len;
  final int hash;
  final List<String> folded;
  const _Anchor(this.sel, this.range, this.ids, this.len, this.hash, this.folded);
}

final _setAnchor = StateEffectType<_Anchor>();
final _anchorBefore = AnnotationType<_Anchor>();
final _anchorField = StateField<_Anchor?>(
  create: () => null,
  update: (v, tr) {
    for (final e in tr.effects) {
      if (e.isType(_setAnchor)) return e.value as _Anchor;
    }
    return v;
  },
);

// 명령의 역효과 = 명령 전 선택, 실행 취소의 역효과 = 그 직전(명령 뒤) 선택 → 다시 실행이 명령 뒤 선택을 되살린다
List<StateEffect<Object?>> _anchorHistory(Transaction tr) {
  if (!tr.effects.any((e) => e.isType(_setAnchor))) return const [];
  final b = tr.annotation(_anchorBefore) ?? tr.startState.field(_anchorField);
  return b != null ? [_setAnchor.of(b)] : const [];
}

const CMD_EVENT = 'map.cmd';

// ---------- 접기(G2) 보조: 방향키·투영이 쓰는 보이는 노드 ----------
List<MNode> visibleChildren(MNode n, bool Function(MNode n) folded) => folded(n) ? const [] : n.children;

/// 보이는 노드를 문서(전위) 순서로. 접힌 노드 자신은 보이고 하위는 숨는다
List<MNode> visibleNodes(MNode root, bool Function(MNode n) folded) {
  final out = <MNode>[];
  void walk(MNode n) {
    out.add(n);
    visibleChildren(n, folded).forEach(walk);
  }

  walk(root);
  return out;
}

/// n을 숨기는 가장 바깥 접힌 조상(없으면 null)
MNode? foldedAncestor(MNode n, bool Function(MNode n) folded) {
  MNode? top;
  for (var a = n.parent; a != null; a = a.parent) {
    if (folded(a)) top = a;
  }
  return top;
}

// ---------- id 표 ----------
class _Ids {
  final idOf = Map<MNode, String>.identity();
  final nodeOf = <String, MNode>{};
  void set(MNode n, String id) {
    idOf[n] = id;
    nodeOf[id] = n;
  }
}

final _random = Random.secure();

/// crypto.randomUUID 대신: UUID v4 모양의 무작위 문자열(불투명 id)
String _uuid() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

void _walk(MNode n, void Function(MNode n) f) {
  f(n);
  for (final c in n.children) {
    _walk(c, f);
  }
}

/// 트리 t(원문 길이 len)의 선택과 id 표(가상 루트 뺀 전위 순서)
_Anchor _anchorOf(MNode t, _Ids ids, String sel, String text, Set<String> folded, RangeSel? range) {
  final out = <String>[];
  _walk(t, (n) {
    if (!n.virtual) out.add(ids.idOf[n]!);
  });
  return _Anchor(sel, range, out, text.length, fnv(text), [...folded]);
}

/// ids 표에서 같은 부모의 서로 다른 두 형제를 잇는 범위인가
bool _validRange(_Ids ids, RangeSel? r) {
  final a = r == null ? null : ids.nodeOf[r.anchor];
  final b = r == null ? null : ids.nodeOf[r.focus];
  return a != null && b != null && !identical(a, b) && a.parent != null && identical(a.parent, b.parent);
}

/// FNV-1a 32비트(원문 대조용, 보안 용도 아님). JS `Math.imul(h ^ c, 0x01000193) >>> 0`과 같은 값.
/// 곱은 0x01000193 = 2^24 + 0x193으로 나눠 2^53 안에서 계산한다(웹 컴파일에서도 정확)
int fnv(String s) {
  var h = 0x811c9dc5;
  for (var i = 0; i < s.length; i++) {
    final x = h ^ s.codeUnitAt(i);
    h = (x * 0x193 + ((x & 0xff) << 24)) & 0xffffffff;
  }
  return h;
}

// 변경이 고립 surrogate·CR을 만드는가(바뀐 구간과 양옆 한 글자만 본다. 기존 원문은 늘 올바르다)
bool _isHi(int c) => c >= 0xd800 && c <= 0xdbff;
bool _isLo(int c) => c >= 0xdc00 && c <= 0xdfff;
bool _breaksText(Transaction tr) {
  final doc = tr.newDoc;
  var bad = false;
  tr.changes.iterChanges((_, _, fb, tb, _) {
    final o = max(0, fb - 2);
    final w = doc.substring(o, min(doc.length, tb + 2));
    if (w.contains('\r')) bad = true;
    for (var p = max(0, fb - 1); p <= min(doc.length - 1, tb) && !bad; p++) {
      final c = cu(w, p - o);
      if ((_isHi(c) && !_isLo(cu(w, p - o + 1))) || (_isLo(c) && !_isHi(cu(w, p - o - 1)))) bad = true;
    }
  });
  return bad;
}

MNode? _tryAt(MNode t, Path p) {
  try {
    return nodeAt(t, p);
  } catch (_) {
    return null;
  }
}

/// 연산 결과 경로(연산 전 루트 모양 기준)를 새 트리 루트 모양으로: D8 승격이면 앞의 0을 떼고, 강등이면 붙인다
Path _adjust(Path p, bool oldVirtual, bool newVirtual) =>
    oldVirtual == newVirtual ? p : (oldVirtual ? p.skip(1).toList() : [0, ...p]);

Path pathOf(MNode n) {
  final out = <int>[];
  for (var c = n; c.parent != null; c = c.parent!) {
    out.insert(0, c.parent!.children.indexOf(c));
  }
  return out;
}

// edits(원문 좌표) → 변경. 같은 자리의 삭제·삽입은 applyEdits처럼 "삽입 후 원문 삭제"인 교체 하나로 합친다
ChangeSet _changeSet(List<TextEdit> edits, int length) {
  // verify가 겹침·같은 자리 삽입 둘을 막으므로 같은 시작은 최대 "삽입 하나 + 교체 하나"(삽입이 먼저 정렬된다)
  final sorted = stableSorted(edits, (a, b) {
    final d = a.start - b.start;
    return d != 0 ? d : a.end - b.end;
  });
  final specs = <(int, int, String)>[];
  for (final e in sorted) {
    if (specs.isNotEmpty && specs.last.$1 == e.start) {
      final last = specs.removeLast();
      specs.add((last.$1, e.end, last.$3 + e.text));
    } else {
      specs.add((e.start, e.end, e.text));
    }
  }
  return ChangeSet.of([for (final (f, t, s) in specs) ChangeSpec(from: f, to: t, insert: s)], length);
}

typedef _Prepared = ({Transaction tr, MNode tree, _Ids ids, String focusId, RangeSel? range});

class Session implements DocSession {
  /// 백업 수명의 단위(파일·새 맵마다). 다시 열 때 같은 문서면 저장소에서 찾아 넘긴다
  @override
  final String docId;

  /// 파일 이름(확장자 뺌). 가상 루트 제목. 다른 이름으로 저장하면 rename으로 바꾼다
  @override
  String get name => _name;
  String _name;

  /// 파일 형식(text는 늘 '')
  @override
  final Decoded meta;
  @override
  int get rev => _rev;
  int _rev = 0;
  int get treeRev => _treeRev;
  int _treeRev = 0;
  @override
  ({Uint8List bytes, int rev}) get baseline => _baseline;
  ({Uint8List bytes, int rev}) _baseline;

  /// 아직 파일이 없는 새 맵(가상 루트 입력 = H1 만들기)
  @override
  bool get untitled => _untitled;
  bool _untitled;
  @override
  final Set<String> folded = <String>{};
  @override
  String get selection => _selection;
  late String _selection;

  /// 형제 범위 선택(없으면 단일 선택). 바꿀 때는 setRange·select로
  @override
  RangeSel? get range => _range;
  RangeSel? _range;

  DocState _state;
  MNode _tree;
  _Ids _ids = _Ids();
  final String _virtualId = _uuid();
  String _baseText;
  ({int rev, String text}) _textCache = (rev: -1, text: '');
  ChangeSet? _pending; // 마지막 파싱 이후 변경(아웃라인 타이핑은 다음 명령·조회 때 파싱)
  _Anchor? _pendingAnchor;
  _Prepared? _prepared;
  // JS Set처럼: 알림 도중 붙인 구독자도 그 알림을 받고, 도중에 뗀 구독자는 (아직 안 받았으면) 받지 않는다
  final _listeners = <void Function(Change c)?>[];
  int _notifying = 0;

  Session(Decoded d, Uint8List bytes, String name, bool untitled, [String? docId])
      : docId = docId ?? _uuid(),
        _name = name,
        meta = Decoded(text: '', eol: d.eol, bom: d.bom, mixedCounts: d.mixedCounts),
        _untitled = untitled,
        _state = DocState.create(d.text, fields: [_anchorField], invertedEffects: [_anchorHistory]),
        _baseline = (bytes: bytes, rev: 0),
        _baseText = decode(bytes).text,
        _tree = parse(d.text, name) {
    _walk(_tree, (n) => _ids.set(n, n.virtual ? _virtualId : _uuid()));
    _selection = _ids.idOf[_tree]!;
  }

  /// 읽기 전용: 바꾸려면 dispatch(rev·트리·캐시를 함께 갱신)
  @override
  DocState get state => _state;

  @override
  String get text {
    if (_textCache.rev != _rev) _textCache = (rev: _rev, text: _state.doc);
    return _textCache.text;
  }

  /// 현재 rev의 트리(오래됐으면 여기서 동기 재파싱)
  @override
  MNode get tree {
    _sync();
    return _tree;
  }

  @override
  bool get dirty => text != _baseText;

  /// 구독 해제 함수를 돌려준다
  @override
  void Function() subscribe(void Function(Change c) f) {
    if (!_listeners.contains(f)) _listeners.add(f);
    return () {
      final i = _listeners.indexOf(f);
      if (i >= 0) _listeners[i] = null; // 순회 중 자리 이동이 없게 비워 두고 알림 끝에 정리
      if (_notifying == 0) _listeners.removeWhere((x) => x == null);
    };
  }

  // ---------- id ----------
  /// 현재 트리의 노드만(이전 rev 트리의 노드면 null)
  @override
  String? idOf(MNode n) {
    _sync();
    return _ids.idOf[n];
  }

  @override
  MNode? nodeOf(String id) {
    _sync();
    return _ids.nodeOf[id];
  }

  @override
  Path? pathOf(String id) {
    final n = nodeOf(id);
    return n == null ? null : _pathOfNode(n);
  }

  @override
  String? idAt(Path path) {
    final n = _tryAt(tree, path);
    return n == null ? null : _ids.idOf[n];
  }

  @override
  MNode get selectedNode => nodeOf(_selection) ?? tree;

  // ---------- 선택·접기(이력·텍스트·백업 밖) ----------
  @override
  bool isFolded(MNode n) => folded.contains(_ids.idOf[n]);

  /// 선택. 숨은 노드면(아웃라인에서 고른 경우) 조상만 펼친다
  @override
  bool select(String id) {
    if (nodeOf(id) == null) return false;
    _selection = id;
    _range = null;
    revealPath(id);
    return true;
  }

  /// 범위의 노드(같은 부모, 문서 순서). 같은 부모가 아니거나 없는 노드·루트면 null. r을 주지 않으면 현재 범위
  /// r을 주지 않으면 현재 범위. null을 주면 범위 없음(기본값은 인자를 주지 않을 때만)
  @override
  List<MNode>? rangeNodes([Object? r = currentRange]) => _rangeNodes(identical(r, currentRange) ? _range : r as RangeSel?);

  List<MNode>? _rangeNodes(RangeSel? r) {
    final a = r == null ? null : nodeOf(r.anchor);
    final b = r == null ? null : nodeOf(r.focus);
    if (a == null || b == null || a.parent == null || !identical(a.parent, b.parent)) return null;
    final sibs = a.parent!.children;
    final x = sibs.indexOf(a), y = sibs.indexOf(b);
    return sibs.sublist(min(x, y), max(x, y) + 1);
  }

  /// 범위 선택(선택 = focus). null이면 범위 해제(선택은 그대로). 같은 부모가 아니면 false(상태 불변).
  /// 한 노드 범위(anchor = focus)는 범위가 아니라 그 노드의 단일 선택이다
  @override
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

  /// 자식이 있는 노드만. 선택 노드의 조상을 접으면 선택을 접힌 노드로
  @override
  bool toggleFold(String id) {
    final n = nodeOf(id);
    if (n == null || n.children.isEmpty) return false;
    if (folded.remove(id)) return true;
    folded.add(id);
    final sel = nodeOf(_selection);
    for (var a = sel?.parent; a != null; a = a.parent) {
      if (identical(a, n)) _selection = id;
    }
    if (_range != null && _range!.focus != _selection) _range = null; // 범위가 접혀 숨으면 해제
    return true;
  }

  /// id를 숨기는 조상만 펼친다. 펼친 것이 있으면 true
  @override
  bool revealPath(String id) {
    final n = nodeOf(id);
    var changed = false;
    for (var a = n?.parent; a != null; a = a.parent) {
      changed = folded.remove(_ids.idOf[a]) || changed;
    }
    return changed;
  }

  // 옛 세션의 접기는 화면 상태뿐이라 peek = 펼치기
  @override
  bool peek(String id) => folded.contains(id) && toggleFold(id);

  @override
  void unpeek(String id) {
    if (!folded.contains(id)) toggleFold(id);
  }

  @override
  String noteOf(MNode n) => noteText(text, n);

  // ---------- 트랜잭션 ----------
  /// 세션 state에서 만든 트랜잭션만. 맵 명령·실행 취소·아웃라인 편집이 모두 여기로 온다(이력 하나).
  /// 고립 surrogate·CR을 만드는 텍스트 변경은 받지 않는다(false, 상태 불변): 세션 텍스트는 늘 저장 가능하다
  @override
  bool dispatch(Transaction tr) {
    if (!identical(tr.startState, _state)) throw StateError('transaction from a stale state');
    if (tr.docChanged && tr.annotation(Transaction.addToHistory) == false) {
      throw StateError('text changes outside history are not supported');
    }
    if (tr.docChanged && _breaksText(tr)) return false;
    _state = tr.state;
    if (!tr.docChanged) return true;
    _rev++;
    final reason = tr.isUserEvent('undo')
        ? Reason.undo
        : tr.isUserEvent('redo')
            ? Reason.redo
            : tr.isUserEvent(CMD_EVENT)
                ? Reason.cmd
                : Reason.outline;
    final prep = identical(_prepared?.tr, tr) ? _prepared : null;
    _prepared = null;
    if (prep != null) {
      _tree = prep.tree;
      _ids = prep.ids;
      _treeRev = _rev;
      _selection = prep.focusId;
      _range = prep.range;
      _tidy();
    } else {
      _pending = _pending == null ? tr.changes : _pending!.compose(tr.changes);
      final a = tr.effects.where((e) => e.isType(_setAnchor)).firstOrNull;
      _pendingAnchor = a?.value as _Anchor?;
      if (reason != Reason.outline) _sync();
    }
    final c = Change(_rev, reason, reason == Reason.outline ? null : _selection, tr);
    _notifying++;
    try {
      for (var i = 0; i < _listeners.length; i++) {
        _listeners[i]?.call(c);
      }
    } finally {
      if (--_notifying == 0) _listeners.removeWhere((x) => x == null);
    }
    return true;
  }

  /// 아웃라인 타이핑 등 원문 편집: 안전망 없이 그대로, 이력에 쌓인다. 받지 않으면 false.
  /// changes: ChangeSet | ChangeSpec | List&lt;ChangeSpec&gt;(DocState.update와 같다)
  @override
  bool applyTextChange(Object changes, [String userEvent = 'input.type']) =>
      dispatch(_state.update(changes: changes, userEvent: userEvent));

  /// 맵 명령 한 번: 현재 트리로 연산 → 기대 트리 → 안전망 → 통과하면 트랜잭션 1회(이력 한 단계).
  /// 거부·예외면 텍스트·이력 불변.
  /// range: 명령 뒤에 고를 범위(범위 이동이면 같은 범위). 명령 뒤 선택·범위는 준비 단계에서 정해 구독 이벤트·반환값·다시 실행이 같다.
  /// 주지 않으면 명령 뒤 범위는 없다(텍스트가 그대로인 명령은 선택·범위도 그대로 두고 range만 다시 건다)
  @override
  Exec execute(Op o, {RangeSel? range}) {
    Exec r;
    _prepared = null;
    try {
      r = _prepare(o, range);
    } catch (e) {
      // Error의 message. CoreError가 JS `new Error`이고, 그 밖(Dart 런타임 오류)은 JS 오류 문구와 같을 수 없어 toString
      return ExecFail('${o.name}: ${e is CoreError ? e.message : '$e'}');
    }
    // 적용은 예외 처리 밖에서(구독자 예외를 "거부"로 잘못 보고하지 않게)
    final tr = _prepared?.tr;
    if (tr != null) dispatch(tr);
    return r;
  }

  Exec _prepare(Op o, RangeSel? keep) {
    final before = text;
    final tree = this.tree;
    final r = o is PasteOp ? pasteAsChildren(before, tree, o.path, o.clip) : runOp(before, tree, o);
    final OpOk res;
    switch (r) {
      case OpFail(:final reason):
        return ExecFail(reason);
      case OpOk():
        res = r;
    }
    final after = applyEdits(before, res.edits);
    if (after == before) {
      if (_validRange(_ids, keep)) {
        setRange(keep);
        return ExecOk(false, keep!.focus);
      }
      final n = _tryAt(tree, res.focus) ?? selectedNode;
      return ExecOk(false, _ids.idOf[n]!);
    }
    final out = VerifyOut();
    final v = verify(before, after, res, expectTree(tree, o), out);
    if (!v.ok) return ExecFail(v.reason!);
    final changes = _changeSet(res.edits, before.length);
    final next = out.tree!; // 안전망이 파싱한 트리를 그대로(가상 루트 이름만 세션 이름으로)
    if (next.virtual) next.title = _name;
    Path fix(Path p) => _adjust(p, tree.virtual, next.virtual);
    final m = res.moved;
    final ids = _succeed(tree, next, changes, m == null ? null : Moved(m.from, fix(m.to), m.count));
    // 명령 뒤 범위: 같은 id로 다시 유효하면 그 범위, focus = 범위 focus
    final range = _validRange(ids, keep) ? keep : null;
    final focusId = range != null ? range.focus : ids.idOf[_tryAt(next, fix(res.focus)) ?? next]!;
    final tr = _state.update(
      changes: changes,
      effects: [_setAnchor.of(_anchorOf(next, ids, focusId, after, folded, range))],
      annotations: [
        isolateHistory.of(Isolate.full),
        _anchorBefore.of(_anchorOf(tree, _ids, _selection, before, folded, _range)),
        Transaction.userEvent.of(CMD_EVENT),
      ],
    );
    // 맵 명령은 필터·확장을 우회하지 않는다: 변경이나 이력 정보(이력 경계·이벤트·선택/id 효과·이력 포함)가
    // 바뀌거나 빠지면 검증한 후보와 달라지므로 거부.
    // Dart DocState에는 필터·확장이 없어 늘 통과한다(같은 모양으로 남겨 둔다)
    final kept = tr.docChanged &&
        tr.newDoc == after &&
        jsonEncode(tr.changes.toJSON()) == jsonEncode(changes.toJSON()) &&
        tr.annotation(isolateHistory) == Isolate.full &&
        tr.isUserEvent(CMD_EVENT) &&
        tr.annotation(_anchorBefore) != null &&
        tr.annotation(Transaction.addToHistory) != false &&
        tr.effects.any((e) => e.isType(_setAnchor));
    if (!kept) return const ExecFail('transaction filtered');
    _prepared = (tr: tr, tree: next, ids: ids, focusId: focusId, range: range);
    return ExecOk(true, focusId);
  }

  void _sync() {
    if (_treeRev == _rev) return;
    final old = _tree;
    final oldIds = _ids;
    final next = parse(text, _name);
    _ids = _succeed(old, next, _pending);
    _tree = next;
    _treeRev = _rev;
    _pending = null;
    final a = _pendingAnchor;
    _pendingAnchor = null;
    final nodes = <MNode>[];
    _walk(next, (n) {
      if (!n.virtual) nodes.add(n);
    });
    if (a != null && a.len == _state.doc.length && a.hash == fnv(text) && a.ids.length == nodes.length) {
      // 실행 취소·다시 실행: 그 시점의 id 표를 그대로(되돌린 삭제·이동 노드와 하위도 원래 id)
      _ids = _Ids();
      if (next.virtual) _ids.set(next, _virtualId);
      for (final (i, n) in nodes.indexed) {
        _ids.set(n, a.ids[i]);
      }
      for (final id in a.folded) {
        if (!oldIds.nodeOf.containsKey(id) && _ids.nodeOf.containsKey(id)) folded.add(id);
      }
    }
    if (a != null && _ids.nodeOf.containsKey(a.sel)) {
      // 실행 취소·다시 실행: 그 시점 선택·범위(범위 끝이 다시 유효할 때만)
      _selection = a.sel;
      _range = _validRange(_ids, a.range) && a.range!.focus == a.sel ? a.range : null;
    } else if (!_ids.nodeOf.containsKey(_selection)) {
      // 사라졌으면 가장 가까운 살아남은 조상
      var s = oldIds.nodeOf[_selection]?.parent;
      while (s != null && !_ids.nodeOf.containsKey(oldIds.idOf[s]!)) {
        s = s.parent;
      }
      _selection = s != null ? oldIds.idOf[s]! : _ids.idOf[next]!;
    }
    _tidy();
  }

  // 없어진 노드·자식 없는 노드의 접힘을 지우고, 숨은 선택은 조상을 펼쳐 보인다
  void _tidy() {
    folded.removeWhere((id) => _ids.nodeOf[id]?.children.isNotEmpty != true);
    revealPath(_selection);
    // 범위는 끝이 살아 있고 같은 부모이며 focus가 선택일 때만 남는다(범위 명령은 명령 뒤 다시 건다)
    if (_range != null && (_range!.focus != _selection || rangeNodes() == null)) _range = null;
  }

  Map<int, MNode> _byStart(MNode t) {
    final m = <int, MNode>{};
    _walk(t, (n) {
      if (!n.virtual) m.putIfAbsent(n.start, () => n);
    });
    return m;
  }

  /// id 승계: 이동 명령은 moved로 하위 트리를 짝짓고, 나머지는 이전 노드 시작 위치를 변경으로 옮겨 새 노드 시작과 맞춘다.
  /// 1차: 시작 뒤 글자가 지워지지 않은 노드(삽입은 뒤로 밀림), 2차: 시작이 지운 구간 안쪽이 아닌 노드(앞에 삽입, 기호만 교체).
  /// 제목 줄(시작~제목 끝)이 통째로 지워진 노드는 2차에서 잇지 않는다(그 자리의 새 노드는 다른 노드다).
  /// 남은 새 노드는 새 id. 가상 루트는 늘 같은 id
  _Ids _succeed(MNode old, MNode next, ChangeDesc? ch, [Moved? moved]) {
    final ids = _Ids();
    if (next.virtual) ids.set(next, _virtualId);
    void take(MNode o, MNode n) {
      final id = _ids.idOf[o];
      if (id != null && !ids.nodeOf.containsKey(id) && !ids.idOf.containsKey(n)) ids.set(n, id);
    }

    void pair(MNode o, MNode n) {
      take(o, n);
      for (final (i, c) in o.children.indexed) {
        if (i < n.children.length) pair(c, n.children[i]);
      }
    }

    // 형제 범위 이동이면 from·to부터 count개 연속 형제를 차례로 짝짓는다
    // 빈 경로면 p[-1] + k = NaN 경로라 nodeAt이 실패한다 → null
    MNode? nth(MNode t, Path p, int k) => p.isEmpty ? null : _tryAt(t, [...p.sublist(0, p.length - 1), p.last + k]);
    for (var k = 0; moved != null && k < (moved.count ?? 1); k++) {
      final mf = nth(old, moved.from, k);
      final mt = nth(next, moved.to, k);
      if (mf != null && mt != null) pair(mf, mt);
    }
    final starts = _byStart(next);
    final gone = <(int, int)>[];
    ch?.iterChangedRanges((a, b, _, _) {
      if (b > a) gone.add((a, b));
    });
    bool wiped(MNode o) => gone.any((g) => g.$1 <= o.start && max(o.headSpan.end, o.start + 1) <= g.$2);
    final olds = <MNode>[];
    _walk(old, (n) {
      if (!n.virtual) olds.add(n);
    });
    for (final (assoc, mode) in const [(1, MapMode.trackAfter), (-1, MapMode.trackDel)]) {
      for (final o in olds) {
        if (assoc < 0 && wiped(o)) continue;
        final p = ch != null ? ch.mapPos(o.start, assoc, mode) : o.start;
        final n = p == null ? null : starts[p];
        if (n != null) take(o, n);
      }
    }
    _walk(next, (n) {
      if (!ids.idOf.containsKey(n)) ids.set(n, _uuid());
    });
    return ids;
  }

  @override
  bool undo() => cmh.undo(_state, dispatch);
  @override
  bool redo() => cmh.redo(_state, dispatch);

  // ---------- 저장(순수 부분) ----------
  @override
  ({int rev, Uint8List bytes}) snapshotForSave() => (rev: _rev, bytes: encode(meta, text));

  /// 다른 이름으로 저장: 세션이 새 파일 이름을 쓴다. 가상 루트 제목만 바뀌고 원문·이력·id는 그대로
  @override
  void rename(String name) {
    _name = name;
    if (_tree.virtual) _tree.title = name;
  }

  /// 쓰기가 성공한 바이트와 그때의 rev. 이후 dirty는 이 바이트와 비교
  @override
  void markSaved(Uint8List bytes, int rev) {
    _baseline = (bytes: bytes, rev: rev);
    _baseText = decode(bytes).text;
    _untitled = false;
  }
}

Path _pathOfNode(MNode n) => pathOf(n);

/// 파일 바이트로 연다. UTF-8이 아니거나 CR 단독 줄바꿈이면 DecodeError
Session openSession(Uint8List bytes, {required String name, String? docId}) =>
    Session(decode(bytes), bytes, name, false, docId);

const UNTITLED = '제목 없음';

final _blankTitle = RegExp(r'^[ \t\r\n]*$');

/// 새 맵: 빈 문서 또는 `# 제목`(제목 명령과 같은 연산·안전망, 이력 밖). 기준선은 빈 파일. 표현할 수 없는 제목이면 예외
Session newSession([String? rootTitle, String? docId]) {
  Session blank(String text) => Session(Decoded(text: text, eol: '\n', bom: false), Uint8List(0), UNTITLED, true, docId);
  final s = blank('');
  if (rootTitle == null || _blankTitle.hasMatch(rootTitle)) return s;
  final r = s.execute(InsertChildOp(const [], rootTitle));
  if (r is ExecFail) throw CoreError('root title rejected: ${r.reason}');
  return blank(s.text);
}
