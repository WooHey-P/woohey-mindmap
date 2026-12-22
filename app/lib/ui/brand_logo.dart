// 로그인 버튼의 제공자 로고. Google G는 공식 표시(48×48 SVG 경로)를 그대로 그린다(SVG 패키지 없이).
// Apple은 머티리얼 아이콘(Icons.apple)
import 'package:material_ui/material_ui.dart';

/// 로그인 방식 id → 로고(모르는 방식이면 null — 글자만)
Widget? providerLogo(String id, {double size = 18}) => switch (id) {
  'apple' => Icon(Icons.apple, size: size + 2),
  'google' => SizedBox.square(dimension: size, child: const CustomPaint(painter: _GoogleG())),
  _ => null,
};

class _GoogleG extends CustomPainter {
  const _GoogleG();

  static const _parts = [
    (Color(0xFFEA4335), 'M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z'),
    (Color(0xFF4285F4), 'M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z'),
    (Color(0xFFFBBC05), 'M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z'),
    (Color(0xFF34A853), 'M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z'),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 48, size.height / 48);
    for (final (color, d) in _parts) {
      canvas.drawPath(svgPath(d), Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_GoogleG old) => false;
}

final _token = RegExp(r'[MmLlHhVvCcSsZz]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?');

/// SVG 경로 d(M·L·H·V·C·S·Z, 대소문자)를 Path로. 로고 몇 개용이라 호(A)·2차 곡선(Q·T)은 없다
Path svgPath(String d) {
  final t = _token.allMatches(d).map((m) => m[0]!).toList();
  final p = Path();
  var i = 0, x = 0.0, y = 0.0, sx = 0.0, sy = 0.0;
  double? cx, cy; // 직전 C·S의 둘째 조절점(S 반사용)
  var cmd = 'M';
  double n() => double.parse(t[i++]);
  bool isNum(int k) => k < t.length && !RegExp(r'^[A-Za-z]$').hasMatch(t[k]);
  while (i < t.length) {
    if (!isNum(i)) cmd = t[i++];
    final rel = cmd == cmd.toLowerCase();
    final ox = rel ? x : 0.0, oy = rel ? y : 0.0;
    switch (cmd.toUpperCase()) {
      case 'M':
        x = ox + n();
        y = oy + n();
        p.moveTo(x, y);
        sx = x;
        sy = y;
        cmd = rel ? 'l' : 'L'; // 이어지는 좌표쌍은 선
        cx = null;
      case 'L':
        x = ox + n();
        y = oy + n();
        p.lineTo(x, y);
        cx = null;
      case 'H':
        x = ox + n();
        p.lineTo(x, y);
        cx = null;
      case 'V':
        y = oy + n();
        p.lineTo(x, y);
        cx = null;
      case 'C':
        final x1 = ox + n(), y1 = oy + n(), x2 = ox + n(), y2 = oy + n();
        x = ox + n();
        y = oy + n();
        p.cubicTo(x1, y1, x2, y2, x, y);
        cx = x2;
        cy = y2;
      case 'S':
        final x1 = cx == null ? x : 2 * x - cx, y1 = cy == null || cx == null ? y : 2 * y - cy;
        final x2 = ox + n(), y2 = oy + n();
        x = ox + n();
        y = oy + n();
        p.cubicTo(x1, y1, x2, y2, x, y);
        cx = x2;
        cy = y2;
      case 'Z':
        p.close();
        x = sx;
        y = sy;
        cx = null;
      default:
        throw FormatException('지원하지 않는 SVG 경로 명령 $cmd');
    }
  }
  return p;
}
