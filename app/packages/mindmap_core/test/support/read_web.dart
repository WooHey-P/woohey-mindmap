import 'package:test/test.dart';

/// 브라우저 테스트(dart2js): VM 쪽 하이브리드 isolate가 파일을 읽어 넘긴다
Future<String> readText(String path) async {
  final ch = spawnHybridUri('/test/support/hybrid_read.dart', message: path);
  return await ch.stream.first as String;
}

String readTextSync(String path) => throw UnsupportedError('웹 테스트에서는 readText(비동기)를 쓴다: $path');
