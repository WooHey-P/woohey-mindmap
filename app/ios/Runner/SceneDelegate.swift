import Flutter
import UIKit

/// 파일 앱·공유 시트로 연 파일(lib/file/mobile/mobile_access.dart listenIncoming). 그 자리에서 열기(LSSupportsOpeningDocumentsInPlace)라
/// URL은 security scope로 열어 쓴다. 앱을 띄운 파일은 Dart가 준비되면 가져간다. 여러 scene은 1차 미지원
class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    FileChannel.incoming(connectionOptions.urlContexts.map { $0.url }.filter { $0.isFileURL })
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    let files = URLContexts.filter { $0.url.isFileURL }
    FileChannel.incoming(files.map { $0.url })
    let others = URLContexts.subtracting(files)
    if !others.isEmpty { super.scene(scene, openURLContexts: others) } // 파일 아닌 URL은 플러그인 몫
  }
}
