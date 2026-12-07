import 'dart:io';

import 'package:stream_channel/stream_channel.dart';

/// read_web.dart가 부르는 하이브리드 진입점(VM, 작업 폴더 = 패키지 루트)
void hybridMain(StreamChannel<Object?> channel, Object? message) {
  channel.sink.add(File(message as String).readAsStringSync());
  channel.sink.close();
}
