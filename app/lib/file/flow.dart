// 파일 흐름: 열기·저장·다른 이름·새 맵·최근 파일·백업 큐·복구·충돌.
// 데이터 손실 방지가 최우선이다.
// - 원본은 ⌘S·저장 버튼으로만 쓴다. 쓰기 직전 디스크 바이트 = 기준선(열기·저장 성공 시점 바이트)일 때만 쓴다
// - 저장 요청은 요청 시점의 세션·핸들·revision·바이트(session.snapshotForSave())를 묶어 직렬화한다
// - 백업은 문서(docId)별 최신 스냅샷(넣기·지우기)을 호출 시점에 캡처해 한 줄로 처리한다. 문서를 바꾸기 전에 이전 문서의
//   마지막 스냅샷(미확정 입력 포함)을 넣고 저장·백업이 끝나기를 기다린 뒤 바꾼다
// - 저장 위치는 폴더 선택 + 이름 입력(파일을 바꾸지 않는 선택). 같은 이름이 있으면 기본 거부, 덮어쓰기는 명시적 확인 뒤
//   쓰기 직전 바이트를 다시 비교한다. 인스턴스 사이 보호는 앱 단일 실행 잠금(instance.dart) — 잠금을 쥔 쪽에서만 이 흐름이 돈다
// - 문서 전환은 한 번에 하나(소유권 토큰). 전환하는 동안 편집 입력을 잠근다
// 대화상자(ask·askText)는 FlowHost가 그린다. confirmDanger는 ask로 여기서 만든다.
import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:math';
import 'dart:typed_data';

import 'package:mindmap_core/mindmap_core.dart';

import 'package:mindmap_core/model.dart' as m show encodeContent, whmindExt, looksLikeWhmind, referencedResources;
import 'package:mindmap_core/model.dart' show MdImport, looksLikeZip, PackageError, importMarkdown, TreeSession;

import '../cloud/cloud_api.dart' show networkError, quotaError, tooLargeError;
import '../doc/wh_session.dart';
import 'assets.dart' show Assets;
import 'access.dart';
import 'cloud_access.dart';
import 'store.dart';
import '../ui/help_table.dart' show keyLabel;

enum SaveStatus { saved, dirty, saving, failed }

/// 지금 문서의 백업: 쓰는 중 · 마지막 스냅샷까지 들어감(복구 보장 경계) · 실패. 표시 안 함(저장됨·백업 없는 개발 문서)은 null
enum BackupState { pending, done, failed }

enum BtnKind { primary, danger }

/// 대화상자 버튼. 규칙(macOS): 왼쪽부터 취소 — 대안 — 기본(primary, 시작 포커스).
/// 데이터를 잃는 확인은 취소(시작 포커스) — 위험(danger). Esc = 취소(null)
class Btn {
  final String label;
  final String value;
  final BtnKind? kind;
  final bool start;
  const Btn(this.label, this.value, {this.kind, this.start = false});
}

/// 최근 파일 열기 결과
enum RecentOpen { opened, notOpened, missing }

/// 클라우드 맵 열기 결과. fallbackCopy = 닿지 못해 이 기기 백업을 새 맵으로 엶(클라우드 맵이 아님)
enum CloudOpen { opened, fallbackCopy, cancelled, failed }

abstract class FlowHost {
  DocSession? session();

  /// 세션을 화면에 올린다(첫 화면을 닫는다). 이전 세션의 입력란·드로어는 닫는다
  Future<void> load(DocSession s);

  /// 지금 화면 세션의 미확정 입력(제목 입력란·메모 드로어·붙일 곳 잃은 초안)
  List<Editing> drafts();

  /// 복구한 미확정 입력을 다시 연다(자리를 못 찾으면 보존 목록으로)
  void restoreDrafts(List<Editing> e);

  /// 저장 전에 제목 입력을 확정. 거부되면 false(입력 보존)
  bool commitTitle();

  /// 열린 메모 초안을 적용. 거부되면 false(드로어 연 채)
  bool applyNote();

  /// 열린 입력(제목·메모 초안·보존 중인 초안)이 있는가
  bool hasDraft();
  void toast(String msg);

  /// 화면 읽기 assertive 한 번
  void announce(String msg);

  /// warn: 상단 바 경고(백업 실패 등)
  void status(SaveStatus st, String? warn, String fileName, BackupState? backup);
  void focusMap();
  void beginRootTitle();

  /// 새 맵(.whmind)의 맵 설정
  Map<String, Object?> newMapLayout();
  void welcomeChanged();

  /// 문서 전환 중 편집 입력 잠금(맵·아웃라인·메모·제목 입력란)
  void lock(bool on);

  /// 모달 대화상자. 고른 버튼의 value, Esc면 null. 닫으면 이전 포커스로(없으면 focusMap)
  Future<String?> ask(String title, String body, List<Btn> buttons);

  /// 글자 입력 대화상자: 취소 · okLabel(Enter). 확장자 앞까지 선택해 연다. 취소·Esc면 null
  Future<String?> askText(String title, String body, String value, String okLabel);
}

/// 저장 요청: 요청 시점의 세션·파일·revision·바이트(h는 일반 저장 대상. 다른 이름 저장은 목적지 _Dest를 따로 쥔다)
class _Req {
  final DocSession s;
  final FileHandle? h;
  final int rev;
  final Uint8List bytes;
  _Req(this.s, this.h, this.rev, this.bytes);
}

/// 저장 목적지: 새 이름(fresh — 쓰기 구간에서 만든다) · 확인한 기존 파일(h + expect = 확인 때 바이트) · 지금 파일(current)
class _Dest {
  final FileHandle? h;
  final ({DirHandle dir, String name})? fresh;
  final Uint8List? expect;
  final bool current;
  const _Dest({this.h, this.fresh, this.expect, this.current = false});
  String get name => h?.name ?? fresh!.name;
}

/// damaged: 쓰기 실패 + 원래 내용으로 되돌리지 못함(앱 플랫폼 제자리 쓰기 — access.dart damagedError). 목적지가 손상됐을 수 있다
enum _Write { ok, changed, exists, skipped, failed, damaged }

class _Op {
  final bool del;
  final Backup? put;
  final Uint8List? base;
  const _Op.del() : del = true, put = null, base = null;
  const _Op.put(Backup this.put, Uint8List this.base) : del = false;
}

final _rand = Random.secure();

