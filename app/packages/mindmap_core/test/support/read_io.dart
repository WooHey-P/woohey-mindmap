import 'dart:io';

/// 패키지 루트 기준 경로의 글을 읽는다(VM)
Future<String> readText(String path) async => File(path).readAsString();
String readTextSync(String path) => File(path).readAsStringSync();
