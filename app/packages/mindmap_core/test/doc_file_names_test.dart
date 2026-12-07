// 첫 저장 이름 제안·혼합 줄바꿈 안내 문구·FNV(순수 함수)
import 'package:mindmap_core/mindmap_core.dart';
import 'package:mindmap_core/src/doc/session.dart' show fnv;
import 'package:test/test.dart';

void main() {
  test('제안 이름: 금지·제어 문자 제거, 글자(코드 포인트) 단위로 100자에서 자르기, 비면 제목 없음', () {
    expect(suggestedName('주말/브런치:아이디어?'), '주말브런치아이디어.md');
    expect(suggestedName('탭\t과\u0007벨'), '탭 과 벨.md');
    expect(suggestedName('   '), '제목 없음.md');
    final long = '😀' * 150;
    final name = suggestedName(long);
    expect(name.replaceFirst(RegExp(r'\.md$'), '').runes.length, 100);
    expect(RegExp(r'[\uD800-\uDBFF](?![\uDC00-\uDFFF])').hasMatch(name), false); // surrogate 쌍이 갈리지 않음
  });

  test('혼합 줄바꿈 안내: 많이 쓰인 쪽, 같은 수면 LF라고 그대로 말한다', () {
    expect(mixedNotice(lf: 2, crlf: 1), 'LF 2줄 · CRLF 1줄. 저장하면 많이 쓰인 LF로 통일됩니다. 저장하기 전에는 파일이 바뀌지 않습니다.');
    expect(mixedNotice(lf: 1, crlf: 3), contains('많이 쓰인 CRLF로'));
    expect(mixedNotice(lf: 2, crlf: 2), contains('두 형식이 같은 수라 LF로 통일됩니다'));
  });

  // 입력 이름 정리·확장자 떼기
  test('fileNameFrom·baseName', () {
    expect(fileNameFrom(' target.md '), 'target.md');
    expect(fileNameFrom('a/b.MARKDOWN'), 'ab.md');
    expect(fileNameFrom(' ... '), isNull);
    expect(baseName('x.Markdown'), 'x');
    expect(baseName('x.txt'), 'x.txt');
  });

  // FNV-1a 32비트가 JS(Math.imul·>>> 0)와 같은 값(node로 계산한 기대값)
  test('fnv = FNV-1a 32비트', () {
    expect(fnv(''), 0x811c9dc5);
    expect(fnv('a'), 0xe40c292c);
    expect(fnv('foobar'), 0xbf9cf968);
    expect(fnv('가나다 😀\n- x'), 0xd8aad5f5);
  });
}
