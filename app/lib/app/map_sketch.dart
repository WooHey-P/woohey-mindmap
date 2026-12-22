// 작은 맵 그림(장식 — 읽기 이름 없음): 뿌리 하나에서 오른쪽 세 노드로 가지. 첫 화면 소개와 로그인 대화상자가 같이 쓴다
import 'package:material_ui/material_ui.dart';

import '../ui/fonts.dart';
import 'theme.dart';

class MapSketch extends StatelessWidget {
  final String root;
  final List<(String label, Color branch)> kids; // 셋. 빈 글자 = 아직 없는 노드(점선)
  final bool broken; // 가지가 끊긴 모양(로그인 실패)
  final double width;
  const MapSketch({super.key, required this.root, required this.kids, this.broken = false, this.width = 234});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(width, width * _MapSketchPainter.box.height / _MapSketchPainter.box.width), painter: _MapSketchPainter(AppColors.of(context), root, kids, broken));
}

class _MapSketchPainter extends CustomPainter {
  static const box = Size(234, 112);
  final AppColors c;
  final String root;
  final List<(String, Color)> kids;
  final bool broken;
  const _MapSketchPainter(this.c, this.root, this.kids, this.broken);

  static Paint _pen(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;

  void _dashed(Canvas canvas, Path path, Paint pen) {
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 4), pen);
      }
    }
  }

  void _text(Canvas canvas, Offset center, String t, Color ink, double size, FontWeight weight) {
    final p = TextPainter(
      text: TextSpan(text: t, style: TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: size, fontWeight: weight, color: ink)),
      textDirection: TextDirection.ltr,
    )..layout();
    p.paint(canvas, center - Offset(p.width / 2, p.height / 2));
    p.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / box.width);
    for (final (i, (label, color)) in kids.indexed) {
      final y = 18.0 + 38 * i;
      final branch = Path()
        ..moveTo(90, 56)
        ..cubicTo(126, 56, 120, y, 154, y);
      final node = RRect.fromRectAndRadius(Rect.fromLTWH(154, y - 14, 79, 28), const Radius.circular(9));
      final pen = _pen(broken ? c.danger : color, 2);
      if (label.isEmpty) {
        _dashed(canvas, branch, pen);
        _dashed(canvas, Path()..addRRect(node), _pen(c.controlLine, 1));
        continue;
      }
      broken ? _dashed(canvas, branch, pen) : canvas.drawPath(branch, pen);
      canvas.drawRRect(node, Paint()..color = c.surface2);
      canvas.drawRRect(node, _pen(c.line, 1));
      _text(canvas, node.center, label, broken ? c.faint : c.text, 12.5, FontWeight.w400);
    }
    const r = Rect.fromLTWH(0, 38, 90, 36);
    canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(10)), Paint()..color = c.text);
    _text(canvas, r.center, root, c.surface, 13.5, FontWeight.w700);
  }

  @override
  bool shouldRepaint(_MapSketchPainter old) => old.c != c || old.root != root || old.broken != broken || !identical(old.kids, kids);
}
