// 웹 저장소: IndexedDB `woohey-mindmap` v1 — recent · docs · backups(keyPath docId)
// (FileSystemFileHandle은 구조화 복제로 레코드 안에 그대로 넣는다).
// 바뀌면 버전을 올리고 onupgradeneeded에서 옮긴다
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../access.dart';
import '../cloud_access.dart';
import '../store.dart';
import 'web_access.dart';

const _openTimeout = Duration(seconds: 5);

/// dartify 결과를 JSON 모양으로(키는 String, 정수인 수는 int)
Object? _json(Object? v) => switch (v) {
  Map() => {for (final e in v.entries) '${e.key}': _json(e.value)},
  List() => [for (final x in v) _json(x)],
  double() when v == v.truncateToDouble() && v.isFinite => v.toInt(),
  _ => v,
};

class WebStore extends Store {
  Future<web.IDBDatabase>? _db;

  /// 연결이 막히면(다른 탭의 이전 버전 연결 등) 시간 제한 뒤 실패로 알린다 — 첫 화면·저장이 기다리기만 하지 않게
  Future<web.IDBDatabase> _open() {
    final cached = _db;
    if (cached != null) return cached;
    final c = Completer<web.IDBDatabase>();
    final mine = c.future;
    _db = mine;
    var done = false;
    // 캐시는 이 요청이 아직 현행일 때만 비운다(뒤늦은 실패가 다음 연결의 캐시를 지우지 않게)
    void drop() {
      if (identical(_db, mine)) _db = null;
    }

    late final Timer t;
    void fail(Object e) {
      if (done) return;
      done = true;
      t.cancel();
      drop();
      c.completeError(e);
    }

    t = Timer(_openTimeout, () => fail(StateError('IndexedDB 열기 시간 초과')));
    final web.IDBOpenDBRequest r;
    try {
      r = web.window.indexedDB.open('woohey-mindmap', 1);
    } catch (e) {
      fail(e);
      return mine;
    }
    r.onupgradeneeded = ((web.Event _) {
      final d = r.result as web.IDBDatabase;
      for (final s in const ['recent', 'docs', 'backups']) {
        d.createObjectStore(s, web.IDBObjectStoreParameters(keyPath: 'docId'.toJS));
      }
    }).toJS;
    r.onblocked = ((web.Event _) => fail(StateError('IndexedDB가 다른 탭에 막혀 있습니다'))).toJS;
    r.onsuccess = ((web.Event _) {
      final d = r.result as web.IDBDatabase;
      if (done) return d.close(); // 이미 시간 초과로 실패 처리한 요청의 뒤늦은 연결은 닫는다
      done = true;
      t.cancel();
      // 다른 탭이 새 버전으로 올리려 하면 이 연결을 닫아 막지 않는다(다음 요청이 다시 연다)
      d.onversionchange = ((web.Event _) {
        d.close();
        drop();
      }).toJS;
      d.onclose = ((web.Event _) => drop()).toJS;
      c.complete(d);
    }).toJS;
    r.onerror = ((web.Event _) => fail(r.error ?? StateError('IndexedDB 열기 실패'))).toJS;
    return mine;
  }

  /// 쓰기는 트랜잭션 완료(디스크 반영)까지 기다린다
  Future<JSAny?> _req(String store, String mode, web.IDBRequest Function(web.IDBObjectStore s) f) async {
    if (mode == 'readwrite') checkWrite();
    final d = await _open();
    final c = Completer<JSAny?>();
    final tx = d.transaction(store.toJS, mode);
    final r = f(tx.objectStore(store));
    tx.oncomplete = ((web.Event _) => c.complete(r.result)).toJS;
    final onErr = ((web.Event _) {
      if (!c.isCompleted) c.completeError(tx.error ?? r.error ?? StateError('IndexedDB 오류'));
    }).toJS;
    tx.onerror = onErr;
    tx.onabort = onErr;
    return c.future;
  }

  /// 한 readwrite 트랜잭션 안에서 읽고 고쳐 쓴다(C4 — 읽기와 쓰기 사이에 다른 쓰기가 끼지 않게). f가 null이면 그대로
  Future<void> _update(String store, String key, JSObject? Function(JSObject? old) f) async {
    checkWrite();
    final d = await _open();
    final c = Completer<void>();
    final tx = d.transaction(store.toJS, 'readwrite');
    final os = tx.objectStore(store);
    final g = os.get(key.toJS);
    g.onsuccess = ((web.Event _) {
      final next = f(g.result as JSObject?);
      if (next != null) os.put(next);
    }).toJS;
    tx.oncomplete = ((web.Event _) => c.complete()).toJS;
    final onErr = ((web.Event _) {
      if (!c.isCompleted) c.completeError(tx.error ?? g.error ?? StateError('IndexedDB 오류'));
    }).toJS;
    tx.onerror = onErr;
    tx.onabort = onErr;
    return c.future;
  }

