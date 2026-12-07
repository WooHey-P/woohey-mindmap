// 부팅: 플랫폼 파일 구현을 고르고 앱 조정자를 띄운다. 첫 화면(새 맵·파일 열기·최근 파일·복구) 또는 미지원 안내 → 편집 화면
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/controller.dart';
import 'file/platform.dart';
import 'dev/perf_log.dart';
import 'ui/fonts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadBundledFonts();
  startPerfLog();
  runApp(MindmapApp(controller: AppController(files: createFileServices())));
}
