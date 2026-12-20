// 실제 실시간 연결(앱·웹 공통 web_socket_channel). 테스트는 가짜 LiveSocket
import 'dart:async';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'live.dart';

class WsLiveSocket implements LiveSocket {
  final WebSocketChannel _ch;
  WsLiveSocket._(this._ch);

  /// 연결이 실제로 열릴 때까지(실패는 예외 — 오프라인과 같게)
  static Future<LiveSocket> open(Uri uri) async {
    final ch = WebSocketChannel.connect(uri);
    await ch.ready.timeout(const Duration(seconds: 15));
    return WsLiveSocket._(ch);
  }

  @override
  Stream<String> get messages => _ch.stream.where((x) => x is String).cast<String>();
  @override
  void send(String text) => _ch.sink.add(text);
  @override
  Future<void> close() => _ch.sink.close();
}
