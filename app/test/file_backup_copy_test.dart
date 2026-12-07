// 「백업을 다른 이름으로 저장 직후 사본이 외부에서 바뀌면 원래 백업을 지우지 않는다」
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/fake.dart';

import 'file_flow_test.dart' show Env, bytes;

class _ReplaceCopyAfterWrite extends FakeAccess {
  @override
  Future<void> writeBytes(FileHandle h, Uint8List content) async {
    await super.writeBytes(h, content);
    if (h.name == 'copy.md') set(h.name, bytes('# 외부 앱이 다시 씀\n'));
  }
}

void main() {
  test('사본 쓰기 직후 외부 변경이 끼면 원래 백업을 남긴다', () async {
    final env = Env(_ReplaceCopyAfterWrite());
    env.fa.set('original.md', bytes('# 기준선\n'));
    await env.open('original.md');
    final id = env.s.docId;
    env.edit('기준선', '내 편집');
    await env.flow.backupIdle();
    final fresh = await env.restart();
    fresh.fa.set('original.md', bytes('# 원본도 외부 변경\n'));
    fresh.fa.queue.add('original.md');
    final opening = fresh.flow.open();
    (await fresh.dlg('백업한 편집이 있는데, 그 뒤 파일도 바뀌었습니다')).choose('백업을 다른 이름으로 저장');
    await fresh.saveName('copy.md');
    expect(await opening, isTrue);
    expect(fresh.text, '# 외부 앱이 다시 씀\n');
    expect(fresh.backupOf(id)?['text'], '# 내 편집\n');
  });
}
