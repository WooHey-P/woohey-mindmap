// 부팅: 플랫폼 파일 구현을 고르고 앱 조정자를 띄운다. 첫 화면(새 맵·파일 열기·최근 파일·복구) 또는 미지원 안내 → 편집 화면
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show BrowserContextMenu;
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/controller.dart';
import 'file/platform.dart';
import 'dev/perf_log.dart';
import 'ui/fonts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 웹: 맵 우클릭은 앱 메뉴(브라우저 메뉴 대신). 글자 칸 우클릭은 Flutter 자체 메뉴
  if (kIsWeb) await BrowserContextMenu.disableContextMenu();
  await loadBundledFonts();
  startPerfLog();
  runApp(MindmapApp(controller: AppController(files: createFileServices())));
}
