// 맵 명령. 각 명령 = core 연산 → 기대 트리 → 안전망 → 트랜잭션 1회(Session.execute). 거부면 텍스트·이력 불변.
// 이름(remove·indent·setNote…)이 core 연산과 겹쳐 바렐에 넣지 않는다: `import 'package:mindmap_core/commands.dart' as cmd;`
// ignore_for_file: constant_identifier_names (원래 이름 그대로)
library;

import '../core/clip.dart';
import '../core/js.dart';
import '../core/tree.dart';
import 'doc_session.dart';
import 'session.dart';

/// { ok: true; changed; focusId } | { ok: false; reason; userMessage }
sealed class CmdResult {
  const CmdResult();
  bool get ok;
  Map<String, Object?> toJson();
}

final class CmdOk extends CmdResult {
  final bool changed;
  final String focusId;
  const CmdOk(this.changed, this.focusId);
  @override
  bool get ok => true;
  @override
  Map<String, Object?> toJson() => {'ok': true, 'changed': changed, 'focusId': focusId};
}

final class CmdFail extends CmdResult {
  final String reason;
  final String userMessage;
  const CmdFail(this.reason, this.userMessage);
  @override
  bool get ok => false;
  @override
  Map<String, Object?> toJson() => {'ok': false, 'reason': reason, 'userMessage': userMessage};
}

/// 대화상자 문구의 알림
abstract final class MSG {
  static const rejected = '이 변경을 적용하지 못했습니다. 입력한 제목은 그대로입니다.';
  static const unchanged = '이 변경을 적용하지 못했습니다. 원문은 그대로입니다.'; // 제목 입력이 없는 명령(삭제·이동)
  static const virtualRoot = '루트 이름은 파일 이름입니다. 바꾸려면 다른 이름으로 저장하세요.';
  static const rootDelete = '루트는 삭제할 수 없습니다.';
  static const rootMove = '루트는 옮길 수 없습니다.';
  static const rootParent = '루트 위에는 부모를 넣을 수 없습니다.';
  static const parentBare = '빈 항목은 부모로 묶을 수 없습니다. 원문은 그대로입니다.';
  static const parentShared = '같은 줄에 부모 기호가 있는 항목은 묶을 수 없습니다 — 아웃라인에서 줄을 나눠 주세요.';
  static const note = '이 메모를 적용하지 못했습니다. 입력한 메모는 그대로입니다.';
  static const paste = '이 내용을 붙여넣지 못했습니다. 원문은 그대로입니다.';
  static const pasteFrontmatter = 'frontmatter가 있는 텍스트는 붙여넣을 수 없습니다. 원문은 그대로입니다.';
  static const pasteDefinition = '링크 참조 정의([id]: url)가 있는 텍스트는 붙여넣을 수 없습니다. 원문은 그대로입니다.';
  static const pasteShape = '헤딩·리스트·줄 단위 텍스트만 노드로 붙여넣을 수 있습니다(코드·표·HTML로 시작하면 안 됨). 원문은 그대로입니다.';
  static const pasteEmpty = '붙여넣을 내용이 없습니다.';
  static const unknown = '선택한 노드를 찾지 못했습니다.';
}

CmdFail _fail(String reason, String userMessage) => CmdFail(reason, userMessage);
// 빈 제목 확정은 명령이 아니다(편집 세션이 원복). 명령으로 오면 거부
final _blankRe = RegExp(r'^[ \t\r\n]*$');
bool _blank(String title) => _blankRe.hasMatch(title);
const _EMPTY = CmdFail('empty-title', MSG.rejected);

CmdResult _of(Exec r, String message) => switch (r) {
      ExecOk(:final changed, :final focusId) => CmdOk(changed, focusId),
      ExecFail(:final reason) => _fail(reason, message),
    };

CmdResult _exec(DocSession s, Op o, [String message = MSG.rejected, RangeSel? range]) => _of(s.execute(o, range: range), message);

