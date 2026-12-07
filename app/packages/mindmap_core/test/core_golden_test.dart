// 코어 정답 파일(test/golden/{text,parse,ops,expect,clip}.json) 대조.
// 이름 앞머리로 거를 수 있다: `dart test test/core_golden_test.dart -N 'ops single'`
import 'dart:convert';

import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/helpers.dart';
import 'support/read.dart';

const _web = bool.fromEnvironment('dart.library.js_interop');

/// 정답 파일 하나의 사례들. VM: 사례마다 테스트. 웹(`dart test -p chrome test/core_golden_test.dart`): 하이브리드 읽기는
/// 테스트 본문에서만 되므로 파일마다 테스트 하나로 모든 사례를 돌리고 실패를 모아 보고한다
void _golden(String name, String file, void Function(Object? data, void Function(String, void Function()) add) build) {
  if (!_web) {
    final data = jsonDecode(readTextSync('test/golden/$file'));
    group(name, () => build(data, (n, b) => test(n, b)));
    return;
  }
  test('$name (웹, 모든 사례)', () async {
    final data = jsonDecode(await readText('test/golden/$file'));
    _refsText ??= await readText('../../../test/fixtures/refs.md');
    final fails = <String>[];
    var n = 0;
    build(data, (label, body) {
      n++;
      try {
        body();
      } catch (e) {
        fails.add('$label: ${'$e'.split('\n').take(6).join(' / ')}');
      }
    });
    expect(fails, isEmpty, reason: '${fails.length}/$n 실패\n${fails.take(15).join('\n')}');
  }, timeout: Timeout.none);
}

String? _refsText;
String _refs() => _refsText ??= fixture('refs.md');

Object? _tryJson(String s) {
  try {
    return jsonDecode(s);
  } on FormatException {
    return s;
  }
}

/// 모델 비교: t·n은 JSON 문자열이라 디코드해 비교(JS·Dart 이스케이프 차이와 무관하게), 나머지는 그대로
Object? _normModel(Object? m) {
  if (m is! Map) return m;
  return {
    ...m,
    't': _tryJson(m['t'] as String),
    'n': [for (final s in m['n'] as List) _tryJson(s as String)],
    'c': [for (final c in m['c'] as List) _normModel(c)],
  };
}

/// 정답 파일의 노드 모양: MNode → JSON(부모·mdast 블록은 빼고 위치·형식만)
Map<String, Object?> _node(MNode n) => {
  'kind': n.kind.name,
  'virtual': n.virtual,
  'depth': n.depth,
  'title': n.title,
  'titleLits': [for (final l in n.titleLits) l.toJson()],
  'checked': n.checked,
  'titleSpan': n.titleSpan == null ? null : [n.titleSpan!.start, n.titleSpan!.end],
  'headSpan': [n.headSpan.start, n.headSpan.end],
  'start': n.start,
  'end': n.end,
  'notes': [for (final s in n.notes) [s.start, s.end]],
  'indent': n.indent,
  'marker': n.marker,
  'markerStart': n.markerStart,
  'shared': n.shared,
  'pad': n.pad,
  'contentCol': n.contentCol,
  'contentStart': n.contentStart,
  'ordered': n.ordered,
  'loose': n.loose,
  'listId': n.listId,
  'children': [for (final c in n.children) _node(c)],
};

String _errorText(Object e) => switch (e) {
  DecodeError(:final code) => code,
  _ => '$e',
};

void main() {
  _golden('text', 'text.json', (data, test) {
    final cases = (data as List).cast<Map<String, dynamic>>();
    for (final (i, c) in cases.indexed) {
      test('text $i', () {
        final b = base64.decode(c['bytes'] as String);
        if (c.containsKey('error')) {
          expect(() => decode(b), throwsA(predicate((e) => _errorText(e!) == c['error'])), reason: c['error'] as String);
          return;
        }
        final d = decode(b);
        expect(d.toJson(), c['decoded']);
        expect(base64.encode(encode(d, d.text)), c['encoded']);
      });
    }
  });

  _golden('parse', 'parse.json', (data, test) {
    final cases = (data as List).cast<Map<String, dynamic>>();
    for (final c in cases) {
      test('parse ${c['name']} [${c['section']}]', () {
        final md = c['md'] as String;
        final tree = parse(md, NAME);
        expect(_node(tree), c['tree'], reason: jsonEncode(md));
        expect(_normModel(model(tree).toJson()), _normModel(c['model']), reason: jsonEncode(md));
      });
    }
  });

  _golden('ops', 'ops.json', (data, test) {
    final all = data as Map<String, dynamic>;
    for (final kind in ['single', 'fuzz']) {
      for (final (i, c) in (all[kind] as List).cast<Map<String, dynamic>>().indexed) {
        final o = Op.fromJson((c['op'] as Map).cast<String, Object?>());
        test('ops $kind $i ${o.name}', () {
          final text = c['text'] as String;
          final res = apply(text, o, all['name'] as String);
          expect(res.r.toJson(), c['r'], reason: '${jsonEncode(o.toJson())}\n${jsonEncode(text)}');
          expect(res.out, c['out']);
          expect(res.v.toJson(), c['v']);
        });
      }
    }
  });

  _golden('expect', 'expect.json', (data, test) {
    final e = data as Map<String, dynamic>;
    MNode? refsTree;
    MNode refs() => refsTree ??= parse(_refs(), NAME);
    for (final (i, c) in (e['titleKey'] as List).cast<Map<String, dynamic>>().indexed) {
      test('expect titleKey $i', () {
        final t = c['t'] as String;
        expect(_tryJson(titleKey(t)), _tryJson(c['plain'] as String), reason: jsonEncode(t));
        expect(_tryJson(titleKey(t, refs().defs!)), _tryJson(c['refs'] as String), reason: jsonEncode(t));
      });
    }
    for (final (i, c) in (e['noteKey'] as List).cast<Map<String, dynamic>>().indexed) {
      test('expect noteKey $i', () {
        final n = c['n'] as String;
        List<Object?> dec(Object? xs) => [for (final s in xs as List) _tryJson(s as String)];
        expect(dec(noteKey(n)), dec(c['plain']), reason: jsonEncode(n));
        expect(dec(noteKey(n, refs().defs!, refs().defs!)), dec(c['refs']), reason: jsonEncode(n));
      });
    }
  });

  _golden('clip', 'clip.json', (data, test) {
    final cases = (data as List).cast<Map<String, dynamic>>();
    for (final (i, c) in cases.indexed) {
      test('clip $i', () {
        final text = c['text'] as String;
        final path = (c['path'] as List).cast<int>();
        final count = c['count'] as int;
        String got;
        try {
          got = copySubtree(text, parse(text, NAME), path, count);
        } catch (e) {
          expect(c['error'], isNotNull, reason: 'unexpected $e');
          expect('$e', c['error']);
          return;
        }
        expect(c['error'], isNull, reason: 'expected ${c['error']}');
        expect(got, c['clip']);
      });
    }
  });
}
