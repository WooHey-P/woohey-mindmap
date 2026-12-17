// 맵 썸네일: 노드 메모의 첫 로컬 그림을 문서 폴더에서 읽어 작게 디코드한다.
// 캐시 키 = (문서·파일 연결 범위, 경로). 범위가 바뀌면 옛 결과는 쓰지 않고, 늦게 끝난 디코드도 버린다.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:mindmap_core/mindmap_core.dart' show MNode;

import '../file/assets.dart';

const thumbMaxW = 240.0, thumbMaxH = 180.0;
const thumbPlaceholderH = 32.0;
const _maxEntries = 64;

enum ThumbState { loading, ready, missing, permission, error }

class NodeThumb {
  final ThumbState state;
  final ui.Image? image;
  final ui.Size size; // 화면 크기(ready면 비율 유지, 아니면 자리표시)
  const NodeThumb(this.state, [this.image, this.size = const ui.Size(thumbMaxW, thumbPlaceholderH)]);
}

/// 로더 결과: 바이트, 없음(null), 권한 필요
sealed class ImageLoad {
  const ImageLoad();
}

class ImageBytes extends ImageLoad {
  final Uint8List bytes;
  const ImageBytes(this.bytes);
}

class ImageMissing extends ImageLoad {
  const ImageMissing();
}

class ImageNeedsPermission extends ImageLoad {
  const ImageNeedsPermission();
}

/// 노드 메모 블록 중 첫 그림 중 문서 폴더 안 상대 경로(원격·위험 경로는 건너뛴다). imageReference는 1차 제외
String? firstLocalImage(MNode n) {
  String? hit;
  void walk(Object? x) {
    if (hit != null || x is! Map) return;
    if (x['type'] == 'image' && x['url'] is String && safeRelPath(x['url'] as String) != null) {
      hit = x['url'] as String;
      return;
    }
    final kids = x['children'];
    if (kids is List) kids.forEach(walk);
  }

  for (final note in n.notes) {
    walk(note.block);
    if (hit != null) break;
  }
  return hit;
}

/// 원본 크기(헤더)가 맞고 화소 상한 안이며 실제로 디코드되면 그 크기. 아니면 null(넣기 전 확인 — C13)
Future<(int, int)?> imageSize(Uint8List bytes) async {
  final wh = imageDims(bytes);
  if (wh == null || wh.$1 <= 0 || wh.$2 <= 0 || wh.$1 * wh.$2 > maxImagePixels) return null;
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 8, targetHeight: 8); // 작게 디코드해 형식만 확인
    try {
      (await codec.getNextFrame()).image.dispose();
    } finally {
      codec.dispose();
    }
    return wh;
  } catch (_) {
    return null;
  }
}

ui.Size fitThumb(int w, int h) {
  final k = [thumbMaxW / w, thumbMaxH / h, 1.0].reduce((a, b) => a < b ? a : b);
  return ui.Size((w * k).roundToDouble().clamp(1, thumbMaxW), (h * k).roundToDouble().clamp(1, thumbMaxH));
}

class MapImages {
  /// 그림 하나가 준비·실패하면(다시 배치)
  final void Function() onChange;

  /// 지금 문서의 범위(문서 id + 파일 연결). null이면 그림을 읽지 않는다
  final String? Function() scope;
  final Future<ImageLoad> Function(List<String> segs) loader;
  MapImages({required this.onChange, required this.scope, required this.loader});

  final _m = <String, NodeThumb>{}; // 삽입 순서 = LRU 순서
  final _used = <String>{}; // 이번 투영이 쓰는 키 — 내보내지 않는다(필수 2: 64장 넘으면 서로 밀어내며 무한 재로딩)
  int _gen = 0;
  bool _disposed = false;

  /// 투영 시작마다: 지난 투영이 안 쓴 것만 상한을 넘는 만큼 내보내고, 이번 투영에서 쓰는 키를 새로 모은다.
  /// 투영 도중에는 내보내지 않는다(앞에 그림 하나가 늘면 뒤쪽 기존 그림을 연쇄로 다시 읽던 문제)
  void beginFrame() {
    final over = _m.length - _maxEntries;
    if (over > 0) {
      for (final k in _m.keys.where((k) => !_used.contains(k)).take(over).toList()) {
        _m.remove(k)?.image?.dispose();
      }
    }
    _used.clear();
  }

  /// 지금 범위의 썸네일 상태. 처음이면 읽기 시작하고 loading
  NodeThumb? get(String rel) {
    final sc = scope();
    final segs = safeRelPath(rel);
    if (sc == null || segs == null) return null;
    final key = '$_gen|$sc|$rel';
    _used.add(key);
    final hit = _m.remove(key);
    if (hit != null) {
      _m[key] = hit; // LRU: 최근으로
      return hit;
    }
    const t = NodeThumb(ThumbState.loading);
    _put(key, t);
    _load(key, segs, _gen);
    return t;
  }

  void _put(String key, NodeThumb t) {
    _m.remove(key)?.image?.dispose();
    _m[key] = t;
    // 내보내기는 beginFrame에서만(화면이 쥔 그림을 dispose하지 않게)
  }

  Future<void> _load(String key, List<String> segs, int gen) async {
    NodeThumb t;
    try {
      final r = await loader(segs);
      t = switch (r) {
        ImageMissing() => const NodeThumb(ThumbState.missing),
        ImageNeedsPermission() => const NodeThumb(ThumbState.permission),
        ImageBytes(:final bytes) => await _decode(bytes),
      };
    } catch (_) {
      t = const NodeThumb(ThumbState.error);
    }
    // 그 사이 초기화됐거나 밀려났으면 버린다
    if (_disposed || gen != _gen || !_m.containsKey(key)) {
      t.image?.dispose();
      return;
    }
    _put(key, t);
    onChange();
  }

  static Future<NodeThumb> _decode(Uint8List bytes) async {
    final wh = imageDims(bytes);
    if (wh == null || wh.$1 <= 0 || wh.$2 <= 0 || wh.$1 * wh.$2 > maxImagePixels) return const NodeThumb(ThumbState.error);
    final size = fitThumb(wh.$1, wh.$2);
    // 화면 2배 해상도로 작게 디코드(GIF·WebP는 첫 프레임)
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: (size.width * 2).round(), targetHeight: (size.height * 2).round());
    try {
      final f = await codec.getNextFrame();
      return NodeThumb(ThumbState.ready, f.image, size);
    } finally {
      codec.dispose();
    }
  }

  /// 지금 범위에서 권한이 필요한 그림이 있는가(상단 바 「그림 폴더 연결」)
  bool get needsPermission {
    final sc = scope();
    if (sc == null) return false;
    final p = '$_gen|$sc|';
    return _m.entries.any((e) => e.key.startsWith(p) && e.value.state == ThumbState.permission);
  }

  /// 권한·폴더가 바뀌었을 때: 전부 버리고 다시 읽는다
  void reset() {
    _gen++;
    for (final t in _m.values) {
      t.image?.dispose();
    }
    _m.clear();
    onChange();
  }

  void dispose() {
    _disposed = true;
    _gen++;
    for (final t in _m.values) {
      t.image?.dispose();
    }
    _m.clear();
  }
}
