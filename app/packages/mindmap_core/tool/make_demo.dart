// 사이트·스토어 스크린숏용 데모 맵(.whmind)을 앱과 같은 패키지 코드로 만든다.
//
//   dart run tool/make_demo.dart "<출력 폴더>/교토 3박 4일.whmind"          # 데스크톱: 양쪽 방사형 + 관계선
//   dart run tool/make_demo.dart "<출력 폴더>/교토 3박 4일.whmind" indent   # 휴대폰: 트리 구조도, 관계선 없음
//
// 촬영 절차
// - macOS: 릴리스 앱으로 파일을 연다(open -a <앱> <파일>). 창 최대화 → 「아웃라인」 → 「맞춤」.
//   꾸밈 패널은 「꾸밈」을 누른 뒤 빈 곳을 눌러 맵 설정(구조 갤러리)으로 바꾼다. 창만 찍기: screencapture -l <창 번호> -o
// - Android: 파일을 /sdcard/Download에 넣고 MediaStore URI로 VIEW 인텐트를 보낸다. ⋯ → 「전체 맞춤」. adb exec-out screencap -p
// 휴대폰은 세로로 긴 트리 구조도가 맞고, 관계선은 토픽 글자를 가로질러 뺀다.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:mindmap_core/model.dart';

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('사용법: dart run tool/make_demo.dart <출력.whmind> [구조 이름, 예: indent]');
    exit(64);
  }
  final structure = args.length > 1 ? args[1] : 'radial';
  final phone = structure != 'radial';

  const w = 360, h = 220;
  final img = _png(w, h, (x, y) => _dusk(x, y, w, h));
  final res = resourceName(img, 'png');

  final ids = <String, String>{};
  TNode n(String title, {List<TNode> kids = const [], bool? checked, Map<String, Object?>? style, String note = ''}) {
    final node = TNode(title: title, children: [...kids], checked: checked, style: style, note: note);
    ids[title] = node.id;
    return node;
  }

  final root = n('교토 3박 4일', kids: [
    n('준비물', kids: [n('여권', checked: true), n('충전기', checked: true), n('우산', checked: false)]),
    n('일정', kids: [
      n('1일차 · 기요미즈데라', note: '![]($res)'), // 앱이 붙여 넣은 그림과 같은 꼴(메모 안 그림)
      n('2일차 · 아라시야마'),
      n('3일차 · 후시미 이나리'),
      n('4일차 · 귀국'),
    ]),
    n('숙소', kids: [n('교토역 근처'), n('료칸 하룻밤', style: {'shape': 'pill'})]),
    n('예산', kids: [n('교통 18만 원'), n('숙박 42만 원'), n('식비 20만 원')]),
    n('먹을 것', kids: [n('니신소바'), n('말차 파르페')]),
  ]);
  final doc = TDoc(
    root: root,
    boundaries: [
      {'id': newId('b_'), 'node': ids['예산'], 'label': '80만 원 안'},
    ],
    summaries: [
      {'id': newId('s_'), 'parent': ids['일정'], 'label': '걷는 날 3일'},
    ],
    relationships: phone
        ? []
        : [
            {'id': newId('r_'), 'from': ids['2일차 · 아라시야마'], 'to': ids['료칸 하룻밤'], 'label': '같은 날'},
          ],
    layout: {'structure': structure, 'rainbow': true, 'topicShape': 'pill'},
  );

  final out = File(args[0])..writeAsBytesSync(encodePackage(Package(doc, {res: img})));
  final back = decodePackage(out.readAsBytesSync()); // 앱이 여는 것과 같은 검사
  print('${out.path}: 토픽 ${back.doc.root.size}개, 그림 ${back.resources.length}장, 구조 $structure');
}

/// 8비트 RGB PNG(필터 없음). 데모 그림 하나 그리는 데만 쓴다.
Uint8List _png(int w, int h, List<int> Function(int x, int y) pixel) {
  final raw = BytesBuilder();
  for (var y = 0; y < h; y++) {
    raw.addByte(0);
    for (var x = 0; x < w; x++) {
      raw.add(pixel(x, y));
    }
  }
  List<int> be32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];
  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    return [...be32(data.length), ...body, ...be32(getCrc32(body))];
  }

  return (BytesBuilder()
        ..add([137, 80, 78, 71, 13, 10, 26, 10])
        ..add(chunk('IHDR', [...be32(w), ...be32(h), 8, 2, 0, 0, 0]))
        ..add(chunk('IDAT', zlib.encode(raw.toBytes())))
        ..add(chunk('IEND', [])))
      .toBytes();
}

/// 노을 진 언덕과 탑 실루엣 — 바깥 그림을 쓰지 않으려고 직접 그린다.
List<int> _dusk(int x, int y, int w, int h) {
  final t = y / h;
  int mix(int a, int b) => (a + (b - a) * t).round().clamp(0, 255);
  final sun = sqrt(pow(x - w * 0.68, 2) + pow(y - h * 0.5, 2)) < h * 0.16;
  final hill1 = h * (0.68 + 0.08 * sin(x / w * 5.2));
  final hill2 = h * (0.8 + 0.05 * sin(x / w * 8 + 1));
  final px = x - w * 0.3, top = h * 0.3;
  final tower = px.abs() < 6 && y > top ||
      [0, 1, 2, 3].any((i) {
        final ly = top + 12 + i * 20.0;
        return y > ly && y < ly + 5 && px.abs() < 26 - i * 3 - (y - ly) * 1.2;
      });
  // 앞에 있는 것부터 가린다: 앞 언덕 → 탑 → 뒤 언덕 → 해 → 하늘
  return switch (true) {
    _ when y > hill2 => [52, 34, 58],
    _ when tower => [70, 40, 64],
    _ when y > hill1 => [96, 58, 92],
    _ when sun => [255, 226, 170],
    _ => [mix(255, 120), mix(176, 70), mix(120, 140)],
  };
}
