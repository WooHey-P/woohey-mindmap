// 성능 측정용(빌드 옵션 --dart-define=PERFLOG=true 일 때만): 프레임 빌드·래스터 시간을 모아 2초마다 콘솔에 요약한다.
// 배포 빌드에서는 상수 분기로 빠진다.

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

const perfLog = bool.fromEnvironment('PERFLOG');

void startPerfLog() {
  if (!perfLog) return;
  final ts = <FrameTiming>[];
  var last = DateTime.now();
  SchedulerBinding.instance.addTimingsCallback((t) {
    ts.addAll(t);
    final now = DateTime.now();
    if (now.difference(last).inMilliseconds < 2000 || ts.isEmpty) return;
    last = now;
    List<double> ms(Duration Function(FrameTiming) f) => ts.map((x) => f(x).inMicroseconds / 1000).toList()..sort();
    String s(List<double> v) =>
        'avg ${(v.reduce((a, b) => a + b) / v.length).toStringAsFixed(1)} p90 ${v[(v.length * .9).floor()].toStringAsFixed(1)} max ${v.last.toStringAsFixed(1)}';
    debugPrint('PERF ${ts.length}f build ${s(ms((x) => x.buildDuration))} | raster ${s(ms((x) => x.rasterDuration))}');
    ts.clear();
  });
}
