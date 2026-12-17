// 그림 폴더 기록과 다른 이름 저장(flow._relinkDir): 새 파일이면 고른 저장 위치 폴더를 기록,
// 기존 파일 덮어쓰기면 비움, 기록 실패해도 저장은 성공. 메모리 파일·저장소만.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/file/fake.dart';

import 'file_flow_test.dart' show Env, bytes;

class _FailDirStore extends FakeStore {
  bool failDir = false;
  @override
  Future<void> putDocDir(String docId, Object? rec) async {
    if (failDir) throw StateError('putDocDir 실패(테스트)');
    return super.putDocDir(docId, rec);
  }
}

void main() {
  test('다른 이름 저장(새 파일): 고른 저장 위치 폴더를 이 문서의 그림 폴더로 기록', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    final f = e.flow.saveAs();
    await e.saveName('new.md');
    expect(await f, isTrue);
    expect(e.st.docDirs[e.s.docId], {'fake': ''});
  });

  test('다른 이름 저장(기존 파일 덮어쓰기): 폴더를 모르니 기록을 비운다(다음 그림 때 다시 묻는다)', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    e.fa.set('b.md', bytes('# B\n'));
    await e.open('a.md');
    e.st.docDirs[e.s.docId] = {'fake': 'old/'};
    final f = e.flow.saveAs();
    await e.saveName('b.md');
    (await e.dlg('같은 이름의 파일이 이미 있습니다')).choose('덮어쓰기…');
    (await e.dlg('「b.md」을(를) 덮어쓸까요?')).choose('덮어쓰기');
    expect(await f, isTrue);
    expect(e.st.docDirs.containsKey(e.s.docId), isFalse);
  });

  test('폴더 기록 쓰기가 실패해도 다른 이름 저장은 성공(옛 기록은 컨트롤러가 쓰기 전에 확인해 거른다)', () async {
    final st = _FailDirStore();
    final e = Env(null, st);
    e.fa.set('a.md', bytes('# A\n\n- x\n'));
    await e.open('a.md');
    st.docDirs[e.s.docId] = {'fake': 'old/'};
    st.failDir = true;
    final f = e.flow.saveAs();
    await e.saveName('new.md');
    expect(await f, isTrue);
    expect(e.fa.get('new.md'), isNotNull);
    expect(st.docDirs[e.s.docId], {'fake': 'old/'}); // 남은 옛 기록 — image_paste_test의 「옛 폴더 기록은 다시 묻는다」가 막는다
  });

  test('그림 참조가 있는 문서를 다른 이름으로 저장하면 「그림은 옮기지 않았습니다」 안내, 없으면 안내 없음', () async {
    final e = Env();
    e.fa.set('a.md', bytes('# A\n\n- x\n\n  ![](assets/p.png)\n'));
    e.fa.set('b.md', bytes('# B\n\n- y\n\n  ![](https://x.com/p.png)\n'));
    await e.open('a.md');
    var f = e.flow.saveAs();
    await e.saveName('a2.md');
    expect(await f, isTrue);
    expect(e.host.toasts.where((t) => t.contains('그림')), hasLength(1));
    final e2 = Env();
    e2.fa.set('b.md', bytes('# B\n\n- y\n\n  ![](https://x.com/p.png)\n'));
    await e2.open('b.md');
    f = e2.flow.saveAs();
    await e2.saveName('b2.md');
    expect(await f, isTrue);
    expect(e2.host.toasts.where((t) => t.contains('그림')), isEmpty); // 원격 그림만이면 안내 없음
  });

  test('Fake: 그림 크기는 파일 길이로(읽기 없이)', () async {
    final fa = FakeAccess()..set('x', Uint8List(5));
    expect(await fa.fileSize(FakeFile('x')), 5);
    expect(fa.reads, 0);
  });
}
