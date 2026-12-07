// 트리 타입과 경로. 모든 offset은 LF 텍스트(text.dart의 decode 결과) 기준이다.
import 'errors.dart';

/// mdast 노드(JSON 같은 Map. 키 순서는 JS와 같다)
typedef MdNode = Map<String, Object?>;

class Range {
  int start;
  int end;
  Range(this.start, this.end);
  Map<String, Object?> toJson() => {'start': start, 'end': end};
  @override
  String toString() => '[$start, $end)';
}

typedef Span = Range;
typedef Path = List<int>;

class TextEdit extends Range {
  final String text;
  TextEdit(super.start, super.end, this.text);
  @override
  Map<String, Object?> toJson() => {'start': start, 'end': end, 'text': text};
}

class Note extends Range {
  final MdNode block;
  Note(super.start, super.end, this.block);
}

enum Kind { root, heading, list }

/// decide·place가 보는 형제 정보. 붙여넣기는 아직 파일에 없는 형제를 이것으로 흉내 낸다
abstract interface class Sib {
  Kind get kind;
  int get depth;
  int get indent;
  String get marker;
  int get pad;
  bool get ordered;
}

class TitleLit {
  final String display;
  final String raw;
  const TitleLit(this.display, this.raw);
  Map<String, Object?> toJson() => {'display': display, 'raw': raw};
}

class Def {
  final String key;
  final MdNode node;
  final int start;
  const Def(this.key, this.node, this.start);
}

class MNode implements Sib {
  @override
  Kind kind;
  bool virtual = false; // 파일명 가상 루트(파일에 안 씀)
  @override
  int depth = 0; // heading 깊이. 가상 루트 0
  String title = ''; // 제목 편집 원문(인라인 md 포함, task 체크박스 제외). 제목 줄바꿈(hard break·`<br>`)은 '\n', 그 밖 줄바꿈은 공백
  List<TitleLit> titleLits = []; // 제목 안 리터럴(인라인 코드·HTML·링크)의 화면용 한 줄 표시와 원문(줄바꿈 포함인 것만)
  List<MdNode> inline = []; // 제목의 mdast 인라인(비교용)
  bool? checked; // list task 체크 상태. heading·일반 항목은 null
  Span? titleSpan; // 제목 텍스트 구간(없으면 빈 제목)
  Span headSpan = Range(0, 0); // 제목 줄 전체: heading 노드 구간 / list는 [줄 시작, 제목 문단 끝]
  int start = 0; // 노드 전체 구간 시작(줄 시작, 들여쓰기 포함. shared면 기호 시작)
  int end = 0; // 노드 전체 구간 끝 = 하위 마지막 블록 끝(마지막 EOL 제외)
  List<Note> notes = []; // 메모 블록들(원본 순서). start는 줄 시작
  List<MNode> children = [];
  MNode? parent;
  // list 전용. 열(column)은 탭을 다음 4열 정지점으로 센 값
  @override
  int indent = 0; // 기호 앞 열 수
  @override
  String marker = ''; // '-', '*', '+', '1.', '3)' …
  int markerStart = 0; // 기호 첫 글자 offset
  bool shared = false; // `- - a`처럼 조상 기호와 한 줄을 쓰는가(그러면 start = markerStart)
  @override
  int pad = 0; // 기호 뒤 공백 열 수
  int contentCol = 0; // 본문 열(메모·하위의 기준 들여쓰기). heading/root는 0
  int contentStart = 0; // 기호 뒤 첫 글자 offset(task 체크박스 포함)
  @override
  bool ordered = false;
  bool loose = false; // 소속 리스트가 느슨한가(항목 사이 빈 줄)
  int listId = -1; // 소속 mdast list의 시작 offset(같은 리스트 판별용)
  Map<String, MdNode>? defs; // 루트만: 문서 전체 정의(첫 정의 우선). 'd:'+링크 이름, 'f:'+각주 이름
  List<Def>? defList; // 루트만: 모든 정의(문서 순서)

  MNode(this.kind, this.parent);
}

typedef Tree = MNode;

/// 연산. JSON 모양은 정답 파일(ops.json)과 같다({op, path, ...})
sealed class Op {
  final Path path;
  const Op(this.path);

  String get name;
  Map<String, Object?> get _fields;
  Map<String, Object?> toJson() => {'op': name, 'path': path, ..._fields};

  static Op fromJson(Map<String, Object?> j) {
    final path = (j['path'] as List).cast<int>();
    final count = j['count'] as int?;
    final name = j['op'] as String;
    return switch (name) {
      'rename' => RenameOp(path, j['title'] as String),
      'setNote' => SetNoteOp(path, j['note'] as String),
      'insertChild' => InsertChildOp(path, j['title'] as String),
      'insertSibling' => InsertSiblingOp(path, j['title'] as String, after: j['after'] as bool?),
      'remove' => RemoveOp(path, count: count),
      'moveSibling' => MoveSiblingOp(path, j['dir'] as int, count: count),
      'indent' => IndentOp(path, count: count),
      'outdent' => OutdentOp(path, count: count),
      'insertParent' => InsertParentOp(path, j['title'] as String, count: count),
      'paste' => PasteOp(path, j['clip'] as String),
      _ => throw ArgumentError('unknown op $name'),
    };
  }
}

