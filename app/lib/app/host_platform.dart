// 앱 바탕의 플랫폼 몫: 힌트 바 설정 저장(보는 사람 기기별) · 탭 닫기 경고(웹 beforeunload) · 링크 열기.
// 웹 빌드는 dart:io를, io 빌드는 dart:js_interop을 가져오지 않는다(조건부 가져오기 — file/platform.dart와 같은 방식).
import 'host_platform_stub.dart' if (dart.library.io) 'host_platform_io.dart' if (dart.library.js_interop) 'host_platform_web.dart' as impl;

abstract class HostPlatform {
  /// 하단 힌트 바 설정. 고른 적이 없거나 읽지 못하면 null(기본값은 화면이 정한다)
  Future<bool?> loadHint();

  /// 저장하지 못해도 이번 화면에는 반영(예외를 밖으로 내지 않는다)
  Future<void> saveHint(bool on);

  /// 바꾼 단축키(keymap.encode 값). 없거나 읽지 못하면 null
  Future<String?> loadKeys();

  /// 저장하지 못해도 이번 화면에는 반영
  Future<void> saveKeys(String json);

  /// 「내 디자인」(designs.dart). 없으면 null, 읽지 못하면 예외(있는 목록을 빈 목록으로 덮지 않게)
  Future<String?> loadDesigns();

  /// 저장하지 못하면 예외(사용자에게 알린다)
  Future<void> saveDesigns(String json);

  /// 웹: 미저장이면 탭 닫기·새로고침에 브라우저 기본 경고. 그 밖 플랫폼은 아무것도 안 함
  void onBeforeUnload(bool Function() unsaved);

  /// 제목 속 링크(⌘클릭, safeHref 통과한 주소만)
  void openUrl(String url);

  /// 웹: 페이지 새로 고침(다른 탭에 넘긴 뒤). 그 밖 플랫폼은 아무것도 안 함
  void reload();
}

HostPlatform createHostPlatform() => impl.createHostPlatform();

/// 테스트·기본값: 메모리
class MemoryHostPlatform implements HostPlatform {
  bool? hint;
  String? keys;
  String? designs;
  bool designsFail = false; // 읽기·쓰기 실패 흉내
  final opened = <String>[];
  var reloads = 0;
  bool Function()? unsaved; // 탭 닫기 경고 판정(테스트에서 부른다)
  MemoryHostPlatform({this.hint});
  @override
  Future<bool?> loadHint() async => hint;
  @override
  Future<void> saveHint(bool on) async => hint = on;
  @override
  Future<String?> loadKeys() async => keys;
  @override
  Future<void> saveKeys(String json) async => keys = json;
  @override
  Future<String?> loadDesigns() async => designsFail ? throw StateError('designs') : designs;
  @override
  Future<void> saveDesigns(String json) async => designsFail ? throw StateError('designs') : designs = json;
  @override
  void onBeforeUnload(bool Function() unsaved) => this.unsaved = unsaved;
  @override
  void openUrl(String url) => opened.add(url);
  @override
  void reload() => reloads++;
}
