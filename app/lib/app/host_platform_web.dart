// 웹: 힌트 바 설정은 localStorage, beforeunload 기본 경고, window.open(noopener)
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'host_platform.dart';

HostPlatform createHostPlatform() => _WebHostPlatform();

const _key = 'woohey-mindmap:hint';
const _keysKey = 'woohey-mindmap:keys';
const _designsKey = 'woohey-mindmap:designs';

class _WebHostPlatform implements HostPlatform {
  @override
  Future<bool?> loadHint() async {
    try {
      final v = web.window.localStorage.getItem(_key);
      return v == null ? null : v != 'off';
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveHint(bool on) async {
    try {
      web.window.localStorage.setItem(_key, on ? 'on' : 'off');
    } catch (_) {
      // 저장 못 해도 이번 화면에는 반영
    }
  }

  @override
  Future<String?> loadKeys() async {
    try {
      return web.window.localStorage.getItem(_keysKey);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveKeys(String json) async {
    try {
      web.window.localStorage.setItem(_keysKey, json);
    } catch (_) {
      // 저장 못 해도 이번 화면에는 반영
    }
  }

  @override
  Future<String?> loadDesigns() async => web.window.localStorage.getItem(_designsKey);

  @override
  Future<void> saveDesigns(String json) async => web.window.localStorage.setItem(_designsKey, json);

  @override
  void onBeforeUnload(bool Function() unsaved) {
    web.window.addEventListener(
      'beforeunload',
      ((web.Event e) {
        if (!unsaved()) return;
        e.preventDefault();
        (e as web.BeforeUnloadEvent).returnValue = '';
      }).toJS,
    );
  }

  @override
  void openUrl(String url) => web.window.open(url, '_blank', 'noopener');

  @override
  void reload() => web.window.location.reload();
}
