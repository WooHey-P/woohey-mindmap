// 웹 실기기 확인용(빌드 옵션 --dart-define=FAKEFS=true 일 때만): 파일 선택 창은 자동화할 수 없어 메모리 파일(FakeAccess)을 쓴다.
// 바이트는 localStorage에 두어 새로고침해도 남고, 브라우저 콘솔·Orca eval에서
// window.__fakeFS.set(이름, base64) · get(이름) → base64 · pick(이름…) · launch(이름 — OS에서 파일로 열기) · names() 로 다룬다. 단일 탭 잠금은 실제 Web Locks.
// 저장소(백업·최근 파일)는 메모리라 새로고침하면 비어 있다(강제 종료 복구는 실제 빌드로 사용자가 확인).
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../access.dart';
import '../fake.dart';
import '../platform.dart';
import 'web_instance.dart';

const _key = 'woohey-fakefs';

class _CheckAccess extends FakeAccess {
  _CheckAccess() {
    final raw = web.window.localStorage.getItem(_key);
    if (raw != null) {
      (jsonDecode(raw) as Map<String, dynamic>).forEach((k, v) => files[k] = base64.decode(v as String));
    }
  }

  void persist() => web.window.localStorage.setItem(_key, jsonEncode(files.map((k, v) => MapEntry(k, base64.encode(v)))));

  @override
  Future<void> writeBytes(FileHandle h, Uint8List bytes) async {
    await super.writeBytes(h, bytes);
    persist();
  }

  @override
  Future<FileHandle> create(DirHandle dir, String name) async {
    final f = await super.create(dir, name);
    persist();
    return f;
  }
}

FileServices createCheckServices() {
  final fa = _CheckAccess();
  final api = JSObject()
    ..['set'] = ((JSString name, JSString b64) {
      fa.set(name.toDart, base64.decode(b64.toDart));
      fa.persist();
    }).toJS
    ..['get'] = ((JSString name) {
      final b = fa.get(name.toDart);
      return b == null ? null : base64.encode(b).toJS;
    }).toJS
    ..['pick'] = ((JSString name) => fa.queue.add(name.toDart)).toJS
    ..['launch'] = ((JSString name) => fa.launch([name.toDart])).toJS // OS에서 파일로 앱 열기 흉내
    ..['names'] = (() => fa.files.keys.join('\n').toJS).toJS;
  (web.window as JSObject)['__fakeFS'] = api;
  return FileServices(access: fa, store: FakeStore(), instance: WebInstance());
}
