// 앱 단일 실행 잠금. 「여러 맵 동시 열기」는 지원하지 않고 파일 하나씩 쓰므로
// 앱 전체를 한 인스턴스(웹은 한 탭)에서만 쓴다. 잠금을 쥔 인스턴스만 파일 기능과 저장소 쓰기를 한다.
// 웹: Web Locks `woohey-mindmap:app`(탭이 닫히면 브라우저가 푼다). io: 앱 지원 폴더 잠금 파일(프로세스가 끝나면 OS가 푼다).
abstract class AppInstance {
  /// 지금 얻을 수 있으면 얻어 쥐고 true, 다른 인스턴스가 쥐고 있으면 false
  Future<bool> acquireApp();

  /// 다른 인스턴스가 놓을 때까지 기다렸다가 얻어 쥔다(얻으면 완료)
  Future<void> waitApp();

  /// 잠금을 얻지 못한 인스턴스의 안내(index.html `#busytab`)
  String get busyTitle;
  String get busyBody;
}

const webBusyTitle = '이미 다른 탭에서 열려 있습니다. 그 탭을 닫으면 여기서 이어집니다.';
const webBusyBody = '같은 파일과 백업을 두 탭이 함께 고치지 않도록 한 탭에서만 씁니다.';
// 데스크톱·모바일은 탭이 없다 — 같은 뜻을 「창」으로
const appBusyTitle = '이미 다른 창에서 열려 있습니다. 그 창을 닫으면 여기서 이어집니다.';
const appBusyBody = '같은 파일과 백업을 두 창이 함께 고치지 않도록 한 창에서만 씁니다.';
