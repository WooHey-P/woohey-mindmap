// 정답 이벤트 대조를 프로세스 하나에서 빠르게 돌린다: 통과 수와 실패·예외 예제 이름. 인자: 거를 절 이름(부분 일치)
import 'dart:convert';
import 'dart:io';
import 'package:mindmap_core/src/micromark/micromark.dart';
void main(List<String> args) {
  final cases = (jsonDecode(File('${File.fromUri(Platform.script).parent.parent.path}/test/golden/events.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
  var pass = 0;
  final fails = <String>[];
  for (final c in cases) {
    final sec = '${c['section']}';
    if (args.isNotEmpty && !sec.contains(args[0]) && !'${c['name']}'.contains(args[0])) continue;
    if (Platform.environment['TRACE'] != null) stderr.writeln('${c['name']}');
    try {
      final got = jsonEncode(micromarkEvents(c['md'] as String).map((e) => [e.kind == 'enter' ? 1 : 0, e.token.type, e.token.start.offset, e.token.end!.offset]).toList());
      if (got == jsonEncode(c['events'])) {
        pass++;
      } else {
        fails.add('${c['name']} [$sec]');
      }
    } catch (e) {
      fails.add('${c['name']} [$sec] EXC ${'$e'.split('\n').first}');
    }
  }
  print('pass $pass / ${pass + fails.length}');
  for (final f in fails.take(int.tryParse(Platform.environment['SHOW'] ?? '') ?? 30)) {
    print('  $f');
  }
}
