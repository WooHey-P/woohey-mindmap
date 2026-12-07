// io 단일 실행: 앱 지원 폴더의 잠금 파일에 배타 잠금(RandomAccessFile.lock). 프로세스가 끝나면(강제 종료 포함) OS가 푼다.
// POSIX(fcntl) 잠금은 프로세스 단위라 같은 프로세스 안에서는 두 번 얻어도 막지 않는다 — 한 번 얻으면 쥔 채로 둔다
import 'dart:io';

import '../instance.dart';

class IoInstance implements AppInstance {
  final Future<Directory> Function() root;
  IoInstance(this.root);

  RandomAccessFile? _held;

  Future<RandomAccessFile> _file() async {
    final d = await root();
    await d.create(recursive: true);
    return File('${d.path}${Platform.pathSeparator}app.lock').open(mode: FileMode.append);
  }

  @override
  Future<bool> acquireApp() async {
    if (_held != null) return true;
    final raf = await _file();
    try {
      await raf.lock(FileLock.exclusive);
    } on FileSystemException {
      await raf.close();
      return false;
    }
    _held = raf;
    return true;
  }

  @override
  Future<void> waitApp() async {
    if (_held != null) return;
    final raf = await _file();
    await raf.lock(FileLock.blockingExclusive); // 입출력 스레드에서 기다린다(UI 스레드는 막지 않음)
    _held = raf;
  }

  @override
  String get busyTitle => appBusyTitle;
  @override
  String get busyBody => appBusyBody;
}
