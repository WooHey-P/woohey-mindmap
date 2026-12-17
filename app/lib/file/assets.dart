// 그림 붙여넣기: 경로 검증·형식 판정·문서 폴더의 assets/ 에 쓰기·읽기.
// 원격 그림은 절대 불러오지 않는다 — 문서 폴더 안 상대 경로만.
import 'dart:typed_data';


import 'access.dart';

export 'package:mindmap_core/model.dart' show safeRelPath, sniffImage, imageDims;
import 'store.dart' show sha256Hex;

/// 그림 크기 상한(D3). 읽기 전에 size로, 읽은 뒤 길이로 다시 확인
const maxImageBytes = 20 * 1024 * 1024;

/// 원본 화소 상한(C13)
const maxImagePixels = 40000000;

/// 클립보드·파일 고르기로 들어온 그림(플랫폼 중립). 바이트는 크기 확인 뒤에 읽는다
class ImageInput {
  final int size;
  final Future<Uint8List> Function() read;
  const ImageInput(this.size, this.read);
}



/// 메모에 넣을 그림 단락. 공백이 있으면 <…>로(CommonMark 링크 목적지)
String imageMarkdown(String rel) => rel.contains(' ') ? '![](<$rel>)' : '![]($rel)';

/// 메모 끝에 단락 하나 더하기
String joinNote(String note, String para) => note.trim().isEmpty ? para : '${note.trimRight()}\n\n$para';

const assetsDir = 'assets';

bool _same(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class Assets {
  final FileAccess fa;
  Assets(this.fa);

  /// 그림을 dir/assets/에 쓰고 상대 경로('assets/xxxx.png')를 돌려준다(C3).
  /// 같은 이름이 있으면 바이트가 같을 때만 재사용, 다르면 전체 해시 이름으로 한 번 더, 그것도 다르면 실패.
  /// 기존의 다른 바이트는 덮어쓰지 않는다. 쓴 뒤 다시 읽어 확인
  Future<String> save(DirHandle dir, Uint8List bytes, String ext) async {
    final sub = await fa.subdir(fa.imageRoot(dir), assetsDir, create: true);
    if (sub == null) throw const AccessError('NotFoundError', 'assets 폴더를 만들지 못했습니다');
    final hash = sha256Hex(bytes);
    for (final name in ['${hash.substring(0, 16)}.$ext', '$hash.$ext']) {
      final ex = await fa.existing(sub, name);
      if (ex != null) {
        // 크기가 다르면 읽지 않고 다음 이름(빈 실패 잔재도 다른 내용 — 덮어쓰지 않는다, C3)
        final n = await fa.fileSize(ex);
        if (n != null && n != bytes.length) continue;
        if (_same(await fa.readBytes(ex), bytes)) return '$assetsDir/$name';
        continue;
      }
      final f = await fa.create(sub, name);
      final now = await fa.readBytes(f);
      if (now.isNotEmpty && !_same(now, bytes)) continue; // 그 사이 다른 내용이 생김
      if (now.isEmpty) await fa.writeBytes(f, bytes);
      if (!_same(await fa.readBytes(f), bytes)) throw const AccessError('InvalidStateError', '그림을 쓴 뒤 내용이 다릅니다');
      return '$assetsDir/$name';
    }
    throw const AccessError('InvalidModificationError', '같은 이름의 다른 그림이 있습니다');
  }

  /// 조각을 따라 하위 폴더 → 파일 읽기. 없으면 null, 상한 초과면 TooBig 오류
  Future<Uint8List?> read(DirHandle dir, List<String> segs) async {
    var d = fa.imageRoot(dir); // 문서 폴더 바로 아래 그림도 링크 거부(필수 1)
    for (final s in segs.take(segs.length - 1)) {
      final n = await fa.subdir(d, s);
      if (n == null) return null;
      d = n;
    }
    final f = await fa.existing(d, segs.last);
    if (f == null) return null;
    final n = await fa.fileSize(f);
    if (n != null && n > maxImageBytes) throw const AccessError('QuotaExceededError', '그림이 너무 큽니다'); // 읽기 전에(필수 5)
    final b = await fa.readBytes(f);
    if (b.length > maxImageBytes) throw const AccessError('QuotaExceededError', '그림이 너무 큽니다');
    return b;
  }
}
