// .whmind 문서 세션: core TreeSession(트리 원본)을 지금 앱이 쓰는 DocSession 계약으로 보여 준다.
// 화면 쪽은 MNode를 읽으므로 트리를 내보낸 md(text)로 바꿔 파싱하고 노드를 순서대로 id에 짝짓는다(rev마다 다시) — 복사·메모·아웃라인이
// 쓰는 원문 좌표가 text와 맞는다. 꾸밈(style·경계·요약 필드)은 투영 제목 끝의 `<!-- mm: -->` 주석으로 보여 주고,
// 제목 바꾸기로 돌아온 주석은 다시 필드로 나눈다 — 꾸밈 패널·제목 편집 코드를 그대로 쓴다.
// 텍스트 전용 멤버: state = 내보낸 md의 읽기 전용 상태(커서 이동만), dispatch는 선택만·applyTextChange는 거부(트리 아웃라인은 다음 단계).
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:mindmap_core/mindmap_core.dart';
import 'package:mindmap_core/model.dart' as m;
import 'package:mindmap_core/commands.dart' show CmdOk, CmdFail, CmdResult;

import '../map/deco.dart';
import '../map/layout.dart' show Connector, MapStructure;

/// 투영 제목에 붙일 꾸밈 주석(없으면 null)
String? decoComment(m.TDoc d, m.TNode n) {
  final s = n.style ?? const {};
  DecoColor? fill;
  for (final c in DecoColor.values) {
    if (c.name == s['fill']) fill = c;
  }
  var shape = DecoShape.rect;
  for (final x in DecoShape.values) {
    if (x.name == s['shape']) shape = x;
  }
  DecoColor? branch;
  for (final c in DecoColor.values) {
    if (c.name == s['branch']) branch = c;
  }
  final sc = m.scheduleOf(n);
  final deco = Deco(
      fill: fill, shape: shape, branch: branch, boundary: d.boundaryOf(n.id)?['label'] as String?, summary: d.summaryOf(n.id)?['label'] as String?, start: sc?.start, end: sc?.end);
  return deco.isEmpty ? null : writeDeco(null, deco);
}

/// 제목 원문 → (보이는 제목, 꾸밈 주석 원문 or null): 제목 끝 꾸밈 주석 하나만
({String title, String? raw}) splitDecoText(String title) {
  final i = title.lastIndexOf(' <!-- mm:');
  if (i < 0) return (title: title, raw: null);
  final raw = title.substring(i + 1);
  return isDecoComment(raw) ? (title: title.substring(0, i), raw: raw) : (title: title, raw: null);
}

/// 꾸밈 → 스타일 맵(모르는 키는 그대로)
Map<String, Object?>? styleOf(Deco d, Map<String, Object?>? old) {
  final s = {...?old}
    ..remove('fill')
    ..remove('shape')
    ..remove('branch')
    ..remove('schedule');
  if (d.fill != null) s['fill'] = d.fill!.name;
  if (d.shape != DecoShape.rect) s['shape'] = d.shape.name;
  if (d.branch != null) s['branch'] = d.branch!.name;
  // 일정: 주석에 실려 온 날짜(시작 > 종료면 버린다 — 명령과 같은 규칙)
  if ((d.start != null || d.end != null) && (d.start == null || d.end == null || d.start!.compareTo(d.end!) <= 0)) {
    s['schedule'] = {'start': ?d.start, 'end': ?d.end};
  }
  return s.isEmpty ? null : s;
}

/// 제목 끝 주석이 앱 꾸밈 꼴이면 나눈 결과, 아니면 null(사용자가 쓴 주석·모르는 키·손상 주석은 제목 글자로 둔다)
({String title, Deco deco})? decoOf(String title) {
  final s = splitDecoText(title);
  if (s.raw == null || !decoKnownOnly(s.raw!)) return null;
  return (title: s.title, deco: parseDeco(s.raw));
}

