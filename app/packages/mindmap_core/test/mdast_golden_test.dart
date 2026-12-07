// mdast 정답(test/golden/parse.json) 대조. 위치는 정답처럼 `pos: [시작, 끝]`으로 줄여 비교한다.
// 이름: "<예제> [<절>]" — `dart test test/mdast_golden_test.dart -N 'Paragraphs'`처럼 거를 수 있다.
import 'dart:convert';
import 'dart:io';

import 'package:mindmap_core/src/mdast/mdast.dart';
import 'package:test/test.dart';

/// 정답 파일의 위치 표기와 같게: position → pos(JS `position: undefined`는 pos: null, 키가 없으면 pos도 없다)
Object? slim(Object? x) {
  if (x is List) return x.map(slim).toList();
  if (x is! Map) return x;
  final o = <String, Object?>{};
  for (final e in x.entries) {
    if (e.key == 'position') {
      final p = e.value as Map;
      o['pos'] = [(p['start'] as Map)['offset'], (p['end'] as Map)['offset']];
    } else {
      o[e.key as String] = slim(e.value);
    }
  }
  if (!x.containsKey('position') && jsUndefinedPosition[x] == true) o['pos'] = null;
  return o;
}

void main() {
  final cases = (jsonDecode(File('test/golden/parse.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
  for (final c in cases) {
    test('${c['name']} [${c['section']}]', () {
      expect(slim(mdast(c['md'] as String)), c['mdast'], reason: jsonEncode(c['md']));
    });
  }
}
