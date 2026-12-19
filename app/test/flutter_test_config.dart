// 테스트 공통: 옛 md 원본 흐름 테스트가 그대로 돌도록 기본 형식 모드를 끈다(.whmind 테스트는 pumpApp(whmind: true)로 켠다).
import 'dart:async';

import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/file/flow.dart';
import 'package:woohey_mindmap/map/motion.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  FileFlow.whmindDefault = false;
  mapMotion = false; // 움직임은 끝 자리만 본다(움직임 자체는 motion_test.dart가 켜고 본다)
  AppController.autoSaveDelay = null; // 자동 저장은 그 테스트에서만 켠다(시간을 흘리는 테스트가 저장 상태를 바꾸지 않게)
  await testMain();
}
