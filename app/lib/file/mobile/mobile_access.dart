// 모바일(iOS·Android) 파일 접근: 플랫폼 채널 `woohey_mindmap/file`로 원본 문서를 그 자리에서 읽고 쓴다.
// - iOS(ios/Runner/AppDelegate.swift): UIDocumentPicker open-in-place + security scope + NSFileCoordinator, 재실행 뒤에는
//   북마크(base64)를 해석해 접근을 다시 연다. id = 표준화한 파일 경로
// - Android(android/.../FileChannel.kt): SAF 문서 URI + 영구 URI 권한(읽기·쓰기), 저장 위치는 문서 트리(폴더) + createDocument.
//   id = content URI
// 채널 오류 코드는 DOMException 이름(NotFoundError·NotAllowedError·TypeMismatchError …) → AccessError
import 'dart:io' show Directory;

import 'package:flutter/services.dart';

import '../access.dart';
import '../io/io_access.dart' show guardedWrite;

const fileChannel = MethodChannel('woohey_mindmap/file');

class MobileFile implements FileHandle {
  /// Android: 권한을 다시 받은 URI가 다르면(트리 안 문서 → 단일 문서 URI) 권한 확인 때 그 URI로 바뀐다
  String id;
  @override
  final String name;

  /// iOS 북마크. 오래되면(stale) 권한 확인 때 새 값으로 바뀐다 — 다음 기록(열기·다른 이름 저장) 때 저장된다
  String? bookmark;
  MobileFile(this.id, this.name, {this.bookmark});
  Map<String, Object?> toJson() => {'id': id, 'name': name, if (bookmark != null) 'bookmark': bookmark};
  static MobileFile fromJson(Map j) => MobileFile(j['id'] as String, j['name'] as String, bookmark: j['bookmark'] as String?);
  Map<String, Object?> get _arg => {'id': id, 'bookmark': bookmark};
}

/// 폴더(이번 실행에서 고른 것만 — 저장소에 남기지 않는다)
class MobileDir implements DirHandle {
  final String id;
  @override
  final String name;
  MobileDir(this.id, this.name);
}

class MobileAccess extends FileAccess {
  final MethodChannel ch;

  /// 앱 지원 폴더(제자리 쓰기 사본 — io_access.dart writeGuardDir, 데스크톱과 같은 수명). null이면 사본 없이 메모리로만 되돌린다(테스트)
  final Future<Directory> Function()? guardRoot;
  MobileAccess({this.ch = fileChannel, this.guardRoot});

  @override
  bool supported() => true;

  @override
  Wording get wording => appWording;

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await ch.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw AccessError(e.code, e.message);
    } on MissingPluginException catch (e) {
      throw AccessError('NotSupportedError', e.message);
    }
  }

  /// 이 플랫폼에서 모르는 핸들(예전·다른 플랫폼 기록 — io_store.dart): 없는 파일로 다룬다
  static MobileFile _m(FileHandle h) => h is MobileFile ? h : throw const AccessError('NotFoundError', '이 기기에서 모르는 파일 기록');

  static MobileFile? _file(Map? r) => r == null ? null : MobileFile(r['id'] as String, r['name'] as String, bookmark: r['bookmark'] as String?);

  @override
  Future<FileHandle?> pickOpen() async => _file(await _call<Map>('pickOpen'));

  /// iOS 파일 앱·공유(SceneDelegate openURLContexts), Android VIEW 인텐트(MainActivity). 띄운 파일은 takeIncoming으로
  @override
  void listenIncoming(void Function(List<FileHandle> files) onFiles, {void Function(String message)? onError}) {
    // 네이티브가 열지 못한 파일은 {error, name}으로 온다 — 조용히 버리지 않고 알린다
    void take(Object? l) {
      final out = <FileHandle>[];
      for (final r in (l is List ? l : const [])) {
        if (r is! Map) continue;
        if (r['error'] != null) {
          onError?.call('「${r['name'] ?? '파일'}」을(를) 열지 못했습니다(${r['error']}). 파일 열기로 다시 고르세요.');
        } else {
          out.add(_file(r)!);
        }
      }
      if (out.isNotEmpty) onFiles(out);
    }

    ch.setMethodCallHandler((c) async {
      if (c.method == 'incoming') take(c.arguments);
    });
    _call<List<Object?>>('takeIncoming').then(take, onError: (Object _) => onError?.call('다른 앱에서 연 파일을 받지 못했습니다. 파일 열기로 다시 고르세요.'));
  }

  @override
  Future<DirHandle?> pickDir() async {
    final r = await _call<Map>('pickDir');
    return r == null ? null : MobileDir(r['id'] as String, r['name'] as String);
  }

  @override
  Future<FileHandle?> existing(DirHandle dir, String name) async => _file(await _call<Map>('existing', {'dir': (dir as MobileDir).id, 'name': name}));

  @override
  Future<FileHandle> create(DirHandle dir, String name) async => _file(await _call<Map>('create', {'dir': (dir as MobileDir).id, 'name': name}))!;

  @override
  Future<Uint8List> readBytes(FileHandle h) async => (await _call<Uint8List>('read', _m(h)._arg))!;

  /// 네이티브 쓰기는 제자리일 수 있다(iOS 원자적 교체가 안 되는 곳의 FileHandle 쓰기, Android "wt" = 먼저 자르고 쓰기).
  /// 그래서 원래 바이트를 먼저 읽어 쥐고, 쓴 뒤 다시 읽어 확인한다(뒤를 자르지 않는 제공자 — 남은 꼬리를 성공으로 넘기지 않게).
  /// 실패·불일치면 원래 바이트를 다시 써서 확인하고, 되돌리지 못하면 damagedError([writeRestoring]). 원래 바이트를 못 읽으면 쓰지 않는다.
  /// 쓰기 전에 원래 바이트를 앱 지원 폴더 사본으로도 남긴다(쓰는 도중 앱이 꺼지거나 손상되면 다음 실행의 첫 화면 목록에)
  @override
  Future<void> writeBytes(FileHandle h, Uint8List bytes) async {
    final f = _m(h);
    final before = await readBytes(f);
    await guardedWrite(guardRoot, f.id, f.name, before, () => writeRestoring(before, bytes, (b) => _call<void>('write', {...f._arg, 'bytes': b}), () => readBytes(f)));
  }

  /// 없는 파일은 granted(읽기에서 NotFoundError — io와 같은 순서). 권한이 없으면 prompt, request면 피커에서 같은 파일을 다시 고르게 한다
  @override
  Future<Perm> permission(FileHandle h, {required bool write, required bool request}) async {
    if (h is! MobileFile) return Perm.granted; // 모르는 기록 = 없는 파일(읽기에서 NotFoundError)
    final f = h;
    final r = (await _call<Map>('permission', {...f._arg, 'write': write, 'request': request}))!;
    final fresh = r['bookmark'];
    if (fresh is String) f.bookmark = fresh;
    final granted = r['id']; // Android: 다시 고른 문서의 URI에 권한이 생겼다 — 이후 작업은 그 URI로
    if (granted is String) f.id = granted;
    return Perm.values.byName(r['perm'] as String);
  }

  @override
  Future<bool?> sameEntry(FileHandle? a, FileHandle? b) async {
    if (a is! MobileFile || b is! MobileFile) return false; // null·모르는 기록은 다른 파일
    final x = a, y = b;
    if (x.id == y.id) return true;
    try {
      return await _call<bool>('sameEntry', {'a': x.id, 'b': y.id});
    } catch (_) {
      return null; // 확인 못 함 = 모름(호출부는 쓰기를 멈춘다)
    }
  }
}
