// 노드 꾸밈(색·모양·경계·요약): 제목 줄 맨 끝 인라인 주석 `<!-- mm: key=value … -->` 하나에 담는다.
// 파일이 원본이고 core는 모른다 — 앱이 제목 원문을 (보이는 제목, 주석 원문)으로 나눴다가 확정 때 다시 붙인다.
import 'package:mindmap_core/mindmap_core.dart';
import 'package:mindmap_core/model.dart' show isIsoDate;

enum DecoColor { red, orange, yellow, green, teal, blue, purple, gray }

/// plain = 상자 없이 제목 글자에 밑줄, none = 상자도 밑줄도 없이 글자만
enum DecoShape { rect, pill, plain, none }

const _open = '<!-- mm:';
const _close = '-->';

class Deco {
  final DecoColor? fill;
  final DecoShape shape;
  final DecoColor? branch; // 가지(연결선) 색 — 이 노드와 하위의 선
  final String? boundary; // null = 없음, '' = 제목 없는 경계
  final String? summary;
  final bool broken; // 해석 실패(원문은 손대지 않는다)
  final String? start, end; // 일정(YYYY-MM-DD) — 복사·붙여넣기·.md 내보내기에 날짜를 싣는다
  const Deco({this.fill, this.shape = DecoShape.rect, this.branch, this.boundary, this.summary, this.broken = false, this.start, this.end});

  static const none = Deco();
  bool get isEmpty => fill == null && shape == DecoShape.rect && branch == null && boundary == null && summary == null && start == null && end == null;

  Deco copyWith({DecoColor? Function()? fill, DecoShape? shape, DecoColor? Function()? branch, String? Function()? boundary, String? Function()? summary}) => Deco(
        fill: fill != null ? fill() : this.fill,
        shape: shape ?? this.shape,
        branch: branch != null ? branch() : this.branch,
        boundary: boundary != null ? boundary() : this.boundary,
        summary: summary != null ? summary() : this.summary,
        start: start,
        end: end,
      );

  @override
  bool operator ==(Object other) =>
      other is Deco &&
      other.fill == fill &&
      other.shape == shape &&
      other.branch == branch &&
      other.boundary == boundary &&
      other.summary == summary &&
      other.broken == broken &&
      other.start == start &&
      other.end == end;
  @override
  int get hashCode => Object.hash(fill, shape, branch, boundary, summary, broken, start, end);
}

/// 꾸밈 주석인가(규칙 1·2): 한 줄, 접두어, 닫힘
bool isDecoComment(String v) => v.startsWith(_open) && v.endsWith(_close) && v.length >= _open.length + _close.length && !v.contains('\n');

/// 제목 inline의 꾸밈 주석 노드(마지막 인라인일 때만). 없으면 null
MdNode? decoNode(MNode n) {
  if (n.virtual || n.inline.isEmpty) return null;
  final last = n.inline.last;
  if (last['type'] != 'html') return null;
  final v = last['value'] as String;
  if (!isDecoComment(v) || !n.title.endsWith(v)) return null;
  return last;
}

/// 제목 원문 → (보이는 제목 원문, 꾸밈 주석 원문 or null)
({String visible, String? raw}) splitDeco(MNode n) {
  final d = decoNode(n);
  if (d == null) return (visible: n.title, raw: null);
  final v = d['value'] as String;
  return (visible: _trimSep(n.title.substring(0, n.title.length - v.length)), raw: v);
}

// 제목과 주석 사이 구분은 ASCII 공백·탭만(NBSP 등은 제목 글자 — core 제목 규칙과 같게)
String _trimSep(String s) => s.replaceFirst(RegExp(r'[ \t]+$'), '');

/// 확정용 전체 제목
String joinTitle(String visible, String? raw) => raw == null ? visible : '$visible $raw';

/// 백업 초안이 예전 형식(꾸밈 주석이 입력란 글에 섞임)이면 떼어 낸다
String stripDecoSuffix(String draft, String? raw) =>
    raw != null && draft.endsWith(raw) ? _trimSep(draft.substring(0, draft.length - raw.length)) : draft;

// ---------- 토큰 ----------

class _Tok {
  final String key;
  final String? value; // null = 값 없음
  final String src; // 원문(바꾸지 않은 토큰은 그대로 다시 쓴다)
  _Tok(this.key, this.value, this.src);
}

/// 주석 본문을 토큰으로. 따옴표가 안 닫히면 null(손상)
List<_Tok>? _lex(String body) {
  final out = <_Tok>[];
  var i = 0;
  while (i < body.length) {
    if (body[i] == ' ' || body[i] == '\t') {
      i++;
      continue;
    }
    final start = i;
    while (i < body.length && body[i] != '=' && body[i] != ' ' && body[i] != '\t') {
      i++;
    }
    final key = body.substring(start, i);
    String? value;
    if (i < body.length && body[i] == '=') {
      i++;
      if (i < body.length && body[i] == '"') {
        i++;
        final b = StringBuffer();
        var closed = false;
        while (i < body.length) {
          final ch = body[i];
          if (ch == '\\' && i + 1 < body.length) {
            b.write(body[i + 1]);
            i += 2;
            continue;
          }
          if (ch == '"') {
            closed = true;
            i++;
            break;
          }
          b.write(ch);
          i++;
        }
        if (!closed) return null;
        value = b.toString();
      } else {
        final vs = i;
        while (i < body.length && body[i] != ' ' && body[i] != '\t') {
          i++;
        }
        value = body.substring(vs, i);
      }
    }
    out.add(_Tok(key, value, body.substring(start, i)));
  }
  return out;
}

String _body(String raw) => raw.substring(_open.length, raw.length - _close.length);

