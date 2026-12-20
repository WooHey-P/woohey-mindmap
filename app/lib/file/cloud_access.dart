// 클라우드 맵 입출력 + 플랫폼 파일과 나눠 보내기. 흐름(flow.dart)은 클라우드 맵도 같은 FileAccess로 다룬다:
// 쓰기 직전에 읽어 기준선과 바이트를 비교하고(충돌), 그 읽기의 rev로 조건부 쓰기(If-Match)를 한다
import 'dart:math';
import 'dart:typed_data';

import '../cloud/cloud_account.dart';
import '../cloud/cloud_api.dart';
import 'access.dart';

class CloudFile implements FileHandle {
  /// null = 아직 서버에 없는 새 맵(create가 돌려주고 첫 writeBytes가 만든다)
  String? id;
  @override
  final String name;

  /// 만든 계정(userId). 다른 계정으로 로그인했으면 열지 않는다
  final String owner;

  /// 새 맵을 만들 때 보낼 id. 같은 핸들의 재시도는 같은 id라 응답을 잃어도 중복·한도 오류 없이 이어진다
  final String newId = _uuid();
  CloudFile(this.id, this.name, this.owner);

  Map<String, Object?> toJson() => {'cloud': id, 'name': name, 'owner': owner};

  /// 저장소 기록 → 핸들. 모양이 다르면 null
  static CloudFile? fromJson(Map<String, Object?> m) {
    final id = m['cloud'], name = m['name'], owner = m['owner'];
    if (id is! String || name is! String || owner is! String) return null;
    return CloudFile(id, name, owner);
  }
}

String _uuid() {
  final r = Random.secure();
  final b = [for (var i = 0; i < 16; i++) r.nextInt(256)];
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class CloudDir implements DirHandle {
  const CloudDir();
  @override
  String get name => '클라우드';
}

class CloudAccess {
  final CloudAccount account;
  CloudAccess(this.account);

  /// 맵 id → 마지막으로 읽거나 쓴 바이트와 rev. 서버 rev가 같으면 다시 받지 않는다
  final _cache = <String, ({int rev, Uint8List bytes})>{};

  bool _mine(CloudFile f) => account.signedIn && f.owner == account.userId;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on AccessError catch (e) {
      if (e.name == 'NotAllowedError') await account.unauthorized();
      rethrow;
    }
  }

  static const _notMine = AccessError('NotAllowedError', '다른 계정이거나 로그인하지 않음');

  // 다른 계정 맵은 서버에 묻지 않고 거부(로그인은 그대로 — 401만 로그아웃)
  Future<Uint8List> readBytes(CloudFile f) async {
    if (f.id == null) return Uint8List(0);
    if (!_mine(f)) throw _notMine;
    return _read(f.id!);
  }

  Future<Uint8List> _read(String id) => _call(() async {
    final cached = _cache[id];
    if (cached != null && await account.api.head(id) == cached.rev) return cached.bytes;
    final r = await account.api.read(id);
    _cache[id] = (rev: r.rev, bytes: r.bytes);
    return r.bytes;
  });

  Future<void> writeBytes(CloudFile f, Uint8List bytes) async {
    if (!_mine(f)) throw _notMine;
    return _write(f, bytes);
  }

  Future<void> _write(CloudFile f, Uint8List bytes) => _call(() async {
    if (bytes.length > account.maxBytes) throw const AccessError(tooLargeError);
    final id = f.id;
    if (id == null) {
      final r = await account.api.create(f.name, bytes, id: f.newId);
      f.id = r.id;
      account.refresh();
      // 앞선 시도가 이미 만들었다: 그 뒤 아무도 안 바꿨으면(rev 1) 지금 바이트로 이어 쓴다. 바뀌었으면 충돌로(다시 읽고 비교)
      if (r.existed) {
        if (r.rev != 1) throw const AccessError('InvalidModificationError', '만든 뒤 다른 기기가 바꿈');
        _cache[r.id] = (rev: await account.api.write(r.id, bytes, 1), bytes: bytes);
        return;
      }
      _cache[r.id] = (rev: r.rev, bytes: bytes);
      return;
    }
    // 흐름은 쓰기 직전에 읽는다 — 캐시 rev = 비교를 통과한 버전. 없으면 확인 안 된 쓰기라 거부(다시 시도가 다시 읽는다)
    final cached = _cache[id];
    if (cached == null) throw const AccessError('InvalidModificationError', '읽지 않은 맵');
    final rev = await account.api.write(id, bytes, cached.rev);
    _cache[id] = (rev: rev, bytes: bytes);
  });

  Future<FileHandle?> existing(String name) => _call(() async {
    final owner = account.userId;
    if (owner == null) throw const AccessError('NotAllowedError');
    for (final m in await account.api.list()) {
      if (m.name == name) return CloudFile(m.id, m.name, owner);
    }
    return null;
  });

  FileHandle create(String name) {
    final owner = account.userId;
    if (owner == null) throw const AccessError('NotAllowedError');
    return CloudFile(null, name, owner);
  }

  Perm permission(CloudFile f) => _mine(f) ? Perm.granted : Perm.denied;
}

