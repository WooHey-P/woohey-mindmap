// io(데스크톱·모바일) 구현 묶음. platform.dart가 조건부로 가져온다(웹 빌드에는 들어가지 않는다)
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../mobile/mobile_access.dart';
import '../platform.dart';
import 'io_access.dart';
import 'io_instance.dart';
import 'io_store.dart';

FileServices createFileServices() {
  final mobile = Platform.isIOS || Platform.isAndroid;
  return FileServices(access: mobile ? MobileAccess(guardRoot: getApplicationSupportDirectory) : IoAccess(bookmarks: Platform.isMacOS ? bookmarkChannel : null, guardRoot: getApplicationSupportDirectory), store: IoStore(getApplicationSupportDirectory), instance: IoInstance(getApplicationSupportDirectory));
}
