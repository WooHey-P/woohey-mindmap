// io 저장소: 앱 지원 폴더(path_provider)의 store/ 아래 JSON 파일. 쓰기는 임시 파일 + rename(원자적 교체).
//   backups/<docId>.json · docs.json · recent.json · write-guards.json. 핸들: 데스크톱 {path, bookmark?(macOS)} · 모바일 {id, name, bookmark?(iOS)}
// 읽다가 깨진 JSON은 조용히 버리지 않고 예외(흐름이 「백업을 확인하지 못했습니다」로 묻는다).
// JSON은 읽히는데 레코드 하나의 모양이 다르면(예전 형식·다른 플랫폼 핸들) 그 레코드만 건너뛰거나 [UnknownFile]로 — 전체 읽기를 막지 않는다
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../access.dart';
import '../cloud_access.dart';
import '../mobile/mobile_access.dart';
import '../store.dart';
import 'io_access.dart';

final _docIdOk = RegExp(r'^[0-9A-Za-z_-]{1,64}$');
final _rand = Random.secure();

/// 이 플랫폼이 모르는 핸들 모양(예전 형식·다른 플랫폼 기록): 접근 구현은 없는 파일로 다룬다(최근 파일이면 「사라진 파일」 →
/// 백업은 첫 화면 「복구할 수 있는 새 맵」으로). 다시 쓸 때 원래 모양 그대로 남긴다
class UnknownFile implements FileHandle {
  final Map<String, Object?> raw;
  UnknownFile(this.raw);
  @override
  String get name => raw['name'] is String ? raw['name'] as String : '';
}

class IoStore extends Store {
  final Future<Directory> Function() root;
  IoStore(this.root);

  /// 이 실행의 시작(만든 시각). 이보다 먼저 만든 제자리 쓰기 사본은 지난 실행이 남긴 것
  final int _born = DateTime.now().millisecondsSinceEpoch;

  Future<Directory>? _dir;
  Future<void> _chain = Future.value();

  Future<Directory> _open() {
    final cached = _dir;
    if (cached != null) return cached;
    final mine = () async {
      final d = Directory('${(await root()).path}${Platform.pathSeparator}store');
      await Directory('${d.path}${Platform.pathSeparator}backups').create(recursive: true);
      await _logGuards(d);
      return d;
    }();
    _dir = mine;
    mine.catchError((Object _) {
      if (identical(_dir, mine)) _dir = null; // 실패한 열기는 다음 요청이 다시
      return Directory('');
    });
    return mine;
  }

  /// 저장소 작업은 한 줄로(읽고-고치고-쓰기가 서로 끼어들지 않게)
  Future<T> _serial<T>(Future<T> Function(Directory d) f) {
    final p = _chain.then((_) async => f(await _open()));
    _chain = p.then((_) {}, onError: (Object _) {});
    return p;
  }

