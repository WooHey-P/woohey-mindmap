// 웹 로그인 창: 새 창으로 서버 시작 주소를 열고, 같은 출처 /app/auth.html이 넘긴 주소 중 이 요청(c = challenge)의 것만 받는다.
// Google 등은 창을 열 때 opener를 끊을 수 있어 postMessage와 localStorage(storage 이벤트) 둘 다 듣는다. 창 닫힘은 그래서 알 수 없다 —
// 대신 다시 누르면 앞 요청을 조용히 끝낸다
import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../file/access.dart';
import 'cloud_api.dart';

/// auth.html이 쓰는 키(flutter_web_auth_2와 같게)
const _key = 'flutter-web-auth-2';
/// 서버 state 수명(auth.ts stateTtl 10분)과 같게: 2단계 인증까지 마칠 시간
const _timeout = Duration(minutes: 10);

Completer<Uri>? _pending;
web.Window? _popup;

Future<Uri> webAuthBrowser(Uri start) {
  final prev = _pending;
  if (prev != null && !prev.isCompleted) {
    _popup?.close(); // 앞 창에서 로그인을 끝내도 challenge가 달라 버려지므로 닫는다
    prev.completeError(const AccessError(cancelledError, '새 로그인으로 바뀜'));
  }
  final challenge = start.queryParameters['challenge'];
  final done = _pending = Completer<Uri>();

  bool take(String? href) {
    if (href == null || done.isCompleted) return false;
    final u = Uri.tryParse(href);
    if (u == null || u.queryParameters['c'] != challenge) return false; // 다른 창·늦게 끝난 앞 요청
    done.complete(u);
    return true;
  }

  final onMessage = (web.MessageEvent e) {
    if (e.origin != web.window.location.origin) return;
    final d = e.data.dartify();
    if (d is Map && d[_key] is String) take(d[_key] as String);
  }.toJS;
  final onStorage = (web.StorageEvent e) {
    if (e.key != _key || e.newValue == null) return;
    web.window.localStorage.removeItem(_key); // 쓴 h가 남지 않게(다른 요청 것이어도)
    take(e.newValue);
  }.toJS;
  web.window.addEventListener('message', onMessage);
  web.window.addEventListener('storage', onStorage);
  final popup = _popup = web.window.open(start.toString(), '_blank');
  final timer = Timer(_timeout, () {
    if (done.isCompleted) return;
    popup?.close(); // 포기한 뒤 창에서 로그인을 끝내 결과가 버려지지 않게(opener가 끊긴 창은 못 닫는다)
    done.completeError(const AccessError(signInFailedError, '시간 초과'));
  });

  if (popup == null) done.completeError(const AccessError(popupBlockedError, '팝업 차단'));
  return done.future.whenComplete(() {
    timer.cancel();
    web.window.removeEventListener('message', onMessage);
    web.window.removeEventListener('storage', onStorage);
  });
}
