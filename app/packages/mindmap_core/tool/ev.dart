import 'dart:convert';
import 'package:mindmap_core/src/micromark/micromark.dart';
void main(List<String> args) {
  final md = args.isEmpty ? 'a\n' : jsonDecode(args[0]) as String;
  for (final e in micromarkEvents(md)) {
    print('${e.kind} ${e.token.type} ${e.token.start.offset}-${e.token.end?.offset}');
  }
}
