// 꾸밈 배치(경계·요약)와 색 대비. 순수 배치 + 맵 화면 한 장.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/map/deco.dart';
import 'package:woohey_mindmap/map/layout.dart';
import 'package:woohey_mindmap/map/map_view.dart';

import 'app_harness.dart';

const s80 = Size(80, 24);
LNode n(String id, [List<LNode> c = const [], bool boundary = false, Size? summary]) => LNode(id, s80, c, boundary, summary);

double _lum(Color c) {
  double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  test('요약: 자식 묶음 바깥쪽에 괄호·글자, bounds에 포함, 탐색 노드에는 없음', () {
    final m = layoutMap(n('r', [n('a', [n('a1'), n('a2'), n('a3')], false, const Size(60, 30))]), side: false);
    final d = m.decos.single;
    expect(d.summary, true);
    final kids = ['a1', 'a2', 'a3'].map((id) => m.nodes[id]!.rect).reduce((x, y) => x.expandToInclude(y));
    expect(d.bracket!.left, kids.right + summaryGap);
    expect(d.bracket!.top, kids.top);
    expect(d.bracket!.bottom, kids.bottom);
    expect(d.rect.left, d.bracket!.right + summaryGap);
    expect((d.rect.center.dy - kids.center.dy).abs() < 1e-9, true);
    expect(m.bounds.contains(d.rect.bottomRight - const Offset(0.5, 0.5)), true);
    expect(m.nodes.containsKey(d.id) && m.nodes.length == 5, true); // 요약은 노드가 아니다
  });

  test('요약 글자가 자식보다 크면 형제와 겹치지 않게 높이를 잡는다', () {
    final m = layoutMap(n('r', [n('a', [n('a1')], false, const Size(60, 100)), n('b')]), side: false);
    final d = m.decos.single;
    expect(d.rect.overlaps(m.nodes['b']!.rect), false);
  });

  test('경계: 노드와 하위 전체 + 여백, 형제와 안 겹침, 중첩 경계는 안쪽이 바깥 안에', () {
    final m = layoutMap(n('r', [n('a', [n('a1', [], true), n('a2')], true), n('b')]), side: false);
    final outer = m.decos.firstWhere((d) => d.id == 'a');
    final inner = m.decos.firstWhere((d) => d.id == 'a1');
    for (final id in ['a', 'a1', 'a2']) {
      expect(outer.rect.contains(m.nodes[id]!.rect.center), true);
    }
    expect(outer.rect.left, m.nodes['a']!.rect.left - boundaryPad);
    expect(outer.rect.overlaps(m.nodes['b']!.rect), false);
    expect(outer.rect.expandToInclude(inner.rect), outer.rect);
  });

  test('경계 제목 자리: 상자 위쪽이 그만큼 커지고 위 형제와 겹치지 않는다', () {
    final m = layoutMap(n('r', [n('a'), LNode('b', s80, [n('b1')], true, null, 20), n('c')]), side: false);
    final d = m.decos.single;
    expect(d.rect.top, m.nodes['b1']!.rect.top.clamp(double.negativeInfinity, m.nodes['b']!.rect.top) - boundaryPad - 20);
    expect(d.rect.overlaps(m.nodes['a']!.rect), false);
    expect(d.rect.overlaps(m.nodes['c']!.rect), false);
  });

  test('경계가 요약 글자도 감싼다', () {
    final m = layoutMap(n('r', [n('a', [n('a1')], true, const Size(40, 20))]), side: false);
    final b = m.decos.firstWhere((d) => !d.summary), s = m.decos.firstWhere((d) => d.summary);
    expect(b.rect.expandToInclude(s.rect), b.rect);
  });

  test('방사형 왼쪽 가지: 괄호·글자가 왼쪽에', () {
    final m = layoutMap(n('r', [n('a', [n('a1')], false, const Size(40, 20))]), side: true, sides: {'a': true});
    final d = m.decos.single;
    expect(d.left, true);
    expect(d.bracket!.right, m.nodes['a1']!.rect.left - summaryGap);
    expect(d.rect.right, d.bracket!.left - summaryGap);
  });

  test('접힌 노드(자식 없음)의 요약은 그 노드 옆', () {
    final m = layoutMap(n('r', [n('a', [], false, const Size(40, 20))]), side: false);
    expect(m.decos.single.bracket!.left, m.nodes['a']!.rect.right + summaryGap);
  });

  test('꾸밈 없으면 장식 없음(기존 배치 그대로)', () {
    final m = layoutMap(n('r', [n('a', [n('a1')])]), side: false);
    expect(m.decos, isEmpty);
  });

  test('팔레트 글자 대비 4.5:1 이상(라이트·다크)', () {
    for (final c in [MapColors.light, MapColors.dark]) {
      for (final d in DecoColor.values) {
        final (bg, fg) = c.deco(d);
        expect(contrast(bg, fg) >= 4.5, true, reason: '${c.isDark} $d ${contrast(bg, fg)}');
      }
      expect(contrast(c.mark, c.text) >= 4.5, true, reason: 'mark ${c.isDark}');
    }
  });

  test('배지 색: 밑줄 모양 루트는 일반 색, 채우기 위는 채우기 글자색', () {
    for (final c in [MapColors.light, MapColors.dark]) {
      final plainRoot = NodeView('r', NodeKind.root, false, [], null, true, 0, false, false, const Deco(shape: DecoShape.plain));
      expect(plainRoot.badgeColor(c, c.faint), c.faint);
      final filled = NodeView('a', NodeKind.sub, false, [], null, true, 0, false, false, const Deco(fill: DecoColor.red));
      expect(filled.badgeColor(c, c.faint), c.deco(DecoColor.red).$2);
      final root = NodeView('r', NodeKind.root, false, [], null, true, 0, false, false);
      expect(root.badgeColor(c, c.faint), c.rootText);
    }
  });

  testWidgets('긴 경계 제목도 한 줄 높이만 예약', (t) async {
    final long = List.filled(40, '아주긴경계제목').join(' ');
    final md = '# 루트\n\n- a <!-- mm: boundary="$long" -->\n- b <!-- mm: boundary="짧음" -->\n';
    final fa = FakeAccess()..set('l.md', utf(md));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('l.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    final hs = e.c.view.layout!.decos.map((d) => d.rect.height).toList();
    expect(hs[0], hs[1]);
    await close(t, e);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('맵: 루트 요약은 무시, 꾸밈 노드의 장식이 배치에 들어간다', (t) async {
    const md = '# 루트 <!-- mm: summary=무시 -->\n\n- 생활비 <!-- mm: summary="4~50" fill=red -->\n  - 식비\n  - 교통비\n- 자취 <!-- mm: boundary shape=pill -->\n  - 저축\n';
    final fa = FakeAccess()..set('d.md', utf(md));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('d.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    final m = e.c.view.layout!;
    expect(m.decos.where((d) => d.summary).length, 1);
    expect(m.decos.where((d) => !d.summary).length, 1);
    expect(find.text('4~50', findRichText: true), findsOneWidget);
    expect(find.textContaining('mm:', findRichText: true), findsNothing);
    await close(t, e);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