m.TNode _convMd(String md, MNode x, String name, ({List<Map<String, Object?>> b, List<Map<String, Object?>> s}) into) {
  final title = x.virtual ? name : x.title;
  final dc = decoOf(title);
  final n = m.TNode(title: dc?.title ?? title, note: m.unwrapNote(noteText(md, x)), checked: x.checked);
  if (dc != null) {
    final d = dc.deco;
    n.style = styleOf(d, null);
    if (d.boundary != null) into.b.add({'id': m.newId('b_'), 'node': n.id, 'label': d.boundary});
    if (d.summary != null) into.s.add({'id': m.newId('s_'), 'parent': n.id, 'label': d.summary});
  }
  for (final c in x.children) {
    final k = _convMd(md, c, name, into);
    k.parent = n;
    n.children.add(k);
  }
  return n;
}

/// md 조각(붙여넣기) → 트리 노드 + 꾸밈의 경계·요약(그림은 옮기지 않는다). 루트 규칙은 파서 그대로 — 가상 루트면 그 자식들
({List<m.TNode> nodes, List<Map<String, Object?>> boundaries, List<Map<String, Object?>> summaries}) nodesFromMarkdown(String md) {
  final t = parse(md, '');
  final into = (b: <Map<String, Object?>>[], s: <Map<String, Object?>>[]);
  final ns = t.virtual ? [for (final c in t.children) _convMd(md, c, '', into)] : [_convMd(md, t, '', into)];
  return (nodes: ns, boundaries: into.b, summaries: into.s);
}

/// md 문서 → 트리(동기, 그림 없이 — v1 백업 복구용. 파일 가져오기는 core importMarkdown)
m.TDoc docFromMarkdown(String md, String name) {
  final into = (b: <Map<String, Object?>>[], s: <Map<String, Object?>>[]);
  final d = m.TDoc(root: _convMd(md, parse(md, name), name, into), boundaries: into.b, summaries: into.s);
  // frontmatter는 파서가 버리므로 루트 메모 앞에(가져오기와 같은 규칙)
  final fm = RegExp(r'^(---|\+\+\+)\n[\s\S]*?\n\1(?=\n|$)').firstMatch(md);
  if (fm != null) d.root.note = d.root.note.isEmpty ? fm[0]! : '${fm[0]!}\n\n${d.root.note}';
  d.reindex();
  return d;
}

/// 옛 md 백업의 미확정 입력(초안)을 트리 문서로 옮긴다: 초안은 노드를 옛 글의 (시작 위치, 제목 원문)으로 가리킨다.
/// md를 파싱한 트리와 그 글로 만든 트리 [s]는 모양이 같으므로(가져오기·v1 복구 모두 같은 파서) 앞에서부터 짝지어
/// 각 초안의 위치·제목을 지금 투영(내보낸 글)의 값으로 바꾼다. 짝을 못 찾은 초안은 그대로(복원 쪽이 보존 목록으로 돌린다)
List<Map<String, Object?>> draftsToTree(String md, String name, WhSession s, List<Map<String, Object?>> drafts) {
  final at = <String, String>{};
  void walk(MNode x, m.TNode n) {
    at['${x.start}\u0000${x.title}'] = n.id;
    if (x.children.length != n.children.length) return;
    for (var i = 0; i < n.children.length; i++) {
      walk(x.children[i], n.children[i]);
    }
  }

  walk(parse(md, name), s.t.tree);
  Map<String, Object?>? to(Object? pos, Object? check) {
    final id = at['$pos\u0000$check'];
    final n = id == null ? null : s.nodeOf(id);
    return n == null ? null : {'pos': n.start, 'check': n.title};
  }

  // 짝을 못 찾은 초안은 보존 목록(orphan)으로 — 옛 좌표를 새 투영에서 다시 해석하면 엉뚱한 노드에 붙을 수 있다
  Map<String, Object?> orphan(Map<String, Object?> e) => {'kind': 'orphan', 'text': e['text'] ?? ''};
  return [
    for (final e in drafts)
      () {
        if (e['kind'] == 'orphan') return e;
        final x = to(e['pos'], e['check']);
        if (x == null) return orphan(e);
        final out = {...e, ...x};
        final r = e['range'];
        if (r is Map) {
          final a = to((r['anchor'] as Map?)?['pos'], (r['anchor'] as Map?)?['check']);
          final f = to((r['focus'] as Map?)?['pos'], (r['focus'] as Map?)?['check']);
          if (a == null || f == null) return orphan(e);
          out['range'] = {'anchor': a, 'focus': f};
        }
        return out;
      }(),
  ];
}

