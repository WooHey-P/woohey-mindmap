// dart:io도 dart:js_interop도 없는 환경(없어야 정상)
import 'platform.dart';

FileServices createFileServices() => throw UnsupportedError('파일 접근을 지원하지 않는 플랫폼');
