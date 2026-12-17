// 파일 경계: 플랫폼별 구현(web·io·mobile) 뒤의 공통 인터페이스.
// 원본 파일은 ⌘S·저장 버튼으로만 쓴다. 쓰기는 디스크 바이트를 기준선과 비교한 뒤에만(비교는 flow.dart).
import 'dart:typed_data';

/// 파일 하나. 웹은 FileSystemFileHandle, io는 경로. 같은 파일인지는 [FileAccess.sameEntry]로만 판단한다
abstract class FileHandle {
  String get name;
}

/// 폴더 하나(저장 위치 = 폴더 선택 + 이름 입력)
abstract class DirHandle {
  String get name;
}

enum Perm { granted, denied, prompt }

/// 플랫폼 오류를 DOMException 이름처럼(NotFoundError·NotAllowedError·AbortError·SecurityError …). 문구에 이름을 넣는다
class AccessError implements Exception {
  final String name;
  final String? message;
  const AccessError(this.name, [this.message]);
  @override
  String toString() => 'AccessError($name${message == null ? '' : ': $message'})';
}

String errName(Object e) => e is AccessError ? e.name : '오류';
bool isNotFound(Object e) => e is AccessError && e.name == 'NotFoundError';

/// 제자리 쓰기(앱 플랫폼)가 실패했고 원래 바이트로 되돌리지도 못함 = 원본이 손상됐을 수 있다. 웹은 통째 교체라 이 오류가 없다
const damagedError = 'OriginalDamagedError';
bool isDamaged(Object e) => e is AccessError && e.name == damagedError;

/// 제자리 쓰기 + 다시 읽어 확인. 실패하거나 다르면 원래 바이트(before)로 되돌리고 다시 읽어 확인한다: 되돌렸으면 원래 오류,
/// 못 되돌렸으면 [damagedError]. write·read는 플랫폼 오류를 AccessError로 바꿔 던진다
Future<void> writeRestoring(Uint8List before, Uint8List bytes, Future<void> Function(Uint8List b) write, Future<Uint8List> Function() read) async {
  Object err;
  try {
    await write(bytes);
    if (equalBytes(await read(), bytes)) return;
    err = const AccessError('InvalidModificationError', '쓴 내용이 다시 읽은 내용과 다릅니다');
  } catch (e) {
    err = e;
  }
  Future<bool> intact() async {
    try {
      return equalBytes(await read(), before);
    } catch (_) {
      return false;
    }
  }

  if (!await intact()) {
    try {
      await write(before);
    } catch (_) {}
    if (!await intact()) throw AccessError(damagedError, '쓰기 실패 뒤 원본을 되돌리지 못했습니다(${errName(err)})');
  }
  throw err;
}

abstract class FileAccess {
  /// 파일 기능을 쓸 수 있는가(웹: 열기·폴더 피커·Web Locks). false면 미지원 안내 한 장만
  bool supported();

  /// 열기 피커. 취소면 null, 그 밖 실패는 예외([pickerError]로 안내)
  Future<FileHandle?> pickOpen();

  /// OS가 이 앱으로 연 파일(Finder·파일 앱·Android 인텐트·설치한 PWA file_handlers)을 받는다. 앱이 쓸 준비가 된 뒤 한 번 부른다 —
  /// 그 전에 온 파일(앱을 띄운 파일)도 이때 넘긴다. 기본은 받지 않음(Windows·Linux·테스트)
  void listenIncoming(void Function(List<FileHandle> files) onFiles, {void Function(String message)? onError}) {}

  /// 저장 위치 폴더 피커(파일을 바꾸지 않는 선택). 취소면 null
  Future<DirHandle?> pickDir();

  /// 폴더 안 기존 파일(만들지 않는다 — 비파괴 존재 확인). 없으면 null, 같은 이름의 폴더 등은 예외
  Future<FileHandle?> existing(DirHandle dir, String name);

  /// 폴더 안 파일을 연다/만든다(웹 getFileHandle(create: true)). 이미 있으면 그 파일(내용 그대로)
  Future<FileHandle> create(DirHandle dir, String name);

  Future<Uint8List> readBytes(FileHandle h);

  /// 쓰기: 실패하면 원본이 바뀌지 않게(가능한 플랫폼에서) 하고 예외를 그대로 던진다
  Future<void> writeBytes(FileHandle h, Uint8List bytes);

  /// 권한 확인. request면 요청(웹: 사용자 동작 안에서만 — 버튼·행 클릭)
  Future<Perm> permission(FileHandle h, {required bool write, required bool request});

  /// 같은 파일인가. 비교 자체가 실패하면 null(= 알 수 없음 — 호출부는 쓰기를 멈춘다)
  Future<bool?> sameEntry(FileHandle? a, FileHandle? b);

  // ---------- 그림 폴더 — 기본은 미지원, 구현한 플랫폼만 덮어쓴다 ----------
  /// 그림 넣기·표시를 지원하는가(아니면 「그림 넣기…」를 숨긴다)
  bool get imagesSupported => false;

  /// 이 문서의 폴더를 묻지 않고 알 수 있으면(Windows·Linux: 경로의 부모). 그 밖 null
  DirHandle? knownParent(FileHandle doc) => null;

