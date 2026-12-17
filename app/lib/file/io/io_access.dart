// 데스크톱 파일 접근(macOS·Windows·Linux): dart:io + file_selector(열기·폴더 선택). 핸들 = 경로.
// macOS 샌드박스: entitlements의 files.user-selected.read-write로 「고른 파일·폴더」만 이 실행 동안 쓸 수 있다.
//   재실행 뒤에도 쓰도록 고른·만든 파일마다 security-scoped bookmark를 만들어 핸들(저장소 기록)에 넣고, 다음 실행에서
//   파일 작업 전에 해석해 접근을 연다(Swift 채널 [bookmarkChannel], macos/Runner/MainFlutterWindow.swift).
//   Windows·Linux는 채널 없이 경로만(이전과 같다)
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;

import '../access.dart';
import '../store.dart' show sha256Hex;

String _base(String path) {
  final parts = path.split(RegExp(r'[/\\]'))..removeWhere((p) => p.isEmpty);
  return parts.isEmpty ? path : parts.last;
}

String _parent(String path) {
  final i = path.lastIndexOf(RegExp(r'[/\\]'));
  return i <= 0 ? path : path.substring(0, i);
}

class IoFile implements FileHandle {
  final String path;

  /// macOS security-scoped bookmark(base64). 오래된(stale) 북마크는 해석할 때 새 값으로 바뀐다 — 다음 기록 때 저장된다
  String? bookmark;
  IoFile(this.path, {this.bookmark});
  @override
  String get name => _base(path);
  Map<String, Object?> toJson() => {'path': path, if (bookmark != null) 'bookmark': bookmark};
  static IoFile fromJson(Map j) => IoFile(j['path'] as String, bookmark: j['bookmark'] as String?);
}

class IoDir implements DirHandle {
  final String path;
  final String? label;

  /// macOS 폴더 북마크(그림 폴더 기록 — 재실행 뒤 폴더째 접근). 하위 폴더는 부모 범위를 쓰므로 null
  String? bookmark;

  /// 그림 폴더 안(assets/ 등): 링크(심볼릭)인 폴더·파일은 거부한다(C2)
  final bool strict;
  IoDir(this.path, {this.label, this.bookmark, this.strict = false});
  @override
  String get name => label ?? _base(path);
}

/// 플랫폼 오류 → DOMException 이름처럼(문구에 이름이 들어간다)
AccessError ioError(Object e) {
  if (e is AccessError) return e;
  if (e is PathNotFoundException) return AccessError('NotFoundError', e.message);
  if (e is PathAccessException) return AccessError('NotAllowedError', e.message);
  if (e is FileSystemException) {
    final code = e.osError?.errorCode;
    // POSIX ENOENT 2 · EPERM 1 · EACCES 13 / Windows ERROR_FILE_NOT_FOUND 2 · ERROR_PATH_NOT_FOUND 3 · ERROR_ACCESS_DENIED 5
    if (code == 2 || (Platform.isWindows && code == 3)) return AccessError('NotFoundError', e.message);
    if (Platform.isWindows ? code == 5 : (code == 1 || code == 13)) return AccessError('NotAllowedError', e.message);
    return AccessError('NotReadableError', e.message);
  }
  if (e is PlatformException) return AccessError(e.code, e.message);
  return AccessError('UnknownError', '$e');
}

const mdTypes = fs.XTypeGroup(
  label: '마인드맵·마크다운',
  extensions: ['whmind', 'md', 'markdown'],
  mimeTypes: ['application/vnd.woohey.whmind+zip', 'text/markdown', 'text/x-markdown', 'text/plain'],
  uniformTypeIdentifiers: ['dev.woohey.whmind', 'net.daringfireball.markdown', 'public.plain-text'],
);

final _rand = Random.secure();

/// macOS 북마크 채널: bookmark({path}) → base64 · resolve({bookmark, path}) → {bookmark?(새 값), moved?}
const bookmarkChannel = MethodChannel('woohey_mindmap/bookmarks');

