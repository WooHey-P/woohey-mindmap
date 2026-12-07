// 아웃라인·메모 편집기의 마크다운 강조색을 앱 테마 토큰(밝은·다크)에 연결한다.
//
// 태그는 CodeMirror lang-markdown(commonmark, GFM 아님)이 Lezer 구문 트리에 붙이는 @lezer/markdown styleTags를 따른다.
// Flutter에는 Lezer가 없어 core의 mdast(micromark, 원문 offset 있음)에서 같은 태그 구간을 만든다:
//   HeaderMark·ListMark·QuoteMark·EmphasisMark·CodeMark·LinkMark·HardBreak → meta(muted)
//   ATX/Setext 헤딩 → heading(굵게·text), Emphasis → 기울임, StrongEmphasis → 굵게, Link·Image → 밑줄·accent
//   URL·Autolink·CodeInfo·LinkLabel·HorizontalRule → accent, LinkTitle → danger, Escape → warn, HTML 주석 → muted 기울임
// lang-markdown과 다른 점(shortcut): mdast는 GFM·frontmatter를 켠 파서라 commonmark Lezer와 블록 해석이 다를 수 있다
// (frontmatter `---`를 Lezer는 가로줄·Setext로, 여기서는 강조 없음). GFM 전용 구문(취소선·표·작업 목록·www 링크)은
// commonmark Lezer처럼 강조하지 않는다.
library;

import 'package:material_ui/material_ui.dart';
import 'fonts.dart';
import 'package:mindmap_core/mindmap_core.dart' show mdast;

/// 색 토큰(라이트·다크). 시스템 테마(Theme.brightness)를 따른다
class MdPalette {
  final Color text, muted, faint, accent, accentWeak, warn, danger, ok, surface, line, focus;
  const MdPalette({
    required this.text,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accentWeak,
    required this.warn,
    required this.danger,
    required this.ok,
    required this.surface,
    required this.line,
    required this.focus,
  });

  static const light = MdPalette(
    text: Color(0xff1f2328),
    muted: Color(0xff5e636b),
    faint: Color(0xff62676f),
    accent: Color(0xff2458d6),
    accentWeak: Color(0xffe6edfc),
    warn: Color(0xffa14d00),
    danger: Color(0xffb42318),
    ok: Color(0xff1d7a43),
    surface: Color(0xffffffff),
    line: Color(0xffdedcd6),
    focus: Color(0xff2458d6),
  );

  static const dark = MdPalette(
    text: Color(0xffe7e9ec),
    muted: Color(0xffa8adb4),
    faint: Color(0xff9aa0a8),
    accent: Color(0xff7ea6ff),
    accentWeak: Color(0xff1f2d4d),
    warn: Color(0xfff0a85a),
    danger: Color(0xffff8a7a),
    ok: Color(0xff6fd49a),
    surface: Color(0xff1d2024),
    line: Color(0xff33383e),
    focus: Color(0xff7ea6ff),
  );

  static MdPalette of(BuildContext context) => switch (Theme.of(context).brightness) {
        Brightness.light => light,
        Brightness.dark => dark,
      };
}

/// 패널 편집기 글꼴(13px, 줄 높이 1.75, 고정폭)
TextStyle mdEditorStyle(MdPalette p) => TextStyle(
      fontFamily: 'Menlo',
      fontFamilyFallback: const ['SF Mono', 'Consolas', 'Roboto Mono', 'monospace', ...monoKoFallback],
      fontSize: 13,
      height: 1.75,
      color: p.text,
    );

enum MdTag { meta, heading, emphasis, strong, link, accent, string, escape, comment }

class MdRange {
  final int start;
  final int end;
  final MdTag tag;
  const MdRange(this.start, this.end, this.tag);
  @override
  String toString() => '${tag.name}[$start,$end)';
}

TextStyle _styleOf(MdTag t, MdPalette p) => switch (t) {
      MdTag.meta => TextStyle(color: p.muted),
      MdTag.heading => TextStyle(fontWeight: FontWeight.bold, color: p.text),
      MdTag.emphasis => const TextStyle(fontStyle: FontStyle.italic),
      MdTag.strong => const TextStyle(fontWeight: FontWeight.bold),
      MdTag.link => TextStyle(decoration: TextDecoration.underline, color: p.accent),
      MdTag.accent => TextStyle(color: p.accent),
      MdTag.string => TextStyle(color: p.danger),
      MdTag.escape => TextStyle(color: p.warn),
      MdTag.comment => TextStyle(color: p.muted, fontStyle: FontStyle.italic),
    };

int? _off(Map n, String k) => ((n['position'] as Map?)?[k] as Map?)?['offset'] as int?;
bool _isWs(String c) => c == ' ' || c == '\t';
bool _isPunct(int c) => (c >= 33 && c <= 47) || (c >= 58 && c <= 64) || (c >= 91 && c <= 96) || (c >= 123 && c <= 126);
int _lineStart(String t, int p) => p <= 0 ? 0 : t.lastIndexOf('\n', p - 1) + 1;
int _lineEnd(String t, int p, int limit) {
  final i = t.indexOf('\n', p);
  return i < 0 || i > limit ? limit : i;
}

