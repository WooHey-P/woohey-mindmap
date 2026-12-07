// 텍스트 → mdast(remark-parse + remark-gfm + remark-frontmatter(['yaml','toml'])와 같은 결과)
import '../micromark/micromark.dart';
import 'from_markdown.dart';

export 'from_markdown.dart' show Node, mdastToString, jsUndefinedPosition;

/// 본문 첫 글자 U+FEFF는 micromark가 지우고 offset을 세지 않는다.
/// 원문 좌표와 맞도록 모든 위치를 1 민다(점 객체마다 한 번)
Map<String, Object?> mdast(String text) {
  final tree = compileMdast(micromarkEvents(text));
  if (text.startsWith('﻿')) {
    final seen = Set<Map>.identity();
    void bump(Object? p) {
      if (p is! Map || !seen.add(p) || p['offset'] is! int) return;
      p['offset'] = (p['offset'] as int) + 1;
    }

    void walk(Map node) {
      final position = node['position'];
      if (position is Map) {
        bump(position['start']);
        bump(position['end']);
      }
      final children = node['children'];
      if (children is List) {
        for (final child in children) {
          walk(child as Map);
        }
      }
    }

    walk(tree);
  }
  return tree;
}