  /// 지난 실행이 남긴 제자리 쓰기 사본(io_access.dart [writeGuardDir] — 쓰기 도중 강제 종료·되돌리기 실패)을 지우지 않고
  /// write-guards.json에 {path, name?, bak, at}로 기록한다(첫 화면 목록 — [writeGuards]). 실패해도 저장소 열기는 막지 않는다.
  /// 기록(.json)이 깨졌거나·모양이 다르거나·없거나·일반 파일이 아니면 사본 폴더 바로 안의 일반 파일 .bak만 「이름 없는 사본」
  /// {path: '', bak, at: .bak 수정 시각}으로. 링크는 따라가지 않는다(목록이 링크·폴더를 일반 파일로 보지 않는다)
  Future<void> _logGuards(Directory d) async {
    try {
      final g = Directory(await _guardDir());
      final log = await _list(d, 'write-guards.json');
      final known = {for (final o in log) o['bak']};
      final entries = await g.list(followLinks: false).toList();
      final named = <String>{}; // 읽을 수 있는 기록이 있는 사본(이번 실행 것 포함)
      var added = false;
      for (final e in entries) {
        if (e is! File || !e.path.endsWith('.json')) continue;
        final bak = '${e.path.substring(0, e.path.length - 5)}.bak';
        final Object? m;
        try {
          m = jsonDecode(await e.readAsString());
        } catch (_) {
          continue; // 깨진 기록(쓰다 잘림)은 지우지 않는다 — 사본은 아래에서 이름 없는 사본으로
        }
        if (m is! Map || m['path'] is! String || m['at'] is! num) continue;
        named.add(bak);
        // 이름 있는 사본도 일반 파일 .bak만(링크는 목록에 올리지 않는다 — 이름 없는 사본과 같은 규칙)
        if (known.contains(bak) || FileSystemEntity.typeSync(bak, followLinks: false) != FileSystemEntityType.file || (m['at'] as num) >= _born) continue;
        log.add({'path': m['path'], if (m['name'] is String) 'name': m['name'], 'bak': bak, 'at': m['at']});
        added = true;
      }
      for (final e in entries) {
        if (e is! File || !e.path.endsWith('.bak') || known.contains(e.path) || named.contains(e.path)) continue;
        final at = (await e.lastModified()).millisecondsSinceEpoch;
        if (at >= _born) continue; // 이번 실행이 쓰는 중(.bak 다음 .json)일 수 있다
        log.add({'path': '', 'bak': e.path, 'at': at});
        added = true;
      }
      if (added) await _atomic(_f(d, 'write-guards.json'), jsonEncode(log));
    } catch (_) {}
  }

  /// 지난 실행이 남긴 제자리 쓰기 사본 기록(첫 화면 「손상됐을 수 있는 파일의 원본 사본」). 사본 파일(bak)은 지우지 않는다.
  /// 사본이 이미 없는 기록(지운 뒤 기록 갱신 실패)은 빼고
  @override
  Future<List<WriteGuard>> writeGuards() => _serial((d) async => [
    for (final o in await _list(d, 'write-guards.json'))
      if (o case {'path': final String path, 'bak': final String bak, 'at': final num at})
        if (FileSystemEntity.typeSync(bak, followLinks: false) != FileSystemEntityType.notFound)
          WriteGuard(id: bak, name: path.isEmpty ? unnamedGuardName : o['name'] is String ? o['name'] as String : _base(path), path: path, at: at.toInt()),
  ]);

  /// 사본 폴더 경로. 폴더 자체가 링크(또는 없음)면 거부 — 링크면 그 안의 읽기·지우기가 폴더 밖에 닿는다
  Future<String> _guardDir() async {
    final dir = '${(await root()).path}${Platform.pathSeparator}$writeGuardDir';
    if (FileSystemEntity.typeSync(dir, followLinks: false) != FileSystemEntityType.directory) throw ArgumentError.value(dir, 'write-guard');
    return dir;
  }

  /// 사본 폴더 바로 안의 .bak만(기록이 깨져 엉뚱한 경로를 가리켜도 사용자 파일을 읽거나 지우지 않게)
  Future<String> _bak(WriteGuard g) async {
    final dir = '${await _guardDir()}${Platform.pathSeparator}';
    final rest = g.id.startsWith(dir) ? g.id.substring(dir.length) : '';
    if (!rest.endsWith('.bak') || rest.contains(RegExp(r'[/\\]'))) throw ArgumentError.value(g.id, 'write-guard');
    return g.id;
  }

  /// 링크는 따라가지 않는다: 실제 경로가 (실제 경로의) 사본 폴더 바로 안인 일반 파일만 읽는다
  @override
  Future<Uint8List> guardBytes(WriteGuard g) async {
    final f = File(await _bak(g));
    if (FileSystemEntity.typeSync(f.path, followLinks: false) != FileSystemEntityType.file ||
        File(await f.resolveSymbolicLinks()).parent.path != await Directory(await _guardDir()).resolveSymbolicLinks()) {
      throw ArgumentError.value(g.id, 'write-guard');
    }
    return f.readAsBytes();
  }

