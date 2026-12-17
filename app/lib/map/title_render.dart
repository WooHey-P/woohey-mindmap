// 제목 서식 표시: 제목 mdast 인라인 → 허용 노드만 서식 조각(run)으로. 모든 글자는 일반 텍스트다
// (HTML·이미지를 해석하지 않는다). 위젯 쪽은 run을 TextSpan으로 그린다(map_view.dart).
import 'package:mindmap_core/mindmap_core.dart';

import 'deco.dart';

// 문단 안 일반 줄바꿈(lazy continuation)은 공백 하나 — 제목 줄바꿈은 hard break·<br>만
final _softRe = RegExp(r'[ \t]*\n[ \t]*');
String _soft(String s) => s.replaceAll(_softRe, ' ');

final _edgeWs = RegExp(r'^[ \t]+|[ \t]+$');
final _edgeNl = RegExp(r'^\n+|\n+$');

/// 제목 줄 규칙(core parse titleText와 같게): 줄마다 앞뒤 공백·탭만 다듬고(NBSP 등은 글자) 맨 앞·끝 빈 줄만 없앤다
/// (안쪽 빈 줄 보존)
String titleLines(String s) => s.split('\n').map((l) => l.replaceAll(_edgeWs, '')).join('\n').replaceAll(_edgeNl, '');

List<MdNode> _kids(MdNode c) => ((c['children'] as List?) ?? const []).cast<MdNode>();

/// 맵에 보일 글자(서식 기호 없음). 폭 계산·화면 읽기 문구에 쓴다
String plainTitle(MNode n) {
  if (n.virtual || n.inline.isEmpty) return n.title;
  final out = StringBuffer();
  final deco = decoNode(n);
  void walk(List<MdNode> xs) {
    for (final c in xs) {
      if (identical(c, deco)) continue; // 꾸밈 주석은 보이지 않는다
      switch (c['type']) {
        case 'text':
          for (final (t, _) in markSplit(_soft(c['value'] as String))) {
            out.write(t);
          }
        case 'inlineCode':
          out.write(c['value'] as String);
        case 'break':
          out.write('\n');
        case 'html':
          final v = c['value'] as String;
          out.write(brTag.hasMatch(v) ? '\n' : _soft(v));
        case 'image' || 'imageReference':
          out.write((c['alt'] as String?) ?? '');
        case 'footnoteReference':
          out.write('[^${c['label'] ?? c['identifier']}]');
        default:
          if (c.containsKey('children')) walk(_kids(c));
      }
    }
  }

  walk(n.inline);
  // 제목 원문의 줄바꿈 규칙(hard break·<br>만 줄바꿈, 줄 앞뒤 공백 정리)에 맞춘다
  return titleLines(out.toString());
}

/// 링크 ⌘클릭으로 열 수 있는 주소만(http·https·mailto). 아니면 null. 절대 주소만 받는다
String? safeHref(String url) {
  final u = Uri.tryParse(url.trim());
  if (u == null || !u.hasScheme) return null;
  return switch (u.scheme.toLowerCase()) {
    'http' || 'https' => u.host.isEmpty ? null : u.toString(),
    'mailto' => u.toString(),
    _ => null,
  };
}

/// 제목 속 링크(글, 주소): 이어진 같은 주소 조각은 한 링크, 같은 주소는 한 번만(터치 길게 누르기 「링크 열기」).
/// 주소는 검사 전 그대로 — 열 때 [safeHref]
List<(String, String)> titleLinks(MNode n) {
  final out = <(String, String)>[];
  var open = false; // 직전 조각이 out.last에 들어갔다
  for (final r in titleRuns(n)) {
    final h = r.href;
    if (h == null) {
      open = false;
    } else if (open && out.last.$2 == h) {
      out.last = (out.last.$1 + r.text, h);
    } else {
      open = !out.any((l) => l.$2 == h);
      if (open) out.add((r.text, h));
    }
  }
  return [for (final (t, h) in out) (t.trim(), h)];
}

/// 제목 한 조각: 글자 + 서식(중첩되면 겹친다). href가 있으면 링크(⌘클릭만 연다 — 라우터가 safeHref로 검사)
class TitleRun {
  String text;
  final bool strong, em, code, strike;
  final String? href;
  final bool mark; // ==강조==
  TitleRun(this.text, {this.strong = false, this.em = false, this.code = false, this.strike = false, this.href, this.mark = false});
}

