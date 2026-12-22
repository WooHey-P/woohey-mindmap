// 로그인 버튼의 제공자 로고. 공식 원본의 SVG 경로를 그대로 그린다(SVG 패키지 없이).
// Google G = 48×48, Apple = Apple 로그인 버튼 스크립트(appleid.auth.js)의 44×44 로고(둘레 여백 포함 — 자르지 않고 버튼 높이에 맞춘다)
import 'package:material_ui/material_ui.dart';

/// 로그인 방식 id → 로고(모르는 방식이면 null — 글자만). [ink] = Apple 로고 색(버튼 글자와 같은 검정·흰색)
Widget? providerLogo(String id, {required Color ink}) => switch (id) {
  'apple' => AspectRatio(aspectRatio: 1, child: CustomPaint(painter: _Logo(const Rect.fromLTWH(6, 6, 44, 44), [(ink, _apple)]))),
  'google' => const SizedBox.square(dimension: 18, child: CustomPaint(painter: _Logo(Rect.fromLTWH(0, 0, 48, 48), _google))),
  _ => null,
};

const _apple = 'M28.2226562,20.3846154 C29.0546875,20.3846154 30.0976562,19.8048315 30.71875,19.0317864 C31.28125,18.3312142 31.6914062,17.352829 31.6914062,16.3744437 C31.6914062,16.2415766 31.6796875,16.1087095 31.65625,16 C30.7304687,16.0362365 29.6171875,16.640178 28.9492187,17.4494596 C28.421875,18.06548 27.9414062,19.0317864 27.9414062,20.0222505 C27.9414062,20.1671964 27.9648438,20.3121424 27.9765625,20.3604577 C28.0351562,20.3725366 28.1289062,20.3846154 28.2226562,20.3846154 Z M25.2929688,35 C26.4296875,35 26.9335938,34.214876 28.3515625,34.214876 C29.7929688,34.214876 30.109375,34.9758423 31.375,34.9758423 C32.6171875,34.9758423 33.4492188,33.792117 34.234375,32.6325493 C35.1132812,31.3038779 35.4765625,29.9993643 35.5,29.9389701 C35.4179688,29.9148125 33.0390625,28.9122695 33.0390625,26.0979021 C33.0390625,23.6579784 34.9140625,22.5588048 35.0195312,22.474253 C33.7773438,20.6382708 31.890625,20.5899555 31.375,20.5899555 C29.9804688,20.5899555 28.84375,21.4596313 28.1289062,21.4596313 C27.3554688,21.4596313 26.3359375,20.6382708 25.1289062,20.6382708 C22.8320312,20.6382708 20.5,22.5950413 20.5,26.2911634 C20.5,28.5861411 21.3671875,31.013986 22.4335938,32.5842339 C23.3476562,33.9129053 24.1445312,35 25.2929688,35 Z';
const _google = [
  (Color(0xFFEA4335), 'M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z'),
  (Color(0xFF4285F4), 'M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z'),
  (Color(0xFFFBBC05), 'M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z'),
  (Color(0xFF34A853), 'M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z'),
];

class _Logo extends CustomPainter {
  final Rect box; // SVG viewBox
  final List<(Color, String)> parts;
  const _Logo(this.box, this.parts);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / box.width, size.height / box.height);
    canvas.translate(-box.left, -box.top);
    for (final (color, d) in parts) {
      canvas.drawPath(svgPath(d), Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_Logo old) => old.parts != parts;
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
