// 웹 단일 탭: Web Locks `woohey-mindmap:app`. 잠금은 탭이 닫히면(강제 종료 포함) 브라우저가 풀어 준다
import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../instance.dart';

const _name = 'woohey-mindmap:app';

/// 잠금을 쥔 채 놓지 않는다(탭이 열려 있는 동안)
JSPromise<JSAny?> _hold() => Completer<JSAny?>().future.toJS;

class WebInstance implements AppInstance {
  /// 지금 얻을 수 있으면 얻어 쥐고 true, 다른 탭이 쥐고 있으면 false
  @override
  Future<bool> acquireApp() {
    final c = Completer<bool>();
    web.window.navigator.locks
        .request(
          _name,
          web.LockOptions(ifAvailable: true),
          ((web.Lock? lock) {
            if (lock == null) {
              c.complete(false);
              return null;
            }
            c.complete(true);
            return _hold();
          }).toJS,
        )
        .toDart
        .catchError((Object e) {
          if (!c.isCompleted) c.completeError(e);
          return null;
        });
    return c.future;
  }

  /// 다른 탭이 놓을 때까지 기다렸다가 얻어 쥔다(얻으면 완료)
  @override
  Future<void> waitApp() {
    final c = Completer<void>();
    web.window.navigator.locks
        .request(
          _name,
          ((web.Lock? lock) {
            c.complete();
            return _hold();
          }).toJS,
        )
        .toDart
        .catchError((Object e) {
          if (!c.isCompleted) c.completeError(e);
          return null;
        });
    return c.future;
  }

  @override
  String get busyTitle => webBusyTitle;
  @override
  String get busyBody => webBusyBody;
}
