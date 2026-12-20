// Firebase Messaging 알림 포트(iOS·Android). 설정 값은 레포 밖: iOS는 --dart-define, Android는 개발 빌드 때 복사한 google-services.json
import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_timezone/flutter_timezone.dart';

import 'push.dart';

class FirebasePush implements PushPort {
  static const _apiKey = String.fromEnvironment('FCM_API_KEY');
  static const _iosAppId = String.fromEnvironment('FCM_APP_ID_IOS');
  static const _sender = String.fromEnvironment('FCM_SENDER_ID');
  static const _project = String.fromEnvironment('FCM_PROJECT_ID');

  FirebaseMessaging get _m => FirebaseMessaging.instance;

  bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  @override
  String get platform => _ios ? 'ios' : 'android';

  @override
  Future<bool> init() async {
    if (kIsWeb || !(_ios || defaultTargetPlatform == TargetPlatform.android)) return false;
    if (Firebase.apps.isNotEmpty) return true;
    if (_ios) {
      if (_apiKey.isEmpty || _iosAppId.isEmpty || _sender.isEmpty || _project.isEmpty) return false;
      await Firebase.initializeApp(options: const FirebaseOptions(apiKey: _apiKey, appId: _iosAppId, messagingSenderId: _sender, projectId: _project));
    } else {
      await Firebase.initializeApp(); // google-services.json(Gradle 플러그인)이 없으면 예외 → 미지원
    }
    return true;
  }

  static PushPerm _perm(AuthorizationStatus s) => switch (s) {
        AuthorizationStatus.authorized || AuthorizationStatus.provisional => PushPerm.granted,
        AuthorizationStatus.denied || AuthorizationStatus.deniedPermanently => PushPerm.denied,
        AuthorizationStatus.notDetermined => PushPerm.notDetermined,
      };

  @override
  Future<PushPerm> permission() async => _perm((await _m.getNotificationSettings()).authorizationStatus);

  @override
  Future<PushPerm> request() async => _perm((await _m.requestPermission()).authorizationStatus);

  @override
  Future<String?> token() async {
    if (_ios) {
      // APNs 토큰이 오기 전 getToken은 실패한다: 최대 10초 기다린다
      String? apns;
      for (var i = 0; i < 20 && apns == null; i++) {
        apns = await _m.getAPNSToken();
        if (apns == null) await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (apns == null) return null;
    }
    // 토큰 API를 쓴다: register()(FID)는 플랫폼별 opt-in이 필요하고 켜면 토큰 API가 막힌다. 서버는 FCM v1 message.token으로 보낸다
    // shortcut: 17.2에서 deprecated — FID 발송이 서버 쪽에서 확인되면 register()/onRegistered로
    try {
      // ignore: deprecated_member_use
      return await _m.getToken();
    } catch (e) {
      // 가정: Google Play 서비스가 없는 Android는 MISSING_INSTANCEID_SERVICE로 실패한다(실기기 미확인). 그 밖의 실패는 다시 시도할 수 있게 그대로
      if ('$e'.contains('MISSING_INSTANCEID_SERVICE')) throw const PushUnsupported();
      rethrow;
    }
  }

  @override
  // ignore: deprecated_member_use
  Stream<String> get tokenRefresh => _m.onTokenRefresh;

  static PushMessage _msg(RemoteMessage r) => PushMessage(
        title: r.notification?.title,
        body: r.notification?.body,
        data: {for (final e in r.data.entries) e.key: '${e.value}'},
      );

  @override
  Stream<PushMessage> get foreground => FirebaseMessaging.onMessage.map(_msg);

  @override
  Stream<PushMessage> get opened => FirebaseMessaging.onMessageOpenedApp.map(_msg);

  @override
  Future<PushMessage?> initial() async {
    final r = await _m.getInitialMessage();
    return r == null ? null : _msg(r);
  }

  @override
  Future<String> timeZone() async => (await FlutterTimezone.getLocalTimezone()).identifier;
}
