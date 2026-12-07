// 웹 구현 묶음. platform.dart가 조건부로 가져온다(io 빌드에는 들어가지 않는다)
import '../platform.dart';
import 'web_access.dart';
import 'web_check.dart';
import 'web_instance.dart';
import 'web_store.dart';

/// 실기기 확인 빌드(--dart-define=FAKEFS=true)만 메모리 파일. 배포 빌드에는 들어가지 않는 분기(상수 접힘)
const _checkBuild = bool.fromEnvironment('FAKEFS');

FileServices createFileServices() =>
    _checkBuild ? createCheckServices() : FileServices(access: WebAccess(), store: WebStore(), instance: WebInstance());
