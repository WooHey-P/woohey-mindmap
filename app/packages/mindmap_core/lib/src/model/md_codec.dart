// md 가져오기·내보내기. 가져오기는 기존 파서(루트 규칙 그대로, parse.dart:325-337)의 트리를 TNode로 옮긴다.
// 꾸밈 주석처럼 앱이 아는 표기는 훅으로 받는다(core는 꾸밈 문법을 모른다).
import 'dart:typed_data';

import '../core/ops.dart' show escList, escHeading;
import '../core/parse.dart' show parse, mdast;
import '../core/tree.dart';
import '../note/note_text.dart';
import 'doc.dart';
import 'media.dart';
import 'package.dart' show resourceName, imageOk, maxResourceBytes, maxResourcesTotal;

/// 제목 원문 → (보이는 제목, 스타일, 경계 이름, 요약 이름). 앱의 꾸밈 주석 해석
typedef TitleSplit = ({String title, Map<String, Object?>? style, String? boundary, String? summary});

class MdImport {
  final TDoc doc;
  final Map<String, Uint8List> resources;

  /// 원래 경로를 읽지 못한 그림(메모에 원래 링크가 그대로 남는다)
  final List<String> missingImages;
  const MdImport(this.doc, this.resources, this.missingImages);
}

int _off(Map n, String which) => ((n['position'] as Map)[which] as Map)['offset'] as int;

void _walk(Object? x, void Function(Map n) f) {
  if (x is! Map) return;
  f(x);
  final k = x['children'];
  if (k is List) {
    for (final c in k) {
      _walk(c, f);
    }
  }
}

/// 구간 바꾸기(뒤에서부터)
String _splice(String s, List<(int, int, String)> edits) {
  edits.sort((a, b) => b.$1.compareTo(a.$1));
  for (final (a, b, t) in edits) {
    s = s.substring(0, a) + t + s.substring(b);
  }
  return s;
}

String _q(String url) => url.contains(' ') || url.contains(')') ? '<$url>' : url;

String _dest(String url, Object? title) => '${_q(url)}${title is String ? ' "${title.replaceAll('"', r'\"')}"' : ''}';

/// 링크 노드의 `](목적지)` 꼬리 구간 시작 = 마지막 자식 끝(자식이 없으면 `[` 바로 뒤). 꼬리만 바꾸면 안쪽 그림·링크 편집과 겹치지 않는다
int _tail(Map n) {
  final kids = n['children'] as List? ?? const [];
  return kids.isEmpty ? _off(n, 'start') + 1 : _off(kids.last as Map, 'end');
}

/// 문서 정의를 쓰는 참조 그림·링크를 인라인으로 푼다(노드로 떼면 정의가 없어 참조로 읽히지 않는다).
/// 파서가 실제 참조로 읽은 노드만 바꾼다 — 코드·이스케이프·HTML 속 같은 글자는 그대로
String _inlineRefs(String text, Map<String, MdNode> defs) {
  if (defs.isEmpty) return text;
  final edits = <(int, int, String)>[];
  _walk(mdast(text), (n) {
    final ty = n['type'];
    if ((ty != 'linkReference' && ty != 'imageReference') || n['position'] == null) return;
    final d = defs['d:${n['identifier']}'];
    if (d == null) return;
    final dest = _dest('${d['url']}', d['title']);
    if (ty == 'imageReference') {
      edits.add((_off(n, 'start'), _off(n, 'end'), '![${n['alt'] ?? ''}]($dest)'));
    } else {
      edits.add((_tail(n), _off(n, 'end'), ']($dest)'));
    }
  });
  return _splice(text, edits);
}

