// 메모리 파일 API·저장소. 테스트·위젯 테스트 전용 — 실제 파일을 건드리지 않는다.
// 폴더는 하나(docs), 모든 가짜 파일이 그 폴더에 있다. 핸들 비교는 이름으로(isSameEntry).
import 'dart:typed_data';

import 'access.dart';
import 'store.dart';

class FakeFile implements FileHandle {
  @override
  final String name;
  final String dir; // 하위 폴더 접두('' = 문서 폴더, 'assets/')
  FakeFile(this.name, [this.dir = '']);
  String get key => '$dir$name';
}

/// 폴더. prefix ''가 문서 폴더(docs), 'assets/' 같은 하위 폴더는 [FakeAccess.subdir]
class FakeDir implements DirHandle {
  final String prefix;
  FakeDir([this.prefix = '']);
  @override
  String get name => prefix.isEmpty ? 'docs' : prefix.substring(0, prefix.length - 1).split('/').last;
}

String _k(FileHandle h) => h is FakeFile ? h.key : h.name;

class FakeAccess extends FileAccess {
  final files = <String, Uint8List>{};

  /// 피커 응답: 파일 이름 또는 'cancel'
  final queue = <String>[];

  /// 없으면 granted
  final perm = <String, Perm>{};
  Perm requestResult = Perm.granted;
  int requests = 0;

  /// 'write' | 'close' (close 실패 = 쓰기 뒤 닫기에서 실패 — 원본 불변, abort)
  String? fail;

  /// close 전 지연(저장 중 편집 재현)
  Duration delay = Duration.zero;

  /// 권한 확인 지연(요청 시점 캡처 재현)
  Duration permDelay = Duration.zero;

  /// 피커가 이 이름의 오류로 실패(AbortError 외 오류)
  String pickerFail = '';

  /// 다음 폴더 선택을 취소(한 번)
  bool dirCancel = false;
  int dirPicks = 0;
  int writes = 0;
  int reads = 0; // readBytes 횟수(크기 상한이 읽기 전에 막는지 — 그림)
  int aborts = 0;
  bool isSupported = true;
  final dir = FakeDir();

  void set(String name, List<int> bytes) => files[name] = Uint8List.fromList(bytes);
  Uint8List? get(String name) => files[name];
  void remove(String name) => files.remove(name);

  @override
  bool supported() => isSupported;

  String _next() {
    if (pickerFail.isNotEmpty) throw AccessError(pickerFail);
    final n = queue.isEmpty ? null : queue.removeAt(0);
    if (n == null || n == 'cancel') throw const AccessError('AbortError');
    return n;
  }

  /// OS가 연 파일 흉내: [launch]가 받는 쪽에 넘긴다(받기 전이면 모아 둔다 — 앱을 띄운 파일)
  void Function(List<FileHandle> files)? _incoming;
  final _launched = <String>[];
  void launch(List<String> names) {
    final f = _incoming;
    if (f == null) return _launched.addAll(names);
    f([for (final n in names) FakeFile(n)]);
  }

  @override
  void listenIncoming(void Function(List<FileHandle> files) onFiles, {void Function(String message)? onError}) {
    _incoming = onFiles;
    if (_launched.isEmpty) return;
    final l = [..._launched];
    _launched.clear();
    launch(l);
  }

  @override
  Future<FileHandle?> pickOpen() async {
    try {
      return FakeFile(_next());
    } on AccessError catch (e) {
      if (e.name == 'AbortError') return null;
      rethrow;
    }
  }

  @override
  Future<DirHandle?> pickDir() async {
    if (pickerFail.isNotEmpty) throw AccessError(pickerFail);
    dirPicks++;
    if (dirCancel) {
      dirCancel = false;
      return null;
    }
    return dir;
  }

  @override
  Future<FileHandle?> existing(DirHandle dir, String name) async {
    final p = (dir as FakeDir).prefix;
    if (dirs.contains('$p$name/')) throw const AccessError('TypeMismatchError');
    return files.containsKey('$p$name') ? FakeFile(name, p) : null;
  }

  @override
  Future<FileHandle> create(DirHandle dir, String name) async {
    final p = (dir as FakeDir).prefix;
    files.putIfAbsent('$p$name', () => Uint8List(0));
    return FakeFile(name, p);
  }

  @override
  Future<Uint8List> readBytes(FileHandle h) async {
    reads++;
    final b = files[_k(h)];
    if (b == null) throw const AccessError('NotFoundError', 'gone');
    return Uint8List.fromList(b);
  }

  @override
  Future<void> writeBytes(FileHandle h, Uint8List bytes) async {
    try {
      if (fail == 'write') throw const AccessError('QuotaExceededError', 'disk full');
      final buf = Uint8List.fromList(bytes);
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (fail == 'close') throw const AccessError('InvalidStateError', 'close failed');
      files[_k(h)] = buf;
      writes++;
    } catch (_) {
      aborts++;
      rethrow;
    }
  }

  @override
  Future<Perm> permission(FileHandle h, {required bool write, required bool request}) async {
    if (permDelay > Duration.zero) await Future<void>.delayed(permDelay);
    final q = perm[_k(h)] ?? Perm.granted;
    if (q == Perm.granted || !request) return q;
    requests++;
    perm[_k(h)] = requestResult;
    return requestResult;
  }

  @override
  Future<bool?> sameEntry(FileHandle? a, FileHandle? b) async => a != null && b != null && _k(a) == _k(b);