class RenameOp extends Op {
  final String title;
  const RenameOp(super.path, this.title);
  @override
  String get name => 'rename';
  @override
  Map<String, Object?> get _fields => {'title': title};
}

class SetNoteOp extends Op {
  final String note;
  const SetNoteOp(super.path, this.note);
  @override
  String get name => 'setNote';
  @override
  Map<String, Object?> get _fields => {'note': note};
}

class InsertChildOp extends Op {
  final String title;
  const InsertChildOp(super.path, this.title);
  @override
  String get name => 'insertChild';
  @override
  Map<String, Object?> get _fields => {'title': title};
}

class InsertSiblingOp extends Op {
  final String title;
  final bool? after;
  const InsertSiblingOp(super.path, this.title, {this.after});
  @override
  String get name => 'insertSibling';
  @override
  Map<String, Object?> get _fields => {'title': title, if (after != null) 'after': after};
}

// count: path부터 같은 부모의 연속된 형제 몇 개(형제 범위, 기본 1)
class RemoveOp extends Op {
  final int? count;
  const RemoveOp(super.path, {this.count});
  @override
  String get name => 'remove';
  @override
  Map<String, Object?> get _fields => {if (count != null) 'count': count};
}

class MoveSiblingOp extends Op {
  final int dir; // -1 | 1
  final int? count;
  const MoveSiblingOp(super.path, this.dir, {this.count});
  @override
  String get name => 'moveSibling';
  @override
  Map<String, Object?> get _fields => {'dir': dir, if (count != null) 'count': count};
}

class IndentOp extends Op {
  final int? count;
  const IndentOp(super.path, {this.count});
  @override
  String get name => 'indent';
  @override
  Map<String, Object?> get _fields => {if (count != null) 'count': count};
}

class OutdentOp extends Op {
  final int? count;
  const OutdentOp(super.path, {this.count});
  @override
  String get name => 'outdent';
  @override
  Map<String, Object?> get _fields => {if (count != null) 'count': count};
}

// 부모 삽입(⌘Enter): path부터 count개 형제 자리에 새 노드를 넣고 그 형제들을 새 노드의 자식으로
class InsertParentOp extends Op {
  final String title;
  final int? count;
  const InsertParentOp(super.path, this.title, {this.count});
  @override
  String get name => 'insertParent';
  @override
  Map<String, Object?> get _fields => {'title': title, if (count != null) 'count': count};
}

class PasteOp extends Op {
  final String clip;
  const PasteOp(super.path, this.clip);
  @override
  String get name => 'paste';
  @override
  Map<String, Object?> get _fields => {'clip': clip};
}

/// moved: 옮긴 하위 트리(count개 연속 형제면 from·to부터 count개)
class Moved {
  final Path from;
  final Path to;
  final int? count;
  const Moved(this.from, this.to, [this.count]);
  Map<String, Object?> toJson() => {'from': from, 'to': to, if (count != null) 'count': count};
}

/// 성공: edits는 before(LF) 좌표, allowed 밖 바이트는 불변이어야 한다. 거부: 원문 불변
sealed class OpResult {
  const OpResult();
  bool get ok;
  Map<String, Object?> toJson();
}

class OpOk extends OpResult {
  final List<TextEdit> edits;
  final List<Range> allowed;
  final Path focus;
  final Moved? moved;
  const OpOk(this.edits, this.allowed, this.focus, [this.moved]);
  @override
  bool get ok => true;
  @override
  Map<String, Object?> toJson() => {
    'ok': true,
    'edits': [for (final e in edits) e.toJson()],
    'allowed': [for (final a in allowed) a.toJson()],
    'focus': focus,
    if (moved != null) 'moved': moved!.toJson(),
  };
}

class OpFail extends OpResult {
  final String reason;
  const OpFail(this.reason);
  @override
  bool get ok => false;
  @override
  Map<String, Object?> toJson() => {'ok': false, 'reason': reason};
}

/// insertSibling의 after 기본값(ops·expect가 같이 쓴다): 아래 형제
bool siblingAfter([bool? after]) => after ?? true;

MNode nodeAt(MNode root, Path path) {
  var n = root;
  for (final i in path) {
    if (i < 0 || i >= n.children.length) throw CoreError('no node at ${path.join('.')}');
    n = n.children[i];
  }
  return n;
}

int count(MNode n) => 1 + n.children.fold(0, (a, c) => a + count(c));
