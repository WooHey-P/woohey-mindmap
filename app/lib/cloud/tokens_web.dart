import 'package:web/web.dart' as web;

import 'tokens.dart';

TokenStore createTokenStore() => _WebTokenStore();

const _key = 'woohey-mindmap:cloud';

class _WebTokenStore implements TokenStore {
  @override
  Future<String?> load() async {
    try {
      return web.window.localStorage.getItem(_key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(String? value) async {
    if (value == null) return web.window.localStorage.removeItem(_key);
    web.window.localStorage.setItem(_key, value);
  }
}