/// md 문서 → 트리. readImage: 상대 경로 조각 → 바이트(없거나 못 읽으면 null)
Future<MdImport> importMarkdown(
  String text,
  String name, {
  TitleSplit Function(String title)? split,
  Future<Uint8List?> Function(List<String> segs)? readImage,
}) async {
  text = _inlineRefs(text, parse(text, name).defs ?? const {});
  final tree = parse(text, name);
  final root = tree; // 가상 루트도 실제 루트 노드가 된다(F7)
  final defs = tree.defs ?? const <String, MdNode>{};
  final resources = <String, Uint8List>{};
  final missing = <String>[];
  final cache = <String, String?>{};
  var total = 0;

  Future<String?> image(String url) async {
    if (cache.containsKey(url)) return cache[url];
    final segs = safeRelPath(url);
    String? out;
    if (segs != null && readImage != null) {
      final b = await readImage(segs);
      final ext = b == null ? null : sniffImage(b);
      // 패키지 읽기 상한과 같게 — 넘는 그림은 원래 링크로 남긴다(저장 뒤 다시 못 여는 파일 방지)
      if (b != null && ext != null && b.length <= maxResourceBytes && imageOk(b, ext)) {
        final r = resourceName(b, ext);
        if (resources.containsKey(r)) {
          out = r;
        } else if (total + b.length <= maxResourcesTotal) {
          total += b.length;
          out = r;
          resources[r] = b;
        }
      }
    }
    if (out == null && segs != null) missing.add(segs.join('/'));
    return cache[url] = out;
  }

  String norm(String l) => l.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  String dest(Map d) => _dest('${d['url']}', d['title']);

  /// md 조각 안 그림 링크를 resources/로, 정의 없는 각주는 정의를 붙인다
  Future<String> fix(String md, {required bool appendDefs}) async {
    if (md.isEmpty) return md;
    final t = mdast(md);
    final edits = <(int, int, String)>[];
    final usedRefs = <String>{}, usedNotes = <String>{}, localRefs = <String>{}, localNotes = <String>{};
    final imgs = <Map>[];
    _walk(t, (n) {
      switch (n['type']) {
        case 'image':
          imgs.add(n);
        case 'linkReference' || 'imageReference':
          usedRefs.add('${n['identifier']}');
        case 'footnoteReference':
          usedNotes.add('${n['identifier']}');
        case 'definition':
          localRefs.add('${n['identifier']}');
        case 'footnoteDefinition':
          localNotes.add('${n['identifier']}');
      }
    });
    // 정의 없는 조각에서는 참조·각주가 노드로 읽히지 않아 글자로 찾는다 — 코드·HTML 안 글자는 가리고.
    // 인라인 링크 글([x](…))·정의 줄([x]: …)·전체 참조의 앞 글([x][y]의 x)은 빼고
    final masked = md.split('');
    _walk(t, (n) {
      if (!const {'inlineCode', 'code', 'html'}.contains(n['type']) || n['position'] == null) return;
      for (var i = _off(n, 'start'); i < _off(n, 'end'); i++) {
        masked[i] = ' ';
      }
    });
    for (final m in RegExp(r'\[(\^?)([^\[\]]+)\](?![(\[:])').allMatches(masked.join())) {
      final id = norm(m[2]!);
      if (m[1]!.isEmpty) {
        if (defs.containsKey('d:$id')) usedRefs.add(id);
      } else if (defs.containsKey('f:$id')) {
        usedNotes.add(id);
      }
    }
    for (final n in imgs) {
      final r = await image('${n['url']}');
      if (r != null) edits.add((_off(n, 'start'), _off(n, 'end'), '![${n['alt'] ?? ''}](${_dest(r, n['title'])})'));
    }
    var out = _splice(md, edits);
    if (appendDefs) {
      final add = <String>[];
      for (final id in usedRefs.difference(localRefs)) {
        final d = defs['d:$id'];
        if (d == null) continue;
        add.add('[${d['label'] ?? id}]: ${dest(d)}'); // 인라인으로 못 푼 참조(희귀)만
      }
      for (final id in usedNotes.difference(localNotes)) {
        final d = defs['f:$id'];
        if (d == null || d['position'] == null) continue;
        add.add(text.substring(_off(d, 'start'), _off(d, 'end')));
      }
      if (add.isNotEmpty) out = '${out.trimRight()}\n\n${add.join('\n')}';
    }
    return out;
  }

  final boundaries = <Map<String, Object?>>[], summaries = <Map<String, Object?>>[];

  Future<TNode> convert(MNode m) async {
    var title = m.virtual ? name : m.title;
    var noteDefs = '';
    title = await fix(title, appendDefs: false);
    // 제목의 각주·남은 참조 정의는 메모 끝으로
    if (!m.virtual) {
      final probe = await fix('$title\n\n', appendDefs: true);
      final extra = probe.substring(probe.indexOf(title) + title.length).trim();
      if (extra.isNotEmpty) noteDefs = extra;
    }
    var note = await fix(unwrapNote(noteText(text, m)), appendDefs: true);
    // 제목이 쓰는 정의 중 메모에 이미 있는 줄은 다시 붙이지 않는다(왕복해도 늘지 않게)
    noteDefs = noteDefs.split('\n').where((l) => l.trim().isNotEmpty && !note.split('\n').contains(l)).join('\n');
    if (noteDefs.isNotEmpty) note = note.isEmpty ? noteDefs : '$note\n\n$noteDefs';
    Map<String, Object?>? style;
    final n = TNode(checked: m.checked);
    if (split != null && !m.virtual) {
      final s = split(title);
      title = s.title;
      style = s.style;
      if (s.boundary != null) boundaries.add({'id': newId('b_'), 'node': n.id, 'label': s.boundary});
      if (s.summary != null) summaries.add({'id': newId('s_'), 'parent': n.id, 'label': s.summary});
    }
    n
      ..title = title
      ..note = note
      ..style = style;
    for (final c in m.children) {
      final k = await convert(c);
      k.parent = n;
      n.children.add(k);
    }
    return n;
  }

  final r = await convert(root);
  // frontmatter: 파서가 버리므로(parse.dart:208-210) 원문을 루트 메모 맨 앞에
  final top = mdast(text);
  final fm = [for (final b in (top['children'] as List)) if (b is Map && (b['type'] == 'yaml' || b['type'] == 'toml')) b];
  if (fm.isNotEmpty) {
    final raw = text.substring(_off(fm.first, 'start'), _off(fm.first, 'end'));
    r.note = r.note.isEmpty ? raw : '$raw\n\n${r.note}';
  }
  final doc = TDoc(root: r, boundaries: boundaries, summaries: summaries);
  return MdImport(doc, resources, missing);
}

