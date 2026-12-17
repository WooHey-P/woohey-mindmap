// dart2js(웹)에서 .whmind 패키지 왕복(archive 웹 경로 — 4.5.1·4.6.0에서 고친 웹 zip 버그 회귀 방지).
// 실행: CHROME_EXECUTABLE=<Playwright Chromium> fvm dart test -p chrome test/web
import 'dart:convert';
import 'dart:typed_data';

import 'package:mindmap_core/model.dart';
import 'package:test/test.dart';

void main() {
  test('웹: 쓰기 → 읽기 왕복, 같은 바이트, 식별', () {
    final png = Uint8List.fromList(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));
    final rn = resourceName(png, 'png');
    final p = Package(TDoc(root: TNode(title: '루트', children: [TNode(title: '한글', image: {'src': rn})])), {rn: png});
    final b = encodePackage(p);
    expect(looksLikeWhmind(b), true);
    final q = decodePackage(b);
    expect(encodeContent(q.doc), encodeContent(p.doc));
    expect(q.resources[rn], png);
    expect(encodePackage(q), b);
  });
}
