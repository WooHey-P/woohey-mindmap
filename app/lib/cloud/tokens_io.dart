import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import 'tokens.dart';

TokenStore createTokenStore() => _IoTokenStore();

class _IoTokenStore implements TokenStore {
  Future<File> _file() async => File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}cloud.json');

  @override
  Future<String?> load() async {
    try {
      final f = await _file();
      return await f.exists() ? await f.readAsString() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(String? value) async {
    final f = await _file();
    if (value == null) {
      if (await f.exists()) await f.delete();
      return;
    }
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.${Random.secure().nextInt(1 << 32)}.tmp');
    await tmp.writeAsString(value, flush: true);
    await tmp.rename(f.path);
  }
}
