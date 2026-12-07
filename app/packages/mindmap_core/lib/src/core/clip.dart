// 복사·붙여넣기. 복사 = 노드 소스 구간 원문, 붙여넣기 = 클립보드 노드들을 붙일 자리 형식으로 렌더해 한 번에 삽입.
import 'dart:convert';

import 'errors.dart';
import 'js.dart';
import 'ops.dart';
import 'parse.dart';
import 'text.dart';
import 'tree.dart';

/// 노드 하나의 제목·메모·하위 원문. 노드 자신의 들여쓰기 열을 0으로 맞춘다(리스트 항목이면 기호부터)
String _copyOne(String text, MNode n) {
  final start = n.notes.fold(n.start, (a, s) => s.start < a ? s.start : a);
  final chunk = sl(text, start, n.end);
  final md = n.kind == Kind.list ? shiftLines(chunk, n.indent, 0, false, start, verbatim(subtreeBlocks(n))) : chunk;
  return md.replaceFirst(RegExp(r'^\n+'), '');
}

// 계층 골격(자식 수의 재귀). 복사본을 다시 파싱해도 부모-자식 관계가 같은지 볼 때
String _skeleton(List<MNode> ns) => jsonEncode([for (final n in ns) _skeleton(n.children)]);

final _blankGap = RegExp(r'\n[ \t]*\n');

/// 선택 노드(count면 같은 부모의 연속된 형제 범위)의 원문. 범위면 각 하위 트리를 따로 0열에 맞춰 원래 간격(빈 줄 여부)으로 잇는다.
/// 사이에 낀 부모 메모는 선택이 아니라 넣지 않는다. 다시 파싱한 계층이 원래와 다르면 예외
String copySubtree(String text, MNode tree, Path path, [int count = 1]) {
  if (count == 1) return '${_copyOne(text, nodeAt(tree, path))}\n';
  final nodes = siblingRange(tree, path, count);
  final p = nodes[0].parent!;
  final out = StringBuffer(_copyOne(text, nodes[0]));
  for (var k = 1; k < nodes.length; k++) {
    final gap = sl(text, nodes[k - 1].end, nodes[k].start);
    final blank = _blankGap.hasMatch(gap) || p.notes.any((s) => s.start >= nodes[k - 1].end && s.start < nodes[k].start);
    out.write((blank ? '\n\n' : '\n') + _copyOne(text, nodes[k]));
  }
  out.write('\n');
  final back = parse(out.toString(), '');
  if (_skeleton(back.virtual ? back.children : [back]) != _skeleton(nodes)) throw CoreError('copied range changes hierarchy');
  return out.toString();
}

sealed class Clip {
  const Clip();
}

/// 한 줄 텍스트 → 자식 하나
class ClipLine extends Clip {
  final String title;
  const ClipLine(this.title);
}

/// 최상위 노드들(text = LF로 바꾼 클립보드)
class ClipNodes extends Clip {
  final String text;
  final List<MNode> nodes;
  const ClipNodes(this.text, this.nodes);
}

class ClipReject extends Clip {
  final String reason;
  const ClipReject(this.reason);
}

bool _hasDefinition(MdNode n) {
  if (n['type'] == 'definition' || n['type'] == 'footnoteDefinition') return true;
  return kids(n).any(_hasDefinition);
}

final _crlf = RegExp(r'\r\n?');

