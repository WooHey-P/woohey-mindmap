// 로그인 토큰 보관(이 기기). io = 앱 지원 폴더 cloud.json(임시 파일 + rename), 웹 = localStorage. 토큰은 서버에서 폐기할 수 있다
import 'tokens_stub.dart' if (dart.library.io) 'tokens_io.dart' if (dart.library.js_interop) 'tokens_web.dart' as impl;

abstract class TokenStore {
  /// 저장한 JSON 문자열. 없거나 읽지 못하면 null
  Future<String?> load();

  /// null이면 지운다. 실패하면 예외(로그인은 실패로 안내 — 다음 실행에 다시 로그인)
  Future<void> save(String? value);
}

TokenStore createTokenStore() => impl.createTokenStore();

class MemoryTokenStore implements TokenStore {
  String? value;
  MemoryTokenStore([this.value]);
  @override
  Future<String?> load() async => value;
  @override
  Future<void> save(String? v) async => value = v;
}
