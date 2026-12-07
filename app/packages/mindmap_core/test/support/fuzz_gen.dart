// 코어 퍼즈의 무작위 연산 생성기(시드 고정).
// ignore_for_file: constant_identifier_names
import 'package:mindmap_core/mindmap_core.dart';

import 'helpers.dart';

/// JS의 `(seed * 1103515245 + 12345) & 0x7fffffff`: 곱은 double(2^53 넘으면 반올림)이고 &는 그 정수 값의 하위 비트
double Function() rng(int seed) => () {
  seed = (seed.toDouble() * 1103515245.0 + 12345.0).toInt() & 0x7fffffff;
  return seed / 0x7fffffff;
};

const TITLES = [
  '가나다', '- 대시로 시작', '1. 숫자로 시작', '끝에 #', '**굵게** `코드`', '[ ] 체크 모양', '# 샵', '[링크](https://a.com)',
  // 여러 줄 제목
  '첫 줄\n둘째 줄', ' 앞뒤 공백 \n\n- 대시\n# 샵\n===\n끝 \\', '**굵게\n이어짐** `코드`\n[링크](https://a.com)',
  // 안쪽 연속 줄바꿈은 보존, 맨 앞·끝 빈 줄은 제거
  '\n\n위\n\n\n아래\n \n',
];
const NOTES = ['한 줄 메모', '문단 하나\n\n문단 둘', '```\n- 코드 안\n# 코드 안\n\t탭\n```', '| a | b |\n|---|---|\n| 1 | 2 |', '<div>html</div>', ''];
// 외부 클립보드(거절 대상 포함)
const CLIPS = [
  '---\na: 1\n---\n# H\n',
  '- [x][r]\n\n  [r]: https://a.com\n',
  '```\ncode\n```\n',
  '첫 줄\n둘째 줄\n',
  '앞 메모\n\n# A\n\n- b\n',
  '- 외부 [링크](https://b.com)\r\n  - 하위 `코드`\r\n',
  '## 외부 헤딩\n\n메모\n\n### 외부 하위\n',
  '한 줄 외부 텍스트',
  '1. 하나\n2. 둘\n',
];
// 표현 불가로 연산이 스스로 거부할 수 있는 것
const OK_REJECTS = {
  'untitled list item cannot hold a note',
  'link reference definition',
  'frontmatter',
  'first block must be a heading, list or one-line text',
  'root-lead-memo',
  'empty checked title cannot change form',
  'cannot renumber without changing indentation',
  'range is not contiguous in source',
  'cannot insert a parent above the root',
  'untitled list item cannot go under a new parent',
};

// 형제 범위: 가끔 path부터 같은 부모의 연속 형제 2~3개(있는 만큼)
int? _rangeCount(double Function() r, List<List<int>> ps, List<int> path) {
  if (path.isEmpty || r() >= 0.35) return null;
  bool same(List<int> q) {
    if (q.length != path.length) return false;
    for (var i = 0; i < q.length - 1; i++) {
      if (q[i] != path[i]) return false;
    }
    return true;
  }

  final room = ps.where(same).length - path.last;
  final c = 2 + (r() * 2).floor();
  final n = c < room ? c : room;
  return n >= 2 ? n : null;
}

Op randomOp(double Function() r, List<List<int>> ps, String text) {
  final ix = (r() * ps.length).floor();
  final path = ix < ps.length ? ps[ix] : <int>[];
  T pick<T>(List<T> a) => a[(r() * a.length).floor()];
  final k = (r() * 10).floor();
  final count = (k >= 4 && k <= 7) || k == 9 ? _rangeCount(r, ps, path) : null;
  switch (k) {
    case 0:
      return RenameOp(path, pick(TITLES));
    case 1:
      return SetNoteOp(path, pick(NOTES));
    case 2:
      return InsertChildOp(path, pick(TITLES));
    case 3:
      final title = pick(TITLES);
      return InsertSiblingOp(path, title, after: r() < 0.5);
    case 4:
      return RemoveOp(path, count: count);
    case 5:
      return MoveSiblingOp(path, r() < 0.5 ? -1 : 1, count: count);
    case 6:
      return IndentOp(path, count: count);
    case 7:
      return OutdentOp(path, count: count);
    case 8:
      // 다른 노드를 복사해 여기에 붙여넣기, 또는 외부 클립보드
      if (r() < 0.6) return PasteOp(path, copySubtree(text, parse(text, NAME), pick(ps)));
      return PasteOp(path, pick(CLIPS));
    case 9:
      return InsertParentOp(path, pick(TITLES), count: count); // 부모 삽입
    default:
      return IndentOp(path);
  }
}
