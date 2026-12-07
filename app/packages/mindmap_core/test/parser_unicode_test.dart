// Dart 유니코드 표·소문자 변환이 V8과 다르던 입력. 기대값은 remark(JS) 출력
import 'package:mindmap_core/src/mdast/mdast.dart';
import 'package:test/test.dart';

Object? strip(Object? n) => switch (n) {
      Map m => {for (final e in m.entries) if (e.key != 'position') e.key: strip(e.value)},
      List l => l.map(strip).toList(),
      _ => n,
    };

Object? first(String md) => strip((mdast(md)['children'] as List).first);

void main() {
  test('식별자 Final_Sigma: [AΣ] → aς', () {
    expect(first('[AΣ]: x\n\n[AΣ]\n'), {'type': 'definition', 'identifier': 'aς', 'label': 'AΣ', 'title': null, 'url': 'x'});
  });
  test('식별자 최신 유니코드 소문자: 체로키 Ꭰ → ꭰ', () {
    expect(first('[Ꭰ]: x\n'), {'type': 'definition', 'identifier': 'ꭰ', 'label': 'Ꭰ', 'title': null, 'url': 'x'});
  });
  test('U+1B4E는 문장부호: 뒤 _a_ 강조', () {
    expect(first('᭎_a_\n'), {
      'type': 'paragraph',
      'children': [
        {'type': 'text', 'value': '᭎'},
        {'type': 'emphasis', 'children': [{'type': 'text', 'value': 'a'}]},
      ],
    });
  });
  test('U+1B4E 뒤 www 자동 링크', () {
    expect(first('᭎www.x.y\n'), {
      'type': 'paragraph',
      'children': [
        {'type': 'text', 'value': '᭎'},
        {'type': 'link', 'title': null, 'url': 'http://www.x.y', 'children': [{'type': 'text', 'value': 'www.x.y'}]},
      ],
    });
  });
}
