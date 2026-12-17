// 앱 저장소: recent(최근 파일) · docs(문서 id ↔ 파일) · backups(작업 중 초안).
// 백업 수명은 최근 목록(10개)과 별개다: 최근 목록에서 밀려나도 docs·backups는 남는다.
// 레코드 모양(Backup 키·normBackup)은 mindmap_core/backup.dart. 플랫폼 구현: web(IndexedDB)·io(앱 지원 폴더 JSON)
import 'dart:typed_data';

import 'package:mindmap_core/mindmap_core.dart';

import 'access.dart';

export 'package:mindmap_core/mindmap_core.dart' show Backup, normBackup;
export 'package:mindmap_core/model.dart' show sha256Hex;
import 'package:mindmap_core/model.dart' show sha256Hex;

/// 미확정 입력(JSON 그대로): {kind: 'title'|'note', pos, check, text} | {kind: 'pending', …, how, range?} | {kind: 'orphan', text}
typedef Editing = Map<String, Object?>;

class Recent {
  final String docId;
  final String name;
  final FileHandle handle;
  final int openedAt;
  const Recent({required this.docId, required this.name, required this.handle, required this.openedAt});
}

class DocRec {
  final String docId;
  final FileHandle? handle;
  final int lastOpenedAt;
  const DocRec({required this.docId, this.handle, required this.lastOpenedAt});
}

/// 기록(.json)이 깨졌거나 없는 사본의 이름(원래 위치를 모른다 — path는 빈 글)
const unnamedGuardName = '이름 없는 사본';

/// 지난 실행이 남긴 제자리 쓰기 사본(write-guard: 쓰기 직전 원래 바이트). 앱 플랫폼(데스크톱·모바일)만 만든다 — 웹은 통째 교체
class WriteGuard {
  /// 저장소 안의 사본 위치(io: .bak 경로)
  final String id;

  /// 원래 파일 이름
  final String name;

  /// 원래 파일 위치(데스크톱 경로 · iOS 경로 · Android content URI). 이름 없는 사본이면 빈 글
  final String path;

  /// 사본을 만든 시각(ms)
  final int at;
  const WriteGuard({required this.id, required this.name, required this.path, required this.at});
}

const recentMax = 10;

/// 앱 단일 실행 잠금(instance.dart)을 쥔 인스턴스만 쓴다. [allowWrites] 전에는 모든 쓰기를 거부(읽기는 허용)
abstract class Store {
  bool _writable = false;
  void allowWrites() => _writable = true;
  bool get writable => _writable;

  /// 구현의 쓰기 전 확인
  void checkWrite() {
    if (!_writable) throw StateError('다른 탭이 앱을 쓰는 중이라 브라우저 저장소에 쓰지 않습니다');
  }

  // ---------- 백업 ----------
  Future<void> putBackup(Backup b);

  /// normBackup을 거친 값(초기 v1의 단일 객체 editing → 배열)
  Future<Backup?> getBackup(String docId);
  Future<void> deleteBackup(String docId);
  Future<List<Backup>> allBackups();

  // ---------- 문서·최근 ----------
  Future<List<DocRec>> allDocs();
  Future<void> putDoc(DocRec d);
  Future<void> deleteDoc(String docId);

  /// 최근 연 순서(openedAt 내림차순)
  Future<List<Recent>> recent();
  Future<void> putRecent(Recent r);
  Future<void> removeRecent(String docId);

  // ---------- 문서별 그림 폴더 기록(FileAccess.dirToRecord 값). putDoc은 이 값을 지우지 않는다 ----------
  Future<Object?> docDir(String docId) async => null;
  Future<void> putDocDir(String docId, Object? rec) async {}

  // ---------- 제자리 쓰기 사본(첫 화면 「손상됐을 수 있는 파일의 원본 사본」) ----------
  /// 지난 실행이 남긴 사본(순서 없음). 웹은 만들지 않으므로 기본은 빈 목록
  Future<List<WriteGuard>> writeGuards() async => const [];

  /// 사본의 바이트 그대로
  Future<Uint8List> guardBytes(WriteGuard g) => throw UnsupportedError('write-guard 없음');

  /// 사본과 그 기록을 지운다(사용자가 [버리기…]를 확인했을 때만 — 자동 삭제 없음)
  Future<void> deleteGuard(WriteGuard g) => throw UnsupportedError('write-guard 없음');

  Future<void> touchRecent(Recent r) async {
    await putRecent(r);
    final all = await recent();
    for (final old in all.skip(recentMax)) {
      await removeRecent(old.docId);
    }
  }
}

/// 이 파일(같은 항목)을 가리키는 문서 id 전부. 비교가 실패한 오래된 핸들은 건너뛴다
Future<List<String>> docIdsFor(Store store, FileAccess fa, FileHandle h) async {
  final out = <String>[];
  for (final d in await store.allDocs()) {
    if (d.handle != null && await fa.sameEntry(d.handle, h) == true) out.add(d.docId);
  }
  return out;
}

/// 바이트의 SHA-256(16진) — 백업 기준선 비교용
Future<String> hashBytes(Uint8List b) async => sha256Hex(b);

