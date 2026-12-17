import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    Bookmarks.register(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// 보안 범위 북마크 채널(lib/file/io/io_access.dart `bookmarkChannel`). 고르기는 file_selector(NSOpenPanel)가 하고,
/// 여기서는 고른·만든 파일의 북마크를 만들고 재실행 뒤 해석해 샌드박스 접근을 연다.
/// shortcut: 연 접근은 앱이 끝날 때까지 둔다(경로마다 한 번만 열어 짝이 맞고, 이번 실행에서 다룬 파일 수만큼).
///   저장 중인 파일의 접근을 닫으면 다음 저장이 막히므로 — 열린 파일이 매우 많아지는 사용 패턴이 생기면 오래된 것부터 닫는다
final class Bookmarks {
  private static var opened: [String: URL] = [:]
  private static var channel: FlutterMethodChannel?
  private static var pending: [String] = []
  private static var ready = false // Dart가 takeIncoming으로 받을 준비를 알린 뒤에는 바로 보낸다

  /// OS가 연 파일 경로(AppDelegate). Dart가 준비 전이면 모아 둔다
  static func incoming(_ paths: [String]) {
    guard !paths.isEmpty else { return }
    if ready, let ch = channel { ch.invokeMethod("incoming", arguments: paths) } else { pending += paths }
  }

  static func register(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "woohey_mindmap/bookmarks", binaryMessenger: messenger)
    channel = ch
    ch.setMethodCallHandler { call, result in
      let a = call.arguments as? [String: Any] ?? [:]
      do {
        switch call.method {
        case "takeIncoming":
          ready = true
          result(pending)
          pending = []
        case "bookmark":
          guard let path = a["path"] as? String else { throw Fail("TypeError") }
          result(try make(URL(fileURLWithPath: path)))
        case "clipboardImage":
          // 맵 ⌘V 그림(lib/input/router.dart SystemMapClipboard): PNG 그대로, 없으면 TIFF → PNG
          let pb = NSPasteboard.general
          if let d = pb.data(forType: .png) {
            result(FlutterStandardTypedData(bytes: d))
          } else if let t = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: t), let p = rep.representation(using: .png, properties: [:]) {
            result(FlutterStandardTypedData(bytes: p))
          } else {
            result(nil)
          }
        case "resolve":
          guard let b64 = a["bookmark"] as? String, let data = Data(base64Encoded: b64), let path = a["path"] as? String else { throw Fail("TypeError") }
          result(try resolve(data, path))
        default:
          result(FlutterMethodNotImplemented)
        }
      } catch {
        result(flutterError(error))
      }
    }
  }

  private static func make(_ url: URL) throws -> String {
    try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil).base64EncodedString()
  }

  private static func resolve(_ data: Data, _ path: String) throws -> [String: Any] {
    var stale = false
    let url = try URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
    let want = URL(fileURLWithPath: path).standardizedFileURL.path
    // 옮겨진 파일은 열지 않는다(경로가 정체성 — Dart 쪽이 없는 파일로 다룬다)
    guard url.standardizedFileURL.path == want else { return ["moved": true] }
    if opened[want] == nil {
      guard url.startAccessingSecurityScopedResource() else { throw Fail("NotAllowedError") }
      opened[want] = url
    }
    // 다른 앱이 임시 파일 + 이름 바꾸기로 저장하면 북마크가 오래된다 → 새로 만들어 돌려준다(Dart가 다음 기록 때 저장)
    if stale, let fresh = try? make(url) { return ["bookmark": fresh] }
    return [:]
  }
}

struct Fail: Error {
  let name: String
  init(_ name: String) { self.name = name }
}

/// 오류 → DOMException 이름(Dart AccessError.name)
func flutterError(_ e: Error) -> FlutterError {
  if let f = e as? Fail { return FlutterError(code: f.name, message: nil, details: nil) }
  let n = e as NSError
  let name: String
  switch (n.domain, n.code) {
  case (NSCocoaErrorDomain, NSFileNoSuchFileError), (NSCocoaErrorDomain, NSFileReadNoSuchFileError), (NSPOSIXErrorDomain, Int(ENOENT)):
    name = "NotFoundError"
  case (NSCocoaErrorDomain, NSFileReadNoPermissionError), (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
       (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)):
    name = "NotAllowedError"
  default:
    name = "NotReadableError"
  }
  return FlutterError(code: name, message: n.localizedDescription, details: nil)
}