/// 관계선 한 개(맵 그리기용)
class WhRelation {
  final String id, from, to;
  final String? label;

  /// 곡선 가운데를 기본 자리에서 옮긴 거리(맵 좌표). 기본 모양이면 0
  final Offset bend;
  const WhRelation(this.id, this.from, this.to, this.label, [this.bend = Offset.zero]);
}

/// 떠 있는 토픽 한 개(맵 좌표 — 루트 가운데가 원점)

/// 형제 구간 장식 한 개(맵 그리기용)
class WhRange {
  final String id, parent, from, to;
  final bool summary;
  final String? label;
  const WhRange(this.id, this.parent, this.from, this.to, this.summary, this.label);
}

class WhSession implements DocSession {
  final m.TreeSession t;

  /// 패키지 자원(resources/… → 바이트) — 그림
  final Map<String, Uint8List> resources;
  final Map<String, Uint8List> unknownEntries;
  final Map<String, Object?> manifestExtra;

  WhSession(this.t, {Map<String, Uint8List>? resources, this.unknownEntries = const {}, this.manifestExtra = const {}, Uint8List? bytes})
      : resources = resources ?? {},
        _baseline = (bytes: bytes ?? Uint8List(0), rev: 0) {
    t.subscribe(_onTree);
  }

  /// 파일 바이트로 연다(PackageError는 호출자가 안내)
  factory WhSession.open(Uint8List bytes, {required String name, String? docId}) {
    final p = m.decodePackage(bytes);
    return WhSession(m.TreeSession(p.doc, docId: docId, name: name),
        resources: {...p.resources}, unknownEntries: p.unknownEntries, manifestExtra: p.manifestExtra, bytes: bytes);
  }

  /// 새 맵: 루트 하나(제목 = 이름). [layout] = 처음 맵 설정(새 맵은 무지개 가지 — 복구·임시 세션은 빈 값)
  factory WhSession.blank({String? rootTitle, String? docId, Map<String, Object?>? layout}) {
    final d = m.TDoc(root: m.TNode(title: rootTitle ?? UNTITLED), layout: layout);
    return WhSession(m.TreeSession(d, docId: docId, name: UNTITLED, untitled: true));
  }

  // ---------- 투영 ----------
  int _projRev = -1;
  late MNode _tree;
  final _idOf = Map<MNode, String>.identity();
  final _nodeOf = <String, MNode>{};

  /// 내보낸 md를 파싱한 트리와 짝짓기. 모양이 다르면 메모를 모두 인용으로 감싸 한 번 더, 그래도 다르면 직접 투영 —
  /// 그때는 원문 좌표가 없으니 [exact] = false(복사·잘라내기 거부)
  void _project() {
    if (_projRev == t.rev) return;
    var x = exportText();
    exact = true;
    if (!_tryPair(x)) {
      x = exportText(quoteNotes: true);
      if (!_tryPair(x)) {
        _idOf.clear();
        _nodeOf.clear();
        _tree = _direct(t.tree, null);
        exact = false;
      }
    }
    _projText = x;
    _projRev = t.rev;
  }

  /// 투영 노드의 원문 좌표가 text와 맞는가
  bool exact = true;
  String _projText = '';

  bool _tryPair(String x) {
    _idOf.clear();
    _nodeOf.clear();
    final p = parse(x, t.tree.title);
    if (!_pair(p, t.tree)) return false;
    _tree = p;
    return true;
  }

  bool _pair(MNode x, m.TNode n) {
    if (x.children.length != n.children.length || x.checked != n.checked) return false;
    _idOf[x] = n.id;
    _nodeOf[n.id] = x;
    for (var i = 0; i < n.children.length; i++) {
      if (!_pair(x.children[i], n.children[i])) return false;
    }
    return true;
  }