/// 클라우드 핸들·폴더는 [CloudAccess]로, 그 밖은 플랫폼 구현으로
class RoutedAccess extends FileAccess {
  final FileAccess local;
  final CloudAccess cloud;
  RoutedAccess(this.local, this.cloud);

  @override
  bool supported() => local.supported();
  @override
  Future<FileHandle?> pickOpen() => local.pickOpen();
  @override
  void listenIncoming(void Function(List<FileHandle> files) onFiles, {void Function(String message)? onError}) => local.listenIncoming(onFiles, onError: onError);
  @override
  Future<DirHandle?> pickDir() => local.pickDir();

  @override
  Future<FileHandle?> existing(DirHandle dir, String name) async => dir is CloudDir ? cloud.existing(name) : local.existing(dir, name);
  @override
  Future<FileHandle> create(DirHandle dir, String name) async => dir is CloudDir ? cloud.create(name) : local.create(dir, name);
  @override
  Future<Uint8List> readBytes(FileHandle h) => h is CloudFile ? cloud.readBytes(h) : local.readBytes(h);
  @override
  Future<void> writeBytes(FileHandle h, Uint8List bytes) => h is CloudFile ? cloud.writeBytes(h, bytes) : local.writeBytes(h, bytes);
  @override
  Future<Perm> permission(FileHandle h, {required bool write, required bool request}) async =>
      h is CloudFile ? cloud.permission(h) : local.permission(h, write: write, request: request);

  @override
  Future<bool?> sameEntry(FileHandle? a, FileHandle? b) async {
    if (a is CloudFile && b is CloudFile) return identical(a, b) || (a.id != null && a.id == b.id);
    if (a is CloudFile || b is CloudFile) return false;
    return local.sameEntry(a, b);
  }

  // 그림 폴더는 .md 문서에만 쓴다 — 클라우드 맵은 .whmind(그림이 파일 안)
  @override
  bool get imagesSupported => local.imagesSupported;
  @override
  DirHandle? knownParent(FileHandle doc) => doc is CloudFile ? null : local.knownParent(doc);
  @override
  Future<Perm> dirPermission(DirHandle d, {required bool write, required bool request}) => local.dirPermission(d, write: write, request: request);
  @override
  Future<DirHandle?> subdir(DirHandle d, String name, {bool create = false}) => local.subdir(d, name, create: create);
  @override
  Future<int?> fileSize(FileHandle h) async => h is CloudFile ? null : local.fileSize(h);
  @override
  DirHandle imageRoot(DirHandle d) => local.imageRoot(d);
  @override
  Object? dirToRecord(DirHandle d) => local.dirToRecord(d);
  @override
  DirHandle? dirFromRecord(Object? r) => local.dirFromRecord(r);
  @override
  Wording get wording => local.wording;
  @override
  String get permissionBody => local.permissionBody;
}