  List<JSObject> _all(JSAny? v) => v == null ? const [] : (v as JSArray<JSObject>).toDart;

  // ---------- 백업 ----------
  @override
  Future<void> putBackup(Backup b) => _req('backups', 'readwrite', (s) => s.put(b.jsify()));

  @override
  Future<Backup?> getBackup(String docId) async {
    final v = await _req('backups', 'readonly', (s) => s.get(docId.toJS));
    return normBackup(v == null ? null : _json(v.dartify()) as Backup);
  }

  @override
  Future<void> deleteBackup(String docId) => _req('backups', 'readwrite', (s) => s.delete(docId.toJS));

  @override
  Future<List<Backup>> allBackups() async => [for (final o in _all(await _req('backups', 'readonly', (s) => s.getAll()))) normBackup(_json(o.dartify()) as Backup)!];

  // ---------- 문서·최근 ----------
  static int _int(JSAny? v) => (v as JSNumber).toDartDouble.toInt();
  static String _str(JSAny? v) => (v as JSString).toDart;

  /// 기록 → 핸들: 브라우저 파일 핸들(구조 복제) 또는 클라우드 맵 {cloud, name, owner}. 모르는 모양은 null(그 기록만 건너뜀)
  static FileHandle? _handleIn(JSAny? v) {
    if (v == null) return null;
    if (v.isA<web.FileSystemFileHandle>()) return WebFile(v as web.FileSystemFileHandle);
    final d = v.dartify();
    return d is Map ? CloudFile.fromJson(d.cast<String, Object?>()) : null;
  }

  static JSAny _handleOut(FileHandle h) => switch (h) {
    WebFile() => h.js,
    CloudFile() => h.toJson().jsify()!,
    _ => throw ArgumentError.value(h, 'handle'),
  };

  @override
  Future<List<DocRec>> allDocs() async => [
    for (final o in _all(await _req('docs', 'readonly', (s) => s.getAll())))
      DocRec(docId: _str(o['docId']), handle: _handleIn(o['handle']), lastOpenedAt: _int(o['lastOpenedAt'])),
  ];

  @override
  Future<void> putDoc(DocRec d) => _update('docs', d.docId, (old) {
    final o = JSObject()
      ..['docId'] = d.docId.toJS
      ..['lastOpenedAt'] = d.lastOpenedAt.toJS;
    if (d.handle != null) o['handle'] = _handleOut(d.handle!);
    final dir = old?['dir'];
    if (dir != null) o['dir'] = dir; // 그림 폴더 기록은 지우지 않는다
    return o;
  });

  @override
  Future<Object?> docDir(String docId) async {
    final o = await _req('docs', 'readonly', (s) => s.get(docId.toJS)) as JSObject?;
    return o?['dir'];
  }

  @override
  Future<void> putDocDir(String docId, Object? rec) => _update('docs', docId, (old) {
    final o = old ?? (JSObject()
      ..['docId'] = docId.toJS
      ..['lastOpenedAt'] = 0.toJS);
    if (rec == null) {
      o.delete('dir'.toJS);
    } else {
      o['dir'] = rec as JSAny;
    }
    return o;
  });

  @override
  Future<void> deleteDoc(String docId) => _req('docs', 'readwrite', (s) => s.delete(docId.toJS));

  @override
  Future<List<Recent>> recent() async {
    final all = [
      for (final o in _all(await _req('recent', 'readonly', (s) => s.getAll())))
        if (_handleIn(o['handle']) case final h?) Recent(docId: _str(o['docId']), name: _str(o['name']), handle: h, openedAt: _int(o['openedAt'])),
    ];
    return all..sort((a, b) => b.openedAt.compareTo(a.openedAt));
  }

  @override
  Future<void> putRecent(Recent r) {
    final o = JSObject()
      ..['docId'] = r.docId.toJS
      ..['name'] = r.name.toJS
      ..['handle'] = _handleOut(r.handle)
      ..['openedAt'] = r.openedAt.toJS;
    return _req('recent', 'readwrite', (s) => s.put(o));
  }

  @override
  Future<void> removeRecent(String docId) => _req('recent', 'readwrite', (s) => s.delete(docId.toJS));
}