  MNode _direct(m.TNode n, MNode? parent) {
    final x = MNode(parent == null ? Kind.root : Kind.list, parent)
      ..title = joinTitle(n.title, decoComment(t.doc, n))
      ..checked = n.checked;
    x.inline = [if (x.title.isNotEmpty) {'type': 'text', 'value': x.title}];
    final blocks = <MdNode>[
      if (n.image?['src'] is String) ...((mdast('![](${n.image!['src']})')['children'] as List).cast<MdNode>()),
      if (n.note.isNotEmpty) ...((mdast(n.note)['children'] as List).cast<MdNode>()),
    ];
    x.notes = [for (final b in blocks) Note(0, 0, b)];
    x.children.addAll([for (final c in n.children) _direct(c, x)]);
    _idOf[x] = n.id;
    _nodeOf[n.id] = x;
    return x;
  }

  // ---------- DocSession ----------
  @override
  String get docId => t.docId;
  @override
  String get name => t.name;
  @override
  Decoded get meta => const Decoded(text: '', eol: '\n', bom: false);
  @override
  int get rev => t.rev;
  int get editRev => t.editRev;
  @override
  ({Uint8List bytes, int rev}) get baseline => _baseline;
  ({Uint8List bytes, int rev}) _baseline;
  @override
  bool get untitled => t.untitled;
  @override
  Set<String> get folded => t.folded;
  @override
  String get selection => t.selection;
  @override
  RangeSel? get range => t.range;
  @override
  MNode get tree {
    _project();
    return _tree;
  }

  @override
  bool get dirty => t.dirty;

  /// 내보낸 md(아웃라인 읽기 전용 표시·화면 읽기·백업용) — 투영과 같은 글
  @override
  String get text {
    _project();
    return _projText;
  }

  /// .md로 내보내기: 그림은 문서 폴더의 assets/<이름>을 가리킨다(옛 md 모드·가져오기와 같은 자리)
  String exportMd() => m.exportMarkdown(t.doc, suffix: (n) => decoComment(t.doc, n) ?? '', resourcePath: (r) => 'assets/${r.split('/').last}');

  String exportText({bool quoteNotes = false}) => m.exportMarkdown(t.doc, suffix: (n) => decoComment(t.doc, n) ?? '', quoteNotes: quoteNotes);

  DocState? _state;
  int _stateRev = -1;

  /// 읽기 전용 원문 상태. 커서(선택)는 rev가 바뀌어도 이어 간다(아웃라인 클릭·F6)
  @override
  DocState get state {
    final s0 = _state;
    if (s0 != null && _stateRev == t.rev) return s0;
    final x = text;
    final head = s0 == null ? 0 : s0.selection.head.clamp(0, x.length);
    _stateRev = t.rev;
    return _state = DocState.create(x, selection: Sel(head));
  }

  final _listeners = <void Function(Change c)>[];
  String _lastText = '';

  void _onTree(m.DocChange c) {
    final before = _lastText;
    final after = text;
    _lastText = after;
    final tr = DocState.create(before).update(changes: ChangeSpec(from: 0, to: before.length, insert: after));
    final reason = switch (c.reason) {
      m.TReason.undo => Reason.undo,
      m.TReason.redo => Reason.redo,
      m.TReason.cmd || m.TReason.fold || m.TReason.restore || m.TReason.remote => Reason.cmd,
    };
    final ch = Change(c.rev, reason, c.focusId, tr);
    for (final f in [..._listeners]) {
      f(ch);
    }
  }

  @override
  void Function() subscribe(void Function(Change c) f) {
    if (_listeners.isEmpty) _lastText = text;
    _listeners.add(f);
    return () => _listeners.remove(f);
  }

  @override
  String? idOf(MNode n) {
    _project();
    return _idOf[n];
  }

  @override
  MNode? nodeOf(String id) {
    _project();
    return _nodeOf[id];
  }

  @override
  Path? pathOf(String id) => t.pathOf(id);

