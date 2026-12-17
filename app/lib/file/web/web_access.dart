// 웹 파일 접근(File System Access API). 쓰기는 createWritable: write·close 어느 쪽이 실패해도
// abort(원본 불변 — 원본은 close가 성공해야 바뀐다, File System Standard)하고 예외를 그대로 던진다.
// package:web 1.1.1에 없는 것(showOpenFilePicker·showDirectoryPicker·queryPermission·requestPermission)은 여기서 선언한다.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../access.dart';

@JS('showOpenFilePicker')
external JSPromise<JSArray<web.FileSystemFileHandle>> _showOpenFilePicker(JSAny options);

@JS('showDirectoryPicker')
external JSPromise<web.FileSystemDirectoryHandle> _showDirectoryPicker(JSAny options);

extension type _PermHandle(JSObject o) implements JSObject {
  external JSPromise<JSString> queryPermission(JSAny descriptor);
  external JSPromise<JSString> requestPermission(JSAny descriptor);
}

class WebFile implements FileHandle {
  final web.FileSystemFileHandle js;
  WebFile(this.js);
  @override
  String get name => js.name;
}

class WebDir implements DirHandle {
  final web.FileSystemDirectoryHandle js;
  WebDir(this.js);
  @override
  String get name => js.name;
}

/// 던져진 값이 DOMException이면 그 이름
String? domName(Object e) {
  try {
    // ignore: invalid_runtime_check_with_js_interop_types
    final j = e as JSAny; // dart2js에서 JS 오류는 JS 값 그대로 온다
    if (j.isA<web.DOMException>()) return (j as web.DOMException).name;
  } catch (_) {}
  return null;
}

/// DOMException → AccessError(이름). 그 밖(TypeError 등)은 그대로(문구는 「오류」)
Object _wrap(Object e) {
  final n = domName(e);
  return n == null ? e : AccessError(n);
}

Future<T> _js<T>(Future<T> Function() f) async {
  try {
    return await f();
  } catch (e) {
    throw _wrap(e);
  }
}

Perm _perm(String s) => switch (s) {
  'granted' => Perm.granted,
  'denied' => Perm.denied,
  _ => Perm.prompt,
};

bool _isFn(JSObject o, String name) {
  final v = o[name];
  return v != null && v.typeofEquals('function');
}

class WebAccess extends FileAccess {
  /// 파일 기능에 필요한 API: 열기 피커·폴더 피커·Web Locks(두 탭 보호 — 없으면 같은 파일을 두 탭에서 열어 백업을 서로 덮는다)
  @override
  bool supported() => _isFn(globalContext, 'showOpenFilePicker') && _isFn(globalContext, 'showDirectoryPicker') && web.window.navigator['locks'] != null;

  /// 설치한 PWA의 파일 연결(web/manifest.json `file_handlers`) — launchQueue. 설치 안 한 탭·지원 안 하는 브라우저는 없음
  @override
  void listenIncoming(void Function(List<FileHandle> files) onFiles, {void Function(String message)? onError}) {
    final q = globalContext['launchQueue'];
    if (q == null || !q.isA<JSObject>()) return;
    (q as JSObject).callMethod('setConsumer'.toJS, ((JSObject params) {
      final fs = params['files'];
      if (fs == null || !fs.isA<JSArray>()) return;
      onFiles([
        for (final h in (fs as JSArray<web.FileSystemHandle>).toDart)
          if (h.kind == 'file') WebFile(h as web.FileSystemFileHandle),
      ]);
    }).toJS);
  }

  @override
  Future<FileHandle?> pickOpen() => _js(() async {
    try {
      final opts = {
        'types': [
          {
            'description': '마인드맵·마크다운',
            'accept': {
              'application/vnd.woohey.whmind+zip': ['.whmind'],
              'text/markdown': ['.md', '.markdown'],
            },
          },
        ],
        'multiple': false,
      }.jsify()!;
      final l = (await _showOpenFilePicker(opts).toDart).toDart;
      return l.isEmpty ? null : WebFile(l.first);
    } catch (e) {
      if (domName(e) == 'AbortError') return null;
      rethrow;
    }
  });

