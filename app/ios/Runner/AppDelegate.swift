import Flutter
import UIKit
import firebase_messaging
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // UIScene 앱: 알림 센터 대리자는 이 함수가 끝나기 전에(firebase_messaging README). 푸시를 끈 빌드에선 알림이 오지 않아 영향 없음
    FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let r = engineBridge.pluginRegistry.registrar(forPlugin: "WooheyFileChannel") {
      FileChannel.register(r)
    }
  }
}

/// 원본 파일 채널(lib/file/mobile/mobile_access.dart). 파일은 그 자리에서(open-in-place) 열고, security scope를 연 채로
/// NSFileCoordinator로 읽고 쓴다. 재실행 뒤에는 북마크를 해석해 다시 연다. id = 표준화한 경로(정체성), 옮겨진 파일은 없는 파일.
/// shortcut: 연 접근은 앱이 끝날 때까지 둔다(id마다 한 번만 열어 짝이 맞고, 이번 실행에서 다룬 파일·폴더 수만큼)
final class FileChannel: NSObject, UIDocumentPickerDelegate {
  private static var shared: FileChannel?
  private let registrar: FlutterPluginRegistrar
  private let io = DispatchQueue(label: "woohey.file") // 파일 작업과 opened는 이 줄에서만
  private var opened: [String: (url: URL, started: Bool, fresh: String?)] = [:]
  private var picked: ((URL?) -> Void)?
  private var channel: FlutterMethodChannel?
  private var ready = false // Dart가 takeIncoming으로 받을 준비를 알린 뒤에는 바로 보낸다
  private static var pending: [URL] = [] // 채널이 생기기 전·Dart 준비 전에 OS가 연 파일

  private static let mdTypes: [UTType] = [
    UTType("dev.woohey.whmind"), UTType(filenameExtension: "whmind"),
    UTType("net.daringfireball.markdown"), UTType(filenameExtension: "md"), UTType(filenameExtension: "markdown"), .plainText,
  ].compactMap { $0 }

  private init(_ r: FlutterPluginRegistrar) { registrar = r }

  static func register(_ r: FlutterPluginRegistrar) {
    let me = FileChannel(r)
    shared = me
    let ch = FlutterMethodChannel(name: "woohey_mindmap/file", binaryMessenger: r.messenger())
    me.channel = ch
    ch.setMethodCallHandler(me.handle)
  }