/// 원문 → 강조 구간(바깥 → 안쪽 순서는 mdTextSpan이 정한다). 파싱 실패면 강조 없음(편집은 막지 않는다)
List<MdRange> mdHighlightRanges(String text) {
  final out = <MdRange>[];
  final Map root;
  try {
    root = mdast(text);
  } catch (_) {
    return out;
  }
  void add(int a, int b, MdTag t) {
    if (a < b && a >= 0 && b <= text.length) out.add(MdRange(a, b, t));
  }

  int lastChildEnd(Map n, int fallback) {
    final cs = n['children'] as List? ?? const [];
    return cs.isEmpty ? fallback : (_off(cs.last as Map, 'end') ?? fallback);
  }

  // `](url "title")` 안쪽: URL → accent, 제목 → danger
  void destination(int a, int b) {
    var i = a;
    while (i < b && text[i].trim().isEmpty) {
      i++;
    }
    final u = i;
    if (i < b && text[i] == '<') {
      final c = text.indexOf('>', i);
      i = c < 0 || c >= b ? b : c + 1;
    } else {
      while (i < b && text[i].trim().isNotEmpty) {
        i++;
      }
    }
    add(u, i, MdTag.accent);
    while (i < b && text[i].trim().isEmpty) {
      i++;
    }
    var e = b;
    while (e > i && text[e - 1].trim().isEmpty) {
      e--;
    }
    add(i, e, MdTag.string);
  }

  void walk(Map n) {
    final s = _off(n, 'start'), e = _off(n, 'end');
    if (s != null && e != null && e <= text.length) {
      switch (n['type']) {
        case 'heading':
          add(s, e, MdTag.heading);
          var i = s;
          while (i < e && text[i] == ' ') {
            i++;
          }
          if (i < e && text[i] == '#') {
            var j = i;
            while (j < e && text[j] == '#') {
              j++;
            }
            add(i, j, MdTag.meta);
            var k = e;
            while (k > j && _isWs(text[k - 1])) {
              k--;
            }
            var m = k;
            while (m > j && text[m - 1] == '#') {
              m--;
            }
            if (m < k && (m == j || _isWs(text[m - 1]))) add(m, k, MdTag.meta);
          } else {
            final nl = text.lastIndexOf('\n', e - 1);
            if (nl >= s) {
              var u = nl + 1;
              while (u < e && text[u] == ' ') {
                u++;
              }
              add(u, e, MdTag.meta); // Setext 밑줄
            }
          }
        case 'thematicBreak':
          add(s, e, MdTag.accent);
        case 'emphasis':
          add(s, e, MdTag.emphasis);
          add(s, s + 1, MdTag.meta);
          add(e - 1, e, MdTag.meta);
        case 'strong':
          add(s, e, MdTag.strong);
          add(s, s + 2, MdTag.meta);
          add(e - 2, e, MdTag.meta);
        case 'inlineCode':
          var k = s;
          while (k < e && text[k] == '`') {
            k++;
          }
          add(s, k, MdTag.meta);
          add(e - (k - s), e, MdTag.meta);
        case 'code':
          final ch = text[s];
          if (ch == '`' || ch == '~') {
            final l1 = _lineEnd(text, s, e);
            var j = s;
            while (j < l1 && text[j] == ch) {
              j++;
            }
            add(s, j, MdTag.meta);
            var k = j;
            while (k < l1 && _isWs(text[k])) {
              k++;
            }
            var ie = l1;
            while (ie > k && _isWs(text[ie - 1])) {
              ie--;
            }
            add(k, ie, MdTag.accent); // CodeInfo
            final ll = _lineStart(text, e);
            if (ll > l1) {
              var t = ll;
              while (t < e && text[t] == ' ') {
                t++;
              }
              var r = t;
              while (r < e && text[r] == ch) {
                r++;
              }
              if (r - t >= j - s && text.substring(r, e).trim().isEmpty) add(t, r, MdTag.meta);
            }
          }
        case 'link' || 'image' || 'linkReference' || 'imageReference':
          final img = n['type'] == 'image' || n['type'] == 'imageReference';
          final open = img ? 2 : 1;
          if (text[s] == '<' && !img) {
            add(s, e, MdTag.accent); // Autolink
            add(s, s + 1, MdTag.meta);
            add(e - 1, e, MdTag.meta);
          } else if (text.startsWith(img ? '![' : '[', s)) {
            add(s, e, MdTag.link);
            add(s, s + open, MdTag.meta);
            final c = lastChildEnd(n, s + open);
            final close = img ? text.indexOf(']', c) : c;
            if (close >= 0 && close < e && text[close] == ']') {
              add(close, close + 1, MdTag.meta);
              if (close + 1 < e && text[close + 1] == '(') {
                add(close + 1, close + 2, MdTag.meta);
                add(e - 1, e, MdTag.meta);
                destination(close + 2, e - 1);
              } else if (close + 1 < e && text[close + 1] == '[') {
                add(close + 1, e, MdTag.accent); // LinkLabel
              }
            }
          } // GFM 리터럴 링크(www.…)는 commonmark가 모른다 → 강조 없음
        case 'definition':
          var i = s;
          if (text[i] == '[') {
            var j = i + 1;
            while (j < e && text[j] != ']') {
              j += text[j] == '\\' ? 2 : 1;
            }
            add(i, j + 1, MdTag.accent);
            if (j + 1 < e && text[j + 1] == ':') add(j + 1, j + 2, MdTag.meta);
            destination(j + 2, e);
          }
        case 'break':
          add(s, e, MdTag.meta);
        case 'html':
          if ((n['value'] as String? ?? '').startsWith('<!--')) add(s, e, MdTag.comment);
        case 'text':
          for (var i = s; i < e - 1; i++) {
            if (text[i] == '\\' && _isPunct(text.codeUnitAt(i + 1))) {
              add(i, i + 2, MdTag.escape);
              i++;
            }
          }
        case 'listItem':
          var i = s;
          while (i < e && text[i] == ' ') {
            i++;
          }
          var j = i;
          while (j < e && text.codeUnitAt(j) >= 48 && text.codeUnitAt(j) <= 57) {
            j++;
          }
          add(i, j == i ? i + 1 : j + 1, MdTag.meta);
        case 'blockquote':
          // shortcut: 각 줄의 `>`를 첫 줄과 같은 열에서 찾는다(탭·게으른 줄은 표시 없음). 열이 다른 원문이 늘면 구문 위치로 바꾼다
          final col = s - _lineStart(text, s);
          for (var ls = _lineStart(text, s); ls < e; ls = _lineEnd(text, ls, text.length) + 1) {
            var p = ls == _lineStart(text, s) ? s : ls + col;
            while (p < e && p < ls + col + 3 && text[p] == ' ') {
              p++;
            }
            if (p < e && text[p] == '>') add(p, p + 1, MdTag.meta);
            if (_lineEnd(text, ls, text.length) >= text.length) break;
          }
      }
    }
    for (final c in n['children'] as List? ?? const []) {
      walk(c as Map);
    }
  }

  walk(root);
  return out;
}