  @override
  String? idAt(Path path) {
    var n = t.tree;
    for (final i in path) {
      if (i < 0 || i >= n.children.length) return null;
      n = n.children[i];
    }
    return n.id;
  }

  @override
  MNode get selectedNode => nodeOf(t.selection) ?? tree;
  @override
  bool isFolded(MNode n) {
    final id = idOf(n);
    return id != null && t.folded.contains(id);
  }

  @override
  bool select(String id) => t.select(id);
  @override
  List<MNode>? rangeNodes([Object? r = currentRange]) {
    final ns = t.rangeNodes(r);
    return ns == null ? null : [for (final n in ns) nodeOf(n.id)!];
  }

  @override
  bool setRange(RangeSel? r) => t.setRange(r);
  @override
  bool toggleFold(String id) => t.toggleFold(id);
  @override
  bool revealPath(String id) => t.revealPath(id);
  @override
  bool peek(String id) => t.peek(id);
  @override
  void unpeek(String id) => t.unpeek(id);

  /// 메모 편집기에는 트리의 메모 글 그대로(보호 인용·그림 필드 없이)
  @override
  String noteOf(MNode n) {
    final id = idOf(n);
    return id == null ? '' : t.nodeOf(id)?.note ?? '';
  }

  /// 아웃라인 원문 편집은 받지 않는다(트리가 원본 — 트리 아웃라인은 다음 단계). 커서 이동만 기억한다
  @override
  bool dispatch(Transaction tr) {
    if (tr.docChanged || !identical(tr.startState, _state)) return false;
    _state = tr.state;
    return true;
  }
  @override
  bool applyTextChange(Object changes, [String userEvent = 'input.type']) => false;

  @override
  Exec execute(Op o, {RangeSel? range}) {
    final id = idAt(o.path);
    if (id == null) return const ExecFail('unknown node');
    String? idAtOff(int k) => o.path.isEmpty ? null : idAt([...o.path.sublist(0, o.path.length - 1), o.path.last + k]);
    // 범위 개수가 틀리면(0 이하·형제 끝 넘음) 한 노드로 줄이지 않고 거부
    final k = switch (o) {
      RemoveOp(:final count) || MoveSiblingOp(:final count) || IndentOp(:final count) || OutdentOp(:final count) || InsertParentOp(:final count) => count ?? 1,
      _ => 1,
    };
    if (k < 1 || (k > 1 && idAtOff(k - 1) == null)) return const ExecFail('bad count');
    RangeSel? group(int? count) => k <= 1 ? null : RangeSel(anchor: id, focus: idAtOff(k - 1)!);

    final r = switch (o) {
      RenameOp(:final title) => () {
          final dc = decoOf(title);
          final d = dc?.deco ?? Deco.none;
          final n = t.nodeOf(id)!;
          return t.decorate(id,
              title: dc?.title ?? title, style: styleOf(d, n.style) ?? const {}, boundary: () => d.boundary, summary: () => d.summary);
        }(),
      SetNoteOp(:final note) => t.setNote(id, note),
      InsertChildOp(:final title) => t.addChild(id, title),
      InsertSiblingOp(:final title, :final after) => t.addSibling(id, title, after),
      RemoveOp(:final count) => k > 1 ? t.removeRange(group(count)!) : t.remove(id),
      MoveSiblingOp(:final dir, :final count) =>
        dir < 0 ? t.moveUp(id, range ?? group(count)) : t.moveDown(id, range ?? group(count)),
      IndentOp(:final count) => t.indent(id, range ?? group(count)),
      OutdentOp(:final count) => t.outdent(id, range ?? group(count)),
      InsertParentOp(:final title, :final count) => t.addParent(id, title, group(count)),
      PasteOp(:final clip) => _paste(id, clip),
    };
    return switch (r) {
      CmdOk(:final changed, :final focusId) => ExecOk(changed, focusId),
      CmdFail(:final reason) => ExecFail(reason),
    };
  }

