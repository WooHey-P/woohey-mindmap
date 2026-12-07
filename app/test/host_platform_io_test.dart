// 링크 열기: io(iOS·Android·macOS·Windows·Linux)는 url_launcher로 외부 앱(브라우저·메일)에서 연다.
// 실제 브라우저를 띄우지 않게 url_launcher 플랫폼 구현을 가짜로 바꾼다.
@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:woohey_mindmap/app/host_platform_io.dart' as io;

class _FakeLauncher extends UrlLauncherPlatform {
  final calls = <(String, PreferredLaunchMode)>[];
  bool fail = false;
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    calls.add((url, options.mode));
    if (fail) throw StateError('no handler (test)');
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('url_launcher로 외부 앱에서 연다(주소 그대로), 실패해도 예외를 내지 않는다', () async {
    final fake = _FakeLauncher();
    UrlLauncherPlatform.instance = fake;
    final p = io.createHostPlatform();
    p.openUrl('https://example.com/a?b=1#c');
    p.openUrl('mailto:me@example.com');
    fake.fail = true;
    p.openUrl('https://fail.example/');
    await Future<void>.delayed(Duration.zero);
    expect(fake.calls, [
      ('https://example.com/a?b=1#c', PreferredLaunchMode.externalApplication),
      ('mailto:me@example.com', PreferredLaunchMode.externalApplication),
      ('https://fail.example/', PreferredLaunchMode.externalApplication),
    ]);
  });
}