/// 강조 구간 → TextSpan. 겹치면 바깥(먼저 시작·더 긴) 스타일 위에 안쪽을 덮는다(CSS 중첩과 같다). composing은 밑줄
TextSpan mdTextSpan(String text, List<MdRange> ranges, MdPalette p, TextStyle base, {TextRange? composing}) {
  final rs = [...ranges];
  if (composing != null && composing.isValid && !composing.isCollapsed) {
    rs.add(MdRange(composing.start, composing.end, MdTag.meta)); // 자리표시(아래에서 밑줄로 바꾼다)
  }
  final comp = composing != null && composing.isValid && !composing.isCollapsed ? rs.last : null;
  rs.sort((a, b) => a.start != b.start ? a.start - b.start : b.end - a.end);
  final cuts = <int>{0, text.length};
  for (final r in rs) {
    cuts
      ..add(r.start)
      ..add(r.end);
  }
  final points = cuts.where((c) => c >= 0 && c <= text.length).toList()..sort();
  final kids = <InlineSpan>[];
  final active = <MdRange>[];
  var next = 0;
  for (var i = 0; i + 1 < points.length; i++) {
    final a = points[i], b = points[i + 1];
    active.removeWhere((r) => r.end <= a);
    while (next < rs.length && rs[next].start <= a) {
      if (rs[next].end > a) active.add(rs[next]);
      next++;
    }
    TextStyle? st;
    for (final r in active) {
      final add = identical(r, comp) ? const TextStyle(decoration: TextDecoration.underline) : _styleOf(r.tag, p);
      st = st == null ? add : st.merge(add);
    }
    kids.add(TextSpan(text: text.substring(a, b), style: st));
  }
  return TextSpan(style: base, children: kids);
}

/// 강조를 그리는 입력란 컨트롤러(아웃라인·메모 공용). 강조 구간은 원문이 바뀔 때만 다시 계산한다
class MdTextController extends TextEditingController {
  MdTextController({super.text});

  String? _cachedFor;
  List<MdRange> _cached = const [];

  List<MdRange> get ranges {
    if (_cachedFor != text) {
      // shortcut: 원문 전체를 다시 파싱한다(세션 트리 파싱과 별개). 큰 문서에서 입력이 늦으면 바뀐 블록만 다시 파싱한다
      _cached = mdHighlightRanges(text);
      _cachedFor = text;
    }
    return _cached;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final c = withComposing && value.isComposingRangeValid ? value.composing : null;
    return mdTextSpan(text, ranges, MdPalette.of(context), style ?? const TextStyle(), composing: c);
  }
}
