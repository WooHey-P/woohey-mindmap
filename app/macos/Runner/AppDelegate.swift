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

  /// Finder 「열기」·앱 아이콘에 끌어 놓기(lib/file/io/io_access.dart listenIncoming). 앱을 띄운 파일은 Dart가 준비되면 가져간다
  override func application(_ application: NSApplication, open urls: [URL]) {
    let files = urls.filter { $0.isFileURL }
    Bookmarks.incoming(files.map { $0.path })
    let others = urls.filter { !$0.isFileURL }
    if !others.isEmpty { super.application(application, open: others) } // 파일 아닌 URL은 플러그인 몫
  }
}