/// 클립보드 텍스트 해석. 옮기면 뜻이 바뀌는 내용(frontmatter·링크 참조 정의)과 노드로 시작하지 않는 입력은 거부.
/// defs: 붙일 문서의 정의. 클립의 참조·`[x]` 앞머리는 붙인 뒤 그 문서에서 읽히는 대로 해석한다(렌더·기대 계산이 같은 결과를 쓴다)
Clip readClip(String clipboard, [Map<String, MdNode>? defs]) {
  defs ??= {};
  if (!wellFormed(clipboard)) return const ClipReject('ill-formed text');
  // 선두 U+FEFF는 파일 BOM처럼 하나만 표식으로 뗀다. 남은 첫 U+FEFF는 파서도 하나만 지운다(나머지는 본문 글자)
  final text = clipboard.replaceFirst(RegExp('^﻿'), '').replaceAll(_crlf, '\n');
  final root = mdast(text);
  final blocks = kids(root);
  final first = at(blocks, 0);
  if (first == null) return const ClipReject('empty');
  if (blocks.any((b) => b['type'] == 'yaml' || b['type'] == 'toml')) return const ClipReject('frontmatter');
  if (_hasDefinition(root)) return const ClipReject('link reference definition');
  // 한 줄 제목: 파서가 지우는 첫 U+FEFF만 빼고 공백·줄바꿈만 다듬는다(남은 U+FEFF는 본문 글자)
  final line = text.replaceFirst(RegExp('^﻿'), '').replaceAll(RegExp(r'^[ \t\n]+|[ \t\n]+$'), '');
  if (blocks.length == 1 && first['type'] == 'paragraph' && !line.contains('\n')) return ClipLine(line);
  final alone = parse(text, '');
  // 앞 메모가 있는 루트(단일 H1 문서)를 통째로 복사한 경우: 그 메모를 붙일 노드가 없다
  if (!alone.virtual && alone.notes.any((s) => s.start < alone.headSpan.start)) return const ClipReject('root-lead-memo');
  // 여러 줄 일반 텍스트(XMind 복사 양식: 줄 = 노드, 탭 들여쓰기 = 깊이)는 리스트로 바꿔 같은 경로로
  if (first['type'] == 'paragraph') return readClip(outlineToList(text), defs);
  if (first['type'] != 'heading' && first['type'] != 'list') return const ClipReject('first block must be a heading, list or one-line text');
  // 노드에 속하지 않는 내용(리스트 뒤 최상위 문단 등)은 붙일 곳이 없다
  if (alone.virtual && alone.notes.isNotEmpty) return const ClipReject('content outside nodes');
  // 문서 문맥: 같은 이름의 임시 정의를 앞에 붙여 파싱(노드 offset은 이 텍스트 기준). 앞에 붙인 정의는 어떤 노드에도 넣지 않는다
  final pre = synthDefs(defs);
  // 접두사 뒤에서는 파서가 지우던 첫 U+FEFF가 본문이 되므로 같은 하나를 먼저 뗀다
  final body = text.replaceFirst(RegExp('^﻿'), '');
  final tree = pre.isNotEmpty ? parse(pre + body, '') : alone;
  if (!tree.virtual) tree.notes = tree.notes.where((s) => s.start >= pre.length).toList();
  final nodes = tree.virtual ? tree.children : [tree];
  if (nodes.length != (alone.virtual ? alone.children.length : 1)) return const ClipReject('clip structure depends on document');
  return ClipNodes(pre.isNotEmpty ? pre + body : text, nodes);
}

final _lead = RegExp(r'^[ \t]*');

/// 들여쓴 줄 목록 → 마크다운 리스트. 빈 줄은 건너뛰고, 깊이 = 탭 수(탭이 없으면 가장 작은 공백 들여쓰기 단위),
/// 두 단계 이상 뛰면 한 단계로. 제목은 글자 그대로(줄 첫머리 기호 이스케이프)
String outlineToList(String text) {
  final lines = text.split('\n').where((l) => jsTrim(l).isNotEmpty).toList();
  String ind(String l) => _lead.matchAsPrefix(l)![0]!;
  final tabs = lines.any((l) => ind(l).contains('\t'));
  // 탭이 없고 들여쓴 줄도 없으면 unit = Infinity → 모든 깊이 0
  final positive = lines.map((l) => ind(l).length).where((n) => n > 0);
  final unit = tabs ? 1 : (positive.isEmpty ? null : positive.reduce((a, b) => a < b ? a : b));
  var prev = -1;
  return '${lines.map((l) {
    final raw = tabs ? '\t'.allMatches(ind(l)).length : (unit == null ? 0 : ind(l).length ~/ unit);
    final d = raw < prev + 1 ? raw : prev + 1;
    prev = d;
    return '${'  ' * d}- ${escList(jsTrim(l))}';
  }).join('\n')}\n';
}

/// 부모의 마지막 자식 위치에 클립보드 노드들을 한 번에 삽입(편집 1개, 허용 구간 = 삽입 위치)
OpResult pasteAsChildren(String text, MNode tree, Path parentPath, String clipboard) {
  return guard('paste', text, parentPath, () {
    final c = readClip(clipboard, tree.defs);
    final ClipNodes nc;
    switch (c) {
      case ClipReject(:final reason):
        return OpFail(reason);
      case ClipLine(:final title):
        return insertChild(text, tree, parentPath, title);
      case ClipNodes():
        nc = c;
    }
    final p = nodeAt(tree, parentPath);
    final idx0 = p.children.length;
    final last = at(p.children, idx0 - 1);
    // 기존 리스트에 이어 붙이면 그 리스트의 빈 줄 규칙을 따른다(촘촘한 리스트를 느슨하게 만들지 않게)
    final loose = last?.kind == Kind.list ? last!.loose : nc.nodes.any((n) => n.kind == Kind.list && n.loose);
    final sibs = <Sib>[...p.children];
    final chunk = StringBuffer();
    Target? firstT;
    Target? prevT;
    for (final n in nc.nodes) {
      final t = decide(p, sibs, sibs.length, n.kind == Kind.list ? Kind.list : Kind.heading, n);
      final r = render(nc.text, n, t);
      if (prevT == null) {
        firstT = t;
      } else {
        chunk.write(prevT.kind == Kind.list && t.kind == Kind.list ? '\n${loose ? '\n' : ''}' : '\n\n');
      }
      chunk.write(r);
      sibs.add(sibOf(t));
      prevT = t;
    }
    final e = place(text, p, idx0, chunk.toString(), firstT!);
    return OpOk([e], [Range(e.start, e.end)], [...parentPath, idx0]);
  });
}
