// micromark 이벤트 열 정답(test/golden/events.json) 대조.
// 이름: "<예제> [<절>]" — 구문별로 `dart test test/micromark_events_test.dart -N 'Block quotes'`처럼 거를 수 있다.
import 'dart:convert';
import 'dart:io';

import 'package:mindmap_core/src/micromark/micromark.dart';
import 'package:test/test.dart';

List<List<Object?>> dartEvents(String md) =>
    micromarkEvents(md).map((e) => [e.kind == 'enter' ? 1 : 0, e.token.type, e.token.start.offset, e.token.end!.offset]).toList();

void main() {
  final cases = (jsonDecode(File('test/golden/events.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
  for (final c in cases) {
    test('${c['name']} [${c['section']}]', () {
      final want = (c['events'] as List).map((e) => (e as List).cast<Object?>()).toList();
      final got = dartEvents(c['md'] as String);
      expect(got, want, reason: jsonEncode(c['md']));
    });
  }
}