CmdResult addChild(DocSession s, String parentId, String title) {
  final path = s.pathOf(parentId);
  if (path == null) return _fail('unknown-node', MSG.unknown);
  return _blank(title) ? _EMPTY : _exec(s, InsertChildOp(path, title));
}

/// 루트에서는 자식(루트에서 Enter·⇧Enter = 자식)
CmdResult addSibling(DocSession s, String id, String title, [bool? after]) {
  final path = s.pathOf(id);
  if (path == null) return _fail('unknown-node', MSG.unknown);
  if (_blank(title)) return _EMPTY;
  return _exec(s, path.isNotEmpty ? InsertSiblingOp(path, title, after: after) : InsertChildOp(path, title));
}

/// 가상 루트 제목은 파일 이름(거부). 단 파일이 없는 빈 새 맵의 루트 입력은 H1을 만든다
CmdResult rename(DocSession s, String id, String title) {
  final path = s.pathOf(id);
  if (path == null) return _fail('unknown-node', MSG.unknown);
  if (_blank(title)) return _EMPTY;
  final n = s.nodeOf(id)!;
  if (!n.virtual) return _exec(s, RenameOp(path, title));
  if (s.untitled && n.children.isEmpty && jsTrim(s.text).isEmpty) return _exec(s, InsertChildOp(path, title));
  return _fail('virtual-root', MSG.virtualRoot);
}

/// 하위 트리·메모째 삭제. 다음 선택: 다음 형제 → 이전 형제 → 부모
CmdResult remove(DocSession s, String id) {
  final path = s.pathOf(id);
  if (path == null) return _fail('unknown-node', MSG.unknown);
  if (path.isEmpty) return _fail('root', MSG.rootDelete);
  return _exec(s, RemoveOp(path), MSG.unchanged);
}

CmdResult _move(DocSession s, String id, Op Function(Path path) o) {
  final path = s.pathOf(id);
  if (path == null) return _fail('unknown-node', MSG.unknown);
  if (path.isEmpty) return _fail('root', MSG.rootMove);
  return _exec(s, o(path), MSG.unchanged);
}

CmdResult moveUp(DocSession s, String id) => _move(s, id, (path) => MoveSiblingOp(path, -1));
CmdResult moveDown(DocSession s, String id) => _move(s, id, (path) => MoveSiblingOp(path, 1));

/// 바로 위 형제의 마지막 자식으로
CmdResult indent(DocSession s, String id) => _move(s, id, (path) => IndentOp(path));

/// 부모의 다음 형제로
CmdResult outdent(DocSession s, String id) => _move(s, id, (path) => OutdentOp(path));

CmdResult setNote(DocSession s, String id, String md) {
  final path = s.pathOf(id);
  return path != null ? _exec(s, SetNoteOp(path, md), MSG.note) : _fail('unknown-node', MSG.unknown);
}

// ---------- 형제 범위: 범위 하나 = 패치 하나 = 실행 취소 한 번 ----------
typedef _Group = ({Path path, int count});

_Group? _group(DocSession s, RangeSel r) {
  final nodes = s.rangeNodes(r);
  return nodes != null ? (path: s.pathOf(s.idOf(nodes[0])!)!, count: nodes.length) : null;
}

/// 범위를 하위 트리·메모째 삭제. 다음 선택: 범위 뒤 형제 → 범위 앞 형제 → 부모(범위 해제)
CmdResult removeRange(DocSession s, RangeSel r) {
  final g = _group(s, r);
  if (g == null) return _fail('unknown-node', MSG.unknown);
  return _exec(s, RemoveOp(g.path, count: g.count), MSG.unchanged, null);
}

// 이동 뒤에도 같은 범위(같은 id들)를 고른다. 선택·범위는 세션이 명령 준비 때 정한다(구독 이벤트·반환값·다시 실행이 같다)
CmdResult _moveRange(DocSession s, RangeSel r, Op Function(_Group g) o) {
  final g = _group(s, r);
  return g != null ? _exec(s, o(g), MSG.unchanged, r) : _fail('unknown-node', MSG.unknown);
}