  /// 기록(.json)을 먼저 지워 다음 실행에서 다시 기록되지 않게 → 사본(.bak) → 저장소 기록. 사본을 못 지우면 기록을 남긴다(목록에 그대로).
  /// 링크는 따라가지 않는다(링크면 링크만). 사본을 지운 뒤 저장소 기록 갱신은 실패해도 지운 것 — 목록은 사본이 없는 기록을 뺀다
  @override
  Future<void> deleteGuard(WriteGuard g) async {
    checkWrite();
    final bak = await _bak(g);
    return _serial((d) async {
      final json = '${bak.substring(0, bak.length - 4)}.json';
      for (final p in [json, bak]) {
        final type = FileSystemEntity.typeSync(p, followLinks: false);
        // 기록 자리의 폴더 등은 기록이 없는 것으로(목록은 이 사본을 이름 없는 사본으로 보여 준다) — 건드리지 않고 사본은 버린다
        if (p == json && type != FileSystemEntityType.file && type != FileSystemEntityType.link) continue;
        switch (type) {
          case FileSystemEntityType.notFound:
            break;
          case FileSystemEntityType.link:
            await Link(p).delete();
          case FileSystemEntityType.file:
            await File(p).delete();
          default:
            throw ArgumentError.value(p, 'write-guard'); // 폴더 등은 건드리지 않는다
        }
      }
      try {
        final log = await _list(d, 'write-guards.json');
        log.removeWhere((o) => o['bak'] == g.id);
        await _atomic(_f(d, 'write-guards.json'), jsonEncode(log));
      } catch (_) {}
    });
  }

  static String _base(String path) {
    final parts = path.split(RegExp(r'[/\\]'))..removeWhere((p) => p.isEmpty);
    return parts.isEmpty ? path : parts.last; // 이름 없는 예전 기록(데스크톱 경로)만
  }

  File _f(Directory d, String name) => File('${d.path}${Platform.pathSeparator}$name');

  File _backupFile(Directory d, String docId) {
    if (!_docIdOk.hasMatch(docId)) throw ArgumentError.value(docId, 'docId');
    return File('${d.path}${Platform.pathSeparator}backups${Platform.pathSeparator}$docId.json');
  }

