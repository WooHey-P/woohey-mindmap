// 「맵」 패널 구조·선 모양 썸네일: 고정 견본 트리를 실제 배치 엔진(layoutMap)과 선 경로(edges.dart)로 그린다 — 그림과 결과가 어긋나지 않게
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../map/deco.dart' show DecoShape;
import '../map/edges.dart';
import '../map/layout.dart';
import '../map/map_view.dart' show MapColors, paintCells;

class StructureThumb extends StatelessWidget {
  final MapStructure structure;
  final Connector connector;
  final DecoShape shape;
  final Size size;
  final MapColors colors; // 맵 색(설정의 테마)
  const StructureThumb({super.key, required this.structure, required this.connector, required this.shape, required this.colors, this.size = const Size(96, 56)});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(color: colors.bg, borderRadius: BorderRadius.circular(4)),
          child: CustomPaint(size: size, painter: _ThumbPainter(structure, connector, shape, colors)),
        ),
      );
}

/// 견본: 루트 + 주가지 3개(하위 2·1·0개). 크기는 실제 노드와 비슷하게 두고 그릴 때 줄인다
MapLayout sampleLayout(MapStructure st) {
  LNode n(String id, double w, double h, [List<LNode> kids = const []]) => LNode(id, Size(w, h), kids);
  final mains = [
    n('a', 70, 28, [n('a1', 52, 22), n('a2', 52, 22)]),
    n('b', 70, 28, [n('b1', 52, 22)]),
    n('c', 70, 28),
  ];
  final root = n('r', 90, 36, mains);
  final sides = switch (st) {
    MapStructure.left => {for (final c in mains) c.id: true},
    MapStructure.radial => assignSides([for (final c in mains) c.id], const {}).all,
    MapStructure.right || MapStructure.down || MapStructure.up || MapStructure.indent || MapStructure.timeline || MapStructure.fishbone || MapStructure.treeTable || MapStructure.matrix || MapStructure.grid => const <String, bool>{},
  };
  final saved = layoutOffsets;
  layoutOffsets = const {}; // 견본에는 자유 배치를 쓰지 않는다(우연한 id 불일치에 기대지 않게)
  try {
    return layoutMap(root, side: st == MapStructure.radial || st == MapStructure.left, down: st.vertical, up: st == MapStructure.up, sides: sides, structure: st);
  } finally {
    layoutOffsets = saved;
  }
}

class _ThumbPainter extends CustomPainter {
  final MapStructure st;
  final Connector kind;
  final DecoShape shape;
  final MapColors c;
  _ThumbPainter(this.st, this.kind, this.shape, this.c);

  @override
  void paint(Canvas canvas, Size size) {
    final m = sampleLayout(st);
    final b = m.bounds.inflate(8);
    final k = math.min(size.width / b.width, size.height / b.height);
    canvas
      ..translate(size.width / 2, size.height / 2)
      ..scale(k)
      ..translate(-b.center.dx, -b.center.dy);
    paintCells(canvas, m.cells, c, 1 / k);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4 / k
      ..color = c.branch;
    if (kind == Connector.brace && !m.spatial) {
      for (final (path, _) in bracePaths(m)) {
        canvas.drawPath(path, line);
      }
    } else {
      for (final p in m.nodes.values) {
        final pp = p.parent == null ? null : m.nodes[p.parent];
        if (pp != null) canvas.drawPath(edgePath(m, pp, p, kind, m.bounds.height), line);
      }
    }
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2 / k
      ..color = c.branch;
    for (final p in m.nodes.values) {
      final r = p.rect;
      if (p.parent == null) {
        canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(8)), Paint()..color = c.root);
        continue;
      }
      switch (shape) {
        case DecoShape.rect || DecoShape.pill:
          final rr = RRect.fromRectAndRadius(r, Radius.circular(shape == DecoShape.pill ? r.height / 2 : 6));
          canvas
            ..drawRRect(rr, Paint()..color = c.node)
            ..drawRRect(rr, border);
        case DecoShape.plain:
          canvas.drawLine(r.bottomLeft, r.bottomRight, border..strokeWidth = 2 / k);
      }
    }
  }

  @override
  bool shouldRepaint(_ThumbPainter old) => old.st != st || old.kind != kind || old.shape != shape || old.c != c;
}
