// 실제 IndexedDB(브라우저)에서 그림 폴더 기록: 폴더 핸들의 구조화 복제, putDoc이 dir을 보존(한 트랜잭션), putDocDir(null) 삭제.
// 폴더 피커는 자동화할 수 없어 OPFS(navigator.storage.getDirectory) 핸들을 쓴다 — 같은 FileSystemDirectoryHandle 형식.
// 실행: CHROME_EXECUTABLE=<Playwright Chromium> fvm flutter test --platform chrome test/web/web_store_dir_test.dart
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/store.dart';
import 'package:woohey_mindmap/file/web/web_access.dart';
import 'package:woohey_mindmap/file/web/web_store.dart';

void main() {
  test('폴더 핸들 기록 왕복 + putDoc 보존 + 삭제', () async {
    final root = await web.window.navigator.storage.getDirectory().toDart;
    final fa = WebAccess();
    final st = WebStore()..allowWrites();
    const id = 'img-dir-test';
    final dir = WebDir(root);
    await st.putDoc(const DocRec(docId: id, lastOpenedAt: 1));
    await st.putDocDir(id, fa.dirToRecord(dir));
    await st.putDoc(const DocRec(docId: id, lastOpenedAt: 2)); // dir을 지우면 안 된다
    final back = fa.dirFromRecord(await st.docDir(id));
    expect(back, isA<WebDir>());
    expect((await (back! as WebDir).js.isSameEntry(root).toDart).toDart, isTrue);
    expect(await fa.dirPermission(back, write: true, request: false), Perm.granted); // OPFS는 늘 허용
    // 하위 폴더 생성·파일 쓰기·읽기(실제 FileSystem API)
    final sub = await fa.subdir(back, 'assets', create: true);
    final f = await fa.create(sub!, 'a.bin');
    await fa.writeBytes(f, Uint8List.fromList([1, 2, 3]));
    expect(await fa.fileSize(f), 3);
    expect(await fa.readBytes(f), [1, 2, 3]);
    expect(await fa.subdir(back, 'nope'), isNull);
    await st.putDocDir(id, null);
    expect(await st.docDir(id), isNull);
    expect((await st.allDocs()).where((d) => d.docId == id).single.lastOpenedAt, 2);
    await st.deleteDoc(id);
    await root.removeEntry('assets', web.FileSystemRemoveOptions(recursive: true)).toDart;
  });
}
