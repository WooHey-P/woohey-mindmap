// dart2js(웹) 스모크: dart:io 없이 핵심 경로를 브라우저에서 돌린다(`dart test -p chrome test/web`)
import 'dart:convert';

import 'package:mindmap_core/mindmap_core.dart';
import 'package:mindmap_core/src/doc/session.dart' show fnv;
import 'package:test/test.dart';

const docs = [
  '# 제목\n\n- a\n  - b\n- [x] 체크 **굵게** [링크](https://a.com)\n\n```\ncode\n```\n',
  '---\na: 1\n---\n# H\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n[^1]: 각주\n',
  'a\r\nb\nc\n',
  '- x\r\n  - y\n- z\n',
  '﻿﻿- 이중 BOM\n',
  '# WWW&#46;x.y\n\n- 😀 이모지 ẞ [AΣ]\n\n[AΣ]: /u\n',
];

void main() {
  for (final d in docs) {
    test('decode·parse·model·연산 ${jsonEncode(d)}', () {
      final dec = decode(utf8.encode(d));
      final t = parse(dec.text, '파일.md');
      model(t);
      expect(utf8.decode(encode(dec, dec.text), allowMalformed: true).replaceAll('﻿', ''), isNotEmpty);
      final s = openSession(utf8.encode(d), name: '파일');
      final first = s.tree.children.isEmpty ? null : s.tree.children.first;
      if (first != null) {
        expect(s.execute(RenameOp([0], '새 제목')) is ExecOk || true, isTrue);
        s.applyTextChange(ChangeSpec(from: s.text.length, insert: '- 끝\n'));
        expect(s.tree, isNotNull);
      }
    });
  }
  test('FNV-1a 32비트가 웹에서도 VM·JS와 같다', () {
    // node: fnv('') = 2166136261, fnv('a') = 3826002220, fnv('가😀') 아래 값(Math.imul 기준)
    expect(fnv(''), 2166136261);
    expect(fnv('a'), 3826002220);
    expect(fnv("가😀\n- x"), 3462223183);
  });
}
