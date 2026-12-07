// 안전망 단위 테스트
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

void main() {
  test('서로게이트 쌍 가운데를 자르는 편집은 거부', () {
    const before = '- \u{1F63A}\n';
    const after = '- \u{1F63B}\n';
    final want = model(parse(after, '파일.md'));
    final half = OpOk([TextEdit(3, 4, '\uDE3B')], [Range(3, 4)], const [0]);
    expect(verify(before, after, half, want).toJson(), {'ok': false, 'reason': 'edit splits a character'});
    final whole = OpOk([TextEdit(2, 4, '\u{1F63B}')], [Range(2, 4)], const [0]);
    expect(verify(before, after, whole, want).toJson(), {'ok': true});
  });
}
