// 회귀(웹 실기기): 한글 글꼴이 늦게 도착하면 먼저 잰 폭이 캐시에 남아 제목이 잘렸다 → 글꼴이 바뀌면 다시 잰다
import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mindmap_core/mindmap_core.dart';
import 'package:woohey_mindmap/map/map_view.dart';

void main() {
  test('fontsChanged: 측정 캐시를 비우고 같은 pending으로 다시 투영', () {
    final s = openSession(utf8.encode('# 루트 제목\n\n- 가지 1\n'), name: 'a');
    final c = MapController()..init(s);
    final root = s.idOf(s.tree)!;
    c.render(Pending(parentId: root, index: 1));
    expect(c.has(pendingId), true);
    final before = c.renders;
    c.fontsChanged();
    expect(c.has(pendingId), true, reason: '마지막 pending 유지');
    expect(c.measuredCount, greaterThan(0), reason: '다시 쟀다');
    expect(c.renders, before + 1);
  });

  testWidgets('노드 제목은 앱 기본 글자 스타일을 물려받지 않아 잰 폭 그대로 한 줄(웹에서 마지막 단어가 밀리던 결함)', (t) async {
    final s = openSession(utf8.encode('# 루트 제목\n\n- 가지 1\n- 가지 2\n'), name: 'a');
    final c = MapController()..init(s);
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(textTheme: const TextTheme(bodyMedium: TextStyle(letterSpacing: 4, fontSize: 20))),
      home: Scaffold(body: SizedBox(width: 800, height: 600, child: MapView(controller: c))),
    ));
    await t.pump();
    final paras = t.renderObjectList<RenderParagraph>(find.byType(RichText)).where((p) => p.text.toPlainText().contains('가지')).toList();
    expect(paras, isNotEmpty);
    for (final p in paras) {
      final end = p.getOffsetForCaret(TextPosition(offset: p.text.toPlainText().length), Rect.zero);
      expect(end.dy, 0, reason: '「${p.text.toPlainText()}」이 두 줄로 넘어갔다');
    }
  });
}
