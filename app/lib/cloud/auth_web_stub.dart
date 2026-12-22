// 웹이 아닌 빌드: 쓰이지 않는다(systemAuthBrowser가 kIsWeb일 때만 부른다)
Future<Uri> webAuthBrowser(Uri start) => throw UnsupportedError('web only');
