// 테스트 파일 읽기: VM은 dart:io, 브라우저(-p chrome)는 하이브리드 isolate
export 'read_io.dart' if (dart.library.js_interop) 'read_web.dart';