  static Future<void> _atomic(File f, String s) async {
    final tmp = File('${f.path}.${_rand.nextInt(1 << 32).toRadixString(36)}.tmp');
    try {
      await tmp.writeAsString(s, flush: true);
      await tmp.rename(f.path);
    } catch (_) {
      try {
        await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static Future<Object?> _readJson(File f) async {
    if (!await f.exists()) return null;
    return jsonDecode(await f.readAsString());
  }

  static Map<String, Object?> _map(Object? o) => Map<String, Object?>.from(o as Map);

  // ---------- 백업 ----------
  @override
  Future<void> putBackup(Backup b) async {
    checkWrite();
    return _serial((d) => _atomic(_backupFile(d, b['docId'] as String), jsonEncode(b)));
  }

  @override
  Future<Backup?> getBackup(String docId) => _serial((d) async {
    final j = await _readJson(_backupFile(d, docId));
    return normBackup(j == null ? null : _map(j));
  });

  @override
  Future<void> deleteBackup(String docId) async {
    checkWrite();
    return _serial((d) async {
      final f = _backupFile(d, docId);
      if (await f.exists()) await f.delete();
    });
  }

  @override
  Future<List<Backup>> allBackups() => _serial((d) async {
    final out = <Backup>[];
    await for (final e in Directory('${d.path}${Platform.pathSeparator}backups').list()) {
      if (e is File && e.path.endsWith('.json')) out.add(normBackup(_map(jsonDecode(await e.readAsString())))!);
    }
    return out;
  });

  // ---------- 문서·최근 ----------
  Future<List<Map<String, Object?>>> _list(Directory d, String name) async => [
    for (final o in (await _readJson(_f(d, name)) as List?) ?? const [])
      if (o is Map) _map(o),
  ];

  Future<void> _edit(String name, void Function(List<Map<String, Object?>> l) f) async {
    checkWrite();
    return _serial((d) async {
      final l = await _list(d, name);
      f(l);
      await _atomic(_f(d, name), jsonEncode(l));
    });
  }

  static FileHandle _h(Object? j) {
    final m = j is Map ? _map(j) : <String, Object?>{};
    try {
      if (m.containsKey('cloud')) return CloudFile.fromJson(m) ?? UnknownFile(m);
      if (m['id'] is String) return MobileFile.fromJson(m);
      if (m['path'] is String) return IoFile.fromJson(m);
    } catch (_) {} // 필드 형식이 다름(name 없음 등)
    return UnknownFile(m);
  }

  static Map<String, Object?> _enc(FileHandle h) => switch (h) {
    MobileFile() => h.toJson(),
    IoFile() => h.toJson(),
    CloudFile() => h.toJson(),
    UnknownFile() => h.raw,
    _ => throw ArgumentError.value(h, 'handle'),
  };

  static int _int(Object? v) => v is num ? v.toInt() : 0;

  @override
  Future<List<DocRec>> allDocs() => _serial((d) async => [
    for (final o in await _list(d, 'docs.json'))
      if (o['docId'] case final String id) DocRec(docId: id, handle: o['handle'] == null ? null : _h(o['handle']), lastOpenedAt: _int(o['lastOpenedAt'])),
  ]);

  @override
  Future<void> putDoc(DocRec r) => _edit('docs.json', (l) {
    // 그림 폴더 기록(dir)은 같은 편집 안에서 보존(C4)
    final dir = l.where((o) => o['docId'] == r.docId).map((o) => o['dir']).firstWhere((d) => d != null, orElse: () => null);
    l.removeWhere((o) => o['docId'] == r.docId);
    l.add({'docId': r.docId, if (r.handle != null) 'handle': _enc(r.handle!), 'lastOpenedAt': r.lastOpenedAt, 'dir': ?dir});
  });

  @override
  Future<Object?> docDir(String docId) => _serial((d) async {
    for (final o in await _list(d, 'docs.json')) {
      if (o['docId'] == docId) return o['dir'];
    }
    return null;
  });

  @override
  Future<void> putDocDir(String docId, Object? rec) => _edit('docs.json', (l) {
    final i = l.indexWhere((o) => o['docId'] == docId);
    final o = i < 0 ? <String, Object?>{'docId': docId, 'lastOpenedAt': 0} : l[i];
    if (rec == null) {
      o.remove('dir');
    } else {
      o['dir'] = rec;
    }
    if (i < 0) l.add(o);
  });

  @override
  Future<void> deleteDoc(String docId) => _edit('docs.json', (l) => l.removeWhere((o) => o['docId'] == docId));

  @override
  Future<List<Recent>> recent() => _serial((d) async {
    final all = <Recent>[];
    for (final o in await _list(d, 'recent.json')) {
      final id = o['docId'];
      if (id is! String) continue;
      final h = _h(o['handle']);
      final name = o['name'];
      all.add(Recent(docId: id, name: name is String ? name : h.name, handle: h, openedAt: _int(o['openedAt'])));
    }
    return all..sort((a, b) => b.openedAt.compareTo(a.openedAt));
  });

  @override
  Future<void> putRecent(Recent r) => _edit('recent.json', (l) {
    l.removeWhere((o) => o['docId'] == r.docId);
    l.add({'docId': r.docId, 'name': r.name, 'handle': _enc(r.handle), 'openedAt': r.openedAt});
  });

  @override
  Future<void> removeRecent(String docId) => _edit('recent.json', (l) => l.removeWhere((o) => o['docId'] == docId));
}
