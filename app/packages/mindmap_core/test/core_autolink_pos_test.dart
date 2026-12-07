// 위치 없는 자동 링크가 제목에 있어도 파싱·연산
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

import 'support/helpers.dart';

const cases = [
  ['# WWW&#46;x.y\n', 'WWW&#46;x.y', 'WWW&#46;x.y'],
  ['# a WWW&#46;x.y b ##\n', 'a WWW&#46;x.y b', 'a WWW&#46;x.y b'],
  ['WWW&#46;x.y\n===\n', 'WWW&#46;x.y', 'WWW&#46;x.y'],
  ['- a WWW&#46;x.y b\n', 'a WWW&#46;x.y b', 'a WWW&#46;x.y b'],
  ['- www&#46;x.y\n', 'www&#46;x.y', 'www&#46;x.y'],
  ['- [ ] www&#46;x.y\n', 'www&#46;x.y', 'www&#46;x.y'],
  ['- a@b&#46;co\n', 'a@b&#46;co', 'a@b&#46;co'],
];

void main() {
  for (final [md, title, span] in cases) {
    test('$md 파싱·제목', () {
      final t = parse(md, NAME);
      final n = t.virtual ? t.children.first : t;
      expect(n.title, title);
      expect(md.substring(n.titleSpan!.start, n.titleSpan!.end), span);
      model(t);
    });
    test('$md 연산이 안전망을 통과', () {
      final t = parse(md, NAME);
      final path = t.virtual ? [0] : <int>[];
      for (final o in <Op>[RenameOp(path, '새 제목'), InsertChildOp(path, '자식'), SetNoteOp(path, '메모')]) {
        expect(apply(md, o).v.toJson(), {'ok': true}, reason: '$o');
      }
    });
  }
}