  /// 저장 위치는 폴더 선택 + 앱의 파일 이름 입력으로 정한다(파일을 바꾸지 않는 선택).
  /// showSaveFilePicker는 쓰지 않는다: Chromium은 저장 창에서 고른 기존 파일을 핸들을 돌려주기 전에 0바이트로 만든다
  @override
  Future<DirHandle?> pickDir() => _js(() async {
    try {
      return WebDir(await _showDirectoryPicker({'mode': 'readwrite'}.jsify()!).toDart);
    } catch (e) {
      if (domName(e) == 'AbortError') return null;
      rethrow;
    }
  });

  @override
  Future<FileHandle?> existing(DirHandle dir, String name) => _js(() async {
    try {
      return WebFile(await (dir as WebDir).js.getFileHandle(name).toDart);
    } catch (e) {
      if (domName(e) == 'NotFoundError') return null;
      rethrow;
    }
  });

  @override
  Future<FileHandle> create(DirHandle dir, String name) =>
      _js(() async => WebFile(await (dir as WebDir).js.getFileHandle(name, web.FileSystemGetFileOptions(create: true)).toDart));

  @override
  Future<Uint8List> readBytes(FileHandle h) => _js(() async {
    final f = await (h as WebFile).js.getFile().toDart;
    return (await f.arrayBuffer().toDart).toDart.asUint8List();
  });

  @override
  Future<void> writeBytes(FileHandle h, Uint8List bytes) => _js(() async {
    final w = await (h as WebFile).js.createWritable().toDart;
    try {
      await w.write(bytes.toJS).toDart;
      await w.close().toDart;
    } catch (_) {
      try {
        await w.abort().toDart;
      } catch (_) {}
      rethrow;
    }
  });

  /// 권한 확인. request면 요청(사용자 동작 안에서만 — 버튼·행 클릭)
  @override
  Future<Perm> permission(FileHandle h, {required bool write, required bool request}) => _js(() async {
    final p = _PermHandle((h as WebFile).js);
    final desc = {'mode': write ? 'readwrite' : 'read'}.jsify()!;
    final q = _isFn(p, 'queryPermission') ? _perm((await p.queryPermission(desc).toDart).toDart) : Perm.granted;
    if (q == Perm.granted || !request || !_isFn(p, 'requestPermission')) return q;
    return _perm((await p.requestPermission(desc).toDart).toDart);
  });

  // ---------- 그림 폴더 ----------
  @override
  bool get imagesSupported => true;

  @override
  Future<Perm> dirPermission(DirHandle d, {required bool write, required bool request}) => _js(() async {
    final p = _PermHandle((d as WebDir).js);
    final desc = {'mode': write ? 'readwrite' : 'read'}.jsify()!;
    final q = _isFn(p, 'queryPermission') ? _perm((await p.queryPermission(desc).toDart).toDart) : Perm.granted;
    if (q == Perm.granted || !request || !_isFn(p, 'requestPermission')) return q;
    return _perm((await p.requestPermission(desc).toDart).toDart);
  });

  @override
  Future<DirHandle?> subdir(DirHandle d, String name, {bool create = false}) => _js(() async {
    try {
      return WebDir(await (d as WebDir).js.getDirectoryHandle(name, web.FileSystemGetDirectoryOptions(create: create)).toDart);
    } catch (e) {
      if (domName(e) == 'NotFoundError' && !create) return null;
      rethrow; // 같은 이름의 파일이면 TypeMismatchError
    }
  });

  @override
  Future<int?> fileSize(FileHandle h) async {
    try {
      return (await (h as WebFile).js.getFile().toDart).size;
    } catch (_) {
      return null;
    }
  }

  @override
  Object? dirToRecord(DirHandle d) => (d as WebDir).js; // IndexedDB에 핸들 그대로(구조화 복제)

  @override
  DirHandle? dirFromRecord(Object? r) {
    if (r == null) return null;
    final j = r as JSAny; // 저장소가 돌려준 JS 값
    return j.isA<web.FileSystemDirectoryHandle>() ? WebDir(j as web.FileSystemDirectoryHandle) : null;
  }

  @override
  Future<bool?> sameEntry(FileHandle? a, FileHandle? b) async {
    if (a == null || b == null) return false;
    try {
      return (await (a as WebFile).js.isSameEntry((b as WebFile).js).toDart).toDart;
    } catch (_) {
      return null;
    }
  }
}