final _blocky = RegExp(r'^[ \t]*([-*+][ \t]|\d+[.)][ \t]|#{1,6}([ \t]|$))', multiLine: true);

/// 다시 파싱하면 노드가 되는 블록(목록·헤딩 — setext 포함)이 있는가
bool _structural(String s) {
  if (_blocky.hasMatch(s)) return true;
  final k = mdast(s)['children'] as List;
  return k.any((b) => b is Map && (b['type'] == 'list' || b['type'] == 'heading'));
}

/// 트리 → md. suffix: 노드 제목 뒤에 붙일 글(꾸밈 주석), resourcePath: resources/… → 내보낼 상대 경로.
/// quoteNotes: 모든 메모를 보호 인용으로(구조 판정이 놓친 경우의 안전한 다시 시도용)
String exportMarkdown(TDoc d, {String Function(TNode n)? suffix, String Function(String resource)? resourcePath, bool quoteNotes = false}) {
  String rel(String md) => resourcePath == null ? md : _rewriteDest(md, resourcePath);
  String noteOf(TNode n) {
    final src = n.image?['src'];
    final parts = [if (src is String) '![](${_q(resourcePath?.call(src) ?? src)})', if (n.note.isNotEmpty) rel(n.note)];
    var s = parts.join('\n\n');
    // 목록·헤딩이 든 메모는 인용으로 — 다시 가져와도 자식이 생기지 않는다(E3)
    if (s.isNotEmpty && (quoteNotes || _structural(s))) s = ['> $noteMark', ...s.split('\n').map((l) => l.isEmpty ? '>' : '> $l')].join('\n');
    return s;
  }

  String indent(String s, int col) => s.split('\n').map((l) => l.isEmpty ? '' : '${' ' * col}$l').join('\n');
  String sfx(TNode n) {
    final x = suffix?.call(n) ?? '';
    return x.isEmpty ? '' : ' $x';
  }

  final out = StringBuffer();
  final r = d.root;
  // 가져올 때 루트 메모 앞에 둔 frontmatter는 파일 맨 앞으로 되돌린다
  var rootNote = r.note;
  final fm = RegExp(r'^(---|\+\+\+)\n[\s\S]*?\n\1(\n|$)').firstMatch(rootNote);
  if (fm != null) {
    out.write('${fm[0]!.trimRight()}\n');
    rootNote = rootNote.substring(fm.end).trimLeft();
  }
  final rbox = r.checked == null ? '' : (r.checked! ? '[x] ' : '[ ] ');
  out.write('# $rbox${escHeading(rel(r.title))}${sfx(r)}\n');
  final rn = noteOf(TNode(id: r.id, note: rootNote, image: r.image));
  if (rn.isNotEmpty) out.write('\n$rn\n');
  void item(TNode n, int col) {
    final box = n.checked == null ? '' : (n.checked! ? '[x] ' : '[ ] ');
    out.write('${' ' * col}- $box${escList(rel(n.title), true, true, col + 2)}${sfx(n)}\n');
    final note = noteOf(n);
    if (note.isNotEmpty) out.write('\n${indent(note, col + 2)}\n\n');
    for (final c in n.children) {
      item(c, col + 2);
    }
  }

  if (r.children.isNotEmpty) out.write('\n');
  for (final c in r.children) {
    item(c, 0);
  }
  return out.toString();
}

/// 내보내기가 목록·헤딩 든 메모를 감싼 보호 인용의 표식(다른 에디터에서는 안 보임). 가져올 때 이 인용만 벗긴다
const noteMark = '<!-- mm:note -->';

String unwrapNote(String note) {
  final ls = note.split('\n');
  if (ls.isEmpty || ls.first.trim() != '> $noteMark') return note;
  return ls.skip(1).map((l) => l.startsWith('> ') ? l.substring(2) : (l == '>' ? '' : l)).join('\n');
}

/// md 안 실제 그림·링크 목적지 중 resources/… 만 바꾼다(코드·평문의 같은 글자는 그대로, 제목 속성 유지)
String _rewriteDest(String md, String Function(String) to) {
  if (!md.contains('resources/')) return md;
  final t = mdast(md);
  final edits = <(int, int, String)>[];
  _walk(t, (n) {
    final ty = n['type'];
    if ((ty != 'image' && ty != 'link') || n['position'] == null) return;
    final url = '${n['url']}';
    if (!RegExp(r'^resources/[0-9a-f]{16,64}\.(png|jpg|gif|webp)$').hasMatch(url)) return;
    final d = _dest(to(url), n['title']);
    // 링크는 꼬리만 — 안쪽 그림 편집과 겹치지 않게
    edits.add(ty == 'image' ? (_off(n, 'start'), _off(n, 'end'), '![${n['alt'] ?? ''}]($d)') : (_tail(n), _off(n, 'end'), ']($d)'));
  });
  return _splice(md, edits);
}