  /// OS가 연 파일(SceneDelegate, 메인 스레드). 접근을 열고 {id, name, bookmark}로 보낸다
  static func incoming(_ urls: [URL]) {
    guard !urls.isEmpty else { return }
    guard let me = shared, me.ready else { pending += urls; return }
    me.io.async {
      let files = urls.map { me.opened($0) }
      DispatchQueue.main.async { me.channel?.invokeMethod("incoming", arguments: files) }
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let a = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "takeIncoming":
      ready = true
      let urls = Self.pending
      Self.pending = []
      run(result) { urls.map { self.opened($0) } }
    case "pickOpen":
      pick(Self.mdTypes, result) { url in try url.map { try self.track($0) } }
    case "pickDir":
      pick([.folder], result) { url in try url.map { try self.track($0) } }
    case "existing":
      run(result) { try self.child(a, create: false) }
    case "create":
      run(result) { try self.child(a, create: true) }
    case "read":
      run(result) { FlutterStandardTypedData(bytes: try self.read(try self.url(a))) }
    case "write":
      run(result) {
        guard let b = a["bytes"] as? FlutterStandardTypedData else { throw Fail("TypeError") }
        try self.write(try self.url(a), b.data)
        return nil
      }
    case "permission":
      permission(a, result)
    case "sameEntry":
      run(result) { self.same(a["a"] as? String, a["b"] as? String) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // ---------- 줄·피커 ----------
  private func run(_ result: @escaping FlutterResult, _ f: @escaping () throws -> Any?) {
    io.async {
      let out: Any?
      do { out = try f() } catch { out = flutterError(error) }
      DispatchQueue.main.async { result(out) }
    }
  }

  /// 피커(메인 스레드) → 고른 URL을 io 줄에서 처리. 취소면 nil
  private func pick(_ types: [UTType], initial: URL? = nil, _ result: @escaping FlutterResult, _ then: @escaping (URL?) throws -> Any?) {
    var top = registrar.viewController
    while let p = top?.presentedViewController { top = p }
    guard picked == nil, let vc = top else { return result(FlutterError(code: "InvalidStateError", message: nil, details: nil)) }
    let p = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
    p.delegate = self
    p.allowsMultipleSelection = false
    if let initial { p.directoryURL = initial.deletingLastPathComponent() }
    picked = { url in self.run(result) { try then(url) } }
    vc.present(p, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let done = picked
    picked = nil
    done?(urls.first)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let done = picked
    picked = nil
    done?(nil)
  }

  // ---------- 접근·북마크 ----------
  private func key(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

  /// 고른·만든 항목의 접근을 열어 두고 {id, name, bookmark} 를 돌려준다
  private func track(_ url: URL) throws -> [String: Any] {
    let id = key(url)
    if let old = opened[id], old.started { old.url.stopAccessingSecurityScopedResource() }
    opened[id] = (url, url.startAccessingSecurityScopedResource(), nil)
    var out: [String: Any] = ["id": id, "name": url.lastPathComponent]
    if let b = try? url.bookmarkData() { out["bookmark"] = b.base64EncodedString() }
    return out
  }

  /// OS가 연 파일: 접근을 열고 {id, name, bookmark}. 실패하면 {error, name} — Dart가 알린다
  private func opened(_ url: URL) -> [String: Any] {
    do { return try track(url) } catch { return ["error": flutterError(error).code, "name": url.lastPathComponent] }
  }

  /// id의 URL: 이번 실행에서 연 것, 없으면 북마크를 해석해 연다(재실행 뒤)
  private func url(_ a: [String: Any]) throws -> URL {
    let id = a["id"] as? String ?? ""
    if let e = opened[id] { return e.url }
    guard let b64 = a["bookmark"] as? String, let data = Data(base64Encoded: b64) else { throw Fail("NotAllowedError") }
    var stale = false
    let u = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    guard key(u) == id else { throw Fail("NotFoundError") } // 옮겨진 파일
    let started = u.startAccessingSecurityScopedResource()
    opened[id] = (u, started, stale ? (try? u.bookmarkData())?.base64EncodedString() : nil)
    return u
  }

  /// 없는 파일은 granted(읽기에서 NotFoundError). 접근이 없으면 prompt, request면 피커에서 같은 파일을 다시 고르게 한다
  private func permission(_ a: [String: Any], _ result: @escaping FlutterResult) {
    let id = a["id"] as? String ?? ""
    let write = a["write"] as? Bool ?? false
    io.async {
      var out: [String: Any]?
      do {
        let u = try self.url(a)
        let fm = FileManager.default
        if !fm.fileExists(atPath: u.path) || (write ? fm.isWritableFile(atPath: u.path) : fm.isReadableFile(atPath: u.path)) {
          out = ["perm": "granted"]
          if let fresh = self.opened[id]?.fresh { out?["bookmark"] = fresh }
        }
      } catch {
        if (flutterError(error)).code == "NotFoundError" { out = ["perm": "granted"] }
      }
      DispatchQueue.main.async {
        if let out { return result(out) }
        guard a["request"] as? Bool == true else { return result(["perm": "prompt"]) }
        self.pick(Self.mdTypes, initial: URL(fileURLWithPath: id), result) { url in
          guard let url else { return ["perm": "denied"] }
          guard self.key(url) == id else { return ["perm": "denied"] }
          let t = try self.track(url)
          var r: [String: Any] = ["perm": "granted"]
          r["bookmark"] = t["bookmark"]
          return r
        }
      }
    }
  }

  private func same(_ a: String?, _ b: String?) -> Bool {
    guard let a, let b else { return false }
    if a == b { return true }
    guard let ua = opened[a]?.url, let ub = opened[b]?.url,
          let ra = try? ua.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject,
          let rb = try? ub.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject else { return false }
    return ra.isEqual(rb)
  }

  // ---------- 폴더 안 파일 ----------
  /// 이번 실행에서 고른 폴더 안의 name. create면 없을 때 빈 파일을 만든다(이미 있으면 그 파일, 내용 그대로)
  private func child(_ a: [String: Any], create: Bool) throws -> [String: Any]? {
    guard let dirId = a["dir"] as? String, let dir = opened[dirId]?.url else { throw Fail("NotAllowedError") }
    guard let name = a["name"] as? String, !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { throw Fail("TypeMismatchError") }
    let f = dir.appendingPathComponent(name)
    var isDir: ObjCBool = false
    if FileManager.default.fileExists(atPath: f.path, isDirectory: &isDir) {
      if isDir.boolValue { throw Fail("TypeMismatchError") }
      return try track(f)
    }
    if !create { return nil }
    var cErr: NSError?
    var wErr: Error?
    NSFileCoordinator().coordinate(writingItemAt: f, options: [], error: &cErr) { w in
      do {
        try Data().write(to: w, options: .withoutOverwriting)
      } catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileWriteFileExistsError {
        // 그 사이 생김: 그 파일을 돌려준다(흐름이 비어 있지 않으면 「같은 이름」으로 묻는다)
      } catch { wErr = error }
    }
    if let e = cErr ?? wErr { throw e }
    return try track(f)
  }

  // ---------- 읽기·쓰기 ----------
  private func read(_ u: URL) throws -> Data {
    var cErr: NSError?
    var out: Result<Data, Error> = .failure(Fail("NotReadableError"))
    NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &cErr) { r in out = Result { try Data(contentsOf: r) } }
    if let cErr { throw cErr }
    return try out.get()
  }

  /// 원자적 교체가 기본. 파일만 허락받아 임시 파일을 못 만드는 곳(권한 오류)에서만 제자리에 쓴다 — 그때 쓰는 도중 실패하면
  /// 원본이 깨질 수 있어 Dart(MobileAccess.writeBytes)가 원래 바이트를 먼저 읽어 두고 실패·불일치면 되돌린다(못 되돌리면
  /// OriginalDamagedError). 다른 오류(공간 부족 등)는 원본을 건드리지 않고 그대로 알린다
  private func write(_ u: URL, _ data: Data) throws {
    var cErr: NSError?
    var wErr: Error?
    NSFileCoordinator().coordinate(writingItemAt: u, options: .forReplacing, error: &cErr) { w in
      do {
        try data.write(to: w, options: .atomic)
      } catch {
        guard flutterError(error).code == "NotAllowedError" else { wErr = error; return }
        do {
          let h = try FileHandle(forWritingTo: w)
          defer { try? h.close() }
          try h.write(contentsOf: data)
          try h.truncate(atOffset: UInt64(data.count))
          try h.synchronize()
        } catch { wErr = error }
      }
    }
    if let e = cErr ?? wErr { throw e }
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
  case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError):
    name = "QuotaExceededError"
  default:
    name = "NotReadableError"
  }
  return FlutterError(code: name, message: n.localizedDescription, details: nil)
}