  /// 폴더 권한. request는 사용자 동작 안에서만(웹)
  Future<Perm> dirPermission(DirHandle d, {required bool write, required bool request}) async => Perm.denied;

  /// 바로 아래 폴더 name(한 단계, 검증은 호출자). 없으면 create일 때 만들고 아니면 null. 링크·파일이면 TypeMismatchError
  Future<DirHandle?> subdir(DirHandle d, String name, {bool create = false}) => throw const AccessError('NotSupportedError');

  /// 파일 크기(읽기 전 상한 확인 — 필수 5). 모르면 null
  Future<int?> fileSize(FileHandle h) async => null;

  /// 그림 경계 폴더: 이 폴더 바로 아래 그림 파일도 링크를 거부하게(필수 1). 기본은 그대로
  DirHandle imageRoot(DirHandle d) => d;

  /// 저장소 기록 ↔ 폴더(웹: JS 핸들, io: {path, bookmark}). 모르는 기록은 null
  Object? dirToRecord(DirHandle d) => null;
  DirHandle? dirFromRecord(Object? r) => null;

  /// 사용자 문구(웹은 웹 문구, 앱 플랫폼은 [appWording])
  Wording get wording => webWording;

  /// 권한 대화상자 본문
  String get permissionBody => wording.permissionBody;
}

/// 플랫폼에 따라 달라지는 흐름 문구. 웹 = 「브라우저」 문구, 앱 = 「브라우저」 대신 「앱 저장소」
class Wording {
  final bool web;
  final String backupFailed; // 상단 바 경고
  final String linkFailed; // 상단 바 경고
  final String discardLost; // 변경 버리기 확인(백업 실패 상태)
  final String discardKept; // 변경 버리기 확인(백업 있음)
  final String storeTroubleTitle; // 백업·연결 정보를 다루지 못함
  final String restoreAfterWhen; // 「<시각>」 뒤에 붙는 복구 대화상자 본문
  final String permissionBody;
  const Wording({
    required this.web,
    required this.backupFailed,
    required this.linkFailed,
    required this.discardLost,
    required this.discardKept,
    required this.storeTroubleTitle,
    required this.restoreAfterWhen,
    required this.permissionBody,
  });

  /// 피커가 AbortError(사용자 취소)가 아닌 이유로 실패했을 때. 앱에는 「클릭 만료로 브라우저가 막음」이 없다
  String pickerError(Object e) {
    final n = errName(e);
    // 앞선 작업(저장 등)이 길어지면 클릭의 사용자 동작이 만료되어 브라우저가 파일 창을 막는다
    if (web && (n == 'SecurityError' || n == 'NotAllowedError')) return '브라우저가 파일 창을 막았습니다($n). 앞선 작업이 길어져 클릭이 만료됐을 수 있습니다. 다시 눌러 주세요.';
    return '파일 창을 열지 못했습니다($n). 다시 시도해 주세요.';
  }
}

const webWording = Wording(
  web: true,
  backupFailed: '브라우저 백업 실패 · 파일에 저장하세요',
  linkFailed: '브라우저 백업 연결 실패 · 파일에 저장하세요',
  discardLost: '브라우저 백업이 실패한 상태라 버리면 이 변경(적용 전 입력 포함)은 되돌릴 수 없습니다.',
  discardKept: '브라우저 백업은 남아 있어 다음에 이 파일을 열 때 복구할 수 있습니다.',
  storeTroubleTitle: '브라우저 백업을 확인하지 못했습니다',
  restoreAfterWhen: '에 브라우저에 백업한 편집을 엽니다. 백업 이후 마지막 몇 글자는 없을 수 있습니다.',
  permissionBody: '브라우저에서 저장 권한을 허용하면 바로 저장합니다.',
);

/// 데스크톱·모바일(백업은 앱 지원 폴더 = 앱 저장소)
const appWording = Wording(
  web: false,
  backupFailed: '앱 저장소 백업 실패 · 파일에 저장하세요',
  linkFailed: '앱 저장소 백업 연결 실패 · 파일에 저장하세요',
  discardLost: '앱 저장소에 백업하지 못한 상태라 버리면 이 변경(적용 전 입력 포함)은 되돌릴 수 없습니다.',
  discardKept: '앱 저장소의 백업은 남아 있어 다음에 이 파일을 열 때 복구할 수 있습니다.',
  storeTroubleTitle: '앱 저장소의 백업을 확인하지 못했습니다',
  restoreAfterWhen: '에 앱 저장소에 백업한 편집을 엽니다. 백업 이후 마지막 몇 글자는 없을 수 있습니다.',
  permissionBody: '이 파일에 쓸 권한이 없습니다. 「권한 다시 요청」을 누르고 열리는 창에서 같은 파일을 고르면 바로 저장합니다.',
);

bool equalBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 피커가 AbortError(사용자 취소)가 아닌 이유로 실패했을 때 보여 줄 문구(웹 문구. 흐름은 [FileAccess.wording]을 쓴다)
String pickerError(Object e) => webWording.pickerError(e);

/// 미지원 브라우저 안내(index.html `#unsupported`)
const unsupportedTitle = '데스크톱 Chrome 또는 Edge에서 열어 주세요';
const unsupportedBody = '이 앱은 내 컴퓨터의 파일(.whmind·.md)에 바로 저장하는데, 이 브라우저는 그 기능을 지원하지 않습니다.';
