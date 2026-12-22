// 로그인 브라우저: 시스템 브라우저(iOS·macOS ASWebAuthenticationSession, Android Custom Tabs, 웹은 auth_web.dart 새 창)로 서버 시작 주소를 열고 돌아온 주소를 받는다
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../file/access.dart';
import 'auth_web_stub.dart' if (dart.library.io) 'auth_web_stub.dart' if (dart.library.js_interop) 'auth_web.dart';
import 'cloud_api.dart';

/// [start]를 열고 [scheme]://(웹은 /app/auth.html)로 돌아온 주소. 사용자가 닫으면 [cancelledError]
typedef AuthBrowser = Future<Uri> Function(Uri start, String scheme);

/// 서버가 돌아갈 곳을 고르는 값. Android 디버그는 배포 앱과 나란히 설치돼 스킴을 따로 쓴다(.dev)
String get authClient {
  if (kIsWeb) return 'web';
  return defaultTargetPlatform == TargetPlatform.android && kDebugMode ? 'app-dev' : 'app';
}

String authSchemeOf(String client) => client == 'app-dev' ? 'wooheymindmap-dev' : 'wooheymindmap';

Future<Uri> systemAuthBrowser(Uri start, String scheme) async {
  if (kIsWeb) return webAuthBrowser(start);
  try {
    return Uri.parse(await FlutterWebAuth2.authenticate(url: start.toString(), callbackUrlScheme: scheme));
  } on PlatformException catch (e) {
    // CANCELED = 사용자가 닫음(iOS·macOS·Android)
    if (e.code == 'CANCELED') throw const AccessError(cancelledError, '로그인 창을 닫음');
    throw AccessError(signInFailedError, '${e.code} ${e.message ?? ''}');
  }
}
