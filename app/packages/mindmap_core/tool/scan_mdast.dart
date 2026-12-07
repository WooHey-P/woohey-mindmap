// mdast 정답(test/golden/parse.json) 대조를 프로세스 하나에서: 통과 수와 실패·예외 예제 이름.
// 인자: 거를 절·예제 이름(부분 일치). SHOW=N: 실패 N개 표시(기본 30)
import 'dart:convert';
import 'dart:io';
import 'package:mindmap_core/src/mdast/mdast.dart';
import '../test/mdast_golden_test.dart' show slim;

void main(List<String> args) {
  final cases = (jsonDecode(File('${File.fromUri(Platform.script).parent.parent.path}/test/golden/parse.json').readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  var pass = 0;
  final fails = <String>[];
  final bySection = <String, List<int>>{}; // 절 → [통과, 전체]
  for (final c in cases) {
    final sec = '${c['section']}';
    if (args.isNotEmpty && !sec.contains(args[0]) && !'${c['name']}'.contains(args[0])) continue;
    final s = bySection.putIfAbsent(sec, () => [0, 0]);
    s[1]++;
    try {
      if (jsonEncode(slim(mdast(c['md'] as String))) == jsonEncode(c['mdast'])) {
        pass++;
        s[0]++;
      } else {
        fails.add('${c['name']} [$sec] ${jsonEncode(c['md'])}');
      }
    } catch (e) {
      fails.add('${c['name']} [$sec] ${jsonEncode(c['md'])} EXC ${'$e'.split('\n').first}');
    }
  }
  print('pass $pass / ${pass + fails.length}');
  for (final e in bySection.entries) {
    print('  ${e.value[0]}/${e.value[1]} ${e.key.isEmpty ? '(fixture·fuzz)' : e.key}');
  }
  for (final f in fails.take(int.tryParse(Platform.environment['SHOW'] ?? '') ?? 30)) {
    print('  $f');
  }
}
