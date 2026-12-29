import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  private var updater: NSObject?

  /// 앱 안 업데이트: dmg판에만 Sparkle이 들어 있다(tool/embed_sparkle.sh). 스토어·디버그 빌드에는 없어 메뉴도 없다
  override func applicationDidFinishLaunching(_ notification: Notification) {
    // super 호출 없음: FlutterAppDelegate는 이 메서드를 구현하지 않아 부르면 예외가 난다
    guard let dir = Bundle.main.privateFrameworksURL,
          let sparkle = Bundle(url: dir.appendingPathComponent("Sparkle.framework")), sparkle.load(),
          let cls = NSClassFromString("SPUStandardUpdaterController") as AnyObject?,
          let raw = cls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
          let made = raw.perform(NSSelectorFromString("initWithUpdaterDelegate:userDriverDelegate:"), with: nil, with: nil)?.takeRetainedValue() as? NSObject
    else { return }
    updater = made
    let item = NSMenuItem(title: "업데이트 확인…", action: NSSelectorFromString("checkForUpdates:"), keyEquivalent: "")
    item.target = made // 확인 중에는 Sparkle이 메뉴를 흐리게 한다
    applicationMenu?.insertItem(item, at: 1)
    let auto = NSMenuItem(title: "자동으로 업데이트 확인", action: nil, keyEquivalent: "")
    auto.bind(.value, to: made, withKeyPath: "updater.automaticallyChecksForUpdates") // 체크 표시와 누르기 모두
    applicationMenu?.insertItem(auto, at: 2)
  }

  /// Finder 「열기」·앱 아이콘에 끌어 놓기(lib/file/io/io_access.dart listenIncoming). 앱을 띄운 파일은 Dart가 준비되면 가져간다
  override func application(_ application: NSApplication, open urls: [URL]) {
    let files = urls.filter { $0.isFileURL }
    Bookmarks.incoming(files.map { $0.path })
    let others = urls.filter { !$0.isFileURL }
    if !others.isEmpty { super.application(application, open: others) } // 파일 아닌 URL은 플러그인 몫
  }
}