T? _byName<T extends Enum>(List<T> values, String? name) => values.where((e) => e.name == name).firstOrNull;

/// 주석 원문 → 꾸밈. 모르는 키·잘못된 값은 무시(원문은 writeDeco가 보존)
Deco parseDeco(String? raw) {
  if (raw == null) return Deco.none;
  final toks = _lex(_body(raw));
  if (toks == null) return const Deco(broken: true);
  DecoColor? fill, branch;
  var shape = DecoShape.rect;
  String? boundary, summary, start, end;
  String? day(String? v) => v != null && isIsoDate(v) ? v : null;
  // 중복 키는 첫 값
  final seen = <String>{};
  for (final t in toks) {
    if (!seen.add(t.key)) continue;
    switch (t.key) {
      case 'fill':
        fill = _byName(DecoColor.values, t.value);
      case 'shape':
        shape = _byName(DecoShape.values, t.value) ?? DecoShape.rect;
      case 'branch':
        branch = _byName(DecoColor.values, t.value);
      case 'boundary':
        boundary = t.value ?? '';
      case 'summary':
        summary = t.value;
      case 'start':
        start = day(t.value);
      case 'end':
        end = day(t.value);
    }
  }
  return Deco(fill: fill, shape: shape, branch: branch, boundary: boundary, summary: summary, start: start, end: end);
}

/// 앱이 쓸 수 있는 꼴인가: 토큰(키·값)이 writeDeco가 같은 꾸밈으로 쓰는 토큰과 정확히 같다(순서 무관).
/// 모르는 키·잘못된 값(fill=chartreuse)·중복·손상·빈 주석은 아니다 — .whmind 제목 안 사용자 주석과 구별할 때
bool decoKnownOnly(String raw) {
  final toks = _lex(_body(raw));
  if (toks == null || toks.isEmpty) return false;
  final canon = writeDeco(null, parseDeco(raw));
  if (canon == null) return false;
  final want = _lex(_body(canon))!;
  String key(_Tok t) => '${t.key}=${t.value}';
  return toks.length == want.length && ({for (final t in toks) key(t)}..removeAll(want.map(key))).isEmpty;
}

/// 앱이 쓰는 글자 값으로 쓸 수 있는가(규칙 3: 주석을 깨뜨리는 `--`·`>`·줄바꿈 금지)
bool decoTextOk(String s) => !s.contains('--') && !s.contains('>') && !s.contains('\n') && !s.contains('\r');

String _q(String v) {
  if (v.isNotEmpty && !RegExp(r'[\s"\\=]').hasMatch(v)) return v;
  return '"${v.replaceAll('\\', r'\\').replaceAll('"', r'\"')}"';
}

String? _tokSrc(String key, Deco d) => switch (key) {
      'fill' => d.fill == null ? null : 'fill=${d.fill!.name}',
      'shape' => d.shape == DecoShape.rect ? null : 'shape=${d.shape.name}',
      'branch' => d.branch == null ? null : 'branch=${d.branch!.name}',
      'boundary' => d.boundary == null ? null : (d.boundary!.isEmpty ? 'boundary' : 'boundary=${_q(d.boundary!)}'),
      'summary' => d.summary == null ? null : 'summary=${_q(d.summary!)}',
      'start' => d.start == null ? null : 'start=${d.start}',
      'end' => d.end == null ? null : 'end=${d.end}',
      _ => null,
    };

const _keys = ['fill', 'shape', 'branch', 'boundary', 'summary', 'start', 'end'];

/// 바뀐 키만 다시 쓴 주석 원문. 꾸밈·남은 토큰이 모두 없으면 null(주석 제거).
/// 손상 주석은 바꿀 수 없다(호출자가 거부) — 그대로 돌려준다
String? writeDeco(String? oldRaw, Deco next) {
  final old = parseDeco(oldRaw);
  if (old.broken) return oldRaw;
  final toks = oldRaw == null ? <_Tok>[] : _lex(_body(oldRaw))!;
  final parts = <String>[];
  final done = <String>{};
  for (final t in toks) {
    if (!_keys.contains(t.key)) {
      parts.add(t.src); // 모르는 키는 원문 그대로
      continue;
    }
    final same = _tokSrc(t.key, old) == _tokSrc(t.key, next);
    if (!done.add(t.key)) {
      // 중복 키(읽을 때 무시되던 것): 그 키를 안 바꾸면 원문 그대로, 바꾸면 함께 지운다(남기면 다음에 되살아난다)
      if (same) parts.add(t.src);
      continue;
    }
    // 값이 같으면 원문 토큰 유지(따옴표 방식 등), 다르면 새로 쓴다
    final s = same ? t.src : _tokSrc(t.key, next);
    if (s != null) parts.add(s);
  }
  for (final k in _keys) {
    if (done.contains(k)) continue;
    final s = _tokSrc(k, next);
    if (s != null) parts.add(s);
  }
  if (parts.isEmpty) return null;
  return '$_open ${parts.join(' ')} $_close';
}

/// 고정 이모지 마커. 보이는 제목 앞에 `🔴 ` 형태로 둔다
const markerEmojis = ['🔴', '🟠', '🟡', '🟢', '🔵', '🟣', '⭐', '✅', '❗', '❓'];

/// 보이는 제목 앞 마커(없으면 null)
String? leadingMarker(String visible) => markerEmojis.where((m) => visible.startsWith(m)).firstOrNull;

/// 마커 켜기/끄기: 같은 마커면 빼고, 다른 마커면 바꾸고, 없으면 넣는다
String toggleMarker(String visible, String marker) {
  final cur = leadingMarker(visible);
  final rest = cur == null ? visible : visible.substring(cur.length).trimLeft();
  if (cur == marker) return rest;
  return '$marker $rest';
}