/// 제목 인라인을 서식 조각으로. 가상 루트·인라인 없음이면 제목 원문 한 조각
List<TitleRun> titleRuns(MNode n) {
  if (n.virtual || n.inline.isEmpty) return [TitleRun(n.title)];
  var root = n;
  while (root.parent != null) {
    root = root.parent!;
  }
  final out = <TitleRun>[];
  final deco = decoNode(n);
  void add(List<MdNode> xs, {bool strong = false, bool em = false, bool strike = false, String? href}) {
    void text(String t, {bool code = false, bool mark = false}) =>
        out.add(TitleRun(t, strong: strong, em: em, code: code, strike: strike, href: href, mark: mark));
    for (final c in xs) {
      if (identical(c, deco)) continue; // 꾸밈 주석은 그리지 않는다
      switch (c['type']) {
        case 'text':
          for (final (t, m) in markSplit(_soft(c['value'] as String))) {
            text(t, mark: m);
          }
        case 'strong':
          add(_kids(c), strong: true, em: em, strike: strike, href: href);
        case 'emphasis':
          add(_kids(c), strong: strong, em: true, strike: strike, href: href);
        case 'delete':
          add(_kids(c), strong: strong, em: em, strike: true, href: href);
        case 'inlineCode':
          text(c['value'] as String, code: true);
        case 'link':
          add(_kids(c), strong: strong, em: em, strike: strike, href: c['url'] as String);
        case 'linkReference':
          // 참조 링크([글][이름]): 문서의 정의로 주소를 찾는다(첫 정의 우선 — core parse firstWins)
          final d = root.defs?['d:${c['identifier']}'];
          final url = d?['type'] == 'definition' ? d!['url'] as String : null;
          add(_kids(c), strong: strong, em: em, strike: strike, href: url ?? href);
        case 'break':
          text('\n');
        case 'html':
          final v = c['value'] as String;
          text(brTag.hasMatch(v) ? '\n' : _soft(v));
        case 'image' || 'imageReference':
          text((c['alt'] as String?) ?? '');
        case 'footnoteReference':
          text('[^${c['label'] ?? c['identifier']}]');
        default:
          if (c.containsKey('children')) add(_kids(c), strong: strong, em: em, strike: strike, href: href);
      }
    }
  }

  add(n.inline);
  _tidyLines(out);
  return out;
}

/// `==강조==` 나누기(한 text 노드 안만). 정확히 `=` 두 개로 열고 닫고, 안쪽이 비거나 공백으로 시작·끝나면 강조 아님.
/// 알려진 제한: 원문 `\=`·`&#61;`도 해독 뒤 `=`라 구별하지 못한다
List<(String, bool)> markSplit(String s) {
  bool two(int i) => i + 1 < s.length && s[i] == '=' && s[i + 1] == '=' && (i == 0 || s[i - 1] != '=') && (i + 2 >= s.length || s[i + 2] != '=');
  bool ws(String ch) => ch == ' ' || ch == '\t' || ch == '\n';
  final out = <(String, bool)>[];
  var from = 0, i = 0;
  while (i < s.length) {
    if (!two(i)) {
      i++;
      continue;
    }
    var j = i + 2;
    var close = -1;
    while (j < s.length) {
      if (two(j)) {
        close = j;
        break;
      }
      j++;
    }
    if (close < 0) break;
    final inner = s.substring(i + 2, close);
    if (inner.isEmpty || ws(inner[0]) || ws(inner[inner.length - 1])) {
      i = close; // 닫는 쪽을 새 여는 후보로
      continue;
    }
    if (i > from) out.add((s.substring(from, i), false));
    out.add((inner, true));
    from = i = close + 2;
  }
  if (from < s.length || out.isEmpty) out.add((s.substring(from), false));
  return out;
}

final _spBeforeNl = RegExp(r'[ \t]+\n');
final _spAfterNl = RegExp(r'\n[ \t]+');
final _lead = RegExp(r'^[ \t]+');
final _trail = RegExp(r'[ \t]+$');

// 줄 경계의 공백·탭을 지운다(core 제목 규칙: 줄마다 앞뒤 공백 정리). `A<br> B`가 둘째 줄 앞 공백 없이 보이게
void _tidyLines(List<TitleRun> ts) {
  for (final t in ts) {
    t.text = t.text.replaceAll(_spBeforeNl, '\n').replaceAll(_spAfterNl, '\n');
  }
  for (var i = 0; i < ts.length; i++) {
    final t = ts[i];
    if (i == 0 || ts[i - 1].text.endsWith('\n')) t.text = t.text.replaceFirst(_lead, '');
    if (i == ts.length - 1 || ts[i + 1].text.startsWith('\n')) t.text = t.text.replaceFirst(_trail, '');
  }
}
