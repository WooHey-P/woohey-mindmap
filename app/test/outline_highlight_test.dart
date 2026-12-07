// md_highlight.dart: @lezer/markdown styleTags와 같은 태그 구간이 나오는지
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/ui/md_highlight.dart';

void main() {
  test('기호는 meta, 헤딩·강조·링크·코드 정보·이스케이프 태그', () {
    const t = '# 제목\n\n- *기울임* **굵게** `c` [링크](http://u "제목")\n\n```js\nx\n```\n\n\\*\n';
    final got = {for (final r in mdHighlightRanges(t)) '${r.tag.name}:${t.substring(r.start, r.end)}'};
    expect(
        got,
        containsAll([
          'heading:# 제목', 'meta:#', // HeaderMark
          'meta:-', // ListMark
          'emphasis:*기울임*', 'strong:**굵게**', 'meta:**',
          'meta:`', // CodeMark
          'link:[링크](http://u "제목")', 'accent:http://u', 'string:"제목"', 'meta:]', 'meta:(',
          'accent:js', 'meta:```', // CodeInfo·CodeMark
          'escape:\\*',
        ]));
  });
}
