// 백업 호환: 같은 v1 DB의 초기 판 백업은 editing이 단일 객체 → 읽을 때 배열로
import 'package:mindmap_core/mindmap_core.dart';
import 'package:test/test.dart';

void main() {
  final base = <String, Object?>{
    'docId': 'D',
    'rev': 1,
    'text': '# A\n\n- x\n',
    'baseHash': 'h',
    'name': 'a',
    'untitled': false,
    'savedAt': 1,
  };

  test('단일 객체 editing(초기 v1 모양)은 한 칸 배열로, 배열·없음은 그대로', () {
    final old = {
      ...base,
      'editing': {'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'xOLD'},
    };
    expect(normBackup(old)?['editing'], [
      {'kind': 'title', 'pos': 5, 'check': 'x', 'text': 'xOLD'},
    ]);
    final cur = {
      ...base,
      'editing': [
        {'kind': 'orphan', 'text': 'n'},
      ],
    };
    expect(identical(normBackup(cur), cur), true);
    expect(normBackup({...base})?['editing'], isNull);
    expect(normBackup(null), isNull);
  });
}