CmdResult moveRangeUp(DocSession s, RangeSel r) => _moveRange(s, r, (g) => MoveSiblingOp(g.path, -1, count: g.count));
CmdResult moveRangeDown(DocSession s, RangeSel r) => _moveRange(s, r, (g) => MoveSiblingOp(g.path, 1, count: g.count));

/// 범위째 바로 위 형제의 마지막 자식들로
CmdResult indentRange(DocSession s, RangeSel r) => _moveRange(s, r, (g) => IndentOp(g.path, count: g.count));

/// 범위째 부모의 다음 형제들로(순서 유지)
CmdResult outdentRange(DocSession s, RangeSel r) => _moveRange(s, r, (g) => OutdentOp(g.path, count: g.count));

/// 부모 삽입(⌘Enter): 노드 하나(또는 형제 범위) 자리에 새 노드를 넣고 대상들을 그 자식으로. 실행 취소 1회.
/// 대상 id·접힘은 그대로, 새 부모는 새 id이고 명령 뒤 선택. 루트가 대상에 들어가면 거부
CmdResult addParent(DocSession s, String id, String title, [RangeSel? range]) {
  _Group? single() {
    final path = s.pathOf(id);
    return path != null ? (path: path, count: 1) : null;
  }

  final g = range != null && s.rangeNodes(range) != null ? _group(s, range) : single();
  if (g == null) return _fail('unknown-node', MSG.unknown);
  if (g.path.isEmpty) return _fail('root', MSG.rootParent);
  if (_blank(title)) return _EMPTY;
  final r = s.execute(InsertParentOp(g.path, title, count: g.count));
  if (r is ExecFail) {
    // 알려진 한계는 이유를 알린다(일반 거부 문구로는 원인을 모른다)
    final why = switch (r.reason) {
      'untitled list item cannot go under a new parent' => MSG.parentBare,
      'node shares a line with its parent' => MSG.parentShared,
      _ => MSG.rejected,
    };
    return _fail(r.reason, why);
  }
  return _of(r, MSG.rejected);
}

/// 범위 원문(클립보드 text/plain). 각 하위 트리만(사이에 낀 부모 메모는 넣지 않는다). 계층을 지킬 수 없으면 null
String? copyRange(DocSession s, RangeSel r) {
  final g = _group(s, r);
  if (g == null) return null;
  try {
    return copySubtree(s.text, s.tree, g.path, g.count);
  } catch (_) {
    return null;
  }
}

/// 노드·하위·메모 원문(클립보드 text/plain)
String? copy(DocSession s, String id) {
  final path = s.pathOf(id);
  return path != null ? copySubtree(s.text, s.tree, path) : null;
}

/// 클립보드의 헤딩·리스트는 마지막 자식들로, 한 줄 텍스트는 자식 하나로. 붙여넣기 한 번 = 실행 취소 한 번
CmdResult paste(DocSession s, String parentId, String clipboard) {
  final path = s.pathOf(parentId);
  if (path == null) return _fail('unknown-node', MSG.unknown);
  final r = s.execute(PasteOp(path, clipboard));
  if (r is ExecOk) return _of(r, MSG.paste);
  final reason = (r as ExecFail).reason;
  return switch (reason) {
    'empty' => _fail(reason, MSG.pasteEmpty),
    'frontmatter' => _fail(reason, MSG.pasteFrontmatter),
    'link reference definition' => _fail(reason, MSG.pasteDefinition),
    'first block must be a heading, list or one-line text' => _fail(reason, MSG.pasteShape),
    _ => _fail(reason, MSG.paste),
  };
}

/// 맵·아웃라인·메모 공통 이력. 되돌린 뒤 선택은 그 명령 전 선택(다시 실행은 명령 뒤 선택)
bool undo(DocSession s) => s.undo();
bool redo(DocSession s) => s.redo();