/// crypto.randomUUID()
String randomUuid() {
  final b = List<int>.generate(16, (_) => _rand.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// `new Date(t).toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' })` — 예: 「12. 4. 오후 03:04」
String koWhen(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final h12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
  String p2(int x) => x.toString().padLeft(2, '0');
  return '${d.month}. ${d.day}. ${d.hour < 12 ? '오전' : '오후'} ${p2(h12)}:${p2(d.minute)}';
}

Map<String, Object?> _metaJson(Decoded m) => {'eol': m.eol, 'bom': m.bom, if (m.mixedCounts != null) 'mixedCounts': m.mixedCounts!.toJson()};

Decoded _metaFrom(Map m) {
  final mc = m['mixedCounts'] as Map?;
  return Decoded(text: '', eol: m['eol'] as String, bom: m['bom'] as bool, mixedCounts: mc == null ? null : MixedCounts(lf: (mc['lf'] as num).toInt(), crlf: (mc['crlf'] as num).toInt()));
}

List<Editing>? _editing(Backup b) => (b['editing'] as List?)?.map((e) => Map<String, Object?>.from(e as Map)).toList();

/// .whmind가 기본 형식인가(새 맵 = .whmind, .md 열기 = 가져오기). 기본 켜짐 — `--dart-define=WHMIND=false`로 옛 md 원본 모드.
/// 테스트는 [FileFlow.whmindDefault]로 바꾼다(옛 md 흐름 테스트는 꺼서 돌린다)
const _whmindEnv = bool.fromEnvironment('WHMIND', defaultValue: true);

class FileFlow {
  /// 새 흐름이 만들어질 때의 형식 모드(테스트가 바꾼다)
  static bool whmindDefault = _whmindEnv;
  final bool whmindMode = whmindDefault;

  final FlowHost h;
  final FileAccess fa;
  final Store store;
  final int Function() now;

  final _handles = Expando<FileHandle>();
  Future<void> _saving = Future.value();
  int _busySaving = 0;
  bool _failed = false;
  bool _backupFailed = false;
  bool _linkFailed = false; // 파일 ↔ 문서 id 연결(docs)을 기록하지 못함 → 백업을 다시 찾지 못할 수 있다
  final _frozen = Expando<bool>(); // 떠난 문서: 더 이상 화면 상태로 백업하지 않는다
  final _guarded = Expando<bool>(); // 되살리지 못한 백업을 옮기지 못한 문서: 그 백업 레코드를 어떤 경로로도 지우지 않는다
  final _latest = <String, _Op>{}; // 삽입 순서 유지(LinkedHashMap)
  Future<void>? _working;
  String? _inflight; // 지금 저장소에 쓰는 중인 백업 연산의 문서
  final _hashCache = Expando<String>();
  final _result = <String, bool>{}; // 문서별 마지막 백업 연산 성공 여부
  Object? _transition; // 진행 중인 문서 전환의 소유권

  /// 앱 단일 실행 잠금(instance.dart)을 쥐었는가 — 쥔 쪽만 파일 열기·새 맵·복구를 한다
  bool active = false;

  /// 파일 연결 없이 백업하는 문서(백업 읽기 실패 뒤 연 문서 등): 첫 화면 「복구할 수 있는 새 맵」에 나오게 untitled로
  final _detached = Expando<bool>();

  /// 새 파일에 저장했지만 파일 ↔ 문서 연결(docs) 기록이 아직 끝나지 않았거나 실패한 문서: 연결이 끝날 때까지 백업을
  /// untitled로 써서 첫 화면 「복구할 수 있는 새 맵」에 남긴다(「백업됨」 = 다시 닿는 경로까지 확보)
  final _linking = Expando<bool>();

  FileFlow(this.h, this.fa, this.store, {int Function()? now}) : now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  DocSession get _s => h.session()!;

  /// 지금 화면 문서의 파일(없으면 새 맵·개발용 문서)
  FileHandle? get handle {
    final s = h.session();
    return s == null ? null : _handles[s];
  }

  /// 개발 훅(메모리 문서): 파일 연결 없음
  void detach(DocSession s) => _handles[s] = null;

  String get fileName {
    final s = h.session();
    if (s == null) return '';
    final fh = _handles[s];
    if (fh != null) return fh.name;
    if (!s.untitled) return '${s.name}.${_extOf(s)}';
    // 새 맵: 루트 제목이 있으면 그 이름으로 보인다(첫 저장 때 제안하는 이름과 같은 출처)
    final r = s.tree;
    final t = r.virtual ? '' : splitDecoText(r.title).title.trim(); // 꾸밈 주석(색·일정)은 이름이 아니다
    return t.isEmpty ? s.name : t;
  }

  /// 상단 바 상태: 새 맵(파일 없음)·열린 미확정 입력도 「저장 안 됨」
  void refresh() {
    final s = h.session();
    if (s == null) return;
    final unsaved = s.dirty || s.untitled || h.hasDraft();
    if (!s.dirty) _failed = false;
    final st = _busySaving > 0
        ? SaveStatus.saving
        : _failed && s.dirty
        ? SaveStatus.failed
        : unsaved
        ? SaveStatus.dirty
        : SaveStatus.saved;
    final warn = _backupFailed ? fa.wording.backupFailed : (_linkFailed ? fa.wording.linkFailed : null);
    // 백업 표시: 그 문서의 마지막 스냅샷 연산이 저장소에 들어갔을 때만 「백업됨」(backupDone과 같은 기준)
    final id = s.docId;
    final BackupState? bs = st == SaveStatus.saved
        ? null
        : _latest.containsKey(id) || _inflight == id
        ? BackupState.pending
        : _result.containsKey(id)
        ? (_result[id]! ? BackupState.done : BackupState.failed)
        : null;
    h.status(st, warn, fileName, bs);
  }

  // ---------- 백업 큐(문서별 최신 스냅샷, 호출 시점 캡처) ----------
  /// 트랜잭션·미확정 입력·입력 적용/취소마다. s 기본값 = 화면 문서
  void backup([DocSession? s]) {
    if (_handingOver) return; // 다른 탭에 넘기려고 멈춘 동안(마지막 스냅샷은 이미 넣음)
    s ??= h.session();
    if (s == null || _frozen[s] == true) return;
    if (_handles[s] == null && !s.untitled) return; // 개발용 메모리 문서(다시 찾을 길이 없는 백업을 만들지 않는다)
    final drafts = identical(s, h.session()) ? h.drafts() : const <Editing>[];
    // 실시간 맵도 보낼 편집이 있는 동안(dirty)은 문서 백업을 남긴다 — 다시 켰는데 오프라인·맵 삭제·LIVE 끈 빌드일 때 1단계 복구 입구가 이것을 연다
    if (!s.dirty && drafts.isEmpty) return _enqueue(s.docId, const _Op.del());
    final det = _detached[s] == true || _linking[s] == true;
    final name = _detached[s] == true
        ? '${s.name} (백업 확인 실패 뒤 편집)'
        : _linking[s] == true
        ? '${s.name} (파일 연결 전 편집)'
        : s.name;
    final put = <String, Object?>{
      'docId': s.docId,
      'rev': s.rev,
      'text': s.text,
      'baseHash': '',
      'name': name,
      'untitled': s.untitled || det,
      'meta': _metaJson(s.meta),
      'savedAt': now(),
      if (drafts.isNotEmpty) 'editing': [...drafts],
      if (s is WhSession) ...s.backupExtra(), // v2: 트리 JSON + 저장 안 된 그림
    };
    _enqueue(s.docId, _Op.put(put, s.baseline.bytes));
  }

  void _enqueue(String docId, _Op op) {
    _latest.remove(docId); // 같은 문서의 이전 대기 값은 버린다(순서: 마지막 요청이 맨 뒤)
    _latest[docId] = op;
    _kick();
    refresh(); // 「백업 중…」
  }

  void _kick() {
    if (_working != null) return;
    _working = () async {
      while (_latest.isNotEmpty) {
        final id = _latest.keys.first;
        final op = _latest.remove(id)!;
        _inflight = id;
        try {
          if (op.del) {
            await store.deleteBackup(id);
          } else {
            var hsh = _hashCache[op.base!];
            if (hsh == null) _hashCache[op.base!] = hsh = await hashBytes(op.base!);
            await store.putBackup({...op.put!, 'baseHash': hsh});
          }
          _backupFailed = false;
          _result[id] = true;
        } catch (_) {
          _backupFailed = true; // 상단 바 「(브라우저|앱 저장소) 백업 실패 · 파일에 저장하세요」
          _result[id] = false;
        }
        _inflight = null;
        refresh(); // 연산마다 「백업됨」·「백업 실패」
      }
    }().whenComplete(() {
      _working = null;
      refresh();
    });
  }

  // ---------- 다른 탭에 넘기기 ----------
  bool _handingOver = false;

  /// 저장·자동 저장·문서 전환을 막고(active), 진행 중 저장을 기다린 뒤(3초까지) 마지막 백업을 넣고 백업도 막는다.
  /// 그 백업이 저장소에 들어갔으면 true. 못 했으면 되돌리고 false
  Future<bool> quiesce() async {
    active = false;
    try {
      await _saving.timeout(const Duration(seconds: 3)); // 저장 중 대화상자(충돌 등)가 뜨면 끝나지 않는다
    } on TimeoutException {
      active = true;
      return false;
    }
    backup();
    _handingOver = true;
    try {
      await backupIdle().timeout(const Duration(seconds: 3)); // 저장소가 멈추면 넘기지 않고 편집으로 돌아간다
    } on TimeoutException {
      resume();
      return false;
    }
    if (!_backupFailed) return true;
    resume();
    return false;
  }

  void resume() {
    _handingOver = false;
    active = true;
  }

  /// 백업 큐가 빌 때까지
  Future<void> backupIdle() async {
    while (_working != null) {
      await _working;
    }
  }

  /// 그 문서의 마지막 백업 연산이 실제로 저장소에 들어갔는가(큐가 빈 뒤) — 원래 백업을 지우기 전 확인용
  Future<bool> backupDone(String docId) async {
    await backupIdle();
    return _result[docId] == true && !_latest.containsKey(docId);
  }

  /// 문서 전환 하나(열기·새 맵·복구): 한 번에 하나만, 하는 동안 편집 입력 잠금. 겹치면 거부
  Future<bool> _exclusive(Future<bool> Function() f) => _exclusiveOr(false, f);

  /// [_exclusive]와 같고, 거절이면 [refused]
  Future<T> _exclusiveOr<T>(T refused, Future<T> Function() f) async {
    if (!active) return refused; // 앱 단일 실행 잠금을 쥐지 못한 인스턴스: 파일 기능 없음
    if (_transition != null) {
      h.toast('다른 파일 작업이 끝날 때까지 기다려 주세요.');
      return refused;
    }
    final token = Object();
    _transition = token;
    h.lock(true);
    try {
      return await f();
    } finally {
      if (identical(_transition, token)) {
        _transition = null;
        h.lock(false);
      }
    }
  }

  /// 문서를 바꾸기 전: 지금 문서의 마지막 스냅샷(미확정 입력 포함)을 넣고 얼린 뒤, 밀린 저장·백업을 그 문서에 대해 끝낸다
  Future<void> _leaveCurrent([bool inChain = false]) async {
    final old = h.session();
    if (old != null) {
      backup(old);
      _frozen[old] = true;
    }
    if (!inChain) await _saving; // 저장 줄 안(충돌 → 다시 열기)에서는 자기 자신을 기다리지 않는다
    await backupIdle();
  }

  // ---------- 저장 ----------
  _Req _capture(DocSession s, FileHandle? fh) {
    final snap = s.snapshotForSave();
    return _Req(s, fh, snap.rev, snap.bytes);
  }

  /// ⌘S. 파일이 없으면(새 맵·개발 문서) 다른 이름으로 저장. 요청 시점의 원문을 쓴다
  /// 실시간 맵인가(컨트롤러가 정한다). 그렇다면 저장·자동 저장은 HTTP로 쓰지 않는다 — 편집은 이미 서버로 간다(3단계 §4)
  bool Function(DocSession s)? liveSaves;

  /// 실시간 맵의 ⌘S = 바로 보내기
  Future<void> Function()? liveFlush;

  /// 이 파일을 열면 실시간으로 열리고, 그 실시간 기록에 보낼 편집이 남아 있는가 — 그렇다면(백업에 미확정 입력이 없을 때만)
  /// 「저장하지 않은 편집」 물음을 건너뛴다: 같은 편집을 기록이 이어 보낸다
  Future<bool> Function(FileHandle fh)? liveResumes;

  Future<bool> save() async {
    if (!active || h.session() == null || !h.commitTitle()) return false; // 잠금 없는 인스턴스는 디스크에 쓰지 않는다
    final s = _s;
    if (liveSaves?.call(s) ?? false) {
      await liveFlush?.call();
      return true;
    }
    final fh = _handles[s];
    if (fh == null) return saveAs();
    final req = _capture(s, fh);
    return _serial(() => _saveTo(req));
  }

  /// 자동 저장을 멈춘 문서(권한·외부 변경·패키지 아님·쓰기 실패) — 사용자가 직접 저장에 성공하면 다시 켠다
  final _autoHold = Expando<bool>();

  /// 자동 저장(컨트롤러가 잠잠할 때 부른다): 파일이 있는 지금 문서만, ⌘S와 같은 _saveTo를 자동 모드로.
  /// 대화상자가 필요한 경우(권한·못 읽음·외부 변경·패키지 아님)는 쓰지 않고 한 번 알린 뒤 그 문서 자동 저장을 멈춘다.
  /// 검사(비동기) 뒤 쓰기 직전에 다시 본다 — 그 사이 다른 이름 저장·문서 전환이 시작됐으면 쓰지 않는다
  Future<bool> autoSave() async {
    final s = h.session();
    if (s == null || (liveSaves?.call(s) ?? false)) return false;
    final fh = _handles[s];
    if (fh == null || !_autoOk(s, fh) || _busySaving > 0) return false; // 새 맵·가져온 .md: 저장 위치를 묻는 건 사용자가
    return _serial(() async {
      if (!_autoOk(s, fh)) return false;
      return _saveTo(_capture(s, fh), null, true); // 안전 취소(다른 이름 저장·전환 시작)는 멈추지 않는다 — 멈춤은 실패 경로만
    });
  }

  /// 지금 문서가 파일에 이어져 있고 자동 저장이 멈추지 않았는가(상단 바 「자동 저장 대기」 ↔ 「저장 안 됨」)
  bool get autoSaves {
    final s = h.session();
    return s != null && _handles[s] != null && _autoHold[s] != true;
  }

  /// 저장 중인가(직접·자동) — 컨트롤러는 끝난 뒤 자동 저장을 다시 예약한다
  bool get saving => _busySaving > 0;

  bool _autoOk(DocSession s, FileHandle fh) => active && _isCurrent(s) && identical(_handles[s], fh) && s.dirty && !working && _autoHold[s] != true;

  bool _autoStop(DocSession s, String why) {
    _autoHold[s] = true;
    h.toast('$why 자동 저장을 멈췄습니다. 직접 저장(${keyLabel('⌘S')})하면 다시 자동 저장합니다.');
    return false;
  }

  Future<bool> _serial(Future<bool> Function() f) {
    final p = _saving.then((_) => f(), onError: (Object _) => f());
    _saving = p.then((_) {}, onError: (Object _) {});
    return p;
  }

  void _begin() {
    _busySaving++;
    refresh();
  }

  bool _end(bool ok) {
    _busySaving--;
    refresh();
    return ok;
  }

  bool _isCurrent(DocSession s) => identical(s, h.session());

  /// 확인 한 번 더(「…」 버튼): 취소(시작 포커스) · 위험 행동
  Future<bool> _confirmDanger(String title, String body, String action) async =>
      await h.ask(title, body, [Btn('취소', 'cancel', start: true), Btn(action, 'ok', kind: BtnKind.danger)]) == 'ok';

  /// 저장 실패 대화상자(계획 표: 취소 · 다른 이름으로 저장 · 다시 시도)
  Future<String?> _failDialog([String body = '편집 내용은 그대로 있습니다. 다시 시도하거나 다른 위치에 저장하세요.', bool retry = true]) {
    _failed = true;
    h.announce('저장 실패. 편집 내용이 남아 있습니다.');
    return h.ask('파일에 저장하지 못했습니다', body, [
      const Btn('취소', 'cancel'),
      Btn('다른 이름으로 저장', 'saveas', kind: retry ? null : BtnKind.primary, start: !retry),
      if (retry) const Btn('다시 시도', 'retry', kind: BtnKind.primary, start: true),
    ]);
  }

  /// req.h에 req.bytes를 쓴다. overwrite = 사용자가 덮어쓰기를 확인한 그 외부 버전(디스크가 그대로일 때만 유효).
  /// 디스크가 기준선과 다르면(외부 변경) 충돌 대화상자로
  Future<bool> _saveTo(_Req req, [Uint8List? overwrite, bool auto = false, bool raced = false]) async {
    final s = req.s;
    final fh = req.h!;
    if (!identical(_handles[s], fh)) return false; // 그 사이 다른 이름으로 저장되어 대상이 바뀜 → 밀린 요청 취소
    _begin();
    var ok = false;
    try {
      if (await fa.permission(fh, write: true, request: false) != Perm.granted) {
        if (auto) return _autoStop(s, fh is CloudFile ? '클라우드 로그인이 끝나' : '파일 쓰기 권한이 없어');
        if (fh is CloudFile) return ok = await _cloudAuth(req);
        final c = await h.ask('파일 저장 권한이 필요합니다', fa.permissionBody, const [
          Btn('취소', 'cancel'),
          Btn('다른 이름으로 저장', 'saveas'),
          Btn('권한 다시 요청', 'request', kind: BtnKind.primary, start: true),
        ]);
        if (c == 'saveas') return ok = _isCurrent(s) && await _saveAsNow(s, true);
        if (c != 'request') return false;
        Perm p;
        try {
          p = await fa.permission(fh, write: true, request: true);
        } catch (_) {
          p = Perm.denied;
        }
        if (p != Perm.granted) {
          _failed = true;
          h.announce('저장 실패. 편집 내용이 남아 있습니다.');
          return false;
        }
      }
      Uint8List disk;
      try {
        disk = await fa.readBytes(fh);
      } catch (e) {
        if (auto) {
          return _autoStop(s, switch ((fh is CloudFile, errName(e))) {
            (false, _) => '파일을 읽지 못해',
            (true, 'NotAllowedError') => '클라우드 로그인이 끝나',
            (true, _) when isNotFound(e) => '클라우드에 맵이 없어',
            (true, _) => '클라우드에 연결하지 못해',
          });
        }
        _failed = true;
        if (fh is CloudFile && errName(e) == 'NotAllowedError') return ok = await _cloudAuth(req);
        if (fh is CloudFile && !isNotFound(e)) {
          final c = await _failDialog('${_cloudWhy(e)} 편집 내용은 그대로 있습니다. 다시 시도하거나 이 기기에 다른 이름으로 저장하세요.');
          if (c == 'retry') return ok = await _saveTo(_capture(s, fh), overwrite);
          if (c == 'saveas' && _isCurrent(s)) return ok = await _saveAsNow(s, true);
          return false;
        }
        if (fh is CloudFile) {
          final c = await h.ask('클라우드 맵을 찾을 수 없습니다', '「${fh.name}」이(가) 클라우드에 없습니다. 다른 기기에서 지웠을 수 있습니다. 편집 내용은 그대로 있습니다.', const [
            Btn('취소', 'cancel'),
            Btn('다른 이름으로 저장', 'saveas', kind: BtnKind.primary, start: true),
          ]);
          return c == 'saveas' && _isCurrent(s) ? ok = await _saveAsNow(s, true) : false;
        }
        final c = await h.ask('파일을 찾을 수 없습니다', '「${fh.name}」을(를) 읽지 못했습니다. 다른 앱이 지우거나 옮겼을 수 있습니다. 편집 내용은 그대로 있습니다.', const [
          Btn('취소', 'cancel'),
          Btn('다른 이름으로 저장', 'saveas', kind: BtnKind.primary, start: true),
        ]);
        return c == 'saveas' && _isCurrent(s) ? ok = await _saveAsNow(s, true) : false;
      }
      if (!equalBytes(disk, s.baseline.bytes) && !(overwrite != null && equalBytes(disk, overwrite))) {
        if (auto) return _autoStop(s, fh is CloudFile ? '다른 기기에서 맵이 바뀌어' : '다른 앱에서 파일이 바뀌어');
        return ok = await _conflict(req, disk);
      }
      // .whmind는 패키지가 아닌 파일(다른 앱이 md 등으로 바꾼 지금 파일 포함, 빈 파일도)을 덮지 않는다
      if (s is WhSession && !m.looksLikeWhmind(disk)) {
        if (auto) return _autoStop(s, '파일이 .whmind가 아니어서');
        final c = await h.ask('이 파일에는 쓸 수 없습니다', '「${fh.name}」이(가) 지금 .whmind 파일이 아닙니다(다른 앱이 바꿨을 수 있음). 덮어쓰지 않았습니다. 편집 내용은 그대로 있습니다.', const [
          Btn('취소', 'cancel'),
          Btn('다른 이름으로 저장', 'saveas', kind: BtnKind.primary, start: true),
        ]);
        return c == 'saveas' && _isCurrent(s) ? ok = await _saveAsNow(s, true) : false;
      }
      final bytes = req.bytes;
      if (auto && !_autoOk(s, fh)) return false; // 검사하는 동안 다른 이름 저장·문서 전환이 시작됨
      try {
        await fa.writeBytes(fh, bytes);
      } catch (e) {
        if (fh is CloudFile) return ok = await _cloudWriteFailed(req, e, overwrite, auto, raced);
        if (auto) _autoHold[s] = true; // 쓰기 실패 안내를 본 뒤에는 자동 저장으로 조르지 않는다
        // 손상: 디스크는 이 앱이 쓰다 만 내용 — 다시 시도는 지금 바이트를 덮어써도 되는 버전으로(그 사이 또 바뀌면 충돌로 묻는다)
        final now = isDamaged(e) ? await _readOrNull(fh) : null;
        // .whmind가 쓰다 만 파일이 패키지 꼴이 아니면 _saveTo가 다시 쓰기를 거부하므로 「다시 시도」를 내밀지 않는다
        final stuck = s is WhSession && now != null && !m.looksLikeWhmind(now);
        final c = stuck
            ? await _failDialog('「${fh.name}」은(는) 쓰다 만 상태라 같은 자리에 다시 쓸 수 없습니다. 편집 내용은 그대로 있습니다. 다른 이름으로 저장하세요.', false)
            : isDamaged(e)
            ? await _failDialog(_damaged(fh.name))
            : await _failDialog();
        if (c == 'retry') return ok = await _saveTo(_capture(s, fh), now ?? overwrite);
        if (c == 'saveas' && _isCurrent(s)) return ok = await _saveAsNow(s, true);
        return false;
      }
      s.markSaved(bytes, req.rev);
      _failed = false;
      _autoHold[s] = null;
      _afterSave(s, req.rev);
      return ok = true;
    } finally {
      _end(ok);
    }
  }

  /// 클라우드 쓰기 실패. 읽은 뒤 다른 기기가 먼저 씀(rev 다름) → 한 번 다시 읽어 비교(바뀌었으면 충돌 대화상자).
  /// 자동 저장은 대화상자 없이 멈춘다(연결·로그인·다른 기기)
  Future<bool> _cloudWriteFailed(_Req req, Object e, Uint8List? overwrite, bool auto, bool raced) async {
    final s = req.s;
    final n = errName(e);
    if (n == 'InvalidModificationError' && !raced) return _saveTo(_capture(s, req.h), overwrite, auto, true);
    if (auto) {
      return _autoStop(s, switch (n) {
        'InvalidModificationError' => '다른 기기에서 맵이 바뀌어',
        'NotAllowedError' => '클라우드 로그인이 끝나',
        networkError => '클라우드에 연결하지 못해',
        _ => '클라우드에 저장하지 못해',
      });
    }
    if (n == 'NotAllowedError') return _cloudAuth(req);
    final retry = n == networkError || n == 'InvalidModificationError';
    final c = await _failDialog('${_cloudWhy(e)} 편집 내용은 그대로 있습니다.${retry ? ' 다시 시도하거나 이 기기에 다른 이름으로 저장하세요.' : ''}', retry);
    if (c == 'retry') return _saveTo(_capture(s, req.h), overwrite);
    if (c == 'saveas' && _isCurrent(s)) return _saveAsNow(s, true);
    return false;
  }

  // 저장 성공 뒤: 그 사이 편집·열린 입력이 없으면 백업 정리, 있으면 새 스냅샷(같은 큐라 정리가 새 값을 앞지르지 않는다)
  void _afterSave(DocSession s, int rev) {
    if (_guarded[s] == true) return; // 되살리지 못한 백업을 지키는 중: 저장해도 그 레코드를 지우지 않는다
    if (s.rev == rev && !(_isCurrent(s) && h.drafts().isNotEmpty)) {
      _enqueue(s.docId, const _Op.del());
    } else {
      backup(s);
    }
  }

  Future<bool> _conflict(_Req req, Uint8List disk) async {
    final s = req.s;
    final fh = req.h!;
    final cloud = fh is CloudFile;
    final title = cloud ? '다른 기기에서 맵이 바뀌었습니다' : '다른 앱에서 파일이 바뀌었습니다';
    h.announce('$title.');
    final c = await h.ask(
        title,
        cloud
            ? '「${fh.name}」을(를) 연 뒤 다른 기기에서 이 클라우드 맵을 저장했습니다. 다른 이름으로 저장하면 클라우드 맵은 그대로 두고 내 편집을 새 파일에 저장합니다.'
            : '「${fh.name}」을(를) 연 뒤 다른 앱이 파일을 수정했습니다. 다른 이름으로 저장하면 원본은 그대로 두고 내 편집을 새 파일에 저장합니다.',
        const [
      Btn('취소', 'cancel'),
      Btn('덮어쓰기…', 'overwrite', kind: BtnKind.danger),
      Btn('파일 다시 열기…', 'reopen'),
      Btn('다른 이름으로 저장', 'saveas', kind: BtnKind.primary, start: true),
    ]);
    switch (c) {
      case 'overwrite':
        if (!await _confirmDanger(
          cloud ? '다른 기기의 변경을 덮어쓸까요?' : '다른 앱의 변경을 덮어쓸까요?',
          cloud ? '클라우드 맵의 현재 내용이 내 편집으로 바뀝니다. 다른 기기에서 고친 내용은 사라지고 되돌릴 수 없습니다.' : '디스크의 현재 내용이 내 편집으로 바뀝니다. 다른 앱에서 고친 내용은 사라지고 되돌릴 수 없습니다.',
          '덮어쓰기',
        )) {
          return false;
        }
        // 확인한 그 외부 버전에만 유효: 그 사이 또 바뀌면 saveTo가 다시 충돌로 묻는다
        return _saveTo(_capture(s, fh), disk);
      case 'reopen':
        if (!_isCurrent(s)) return false;
        if (!await _confirmDanger('내 편집을 버리고 파일을 다시 열까요?', cloud ? '저장하지 않은 편집을 버리고 클라우드 맵의 현재 내용을 엽니다.' : '저장하지 않은 편집을 버리고 디스크의 현재 내용을 엽니다.', '버리고 다시 열기')) return false;
        // 백업은 다시 열기가 성공한 뒤에만 정리된다(새 세션이 같은 문서 id로 큐를 덮는다). 이미 전환 중이면 그 전환 안에서
        return _transition != null ? _openHandle(fh, reopen: s, inChain: true) : _exclusive(() => _openHandle(fh, reopen: s, inChain: true));
      case 'saveas':
        return _isCurrent(s) && await _saveAsNow(s, true);
      default:
        return false;
    }
  }

  /// ⇧⌘S
  Future<bool> saveAs() async {
    if (!active || h.session() == null || !h.commitTitle()) return false;
    return _saveAsNow(_s);
  }

  /// 파일 메뉴 「클라우드에 저장…」: 다른 이름 저장과 같고 폴더만 클라우드(로그인은 호출부가 먼저)
  Future<bool> saveAsCloud() async {
    if (!active || h.session() == null || !h.commitTitle()) return false;
    return _saveAsNow(_s, false, const CloudDir());
  }

  /// 클라우드 로그인 대화상자(컨트롤러가 꽂는다). 로그인하면 true
  /// 로그인(이미 로그인했으면 true). [switchAccount]면 지금 계정에서 로그아웃하고 다른 계정으로
  Future<bool> Function({bool switchAccount})? cloudSignIn;

  /// 클라우드 오류를 사람 말로(문장 끝 마침표까지)
  static String _cloudWhy(Object e) => switch (errName(e)) {
    networkError => '클라우드에 연결하지 못했습니다. 인터넷 연결을 확인하세요.',
    quotaError => '클라우드에 저장할 수 있는 맵 수를 다 썼습니다. 홈에서 클라우드 맵을 지우거나 이 기기에 저장하세요.',
    tooLargeError => '이 맵은 클라우드에 올릴 수 있는 크기보다 큽니다. 그림을 줄이거나 이 기기에 저장하세요.',
    'NotAllowedError' => '클라우드 로그인이 끝났습니다. 다시 로그인하세요.',
    'InvalidModificationError' => '클라우드에 같은 이름의 맵이 있습니다. 다른 이름을 고르세요.',
    'NotFoundError' => '클라우드에 이 맵이 없습니다. 다른 기기에서 지웠을 수 있습니다.',
    _ => '클라우드에 저장하지 못했습니다(${errName(e)}).',
  };

  /// 클라우드 맵이 로그인을 잃음: 로그인하면 같은 저장을 다시, 아니면 이 기기에 다른 이름으로
  Future<bool> _cloudAuth(_Req req) async {
    final s = req.s;
    final c = await h.ask('클라우드 로그인이 필요합니다', '「${req.h!.name}」은(는) 클라우드 맵입니다. 로그인이 끝났거나 다른 계정으로 로그인했습니다. 편집 내용은 그대로 있습니다.', const [
      Btn('취소', 'cancel'),
      Btn('다른 이름으로 저장', 'saveas'),
      Btn('로그인…', 'login', kind: BtnKind.primary, start: true),
    ]);
    if (c == 'saveas') return _isCurrent(s) && await _saveAsNow(s, true);
    if (c != 'login' || !_isCurrent(s)) return false;
    // 다른 계정이면 계정을 바꿔 다시(막다른 길 없이): 바꾸기·다른 이름 저장·취소
    for (var swap = false;; swap = true) {
      if (!await (cloudSignIn?.call(switchAccount: swap) ?? Future.value(false))) return false;
      if (!_isCurrent(s)) return false;
      if (await fa.permission(req.h!, write: true, request: false) == Perm.granted) return _saveTo(_capture(s, req.h));
      final again = await h.ask('이 맵에 저장할 수 없습니다', '「${req.h!.name}」은(는) 다른 클라우드 계정의 맵입니다. 그 맵을 만든 계정으로 로그인하거나 다른 이름으로 저장하세요. 편집 내용은 그대로 있습니다.', const [
        Btn('취소', 'cancel'),
        Btn('다른 이름으로 저장', 'saveas'),
        Btn('다른 계정으로 로그인…', 'switch', kind: BtnKind.primary, start: true),
      ]);
      if (again == 'saveas') return _isCurrent(s) && await _saveAsNow(s, true);
      if (again != 'switch' || !_isCurrent(s)) return false;
    }
  }

  Future<String?> _info(String title, String body) => h.ask(title, body, const [Btn('확인', 'ok', kind: BtnKind.primary, start: true)]);

  /// 피커 호출(사용자 동작 안에서 바로 — 밀린 저장을 기다리지 않는다). 취소면 null, 그 밖 오류는 안내
  Future<T?> _pick<T>(Future<T?> Function() f) async {
    _ops++;
    try {
      return await f();
    } catch (e) {
      await _info('파일 창을 열지 못했습니다', fa.wording.pickerError(e));
      return null;
    } finally {
      _ops--;
    }
  }

  int _ops = 0; // 피커·다른 이름 저장(목적지 고르기~쓰기)이 진행 중

  /// 파일 작업 중(문서 전환·피커·다른 이름 저장) — OS에서 연 파일은 끝날 때까지 기다린다
  bool get working => _transition != null || _ops > 0;

  /// 저장 목적지 고르기(다른 이름 저장·첫 저장·백업 사본 공통): 폴더를 고르고 이름을 입력받는다. 이 단계에서는 파일을 만들지도
  /// 바꾸지도 않는다(새 이름은 쓰기 구간에서 만든다). 같은 이름이 있으면 — 지금 파일이어도 — 먼저 묻고 기본은 다른 이름.
  /// 기존 파일 덮어쓰기: 명시 선택 → 기존 바이트 읽기 → 재확인(쓰기 직전 다시 비교). 지금 파일 덮어쓰기 = 일반 저장(충돌 검사).
  /// preset: 폴더를 다시 고르지 않고 이 폴더·이름으로(쓰기 직전에 같은 이름이 생긴 경우). forbid: 목적지로 쓸 수 없는 파일
  Future<_Dest?> _chooseDest(String defaultName, {FileHandle? current, FileHandle? forbid, DirHandle? preset, DirHandle? into, String ext = 'md'}) async {
    final dir = preset ?? into ?? await _pick(fa.pickDir);
    if (dir == null) return null;
    var name = defaultName;
    var ask1 = preset == null; // preset이면 이름 입력 없이 바로 같은 이름 확인부터
    for (;;) {
      if (ask1) {
        final input = await h.askText('저장할 파일 이름', '「${dir.name}」 폴더에 저장합니다. 같은 이름의 파일이 있으면 덮어쓰지 않고 먼저 묻습니다.', name, '저장');
        if (input == null) return null;
        final n = fileNameFrom(input, ext: ext);
        if (n == null) {
          h.toast('파일 이름을 입력하세요.');
          continue;
        }
        name = n;
      }
      ask1 = true;
      FileHandle? ex;
      try {
        ex = await fa.existing(dir, name);
      } catch (e) {
        // 클라우드 목록을 못 받음(연결·로그인): 이름 문제가 아니므로 다시 묻지 않고 멈춘다
        if (dir is CloudDir) {
          await _info('클라우드에 저장하지 못했습니다', '${_cloudWhy(e)} 편집 내용은 그대로 있습니다.');
          return null;
        }
        await _info('이 이름은 쓸 수 없습니다', '「$name」: ${errName(e)}. 다른 이름을 고르세요.');
        continue;
      }
      if (ex == null) return _Dest(fresh: (dir: dir, name: name));
      final bool? cur = current != null ? await fa.sameEntry(ex, current) : false;
      final bool? bad = forbid != null ? await fa.sameEntry(ex, forbid) : false;
      if (bad != false || cur == null) {
        await _info(
          '이 파일에는 쓸 수 없습니다',
          bad == true ? '「$name」은(는) 백업과 다른 원본입니다. 원본은 사본 위치로 고를 수 없습니다. 원본과 백업은 그대로입니다.' : '「$name」이(가) 어떤 파일인지 확인하지 못했습니다. 아무것도 쓰지 않았습니다. 다른 이름을 고르세요.',
        );
        continue;
      }
      final isCur = cur == true;
      final c = await h.ask(
        '같은 이름의 파일이 이미 있습니다',
        isCur ? '「$name」은(는) 지금 열려 있는 파일입니다. 덮어쓰면 그냥 저장과 같습니다(다른 앱이 바꿨으면 먼저 묻습니다).' : '「$name」이(가) 이미 있습니다. 다른 이름을 쓰거나, 확인한 뒤 덮어쓸 수 있습니다.',
        [
          const Btn('취소', 'cancel'),
          Btn(isCur ? '덮어쓰기' : '덮어쓰기…', 'overwrite', kind: BtnKind.danger),
          const Btn('다른 이름', 'rename', kind: BtnKind.primary, start: true),
        ],
      );
      if (c == 'rename') continue;
      if (c != 'overwrite') return null;
      if (isCur) return _Dest(h: current, current: true); // 비패키지 검사는 _saveTo가 쓰기 직전에
      Uint8List before;
      try {
        before = await fa.readBytes(ex);
      } catch (_) {
        await _info('기존 파일을 읽지 못했습니다', '「$name」을(를) 읽지 못해 덮어쓰지 않았습니다. 다른 이름을 고르세요.');
        continue;
      }
      // .whmind는 패키지가 아닌 기존 파일(가져온 .md 원본 등, 빈 파일 포함)을 덮지 않는다 — 가져오기 원본 보호가 백업 복구 뒤에도 유지.
      // 지금 파일 덮어쓰기는 _saveTo가 같은 검사를 한다
      if (ext == m.whmindExt && !m.looksLikeWhmind(before)) {
        await _info('이 파일에는 쓸 수 없습니다', '「$name」은(는) .whmind 파일이 아닙니다(마크다운 원본 등). 덮어쓰지 않았습니다. 다른 이름을 고르세요.');
        continue;
      }
      if (!await _confirmDanger('「$name」을(를) 덮어쓸까요?', '그 파일의 지금 내용은 사라지고 되돌릴 수 없습니다. 쓰기 직전에 내용이 그대로인지 한 번 더 확인합니다.', '덮어쓰기')) return null;
      return _Dest(h: ex, expect: before);
    }
  }

  /// 목적지에 쓰기(확인·생성·쓰기를 한 흐름에서. 다중 인스턴스는 앱 단일 실행 잠금이라 이 인스턴스만 쓴다):
  /// - 새 이름: 여기서 만들고(create), 받은 핸들이 비어 있지 않으면(그 사이 외부 앱이 만듦) exists — 「같은 이름」 흐름으로
  /// - 덮어쓰기: 쓰기 직전 바이트가 확인 때와 다르면 changed
  /// - before: 확인을 다 통과한 뒤 쓰기 직전에 할 일(목적지 백업 보존 등). false면 skipped(쓰지 않음)
  /// - 쓰기 실패: 아무것도 지우지 않는다(앱이 만든 빈 파일인지 안전하게 증명할 수 없다 — 빈 파일이 남을 수 있음)
  /// then: 쓰기 성공 뒤 할 일(연결 기록 등)
  Future<({_Write r, FileHandle? h, Object? err})> _writeDest(
    _Dest d,
    Uint8List bytes, {
    Future<bool> Function(FileHandle h)? before,
    Future<void> Function(FileHandle h)? then,
  }) async {
    var fh = d.h;
    if (d.fresh != null) {
      try {
        fh = await fa.create(d.fresh!.dir, d.fresh!.name);
      } catch (e) {
        return (r: _Write.failed, h: null, err: e);
      }
    }
    final target = fh!;
    // 새 이름은 비어 있어야, 덮어쓰기는 확인 때 바이트 그대로여야 쓴다
    Future<_Write?> unchanged() async {
      Uint8List? now;
      try {
        now = await fa.readBytes(target);
      } catch (_) {
        now = null;
      }
      if (d.fresh != null) return now != null && now.isEmpty ? null : (now != null ? _Write.exists : _Write.failed);
      if (d.expect != null && (now == null || !equalBytes(now, d.expect!))) return _Write.changed;
      return null;
    }

    final r0 = await unchanged();
    if (r0 != null) return (r: r0, h: null, err: null);
    if (before != null && !await before(target)) return (r: _Write.skipped, h: null, err: null);
    // before(저장소 작업)를 기다리는 동안 외부 앱이 바꿨을 수 있다 — 쓰기 직전 다시 확인
    final r1 = await unchanged();
    if (r1 != null) return (r: r1, h: null, err: null);
    try {
      await fa.writeBytes(target, bytes);
    } catch (e) {
      return (r: isDamaged(e) ? _Write.damaged : _Write.failed, h: target, err: e);
    }
    if (then != null) await then(target);
    return (r: _Write.ok, h: target, err: null);
  }

  Future<void> _destProblem(String name) => _info('그 사이 파일이 바뀌었습니다', '「$name」의 내용이 확인한 뒤 바뀌어 덮어쓰지 않았습니다. 편집 내용은 그대로입니다.');

  /// 앱 플랫폼 제자리 쓰기가 실패하고 원래 내용으로 되돌리지도 못했을 때(웹에는 없는 경우)
  static String _damaged(String name) => '편집 내용은 그대로 있습니다. 「$name」에 쓰다가 실패했고 원래 내용으로 되돌리지 못해 그 파일이 손상됐을 수 있습니다. 다른 이름으로 저장해 편집을 먼저 지키세요.';

  Future<Uint8List?> _readOrNull(FileHandle fh) async {
    try {
      return await fa.readBytes(fh);
    } catch (_) {
      return null;
    }
  }

  static const _failFresh = '편집 내용은 그대로 있습니다. 덮어쓰려던 기존 파일은 바뀌지 않았습니다. 새 이름으로 고른 경우 그 이름으로 빈 파일이 남아 있을 수 있습니다(앱이 지우지 않습니다). 다시 시도하거나 다른 위치에 저장하세요.';

  Future<bool> _saveAsNow(DocSession s, [bool inChain = false, DirHandle? into]) async {
    _ops++;
    try {
      return await _saveAsBody(s, inChain, into);
    } finally {
      _ops--;
    }
  }

  Future<bool> _saveAsBody(DocSession s, bool inChain, [DirHandle? into]) async {
    Future<bool> run(Future<bool> Function() f) => inChain ? f() : _serial(f);
    final cur = _handles[s];
    final root = s.tree;
    final ext = _extOf(s);
    final name = cur != null ? cur.name : suggestedName(root.virtual ? (s.untitled ? '' : s.name) : splitDecoText(root.title).title, ext: ext);
    final d = await _chooseDest(name, current: cur, forbid: _importedFrom[s], into: into, ext: ext);
    if (d == null) return false; // 취소: 내용·선택·「저장 안 됨」 그대로
    if (d.current) return run(() => _saveTo(_capture(s, cur)));
    return run(() => _saveAsTo(_capture(s, cur), d));
  }

  // 새 목적지(현재 파일 아님)에 쓰기. 성공했을 때만 세션이 새 파일로 바뀐다(원래 파일은 그대로). req.h는 쓰지 않는다(목적지는 d)
  Future<bool> _saveAsTo(_Req req, _Dest d) async {
    final s = req.s;
    _begin();
    var ok = false;
    try {
      final bytes = req.bytes;
      final w = await _writeDest(
        d,
        bytes,
        then: (fh) async {
          s.markSaved(bytes, req.rev);
          _autoHold[s] = null; // 새 파일로 저장했으면 자동 저장 다시
          s.rename(baseName(fh.name));
          _handles[s] = fh;
          if (!d.current) await _relinkDir(s, d);
          _detached[s] = null;
          _linking[s] = true;
          if (await _remember(s, fh)) {
            _linking[s] = null;
            backup(s); // 연결이 생겼으니 백업을 파일 문서로 다시(첫 화면 목록에서 빠진다)
          }
        },
      );
      switch (w.r) {
        case _Write.exists:
          // 새 이름을 정한 뒤 그 이름에 파일이 생김 → 덮어쓰지 않고 「같은 이름」 확인부터 다시
          final d2 = await _chooseDest(d.fresh!.name, current: _handles[s], preset: d.fresh!.dir, forbid: _importedFrom[s], ext: _extOf(s));
          if (d2 == null) return false;
          if (d2.current) return ok = await _saveTo(_capture(s, _handles[s]!));
          return ok = await _saveAsTo(_capture(s, req.h), d2);
        case _Write.changed:
          await _destProblem(d.name);
          return false;
        case _Write.failed:
          final err = w.err;
          if (err != null && (d.fresh?.dir is CloudDir || d.h is CloudFile)) {
            if (errName(err) == 'NotAllowedError') {
              await _info('클라우드에 저장하지 못했습니다', '${_cloudWhy(err)} 편집 내용은 그대로 있습니다.');
              return false;
            }
            final retry = errName(err) == networkError;
            final c = await _failDialog('${_cloudWhy(err)} 편집 내용은 그대로 있습니다.', retry);
            // 새 클라우드 맵은 같은 핸들(같은 생성 id)로 — 앞 요청이 서버에선 만들어졌어도 이어서 저장된다
            final again = w.h is CloudFile && (w.h! as CloudFile).id == null ? _Dest(h: w.h) : d;
            if (c == 'retry') return ok = await _saveAsTo(_capture(s, req.h), again);
            if (c == 'saveas' && _isCurrent(s)) return ok = await _saveAsNow(s, true);
            return false;
          }
          final c = await _failDialog(_failFresh);
          // 다시 시도도 목적지 확인(존재·바이트)을 처음부터 다시 거친다
          if (c == 'retry') return ok = await _saveAsTo(_capture(s, req.h), d);
          if (c == 'saveas' && _isCurrent(s)) return ok = await _saveAsNow(s, true);
          return false;
        case _Write.damaged:
          // 다시 시도: 이 앱이 쓰다 만 지금 바이트를 확인한 덮어쓰기로(그 사이 또 바뀌면 「그 사이 파일이 바뀌었습니다」)
          final now = await _readOrNull(w.h!);
          final c = await _failDialog(_damaged(d.name));
          if (c == 'retry') return ok = await _saveAsTo(_capture(s, req.h), now != null ? _Dest(h: w.h, expect: now) : d);
          if (c == 'saveas' && _isCurrent(s)) return ok = await _saveAsNow(s, true);
          return false;
        case _Write.skipped:
        case _Write.ok:
          break;
      }
      _failed = false;
      h.welcomeChanged();
      refresh();
      _afterSave(s, req.rev);
      return ok = true;
    } finally {
      _end(ok);
    }
  }

  /// 파일 ↔ 문서 id를 하나로: 같은 파일을 가리키던 다른 문서 기록은 지우고, 그 문서의 백업은
  /// 「복구할 수 있는 새 맵」으로 옮겨 보존한다. 그 백업을 읽지 못하면 기록을 지우지 않는다. 실패하면 상단 바 경고
  /// 다른 이름 저장 뒤 그림 폴더 기록(C5): 새로 만든 파일이면 고른 저장 위치 폴더가 곧 문서 폴더, 기존 파일 덮어쓰기면 폴더를 모르니 비운다.
  /// 그림 참조가 있는데 폴더가 바뀌었을 수 있으면 안내(그림은 옮기지 않는다)
  /// 다른 이름 저장 대상 확장자(세션 형식에 따라)
  static String _extOf(DocSession s) => s is WhSession ? 'whmind' : 'md';

  Future<void> _relinkDir(DocSession s, _Dest d) async {
    final dir = d.fresh?.dir;
    try {
      await store.putDocDir(s.docId, dir == null ? null : fa.dirToRecord(dir));
    } catch (_) {} // 기록 실패: 다음 그림 때 다시 묻는다
    // .whmind는 그림이 파일 안(resources/)에 함께 간다
    if (s is! WhSession && fa.imagesSupported && _hasLocalImage.hasMatch(s.text)) {
      h.toast('그림(assets/ 등)은 옮기지 않았습니다 — 원래 폴더와 다른 곳에 저장했다면 그림이 보이지 않습니다');
    }
  }

  static final _hasLocalImage = RegExp(r'!\[[^\]]*\]\((?!<?[a-zA-Z][a-zA-Z0-9+.-]*:)');

  Future<bool> _remember(DocSession s, FileHandle fh) async {
    try {
      await store.putDoc(DocRec(docId: s.docId, handle: fh, lastOpenedAt: now()));
      for (final other in await docIdsFor(store, fa, fh)) {
        if (other == s.docId) continue;
        Backup? b;
        try {
          b = await store.getBackup(other);
        } catch (_) {
          continue; // 읽지 못한 백업은 지우지도 옮기지도 않는다
        }
        if (b != null) {
          await store.putBackup({...b, 'docId': randomUuid(), 'untitled': true, 'name': '${baseName(fh.name)} 이전 백업'});
          await store.deleteBackup(other);
        }
        await store.deleteDoc(other);
        await store.removeRecent(other);
      }
      await store.touchRecent(Recent(docId: s.docId, name: fh.name, handle: fh, openedAt: now()));
      _linkFailed = false;
      return true;
    } catch (_) {
      _linkFailed = true;
      return false;
    }
  }

  // ---------- 열기·새 맵 ----------
  /// 미저장 상태에서 다른 파일·새 맵: 저장 · 변경 버리기… · 취소. 넘어가도 되면 true(전환 잠금 안에서 부른다)
  Future<bool> confirmLeave() async {
    final s = h.session();
    if (s == null || (!s.dirty && !h.hasDraft() && !(s.untitled && s.text.isNotEmpty))) return true;
    final live = liveSaves?.call(s) ?? false;
    if (live && !h.hasDraft()) {
      // 실시간 맵: 확정한 편집은 이미 실시간 편집 — 기록에 써 두고 떠난다(연결되면 보낸다, 문서 백업도 남아 있다)
      await liveFlush?.call();
      return true;
    }
    final c = await h.ask('저장하지 않은 변경이 있습니다', '「$fileName」의 변경을 저장할까요? 저장하지 않으면 변경이 사라집니다.', const [
      Btn('취소', 'cancel'),
      Btn('변경 버리기…', 'discard', kind: BtnKind.danger),
      Btn('저장', 'save', kind: BtnKind.primary, start: true),
    ]);
    if (c == 'save') {
      // 적용 전 메모는 파일에 들어가지 않는다 → 먼저 적용(거부되면 드로어를 연 채 멈춤)
      if (!h.applyNote()) return false;
      final before = _s;
      final ok = await save();
      // 저장 중 충돌에서 「파일 다시 열기」로 문서가 바뀌었으면 그 문서에 머문다(다음 파일로 넘어가지 않는다)
      if (!identical(h.session(), before)) return false;
      return ok && (live || !_s.dirty) && !h.hasDraft(); // 실시간: 아직 못 보낸 편집은 기록에 남아 있다
    }
    if (c != 'discard') return false;
    // 버리기 전에 지금 상태(적용 전 입력 포함)를 백업하고, 백업이 실패한 상태면 문구로 알린다
    backup(s);
    final kept = await backupDone(s.docId);
    final body = !kept || _linkFailed ? fa.wording.discardLost : fa.wording.discardKept;
    return _confirmDanger('저장하지 않은 변경을 버릴까요?', body, '버리기');
  }

  /// ⌘O·파일 메뉴·첫 화면
  Future<bool> open() {
    if (!fa.supported()) return Future.value(false);
    return _exclusive(() async {
      if (!await confirmLeave()) return false;
      final fh = await _pick(fa.pickOpen);
      if (fh == null) return false; // 피커 취소: 현재 문서 그대로(백업도 그대로)
      return _openHandle(fh);
    });
  }

  /// OS에서 연 파일: ⌘O와 같은 확인·백업·가져오기 경로, 피커만 없이. 권한은 OS가 열 때 준 것
  Future<bool> openFromOS(FileHandle fh) {
    if (!fa.supported() || !active) return Future.value(false);
    return _exclusive(() async {
      if (!await confirmLeave()) return false;
      return _openHandle(fh);
    });
  }

  /// 최근 파일 행: 권한(행 클릭 안에서 요청) → 열기. 파일이 없으면 missing
  Future<RecentOpen> openRecent(Recent r) async {
    var missing = false;
    final ok = await _exclusive(() async {
      if (!await confirmLeave()) return false;
      Perm perm;
      try {
        perm = await fa.permission(r.handle, write: false, request: true);
      } catch (e) {
        h.toast('「${r.name}」 권한을 확인하지 못했습니다(${errName(e)}).');
        return false;
      }
      if (perm != Perm.granted) {
        if (r.handle is CloudFile) return await _cloudUnreachable([r.docId], r.name, const AccessError('NotAllowedError')) == CloudOpen.fallbackCopy;
        h.toast('「${r.name}」을(를) 읽을 권한이 없습니다. 다시 눌러 권한을 허용하세요.');
        return false;
      }
      try {
        await fa.readBytes(r.handle);
      } catch (e) {
        if (isNotFound(e)) {
          await _orphanBackup(r.docId, r.name);
          return !(missing = true);
        }
        if (r.handle is CloudFile) return await _cloudUnreachable([r.docId], r.name, e) == CloudOpen.fallbackCopy;
        h.toast('「${r.name}」을(를) 읽지 못했습니다(${errName(e)}).');
        return false;
      }
      return _openHandle(r.handle);
    });
    return missing ? RecentOpen.missing : (ok ? RecentOpen.opened : RecentOpen.notOpened);
  }

  /// 첫 화면 클라우드 목록의 맵을 연다(⌘O와 같은 확인·백업 경로, 피커 없이). 닿지 못하면 이 기기의 백업을 새 맵으로 열 수 있게
  Future<CloudOpen> openCloud(CloudFile f) {
    return _exclusiveOr(CloudOpen.failed, () async {
      if (!await confirmLeave()) return CloudOpen.cancelled;
      try {
        await fa.readBytes(f);
      } catch (e) {
        List<String> ids;
        try {
          ids = await docIdsFor(store, fa, f);
        } catch (_) {
          ids = const [];
        }
        if (isNotFound(e)) {
          // 최근 파일과 같게: 다시 닿을 수 없는 맵의 백업은 「복구할 수 있는 새 맵」으로
          var moved = false;
          for (final id in ids) {
            moved = await _orphanBackup(id, f.name) || moved;
          }
          await _info('클라우드 맵을 찾을 수 없습니다', '「${f.name}」이(가) 클라우드에 없습니다. 다른 기기에서 지웠을 수 있습니다.${moved ? ' 이 기기의 편집 백업은 홈의 「복구할 수 있는 새 맵」에 있습니다.' : ''}');
          return CloudOpen.failed;
        }
        return _cloudUnreachable(ids, f.name, e);
      }
      return await _openHandle(f) ? CloudOpen.opened : CloudOpen.failed;
    });
  }

  /// 클라우드에 닿지 못함(연결·로그인·다른 계정): 이 기기에 남은 그 맵의 편집 백업이 있으면 새 맵으로 열자고 한다(클라우드 맵은 그대로).
  /// 원격 바이트 없이 동작한다. 전환 잠금 안에서, confirmLeave 뒤에 부른다
  Future<CloudOpen> _cloudUnreachable(List<String> docIds, String name, Object e) async {
    final why = errName(e) == 'NotAllowedError' ? '로그인이 끝났거나 다른 클라우드 계정의 맵입니다.' : _cloudWhy(e);
    for (final id in docIds) {
      Backup? b;
      try {
        b = await store.getBackup(id);
      } catch (_) {
        continue;
      }
      if (b == null || b['untitled'] == true) continue;
      final c = await h.ask('클라우드 맵을 열지 못했습니다', '「$name」: $why 이 기기에 이 맵의 편집 백업이 남아 있어 새 맵으로 열 수 있습니다. 클라우드 맵은 바뀌지 않습니다.', const [
        Btn('취소', 'cancel'),
        Btn('백업을 새 맵으로 열기', 'open', kind: BtnKind.primary, start: true),
      ]);
      if (c != 'open') return CloudOpen.cancelled;
      final nb = <String, Object?>{...b, 'docId': randomUuid(), 'untitled': true, 'name': '${baseName(name)} 백업'};
      try {
        await store.putBackup(nb);
        await store.deleteBackup(id);
      } catch (_) {
        await _info('백업을 옮기지 못했습니다', '「$name」의 백업은 그대로 있습니다. 다시 시도하세요.');
        return CloudOpen.failed;
      }
      h.welcomeChanged();
      await _leaveCurrent();
      // restoreUntitled와 같은 세션 선택(.md 모드 백업은 원문 세션으로)
      final DocSession s = nb['v'] == 2 || whmindMode ? WhSession.blank(docId: nb['docId'] as String) : newSession(null, nb['docId'] as String);
      await h.load(s);
      await _apply(s, nb);
      refresh();
      return CloudOpen.fallbackCopy;
    }
    await _info('클라우드 맵을 열지 못했습니다', '「$name」: $why');
    return CloudOpen.failed;
  }

  /// 상단 바·파일 메뉴 「홈」: 저장 안 된 변경을 묻고(저장·버리기), 백업을 끝낸 뒤 true — 컨트롤러가 첫 화면으로 바꾼다
  Future<bool> leaveToWelcome() => _exclusive(() async {
    if (!await confirmLeave()) return false;
    await _leaveCurrent();
    _failed = false;
    return true;
  });

  /// 최근 파일이 사라짐: 그 문서의 백업은 파일로 다시 닿을 수 없으므로
  /// 첫 화면 「복구할 수 있는 새 맵」으로 옮긴다(「<이름> 백업」). 읽거나 옮기지 못하면 그대로 둔다(지우지 않는다)
  Future<bool> _orphanBackup(String docId, String name) async {
    try {
      final b = await store.getBackup(docId);
      if (b == null || b['untitled'] == true) return false;
      await store.putBackup({...b, 'docId': randomUuid(), 'untitled': true, 'name': '${baseName(name)} 백업'});
      await store.deleteBackup(docId);
      h.welcomeChanged();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 백업·연결 정보를 다루지 못할 때: 그래도 열지 묻는다(조용히 건너뛰지 않는다). 열면 이 편집의 백업은 새 키(첫 화면
  /// 「복구할 수 있는 새 맵」에 나옴)로 쓰고, 읽지 못한 기존 백업은 건드리지 않는다
  Future<bool> _storeTrouble(String what) async {
    final c = await h.ask(fa.wording.storeTroubleTitle, '$what 복구할 편집이 있는지 지금은 알 수 없습니다. 그래도 열면 이 편집의 백업은 홈의 「복구할 수 있는 새 맵」에 남고, 파일과 기존 백업은 바뀌지 않습니다.', const [
      Btn('취소', 'cancel', start: true),
      Btn('그래도 열기', 'open'),
    ]);
    return c == 'open';
  }

  /// 파일의 문서 id: 같은 파일의 기록이 있으면 그것(옛 기록이 둘 이상이면 백업이 있는 쪽 — remember가 다음에 하나로 합친다),
  /// 없으면 새 id를 바로 기록한다. 연결 정보를 읽거나 기록하지 못하면 storeOk=false(호출부가 알리고 고르게 한다)
  Future<({String docId, bool storeOk})> _resolveDoc(FileHandle fh) async {
    List<String> ids;
    try {
      ids = await docIdsFor(store, fa, fh);
    } catch (_) {
      return (docId: randomUuid(), storeOk: false);
    }
    String? found;
    for (final id in ids) {
      if (found == null) {
        found = id;
        continue;
      }
      Backup? b;
      try {
        b = await store.getBackup(id);
      } catch (_) {
        b = null;
      }
      if (b != null) found = id;
    }
    if (found != null) return (docId: found, storeOk: true);
    final docId = randomUuid();
    try {
      await store.putDoc(DocRec(docId: docId, handle: fh, lastOpenedAt: now()));
    } catch (_) {
      return (docId: docId, storeOk: false);
    }
    return (docId: docId, storeOk: true);
  }

  Future<bool> _openHandle(FileHandle fh, {DocSession? reopen, List<Editing>? drafts, bool inChain = false}) async =>
      await _openInto(fh, reopen: reopen, drafts: drafts, inChain: inChain) != null;

  /// 파일을 연다. 성공하면 연 세션. skipBackup: 백업을 찾지 않는다(백업 사본 — 목적지의 기존 백업은 미리 보존했다).
  /// 백업을 읽지 못해 「그래도 열기」면 백업을 새 키로 쓴다(읽지 못한 기존 백업은 건드리지 않고, 새 키는 첫 화면 복구 목록에)
  Future<DocSession?> _openInto(FileHandle fh, {DocSession? reopen, List<Editing>? drafts, bool inChain = false, bool skipBackup = false}) async {
    Uint8List bytes;
    Decoded d;
    var whmind = false;
    try {
      bytes = await fa.readBytes(fh);
      // .whmind(zip) — md로 해석하지 않는다
      whmind = looksLikeZip(bytes);
      d = whmind ? const Decoded(text: '', eol: '\n', bom: false) : decode(bytes);
    } catch (e) {
      final msg = e is DecodeError ? e.message : '파일을 읽지 못했습니다';
      await _info('이 파일을 열 수 없습니다', '「${fh.name}」: $msg. 파일은 바뀌지 않았습니다.');
      return null;
    }
    final mc = d.mixedCounts;
    if (d.eol == 'mixed' && mc != null) {
      final c = await h.ask('이 파일은 줄바꿈 형식이 섞여 있습니다', mixedNotice(lf: mc.lf, crlf: mc.crlf), const [
        Btn('취소', 'cancel'),
        Btn('파일 열기', 'open', kind: BtnKind.primary, start: true),
      ]);
      if (c != 'open') return null;
    }
    String docId; // 백업 키
    var linked = true;
    if (reopen != null) {
      docId = reopen.docId;
    } else {
      final rd = await _resolveDoc(fh);
      docId = rd.docId;
      if (!rd.storeOk) {
        if (!await _storeTrouble('파일과 백업의 연결 정보를 읽거나 기록하지 못했습니다.')) return null;
        linked = false;
        docId = randomUuid();
      }
    }
    Backup? b;
    if (reopen == null && !skipBackup && linked) {
      try {
        b = await store.getBackup(docId);
      } catch (_) {
        if (!await _storeTrouble('백업을 읽지 못했습니다.')) return null;
        // 읽지 못한 백업은 그 키로 지우거나 덮지 않는다 → 백업 키만 새로
        docId = randomUuid();
        linked = false;
      }
    }
    // .whmind: 비교 기준은 파일 트리를 내보낸 글(백업 'text'와 같은 방식)
    WhSession? wh;
    if (whmind) {
      try {
        wh = WhSession.open(bytes, name: baseName(fh.name), docId: docId);
      } on PackageError catch (e) {
        await _info('이 파일을 열 수 없습니다', '「${fh.name}」: ${e.message}. 파일은 바뀌지 않았습니다.');
        return null;
      }
    }
    final curText = wh != null ? wh.text : d.text;
    if (b != null && !(_editing(b)?.isNotEmpty ?? false) && await (liveResumes?.call(fh) ?? Future.value(false))) b = null;
    Backup? restore;
    if (b != null && ((wh != null ? b['content'] != m.encodeContent(wh.t.doc) : b['text'] != curText) || (_editing(b)?.isNotEmpty ?? false))) {
      final when = koWhen((b['savedAt'] as num).toInt());
      if (await hashBytes(bytes) == b['baseHash']) {
        final c = await h.ask('저장하지 않은 편집이 있습니다', '$when${fa.wording.restoreAfterWhen}', const [
          Btn('백업 버리기…', 'discard', kind: BtnKind.danger),
          Btn('복구', 'restore', kind: BtnKind.primary, start: true),
        ]);
        if (c == 'restore') {
          restore = b;
        } else if (c == 'discard') {
          if (!await _confirmDanger('백업한 편집을 버릴까요?', '버리면 되돌릴 수 없습니다. 파일은 바뀌지 않습니다.', '백업 버리기')) return null;
          _enqueue(docId, const _Op.del());
        } else {
          return null;
        }
      } else {
        // 백업 뒤 파일도 바뀜: 어느 쪽도 자동으로 덮지 않는다
        final c = await h.ask('백업한 편집이 있는데, 그 뒤 파일도 바뀌었습니다', '어느 쪽도 자동으로 덮어쓰지 않습니다.', const [
          Btn('백업 버리기…', 'discard', kind: BtnKind.danger),
          Btn('파일 열기 (백업 유지)', 'keep'),
          Btn('백업을 다른 이름으로 저장', 'saveas', kind: BtnKind.primary, start: true),
        ]);
        if (c == 'discard') {
          if (!await _confirmDanger('백업한 편집을 버릴까요?', '버리면 되돌릴 수 없습니다. 파일은 바뀌지 않습니다.', '백업 버리기')) return null;
          _enqueue(docId, const _Op.del());
        } else if (c == 'keep') {
          // 이 파일 편집이 백업을 덮지 않게 「복구할 수 있는 새 맵」으로 옮겨 둔다(미확정 입력·형식 포함)
          try {
            await store.putBackup({...b, 'docId': randomUuid(), 'untitled': true, 'name': '${baseName(fh.name)} 백업'});
            await store.deleteBackup(docId);
          } catch (_) {
            await _info('백업을 옮기지 못했습니다', '백업은 그대로 두었습니다. 이 파일을 열지 않았습니다.');
            return null;
          }
          h.welcomeChanged();
        } else if (c == 'saveas') {
          return await _backupCopy(fh, d, b) ? _s : null;
        } else {
          return null;
        }
      }
    }
    // .whmind 모드에서 .md는 가져오기: 새(저장 안 한) .whmind 문서로 열고 원본 .md는 건드리지 않는다.
    // 백업 복구를 골랐으면 백업 글을 가져온다. 가져오기 준비가 끝난 뒤에 지금 문서를 떠난다
    if (wh == null && whmindMode) {
      return _importInto(fh, restore != null ? '${restore['text'] ?? ''}' : d.text, inChain: inChain, drafts: restore == null ? null : _editing(restore));
    }
    await _leaveCurrent(inChain);
    final DocSession s = wh ?? openSession(bytes, name: baseName(fh.name), docId: docId);
    _handles[s] = fh;
    if (!linked && reopen == null) _detached[s] = true;
    _failed = false;
    await h.load(s);
    // 복구는 입력을 받기 전에(같은 작업 안에서) 끝낸다 → 그 뒤 기록(docs·최근)을 기다린다
    if (restore != null) await _apply(s, restore);
    if (drafts != null && drafts.isNotEmpty) h.restoreDrafts(drafts);
    backup(s);
    if (linked) {
      await _remember(s, fh);
    } else {
      _linkFailed = true;
    }
    h.welcomeChanged();
    refresh();
    return s;
  }

  /// .md 가져오기: 트리로 옮긴 새 문서(파일 연결 없음, 저장하면 .whmind 다른 이름 저장). 원본은 다른 이름 저장의 목적지로 고를 수 없다.
  /// 그림: 경로로 읽을 수 있는 플랫폼(Windows·Linux)만 지금 옮기고, 못 옮긴 그림은 원래 링크로 남기고 알린다
  Future<DocSession?> _importInto(FileHandle fh, String text, {bool inChain = false, List<Editing>? drafts}) async {
    final dir = fa.knownParent(fh);
    final MdImport r;
    try {
      r = await importMarkdown(text, baseName(fh.name), split: (t) {
        // 앱 꾸밈 꼴이 아닌 주석(모르는 키·잘못된 값·손상)은 필드로 옮기면 잃으니 제목 글자로 둔다
        final x = decoOf(t);
        if (x == null) return (title: t, style: null, boundary: null, summary: null);
        return (title: x.title, style: styleOf(x.deco, null), boundary: x.deco.boundary, summary: x.deco.summary);
      }, readImage: dir == null ? null : (segs) => Assets(fa).read(dir, segs).catchError((Object _) => null));
    } catch (e) {
      await _info('이 파일을 가져올 수 없습니다', '「${fh.name}」: ${errName(e)}. 파일은 바뀌지 않았습니다.');
      return null;
    }
    await _leaveCurrent(inChain);
    final s = WhSession(TreeSession(r.doc, name: baseName(fh.name), untitled: true, savedNow: false), resources: {...r.resources});
    _importedFrom[s] = fh;
    _failed = false;
    await h.load(s);
    // 옛 md 백업을 복구해 가져오면 미확정 입력(초안)도 트리 위치로 옮겨 되살린다
    if (drafts != null && drafts.isNotEmpty) h.restoreDrafts(draftsToTree(text, baseName(fh.name), s, drafts));
    backup(s);
    h.welcomeChanged();
    refresh();
    h.toast(r.missingImages.isEmpty
        ? '「${fh.name}」을(를) 새 형식으로 가져왔습니다. 저장하면 .whmind 파일로 저장합니다(원본 .md는 그대로).'
        : '「${fh.name}」을(를) 가져왔습니다. 그림 ${r.missingImages.length}개는 옮기지 못해 원래 링크로 남았습니다.');
    return s;
  }

  /// 가져온 문서의 원본(.md) — 다른 이름 저장 목적지로 고를 수 없다
  final _importedFrom = Expando<FileHandle>();

  /// 목적지 파일에 연결된 다른 문서의 백업을 「복구할 수 있는 새 맵」으로 옮긴다. 읽지 못하면 false
  Future<bool> _preserveBackupsOf(FileHandle fh) async {
    try {
      for (final id in await docIdsFor(store, fa, fh)) {
        final ob = await store.getBackup(id);
        if (ob == null) continue;
        await store.putBackup({...ob, 'docId': randomUuid(), 'untitled': true, 'name': '${baseName(fh.name)} 이전 백업'});
        await store.deleteBackup(id);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 「백업을 다른 이름으로 저장」: 원본 파일은 사본 위치로 쓰지 않는다. 목적지 확인(같은 이름·바이트)을 통과한 뒤 쓰기 직전에
  /// 목적지 파일의 기존 백업을 새 맵 복구로 보존하고(사본을 열 때 다른 백업 창이 이어지지 않게), 사본을 연 뒤 원래 초안이
  /// 정확히 그 사본 문서의 백업에 들어간 것을 확인한 다음에만 원래 백업을 지운다
  Future<bool> _backupCopy(FileHandle orig, Decoded d, Backup b) async {
    final v2 = b['v'] == 2;
    final ext = v2 ? 'whmind' : 'md';
    final dest = await _chooseDest(suggestedName('${baseName(orig.name)} (백업)', ext: ext), forbid: orig, ext: ext);
    if (dest == null) return false;
    final meta = b['meta'] as Map?;
    final Uint8List bytes;
    if (v2) {
      final tmp = WhSession.blank();
      if (!tmp.restore(b)) {
        await _info('백업을 읽지 못했습니다', '원본과 백업은 그대로입니다.');
        return false;
      }
      bytes = tmp.snapshotForSave().bytes;
    } else {
      bytes = encode(meta != null ? _metaFrom(meta) : d, b['text'] as String);
    }
    final w = await _writeDest(dest, bytes, before: _preserveBackupsOf);
    switch (w.r) {
      case _Write.skipped:
        await _info('목적지 파일의 백업을 확인하지 못했습니다', '「${dest.name}」에 연결된 백업을 읽지 못해 쓰지 않았습니다. 원본과 백업은 그대로입니다.');
        return false;
      case _Write.exists:
        await _info('그 사이 같은 이름의 파일이 생겼습니다', '「${dest.name}」에 쓰지 않았습니다. 원본과 백업은 그대로입니다. 다시 골라 주세요.');
        return false;
      case _Write.changed:
        await _destProblem(dest.name);
        return false;
      case _Write.failed:
        await _info('백업 사본을 저장하지 못했습니다', '원본과 백업은 그대로입니다. 새 이름으로 고른 경우 빈 파일이 남아 있을 수 있습니다. 다시 시도하거나 다른 위치를 고르세요.');
        return false;
      case _Write.damaged:
        await _info('백업 사본을 저장하지 못했습니다', '원본과 백업은 그대로입니다. 「${dest.name}」에 쓰다가 실패했고 원래 내용으로 되돌리지 못해 그 파일이 손상됐을 수 있습니다. 다른 위치를 고르세요.');
        return false;
      case _Write.ok:
        break;
    }
    final editing = _editing(b);
    final s2 = await _openInto(w.h!, drafts: editing, skipBackup: true);
    if (s2 == null) return false;
    // 정확히 그 사본 문서(s2)의 백업이 들어갔고, 원래 초안이 있었다면 그 백업에 초안이 있어야 지운다.
    // 쓴 직후 다른 앱이 사본을 바꿨으면 연 내용이 백업과 다르다 → 원래 백업은 남긴다
    var moved = identical(h.session(), s2) && s2.text == b['text'] && await backupDone(s2.docId);
    if (moved && editing != null && editing.isNotEmpty) {
      Backup? nb;
      try {
        nb = await store.getBackup(s2.docId);
      } catch (_) {
        nb = null;
      }
      moved = nb != null && (_editing(nb)?.isNotEmpty ?? false);
    }
    if (moved) {
      _enqueue(b['docId'] as String, const _Op.del());
      await backupIdle();
    } else {
      h.toast('사본 문서의 백업을 확인하지 못해 원래 백업도 남겨 두었습니다.');
    }
    return true;
  }

  /// 새 맵(첫 화면·파일 메뉴): 루트 제목 입력란을 바로
  Future<bool> newMap() => _exclusive(() async {
    if (!await confirmLeave()) return false;
    await _leaveCurrent();
    _failed = false;
    await h.load(whmindMode ? WhSession.blank(layout: h.newMapLayout()) : newSession());
    h.beginRootTitle();
    refresh();
    return true;
  });

  /// 첫 화면 「복구할 수 있는 새 맵」
  Future<bool> restoreUntitled(Backup b) => _exclusive(() async {
    if (!await confirmLeave()) return false;
    await _leaveCurrent();
    final DocSession s = b['v'] == 2 || whmindMode ? WhSession.blank(docId: b['docId'] as String) : newSession(null, b['docId'] as String);
    await h.load(s);
    await _apply(s, b);
    refresh();
    return true;
  });

  Future<void> discardUntitled(Backup b) async {
    if (!active) return; // 잠금이 없거나 다른 탭에 넘기는 중 — 저장소를 건드리지 않는다
    if (!await _confirmDanger('백업한 편집을 버릴까요?', '버리면 되돌릴 수 없습니다.', '백업 버리기')) return;
    if (!active) return; // 확인하는 사이 넘김이 시작됨
    _ops++; // 넘김 준비가 「파일 작업 중」으로 거절하게
    try {
      _enqueue(b['docId'] as String, const _Op.del());
      await backupIdle();
    } finally {
      _ops--;
    }
    h.welcomeChanged();
  }

  /// 첫 화면 「손상됐을 수 있는 파일의 원본 사본」 [원본 사본 다른 이름으로 저장]: 보관한 원래 바이트를 그대로(디코드·인코드 없이)
  /// 저장 목적지(폴더 + 이름 + 같은 이름 확인)에 쓴다. 사본은 지우지 않는다(버리기는 사용자가 따로)
  Future<bool> saveGuardCopy(WriteGuard g) async {
    if (!active) return false;
    _ops++;
    try {
      return await _saveGuardCopy(g);
    } finally {
      _ops--;
    }
  }

  Future<bool> _saveGuardCopy(WriteGuard g) async {
    Uint8List bytes;
    try {
      bytes = await store.guardBytes(g);
    } catch (e) {
      await _info('원본 사본을 읽지 못했습니다', '「${g.name}」의 원본 사본을 앱 저장소에서 읽지 못해 아무것도 쓰지 않았습니다(${errName(e)}). 사본은 그대로 두었습니다.');
      return false;
    }
    final dest = await _chooseDest(suggestedName('${baseName(g.name)} (원본 사본)'));
    if (dest == null) return false;
    final w = await _writeDest(dest, bytes);
    switch (w.r) {
      case _Write.exists:
        await _info('그 사이 같은 이름의 파일이 생겼습니다', '「${dest.name}」에 쓰지 않았습니다. 원본 사본은 그대로입니다. 다시 골라 주세요.');
        return false;
      case _Write.changed:
        await _info('그 사이 파일이 바뀌었습니다', '「${dest.name}」의 내용이 확인한 뒤 바뀌어 덮어쓰지 않았습니다. 원본 사본은 그대로입니다.');
        return false;
      case _Write.failed:
      case _Write.skipped:
        await _info('원본 사본을 저장하지 못했습니다', '원본 사본은 그대로입니다. 새 이름으로 고른 경우 빈 파일이 남아 있을 수 있습니다. 다시 시도하거나 다른 위치를 고르세요.');
        return false;
      case _Write.damaged:
        await _info('원본 사본을 저장하지 못했습니다', '원본 사본은 그대로입니다. 「${dest.name}」에 쓰다가 실패했고 원래 내용으로 되돌리지 못해 그 파일이 손상됐을 수 있습니다. 다른 위치를 고르세요.');
        return false;
      case _Write.ok:
        h.toast('「${dest.name}」에 원본 사본을 저장했습니다.');
        return true;
    }
  }

  /// 파일 메뉴 「.md로 내보내기…」: 지금 문서를 마크다운 파일 + 그 폴더의 assets/(그림)로. 지금 파일·저장 상태는 그대로.
  /// 관계선·떠 있는 토픽은 마크다운에 담기지 않는다(안내)
  Future<bool> exportMarkdown() async {
    final s = h.session();
    if (!active || s is! WhSession || !h.commitTitle()) return false;
    _ops++; // 내보내는 동안 파일 작업 중(OS 열기 등은 기다린다)
    try {
      return await _export(s);
    } finally {
      _ops--;
    }
  }

  Future<bool> _export(WhSession s) async {
    final dir = await _pick(fa.pickDir);
    if (dir == null) return false;
    final input = await h.askText('내보낼 마크다운 파일 이름', '「${dir.name}」 폴더에 .md 파일로 내보냅니다. 그림은 같은 폴더의 assets/에 함께 씁니다. 관계선은 마크다운에 담기지 않고, 떠 있는 토픽은 루트의 가지로 들어갑니다.',
        suggestedName(baseName(fileName.isEmpty ? s.name : fileName)), '내보내기');
    if (input == null) return false;
    final name = fileNameFrom(input, ext: 'md');
    if (name == null) {
      h.toast('파일 이름을 입력하세요.');
      return false;
    }
    final dest = await _chooseDest(name, preset: dir, ext: 'md');
    if (dest == null || !_isCurrent(s)) return false;
    // 마크다운과 그림을 한 시점에 함께 담는다(쓰는 동안 편집해도 둘이 어긋나지 않게)
    final md = Uint8List.fromList(utf8.encode(s.exportMd()));
    final pics = {for (final r in m.referencedResources(s.t.doc)) if (s.resources[r] != null) r.split('/').last: s.resources[r]!};
    final w = await _writeDest(dest, md);
    if (w.r != _Write.ok) {
      await _info('내보내지 못했습니다', '「${dest.name}」에 쓰지 못했습니다. 지금 문서는 그대로입니다. 다시 시도하거나 다른 위치를 고르세요.');
      return false;
    }
    // 그림: assets/<내용 해시 이름>. 같은 이름이 있어도 바이트가 같을 때만 건너뛴다(쓰다 만 파일은 다시 쓴다)
    // 같은 이름의 다른 내용(사용자가 고친 파일 등)은 덮지 않고 그대로 둔다. 빈 파일(쓰다 만 잔재)만 다시 쓴다
    var lost = false;
    var kept = 0;
    if (pics.isNotEmpty) {
      try {
        final sub = await fa.subdir(fa.imageRoot(dir), 'assets', create: true);
        for (final MapEntry(key: file, value: bytes) in pics.entries) {
          final ex = await fa.existing(sub!, file);
          if (ex != null) {
            final now = await fa.readBytes(ex);
            if (equalBytes(now, bytes)) continue;
            if (now.isNotEmpty) {
              kept++;
              continue;
            }
          }
          await fa.writeBytes(ex ?? await fa.create(sub, file), bytes);
        }
      } catch (_) {
        lost = true;
      }
    }
    final rich = s.relations().isNotEmpty;
    h.toast(lost
        ? '「${dest.name}」을(를) 내보냈지만 그림을 assets/에 모두 쓰지 못했습니다. 다시 내보내면 빠진 그림을 씁니다.'
        : kept > 0
            ? '「${dest.name}」(으)로 내보냈습니다. assets/에 같은 이름의 다른 그림 $kept개가 있어 덮어쓰지 않았습니다 — 그 그림은 맵과 다를 수 있습니다.'
            : '「${dest.name}」(으)로 내보냈습니다${pics.isEmpty ? '' : ' — 그림 ${pics.length}개는 assets/에'}.${rich ? ' 관계선은 빠졌습니다(떠 있는 토픽은 루트의 가지로).' : ''}');
    return true;
  }

  /// [버리기…]: 확인(취소가 시작 포커스) 뒤 사본과 기록을 지운다. 지웠으면 true
  Future<bool> discardGuard(WriteGuard g) async {
    if (!active) return false;
    if (!await _confirmDanger('원본 사본을 버릴까요?', '「${g.name}」의 저장 전 내용 사본입니다. 버리면 되돌릴 수 없습니다. 파일은 바뀌지 않습니다.', '원본 사본 버리기')) return false;
    if (!active) return false;
    _ops++;
    try {
      await store.deleteGuard(g);
      return true;
    } catch (e) {
      await _info('원본 사본을 버리지 못했습니다', '사본은 그대로 두었습니다(${errName(e)}).');
      return false;
    } finally {
      _ops--;
    }
  }

  // 백업 원문을 세션에 적용(바뀐 구간만 — 실행 취소 한 번이면 디스크 내용으로) + 미확정 입력 다시 열기
  Future<void> _apply(DocSession s, Backup b) async {
    if (s is WhSession) {
      // .whmind: 트리 통째 교체(실행 취소 한 단계). v1 백업(md 글)은 트리로 옮겨 되살린다
      if (!s.restore(b)) {
        // 되살리지 못한 백업은 지우지 않는다: 「복구할 수 있는 새 맵」으로 옮겨 둔 뒤에만 이 문서의 백업 자리를 쓴다
        try {
          await store.putBackup({...b, 'docId': randomUuid(), 'untitled': true, 'name': '${b['name'] ?? s.name} (되살리지 못한 백업)'});
          h.welcomeChanged();
          h.toast('백업을 되살리지 못했습니다. 지금 문서는 그대로이고, 백업은 홈의 「복구할 수 있는 새 맵」에 남겨 두었습니다.');
        } catch (_) {
          _frozen[s] = _guarded[s] = true; // 옮기지 못했으면 이 세션이 원래 백업을 덮거나 지우지 않게(백업·저장 정리 모두)
          h.toast('백업을 되살리지 못했고 따로 옮기지도 못했습니다. 백업을 지키려고 이 문서는 자동 백업을 멈춥니다. 편집했다면 직접 저장하세요.');
        }
        return;
      }
      // v1(md 글) 백업의 초안은 옛 글 위치 기준이라 트리 위치로 옮긴다(v2 백업의 초안은 이미 투영 위치)
      final e = _editing(b);
      if (e != null && e.isNotEmpty) h.restoreDrafts(b['v'] == 2 ? e : draftsToTree('${b['text'] ?? ''}', s.name, s, e));
      backup(s);
      return;
    }
    final a = s.text;
    final t = b['text'] as String;
    if (a != t) {
      var i = 0;
      while (i < a.length && i < t.length && a.codeUnitAt(i) == t.codeUnitAt(i)) {
        i++;
      }
      var j = 0;
      while (j < a.length - i && j < t.length - i && a.codeUnitAt(a.length - 1 - j) == t.codeUnitAt(t.length - 1 - j)) {
        j++;
      }
      s.applyTextChange(ChangeSpec(from: i, to: a.length - j, insert: t.substring(i, t.length - j)), 'input.restore');
    }
    final e = _editing(b);
    if (e != null && e.isNotEmpty) h.restoreDrafts(e);
    backup(s);
  }
}