/// 제자리 쓰기 전 원래 바이트 사본 폴더(앱 지원 폴더 아래): `sha256(경로)-난수.bak`(바이트) + `.json`({path, name, at}).
/// 확인된 쓰기·되돌리기 뒤 지운다. 남은 것(쓰기 도중 강제 종료·되돌리기 실패)은 다음 실행에서 IoStore가 기록한다
/// (데스크톱 IoAccess·모바일 MobileAccess 공통)
const writeGuardDir = 'write-guard';

/// 원래 바이트(before)를 사본으로 남기고 write(제자리 쓰기 + 확인·되돌리기)를 한다. 끝나면 사본을 지우되, 원본이 손상됐을 수
/// 있으면(damagedError) 남긴다. root가 null이거나 사본을 만들지 못하면 사본 없이(메모리로만 되돌린다 — 저장은 되게)
Future<void> guardedWrite(Future<Directory> Function()? root, String path, String name, Uint8List before, Future<void> Function() write) async {
  final guard = root == null ? null : await _guard(root, path, name, before);
  try {
    await write();
  } catch (e) {
    if (!isDamaged(e)) await _dropGuard(guard); // 원본이 그대로면 사본은 필요 없다
    rethrow;
  }
  await _dropGuard(guard);
}

/// 원래 바이트 사본(.bak)을 먼저, 기록(.json)을 나중에 쓴다(.json이 있으면 .bak도 있다). 만들지 못하면 null
Future<File?> _guard(Future<Directory> Function() root, String path, String name, Uint8List before) async {
  File? bak;
  try {
    final d = Directory('${(await root()).path}${Platform.pathSeparator}$writeGuardDir');
    await d.create(recursive: true);
    final stem = '${d.path}${Platform.pathSeparator}${sha256Hex(Uint8List.fromList(utf8.encode(path)))}-${_rand.nextInt(1 << 32).toRadixString(36)}';
    bak = File('$stem.bak');
    await bak.writeAsBytes(before, flush: true);
    await File('$stem.json').writeAsString(jsonEncode({'path': path, 'name': name, 'at': DateTime.now().millisecondsSinceEpoch}), flush: true);
    return bak;
  } catch (_) {
    await _dropGuard(bak);
    return null;
  }
}