  CmdResult _paste(String parentId, String clip) {
    switch (readClip(clip)) {
      case ClipReject(:final reason):
        return CmdFail(reason, reason);
      case ClipLine(:final title):
        return t.addChild(parentId, title);
      case ClipNodes(:final text):
        // 정규화된 글(들여쓰기 글 → 목록)을 쓰고, 꾸밈 주석의 경계·요약도 옮긴다
        final r = nodesFromMarkdown(text);
        return t.paste(parentId, r.nodes, boundaries: r.boundaries, summaries: r.summaries);
    }
  }

  // ---------- 형제 구간 요약·범위 ----------
  /// 맵이 그릴 형제 구간 장식(맞지 않는 구간은 빼고)
  List<WhRange> ranges() {
    final d = t.doc;
    return [
      for (final (list, summary) in [(d.boundaries, false), (d.summaries, true)])
        for (final e in list)
          if (m.TDoc.isRange(e) && d.rangeOf(e) != null)
            WhRange('${e['id']}', '${e['parent']}', '${e['from']}', '${e['to']}', summary, e['label'] as String?),
    ];
  }

  /// 구간 from..to(같은 부모 형제)의 범위·요약 지금 값
  ({String? boundary, String? summary}) rangeDecoOf(String parent, String from, String to) {
    String? of(List<Map<String, Object?>> l) =>
        l.where((e) => m.TDoc.isRange(e) && e['parent'] == parent && e['from'] == from && e['to'] == to).map((e) => (e['label'] as String?) ?? '').firstOrNull;
    return (boundary: of(t.doc.boundaries), summary: of(t.doc.summaries));
  }

  // ---------- 관계선·떠 있는 토픽 ----------
  List<WhRelation> relations() =>
      [for (final r in t.doc.relationships) WhRelation('${r['id']}', '${r['from']}', '${r['to']}', r['label'] as String?, _bendOf(r['bend']))];

  static Offset _bendOf(Object? b) => b is Map && b['x'] is num && b['y'] is num ? Offset((b['x'] as num).toDouble(), (b['y'] as num).toDouble()) : Offset.zero;

  /// 토픽 일정(날짜만). 없으면 null
  ({String? start, String? end})? scheduleOf(String id) {
    final n = t.nodeOf(id);
    return n == null ? null : m.scheduleOf(n);
  }

  CmdResult setSchedule(String id, String? start, String? end) => t.setSchedule(id, start, end);

  /// 일정이 있는 토픽(문서 순서 — 간트 줄): 깊이는 루트 0
  List<({String id, int depth, String? start, String? end, bool? checked})> schedules() {
    final out = <({String id, int depth, String? start, String? end, bool? checked})>[];
    void walk(m.TNode n, int depth) {
      final sc = m.scheduleOf(n);
      if (sc != null) out.add((id: n.id, depth: depth, start: sc.start, end: sc.end, checked: n.checked));
      for (final c in n.children) {
        walk(c, depth + 1);
      }
    }

    walk(t.doc.root, 0);
    return out;
  }

  /// 관계선 몸통 옮기기(실행 취소 한 단계)
  CmdResult setRelationBend(String id, Offset bend) => t.setRelationshipBend(id, bend.dx, bend.dy);

  /// 떠 있는 토픽(루트의 자식 + style.float)의 자리(맵 좌표, 왼쪽 위). 아니면 null
  Offset? floatOf(String id) {
    final n = t.nodeOf(id);
    final p = n == null ? null : m.floatPos(n);
    return p == null ? null : Offset(p.x, p.y);
  }


  // ---------- 배치 ----------
  /// 파일에 저장한 배치(없거나 모르는 값이면 오른쪽 트리)
  MapStructure get structure => MapStructure.byName(t.doc.layout['structure']) ?? MapStructure.right;

  CmdResult setStructure(MapStructure st) => t.setLayout('structure', st.name);

  /// 연결선 모양(없음·null·모르는 값 = null → 구조 기본). 고른 값은 늘 이름으로 저장 — 구조를 바꿔도 유지
  Connector? get connector => Connector.byName(t.doc.layout['connector']);
  CmdResult setConnector(Connector c) => t.setLayout('connector', c.name);