  // ---------- 그림 폴더 ----------
  /// 있는 하위 폴더(접두, 끝 '/'). 문서 폴더는 늘 있다
  final dirs = <String>{};

  /// 폴더 권한(접두 → 값, 없으면 granted). 'dir:'+접두
  final dirPerm = <String, Perm>{};
  int dirRequests = 0;

  @override
  bool get imagesSupported => true;

  @override
  Future<Perm> dirPermission(DirHandle d, {required bool write, required bool request}) async {
    final k = 'dir:${(d as FakeDir).prefix}';
    final q = dirPerm[k] ?? Perm.granted;
    if (q == Perm.granted || !request) return q;
    dirRequests++;
    dirPerm[k] = requestResult;
    return requestResult;
  }

  @override
  Future<DirHandle?> subdir(DirHandle d, String name, {bool create = false}) async {
    final p = '${(d as FakeDir).prefix}$name/';
    if (files.containsKey('${d.prefix}$name')) throw const AccessError('TypeMismatchError');
    if (dirs.contains(p) || files.keys.any((k) => k.startsWith(p))) return FakeDir(p); // 파일이 있으면 폴더도 있다(FAKEFS 새로고침)
    if (!create) return null;
    if (fail == 'mkdir') throw const AccessError('NotAllowedError', 'mkdir failed');
    dirs.add(p);
    return FakeDir(p);
  }

  @override
  Future<int?> fileSize(FileHandle h) async => files[_k(h)]?.length;

  @override
  Object? dirToRecord(DirHandle d) => {'fake': (d as FakeDir).prefix};

  @override
  DirHandle? dirFromRecord(Object? r) => r is Map && r['fake'] is String ? FakeDir(r['fake'] as String) : null;
}

/// 메모리 저장소 + 테스트 훅(__failBackup·__failStore·__backupDelay·__docDelay·__failGetBackup·__failDocs)
class FakeStore extends Store {
  final backups = <String, Backup>{};
  final docs = <String, DocRec>{};
  final recents = <String, Recent>{};
  bool failBackup = false;
  bool failStore = false;
  Duration backupDelay = Duration.zero;
  Duration docDelay = Duration.zero;
  int failGetBackup = 0;
  int failDocs = 0;

  void _open() {
    if (failStore) throw StateError('store disabled (test)');
  }

  Future<void> _write(void Function() f) async {
    _open();
    checkWrite();
    await Future<void>.value();
    f();
  }

  @override
  Future<void> putBackup(Backup b) async {
    if (failBackup) throw StateError('backup disabled (test)');
    if (backupDelay > Duration.zero) await Future<void>.delayed(backupDelay);
    await _write(() => backups[b['docId'] as String] = Map.of(b));
  }

  @override
  Future<Backup?> getBackup(String docId) async {
    if (failGetBackup > 0) {
      failGetBackup--; // 다음 N번 읽기 실패
      throw StateError('backup read failed (test)');
    }
    _open();
    final b = backups[docId];
    return normBackup(b == null ? null : Map.of(b));
  }

  @override
  Future<void> deleteBackup(String docId) => _write(() => backups.remove(docId));

  @override
  Future<List<Backup>> allBackups() async {
    _open();
    return [for (final b in backups.values) normBackup(Map.of(b))!];
  }

  @override
  Future<List<DocRec>> allDocs() async {
    if (failDocs > 0) {
      failDocs--; // 다음 N번 문서 연결 읽기 실패
      throw StateError('docs read failed (test)');
    }
    _open();
    return [...docs.values];
  }

  /// 문서별 그림 폴더 기록(putDoc과 따로 둔다 — 지우지 않는다)
  final docDirs = <String, Object?>{};

  @override
  Future<Object?> docDir(String docId) async {
    _open();
    return docDirs[docId];
  }

  @override
  Future<void> putDocDir(String docId, Object? rec) => _write(() => rec == null ? docDirs.remove(docId) : docDirs[docId] = rec);

  @override
  Future<void> putDoc(DocRec d) async {
    if (docDelay > Duration.zero) await Future<void>.delayed(docDelay);
    await _write(() => docs[d.docId] = d);
  }

  @override
  Future<void> deleteDoc(String docId) => _write(() {
    docs.remove(docId);
    docDirs.remove(docId); // 실제 저장소처럼 한 레코드째(권장 9)
  });

  @override
  Future<List<Recent>> recent() async {
    _open();
    return [...recents.values]..sort((a, b) => b.openedAt.compareTo(a.openedAt));
  }

  @override
  Future<void> putRecent(Recent r) => _write(() => recents[r.docId] = r);

  @override
  Future<void> removeRecent(String docId) => _write(() => recents.remove(docId));

  /// 제자리 쓰기 사본(id → 기록·바이트)
  final guards = <String, ({WriteGuard g, Uint8List bytes})>{};
  void addGuard(String id, String name, String path, int at, List<int> bytes) =>
      guards[id] = (g: WriteGuard(id: id, name: name, path: path, at: at), bytes: Uint8List.fromList(bytes));

  @override
  Future<List<WriteGuard>> writeGuards() async {
    _open();
    return [for (final e in guards.values) e.g];
  }

  @override
  Future<Uint8List> guardBytes(WriteGuard g) async {
    _open();
    final e = guards[g.id];
    if (e == null) throw StateError('no guard (test)');
    return Uint8List.fromList(e.bytes);
  }

  @override
  Future<void> deleteGuard(WriteGuard g) => _write(() => guards.remove(g.id));
}