Future<void> _dropGuard(File? bak) async {
  if (bak == null) return;
  for (final f in [File(bak.path.replaceFirst(RegExp(r'\.bak$'), '.json')), bak]) {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

class IoAccess extends FileAccess {
  /// macOS에서만(io_platform.dart). null이면 경로만 쓴다
  final MethodChannel? bookmarks;

  /// 앱 지원 폴더(제자리 쓰기 사본 [writeGuardDir]). null이면 사본 없이 메모리로만 되돌린다(테스트)
  final Future<Directory> Function()? guardRoot;
  IoAccess({this.bookmarks, this.guardRoot});

  final _opened = <String>{}; // 이번 실행에서 북마크로 접근을 연 경로

  @override
  bool supported() => true;

  @override
  Wording get wording => appWording;

  /// 고른·만든 파일의 북마크. 실패해도 이번 실행에서는 쓸 수 있으니 null(재실행 뒤에는 권한 요청에서 다시 고른다)
  Future<IoFile> _withBookmark(String path) async {
    final ch = bookmarks;
    if (ch == null) return IoFile(path);
    try {
      return IoFile(path, bookmark: await ch.invokeMethod<String>('bookmark', {'path': path}));
    } catch (_) {
      return IoFile(path);
    }
  }

  /// 파일 작업 전: 저장된 북마크를 해석해 샌드박스 접근을 연다(실행마다 한 번). 옮겨진 파일은 열지 않는다 — 경로가 정체성
  /// (Windows·Linux와 같이 옮기면 없는 파일). 해석 실패는 무시하고 이어지는 파일 작업이 NotFound·NotAllowed로 알린다
  Future<void> _ready(IoFile f) async {
    final ch = bookmarks, bm = f.bookmark;
    if (ch == null || bm == null || _opened.contains(f.path)) return;
    try {
      final r = await ch.invokeMapMethod<String, Object?>('resolve', {'bookmark': bm, 'path': f.path});
      if (r == null || r['moved'] == true) return;
      _opened.add(f.path);
      final fresh = r['bookmark'];
      if (fresh is String) f.bookmark = fresh;
    } catch (_) {}
  }

  /// 이 플랫폼에서 모르는 핸들(예전·다른 플랫폼 기록 — io_store.dart): 없는 파일로 다룬다
  static IoFile _io(FileHandle h) => h is IoFile ? h : throw const AccessError('NotFoundError', '이 기기에서 모르는 파일 기록');

  /// macOS: Finder 「열기」·파일을 앱 아이콘에 끌어 놓기(macos/Runner/AppDelegate.swift `application(_:open:)`). 띄운 파일은 takeIncoming으로
  @override
  void listenIncoming(void Function(List<FileHandle> files) onFiles, {void Function(String message)? onError}) {
    final ch = bookmarks;
    if (ch == null) return;
    Future<void> take(Object? paths) async {
      if (paths is! List || paths.isEmpty) return;
      onFiles([for (final p in paths) await _withBookmark('$p')]);
    }

    ch.setMethodCallHandler((c) async {
      if (c.method == 'incoming') await take(c.arguments);
    });
    ch.invokeMethod<List<Object?>>('takeIncoming').then(take, onError: (Object _) => onError?.call('Finder에서 연 파일을 받지 못했습니다. 파일 열기로 다시 여세요.'));
  }

  @override
  Future<FileHandle?> pickOpen() async {
    String? p;
    try {
      p = (await fs.openFile(acceptedTypeGroups: const [mdTypes]))?.path;
    } catch (e) {
      throw ioError(e);
    }
    return p == null ? null : _withBookmark(p);
  }

  @override
  Future<DirHandle?> pickDir() async {
    final String? p;
    try {
      p = await fs.getDirectoryPath();
    } catch (e) {
      throw ioError(e);
    }
    if (p == null) return null;
    final ch = bookmarks;
    String? bm;
    if (ch != null) {
      try {
        bm = await ch.invokeMethod<String>('bookmark', {'path': p}); // 경로 범용(폴더도) — 그림 폴더 기록용
      } catch (_) {}
    }
    final d = IoDir(p, bookmark: bm);
    _openedDirs.add(p); // 방금 고른 폴더는 이번 실행에서 접근 가능
    return d;
  }

  // ---------- 그림 폴더 ----------
  final _openedDirs = <String>{};

  @override
  bool get imagesSupported => true;

  @override
  DirHandle? knownParent(FileHandle doc) => bookmarks == null && doc is IoFile ? IoDir(_parent(doc.path)) : null; // 샌드박스 없음(Windows·Linux)

  /// macOS: 기록의 폴더 북마크를 해석해 접근을 연다(실행마다 한 번). 옮겨졌으면 false
  Future<bool> _readyDir(IoDir d) async {
    final ch = bookmarks;
    if (ch == null || _openedDirs.contains(d.path)) return true;
    final bm = d.bookmark;
    if (bm == null) return false;
    try {
      final r = await ch.invokeMapMethod<String, Object?>('resolve', {'bookmark': bm, 'path': d.path});
      if (r == null || r['moved'] == true) return false;
      _openedDirs.add(d.path);
      final fresh = r['bookmark'];
      if (fresh is String) d.bookmark = fresh;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Perm> dirPermission(DirHandle d, {required bool write, required bool request}) async {
    final dir = d as IoDir;
    if (!await _readyDir(dir)) return Perm.denied; // 다시 고르게(폴더 피커)
    return await Directory(dir.path).exists() ? Perm.granted : Perm.denied;
  }

  static bool _okName(String name) => name.isNotEmpty && name != '.' && name != '..' && !name.contains(RegExp(r'[/\\:\x00]'));

  @override
  Future<DirHandle?> subdir(DirHandle d, String name, {bool create = false}) async {
    final dir = d as IoDir;
    if (!_okName(name)) throw const AccessError('TypeMismatchError');
    await _readyDir(dir);
    final p = _join(dir, name);
    final t = await FileSystemEntity.type(p, followLinks: false);
    switch (t) {
      case FileSystemEntityType.directory:
        return IoDir(p, strict: true);
      case FileSystemEntityType.notFound:
        if (!create) return null;
        try {
          await Directory(p).create();
        } catch (e) {
          throw ioError(e);
        }
        return IoDir(p, strict: true);
      default:
        throw const AccessError('TypeMismatchError'); // 파일·링크
    }
  }

  @override
  Future<int?> fileSize(FileHandle h) async {
    try {
      return await File(_io(h).path).length();
    } catch (_) {
      return null;
    }
  }

  @override
  DirHandle imageRoot(DirHandle d) {
    final x = d as IoDir;
    return IoDir(x.path, label: x.label, bookmark: x.bookmark, strict: true);
  }

  @override
  Object? dirToRecord(DirHandle d) => {'path': (d as IoDir).path, if (d.bookmark != null) 'bookmark': d.bookmark};

  @override
  DirHandle? dirFromRecord(Object? r) => r is Map && r['path'] is String ? IoDir(r['path'] as String, bookmark: r['bookmark'] as String?) : null;

  String _join(DirHandle dir, String name) => '${(dir as IoDir).path}${Platform.pathSeparator}$name';

  @override
  Future<FileHandle?> existing(DirHandle dir, String name) async {
    final p = _join(dir, name);
    final strict = (dir as IoDir).strict;
    if (strict && !_okName(name)) throw const AccessError('TypeMismatchError');
    if (strict && await FileSystemEntity.isLink(p)) throw const AccessError('TypeMismatchError'); // 그림 폴더 안 링크 거부(C2)
    if (strict) return await File(p).exists() ? IoFile(p) : null; // 접근은 폴더 범위가 연다 — 파일 북마크 불필요
    final t = await FileSystemEntity.type(p);
    return switch (t) {
      FileSystemEntityType.notFound => null,
      FileSystemEntityType.file => await _withBookmark(p),
      _ => throw const AccessError('TypeMismatchError'),
    };
  }

  @override
  Future<FileHandle> create(DirHandle dir, String name) async {
    final p = _join(dir, name);
    final strict = (dir as IoDir).strict;
    if (strict && (!_okName(name) || await FileSystemEntity.isLink(p))) throw const AccessError('TypeMismatchError');
    try {
      await File(p).create(); // 이미 있으면 그대로(내용 불변)
    } catch (e) {
      throw ioError(e);
    }
    return strict ? IoFile(p) : _withBookmark(p);
  }

  @override
  Future<Uint8List> readBytes(FileHandle h) async {
    final f = _io(h);
    await _ready(f);
    try {
      return await File(f.path).readAsBytes();
    } catch (e) {
      throw ioError(e);
    }
  }

  /// 같은 폴더의 임시 파일에 쓰고 rename으로 바꾼다(실패하면 원본 불변. rename은 기존 파일을 바꿔 넣는다 — Windows에서
  /// 대상이 다른 프로그램에 잡혀 있으면 rename이 실패하고 임시 파일만 지운다). 임시 파일을 못 만드는 곳(macOS 샌드박스에서
  /// 파일 하나만 허락받은 경우 등)에서는 원래 바이트를 메모리와 앱 지원 폴더 사본([writeGuardDir])에 쥐고 제자리에 쓴다 —
  /// 쓴 뒤 다시 읽어 확인하고, 실패하면 되돌려 확인한다(되돌리지 못했으면 damagedError, 사본은 남긴다). 쓰는 도중 앱·전원이
  /// 꺼지면 원본은 잘리지만 사본이 남는다(다음 실행에서 IoStore.writeGuards에 기록)
  @override
  Future<void> writeBytes(FileHandle h, Uint8List bytes) async {
    final f = _io(h);
    await _ready(f);
    var target = f.path;
    try {
      target = await File(f.path).resolveSymbolicLinks(); // 링크를 파일로 바꿔 치우지 않게
    } catch (_) {}
    // 짧은 이름: 원본 이름이 길어도(이름 길이 한도) 임시 파일을 만들 수 있게
    final tmp = File('${_parent(target)}${Platform.pathSeparator}.woohey-${_rand.nextInt(1 << 32).toRadixString(36)}.tmp');
    RandomAccessFile? raf;
    try {
      raf = await tmp.open(mode: FileMode.writeOnly);
    } catch (_) {
      raf = null;
    }
    if (raf != null) {
      try {
        await raf.writeFrom(bytes);
        await raf.flush();
        await raf.close();
        raf = null;
        await tmp.rename(target);
        return;
      } catch (e) {
        try {
          await raf?.close();
        } catch (_) {}
        try {
          await tmp.delete();
        } catch (_) {}
        throw ioError(e);
      }
    }
    final file = File(target);
    Uint8List before;
    try {
      before = await file.readAsBytes();
    } catch (e) {
      throw ioError(e); // 되돌릴 바이트를 못 쥐면 쓰지 않는다
    }
    await guardedWrite(
      guardRoot,
      target,
      _base(target),
      before,
      () => writeRestoring(
        before,
        bytes,
        (b) async {
          try {
            await file.writeAsBytes(b, flush: true);
          } catch (e) {
            throw ioError(e);
          }
        },
        () async {
          try {
            return await file.readAsBytes();
          } catch (e) {
            throw ioError(e);
          }
        },
      ),
    );
  }

  /// 열어 보고 판단한다(macOS는 먼저 북마크로 접근을 연다). 없는 파일은 granted(읽기에서 NotFoundError).
  /// 거부면 prompt, request면 그 파일이 있는 폴더에서 열기 창을 띄워 같은 파일을 다시 고르게 한다(macOS 샌드박스 권한을
  /// 다시 받고 북마크도 새로 만든다)
  @override
  Future<Perm> permission(FileHandle h, {required bool write, required bool request}) async {
    if (h is! IoFile) return Perm.granted; // 모르는 기록 = 없는 파일(읽기에서 NotFoundError)
    final f = h;
    await _ready(f);
    final file = File(f.path);
    if (!await file.exists()) return Perm.granted;
    try {
      final raf = await file.open(mode: write ? FileMode.append : FileMode.read); // append는 내용을 바꾸지 않는다
      await raf.close();
      return Perm.granted;
    } catch (e) {
      if (ioError(e).name != 'NotAllowedError') return Perm.granted; // 다른 오류는 읽기·쓰기에서 알린다
    }
    if (!request) return Perm.prompt;
    try {
      final x = await fs.openFile(acceptedTypeGroups: const [mdTypes], initialDirectory: _parent(f.path), confirmButtonText: '권한 허용');
      if (x == null) return Perm.denied;
      if (await sameEntry(IoFile(x.path), f) != true) return Perm.denied;
      final fresh = (await _withBookmark(x.path)).bookmark;
      if (fresh != null) f.bookmark = fresh;
      return Perm.granted;
    } catch (e) {
      throw ioError(e);
    }
  }

  @override
  Future<bool?> sameEntry(FileHandle? a, FileHandle? b) async {
    if (a is! IoFile || b is! IoFile) return false; // null·모르는 기록은 다른 파일
    bool eq(String x, String y) => Platform.isWindows ? x.toLowerCase() == y.toLowerCase() : x == y;
    final pa = File(a.path).absolute.path, pb = File(b.path).absolute.path;
    if (eq(pa, pb)) return true;
    try {
      // 링크는 실체로(identical은 링크를 따라가지 않는다 — 원본을 가리키는 링크를 다른 파일로 보면 사본 위치로 원본을 덮어쓴다)
      final ra = await File(pa).resolveSymbolicLinks(), rb = await File(pb).resolveSymbolicLinks();
      return eq(ra, rb) || await FileSystemEntity.identical(ra, rb); // 대소문자 무시 볼륨·하드 링크
    } catch (e) {
      return ioError(e).name == 'NotFoundError' ? false : null; // 없는 파일은 다른 파일, 확인 못 함은 모름
    }
  }
}