  /// 맵 토픽 모양(없음·모르는 값 = 상자)
  DecoShape get topicShape => DecoShape.values.where((v) => v.name == t.doc.layout['topicShape']).firstOrNull ?? DecoShape.rect;
  CmdResult setTopicShape(DecoShape sh) => t.setLayout('topicShape', sh.name);

  /// 맵 설정 한 개(이름·불리언으로 저장, 실행 취소 한 단계 — 해석은 map/map_style.dart)
  CmdResult setLayoutValue(String key, Object value) => t.setLayout(key, value);

  // ---------- 백업(v2) ----------
  final _b64 = <String, String>{};

  /// 백업 레코드에 더할 값: 트리 JSON + 참조하는 그림 전부(base64). 'text'(내보낸 md)는 흐름이 넣는다 — 옛 앱도 md로 복구 가능.
  /// 원본 파일이 바뀌거나 지워져도 백업만으로 되살릴 수 있게 저장된 그림도 넣는다.
  /// shortcut: 백업마다 모든 참조 그림을 쓴다, 그림이 많아 백업이 느려지면 내용 주소 IDB 자원 저장소로
  Map<String, Object?> backupExtra() {
    final used = m.referencedResources(t.doc);
    return {
      'v': 2,
      'content': m.encodeContent(t.doc),
      'res': {for (final n in used) if (resources[n] != null) n: _b64[n] ??= base64Encode(resources[n]!)},
    };
  }

  /// 백업 되살리기(실행 취소 한 단계). v2 = 트리 그대로, v1 = md 글을 트리로(그림 없이).
  /// 내용·그림을 모두 검증한 뒤에만 한 번에 바꾼다 — 실패하면 문서·자원 그대로 false
  bool restore(Map<String, Object?> b) {
    final m.TDoc d;
    final add = <String, Uint8List>{};
    try {
      if (b['v'] == 2 && b['content'] is String) {
        d = m.decodeContent(b['content'] as String);
        final res = b['res'] ?? const {};
        if (res is! Map) return false;
        var total = 0;
        for (final e in res.entries) {
          final name = '${e.key}';
          final bytes = base64Decode('${e.value}');
          total += bytes.length;
          if (bytes.length > m.maxResourceBytes || total > m.maxResourcesTotal) return false;
          if (!m.resourceOk(name, bytes)) return false; // 16자·64자 이름 모두
          add[name] = bytes;
        }
        if (m.referencedResources(d).any((n) => add[n] == null && resources[n] == null)) return false;
      } else {
        d = docFromMarkdown('${b['text'] ?? ''}', name);
      }
    } catch (_) {
      return false;
    }
    // 자원을 먼저 넣고 문서를 바꾼다 — 바뀜 알림을 받는 쪽(썸네일·백업)이 그림 없는 문서를 보지 않게
    final fresh = [for (final k in add.keys) if (!resources.containsKey(k)) k];
    resources.addAll(add);
    if (t.replaceAll(d)) return true;
    for (final k in fresh) {
      resources.remove(k);
    }
    return false;
  }

  // ---------- 저장 ----------
  final _snapshots = <int, String>{};

  @override
  ({int rev, Uint8List bytes}) snapshotForSave() {
    final snap = t.snapshot();
    // 겹친 저장 요청의 지문을 지우지 않는다 — 앞 요청이 늦게 성공해도 그 지문으로 저장 기준을 맞춘다
    _snapshots[snap.rev] = snap.content;
    final used = m.referencedResources(t.doc);
    final res = {for (final e in resources.entries) if (used.contains(e.key)) e.key: e.value};
    return (rev: snap.rev, bytes: m.encodePackage(m.Package(t.doc, res, unknownEntries: unknownEntries, manifestExtra: manifestExtra)));
  }

  @override
  void rename(String name) => t.rename_(name);

  @override
  void markSaved(Uint8List bytes, int rev) {
    _baseline = (bytes: bytes, rev: rev);
    final c = _snapshots[rev];
    if (c != null) t.markSaved(c);
    _snapshots.removeWhere((k, _) => k <= rev);
  }

  @override
  bool undo() => t.undo();
  @override
  bool redo() => t.redo();
}
