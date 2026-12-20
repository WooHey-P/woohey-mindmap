// 플랫폼별 파일 구현 고르기. 웹 빌드는 dart:io를, io 빌드는 dart:js_interop을 가져오지 않는다(조건부 가져오기).
//   final f = createFileServices();
//   if (!f.access.supported()) → 미지원 안내(unsupportedTitle·unsupportedBody)
//   else if (await f.instance.acquireApp()) { f.store.allowWrites(); flow.active = true; 첫 화면 }
//   else { 안내(f.instance.busyTitle·busyBody); await f.instance.waitApp(); 같은 순서로 이어서 }
import '../cloud/cloud_account.dart';
import '../cloud/push.dart';
import '../cloud/push_firebase.dart';
import 'access.dart';
import 'cloud_access.dart';
import 'instance.dart';
import 'store.dart';
import 'platform_stub.dart' if (dart.library.io) 'io/io_platform.dart' if (dart.library.js_interop) 'web/web_platform.dart' as impl;

class FileServices {
  final FileAccess access;
  final Store store;
  final AppInstance instance;

  /// 클라우드 계정(클라우드를 켠 빌드만). null이면 클라우드 입구가 없다
  final CloudAccount? cloud;

  /// 마감일 알림(PUSH·CLOUD를 켠 빌드만). null이면 알림 줄이 없다
  final CloudPush? push;
  const FileServices({required this.access, required this.store, required this.instance, this.cloud, this.push});
}

/// 플랫폼 구현을 고르고, 클라우드를 켠 빌드면 클라우드 맵을 함께 다루도록 감싼다
FileServices createFileServices() {
  final s = impl.createFileServices();
  if (!cloudEnabled) return s;
  final cloud = CloudAccount.create();
  return FileServices(
    access: RoutedAccess(s.access, CloudAccess(cloud)),
    store: s.store,
    instance: s.instance,
    cloud: cloud,
    push: pushEnabled ? CloudPush(cloud, FirebasePush()) : null, // 지원하지 않는 기기는 FirebasePush.init이 false
  );
}
