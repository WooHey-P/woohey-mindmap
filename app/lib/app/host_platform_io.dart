// io(데스크톱·모바일): 힌트 바 설정은 앱 지원 폴더의 작은 파일. 탭 닫기 경고 없음(데스크톱은 AppLifecycleListener, 모바일은 백업 복구)
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'host_platform.dart';

HostPlatform createHostPlatform() => _IoHostPlatform();

class _IoHostPlatform implements HostPlatform {
  Future<File> _file([String name = 'hint']) async => File('${(await getApplicationSupportDirectory()).path}/$name');

  @override
  Future<bool?> loadHint() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      return (await f.readAsString()).trim() != 'off';
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveHint(bool on) async {
    try {
      final f = await _file();
      await f.parent.create(recursive: true);
      await f.writeAsString(on ? 'on' : 'off');
    } catch (_) {
      // 저장 못 해도 이번 화면에는 반영
    }
  }

  @override
  Future<String?> loadKeys() async {
    try {
      final f = await _file('keys');
      return await f.exists() ? await f.readAsString() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveKeys(String json) async {
    try {
      final f = await _file('keys');
      await f.parent.create(recursive: true);
      await f.writeAsString(json);
    } catch (_) {
      // 저장 못 해도 이번 화면에는 반영
    }
  }

  @override
  Future<String?> loadDesigns() async {
    final f = await _file('designs');
    return await f.exists() ? await f.readAsString() : null;
  }

  @override
  Future<void> saveDesigns(String json) async {
    final f = await _file('designs');
    await f.parent.create(recursive: true);
    final tmp = await File('${f.path}.tmp').writeAsString(json, flush: true); // 쓰다 멈춰도 예전 목록이 남게
    await tmp.rename(f.path);
  }

  @override
  void onBeforeUnload(bool Function() unsaved) {}

  // url_launcher: 브라우저·메일 앱에서 연다(웹 window.open 새 창처럼 앱 밖). 처리할 앱이 없으면 조용히 실패
  @override
  void openUrl(String url) {
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).then((_) {}, onError: (Object _) {});
  }

  @override
  void reload() {}
}
