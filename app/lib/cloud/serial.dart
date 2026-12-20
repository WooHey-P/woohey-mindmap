// 비동기 작업을 한 줄로 차례대로. 비어 있으면 바로 실행한다(끝난 체인 Future를 붙잡아 두지 않는다)
import 'dart:async';

class Serial {
  Future<void>? _tail;

  Future<T> run<T>(Future<T> Function() f) async {
    for (var t = _tail; t != null; t = _tail) {
      await t;
    }
    final done = Completer<void>();
    _tail = done.future;
    try {
      return await f();
    } finally {
      _tail = null;
      done.complete();
    }
  }
}
