// 플랫폼별 파일 구현 고르기. 웹 빌드는 dart:io를, io 빌드는 dart:js_interop을 가져오지 않는다(조건부 가져오기).
//   final f = createFileServices();
//   if (!f.access.supported()) → 미지원 안내(unsupportedTitle·unsupportedBody)
//   else if (await f.instance.acquireApp()) { f.store.allowWrites(); flow.active = true; 첫 화면 }
//   else { 안내(f.instance.busyTitle·busyBody); await f.instance.waitApp(); 같은 순서로 이어서 }
import 'access.dart';
import 'instance.dart';
import 'store.dart';
import 'platform_stub.dart' if (dart.library.io) 'io/io_platform.dart' if (dart.library.js_interop) 'web/web_platform.dart' as impl;

class FileServices {
  final FileAccess access;
  final Store store;
  final AppInstance instance;
  const FileServices({required this.access, required this.store, required this.instance});
}

FileServices createFileServices() => impl.createFileServices();
