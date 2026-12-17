// 그림 붙여넣기: 폴더 연결 1회 → assets/ 에 쓰기 → 노드 메모 단락(실행 취소 1단계), 거부 경로, 썸네일.
// 메모리 파일·저장소만 — 실제 사용자 파일 없음.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ValueKey;
import 'package:woohey_mindmap/file/assets.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/io/io_access.dart';
import 'package:woohey_mindmap/file/io/io_store.dart';
import 'package:woohey_mindmap/file/store.dart';
import 'package:woohey_mindmap/map/map_images.dart';

import 'app_harness.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

// 1×1 투명 PNG(실제 디코드 가능)
final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
const fixture = '# 메모\n\n- 하나\n- 둘\n';

Future<AppEnv> openMemo(WidgetTester t, {String md = fixture}) async {
  final fa = FakeAccess()..set('memo.md', utf(md));
  final e = await pumpApp(t, fa: fa);
  fa.queue.add('memo.md');
  await press(t, LogicalKeyboardKey.keyO, meta: true);
  await press(t, LogicalKeyboardKey.arrowRight); // 「하나」
  return e;
}

MemClipboard clip(AppEnv e) => e.c.router.clipboard as MemClipboard;

Future<void> tapKey(WidgetTester t, String key) async {
  await t.tap(find.byKey(ValueKey(key)));
  await t.pumpAndSettle();
}

/// ⌘V(네이티브 경로): 그림 읽기·디코드 확인은 실제 비동기라 runAsync
Future<void> pasteImage(WidgetTester t, AppEnv e, Uint8List bytes) async {
  clip(e).image = ImageInput(bytes.length, () async => bytes);
  await t.runAsync(() async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await t.pumpAndSettle();
}

String assetRel(AppEnv e) => e.fa.files.keys.singleWhere((k) => k.startsWith('assets/'));

void main() {
  testWidgets('처음 붙여넣기: 폴더 연결을 묻고 → assets/에 쓰고 → 메모 단락, 실행 취소 한 번에 원문, 두 번째는 묻지 않는다', (t) async {
    final e = await openMemo(t);
    await pasteImage(t, e, png);
    expect(find.text('그림 폴더 연결'), findsWidgets);
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('dlg-pick')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    final rel = assetRel(e);
    expect(rel, matches(RegExp(r'^assets/[0-9a-f]{16}\.png$')));
    expect(e.fa.get(rel), png);
    expect(e.c.s!.text, '# 메모\n\n- 하나\n\n  ![]($rel)\n\n- 둘\n');
    expect(e.st.docDirs[e.c.s!.docId], isNotNull);
    await press(t, LogicalKeyboardKey.keyZ, meta: true);
    expect(e.c.s!.text, fixture);
    // 두 번째: 기록된 폴더 — 묻지 않고 같은 그림 파일 재사용
    await pasteImage(t, e, png);
    expect(find.byKey(const ValueKey('dlg-pick')), findsNothing);
    expect(e.c.s!.text, '# 메모\n\n- 하나\n\n  ![]($rel)\n\n- 둘\n');
    expect(e.fa.files.keys.where((k) => k.startsWith('assets/')).length, 1);
    await close(t, e);
  }, variant: mac);

  testWidgets('옛 폴더 기록(이 문서가 없는 폴더)은 쓰지 않고 다시 묻는다', (t) async {
    final e = await openMemo(t);
    e.fa.dirs.add('other/');
    e.st.docDirs[e.c.s!.docId] = {'fake': 'other/'};
    await pasteImage(t, e, png);
    expect(find.byKey(const ValueKey('dlg-pick')), findsOneWidget);
    await tapKey(t, 'dlg-cancel');
    expect(e.fa.files.keys.where((k) => k.contains('assets/')), isEmpty);
    expect(e.c.s!.text, fixture);
    await close(t, e);
  }, variant: mac);

  testWidgets('그림을 읽는 동안 선택이 바뀌어도 시작한 노드에 넣는다', (t) async {
    final e = await openMemo(t);
    e.st.docDirs[e.c.s!.docId] = {'fake': ''};
    final gate = Completer<Uint8List>();
    clip(e).image = ImageInput(png.length, () => gate.future);
    await t.runAsync(() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyV);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await press(t, LogicalKeyboardKey.arrowDown); // 「둘」로
    await t.runAsync(() async {
      gate.complete(png);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    expect(e.c.s!.text, startsWith('# 메모\n\n- 하나\n\n  ![](assets/'));
    expect(e.c.s!.text, endsWith('\n\n- 둘\n'));
    await close(t, e);
  }, variant: mac);

  testWidgets('폴더 연결 취소면 그림 파일도 메모도 없다', (t) async {
    final e = await openMemo(t);
    await pasteImage(t, e, png);
    await tapKey(t, 'dlg-cancel');
    expect(e.c.s!.text, fixture);
    expect(e.fa.files.keys.where((k) => k.startsWith('assets/')), isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('그림이 아니면(헤더 판정) 거부, 원문·파일 불변', (t) async {
    final e = await openMemo(t);
    await pasteImage(t, e, Uint8List.fromList(utf8.encode('<svg onload=x>')));
    expect(find.byKey(const ValueKey('dlg-pick')), findsNothing);
    expect(e.c.s!.text, fixture);
    expect(e.fa.files.keys.where((k) => k.startsWith('assets/')), isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('그림 쓰기가 실패하면 메모를 바꾸지 않는다', (t) async {
    final e = await openMemo(t);
    await pasteImage(t, e, png);
    e.fa.fail = 'mkdir';
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('dlg-pick')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    expect(e.c.s!.text, fixture);
    await close(t, e);
  }, variant: mac);

  testWidgets('파일 이름 루트·범위 선택에는 넣지 않는다', (t) async {
    final fa = FakeAccess()..set('list.md', utf('- a\n- b\n'));
    final e = await pumpApp(t, fa: fa);
    fa.queue.add('list.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await pasteImage(t, e, png);
    expect(find.byKey(const ValueKey('dlg-pick')), findsNothing);
    expect(e.c.s!.text, '- a\n- b\n');
    await press(t, LogicalKeyboardKey.arrowRight);
    await press(t, LogicalKeyboardKey.arrowDown, shift: true);
    await pasteImage(t, e, png);
    expect(find.byKey(const ValueKey('dlg-pick')), findsNothing);
    expect(e.c.s!.text, '- a\n- b\n');
    await close(t, e);
  }, variant: mac);

  testWidgets('맵 썸네일: 메모의 로컬 그림을 읽어 제목 아래 그림 행, 원격·탈출 경로는 그리지 않는다', (t) async {
    final e = await openMemo(t, md: '# 메모\n\n- 하나\n\n  ![](assets/a.png)\n- 둘\n\n  ![](https://x.com/a.png) ![](../a.png)\n');
    e.fa.set('assets/a.png', png);
    e.fa.dirs.add('assets/');
    e.st.docDirs[e.c.s!.docId] = {'fake': ''};
    e.c.view.images!.reset();
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    final layout = e.c.view.layout!;
    final one = e.c.s!.tree.children[0], two = e.c.s!.tree.children[1];
    expect(firstLocalImage(one), 'assets/a.png');
    expect(firstLocalImage(two), isNull);
    final h1 = layout.nodes[e.c.s!.idOf(one)]!.rect.height, h2 = layout.nodes[e.c.s!.idOf(two)]!.rect.height;
    expect(h1 > h2 + 1, true); // 1×1 그림 행 + 간격
    expect(find.text('그림 폴더 연결 필요'), findsNothing);
    await close(t, e);
  }, variant: mac);

  testWidgets('폴더 기록이 없으면 썸네일은 「그림 폴더 연결 필요」 + 상단 바 버튼', (t) async {
    final e = await openMemo(t, md: '# 메모\n\n- 하나\n\n  ![](assets/a.png)\n');
    for (var i = 0; i < 3; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(find.text('그림 폴더 연결 필요'), findsWidgets); // 노드 층 + 선택 표시 층
    expect(find.byKey(const ValueKey('btn-images')), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  test('IoStore: putDoc이 그림 폴더 기록을 지우지 않는다(C4)', () async {
    final tmp = await Directory.systemTemp.createTemp('woohey-img-');
    addTearDown(() => tmp.delete(recursive: true));
    final st = IoStore(() async => tmp)..allowWrites();
    await st.putDoc(DocRec(docId: 'd', handle: IoFile('/x/a.md'), lastOpenedAt: 1));
    await st.putDocDir('d', {'path': '/x'});
    await st.putDoc(DocRec(docId: 'd', handle: IoFile('/x/a.md'), lastOpenedAt: 2));
    expect(await st.docDir('d'), {'path': '/x'});
    await st.putDocDir('d', null);
    expect(await st.docDir('d'), isNull);
    expect((await st.allDocs()).single.lastOpenedAt, 2);
  });

  Future<AppEnv> newMapWithRoot(WidgetTester t, [FakeStore? st]) async {
    final e = await pumpApp(t, st: st);
    await press(t, LogicalKeyboardKey.enter); // 첫 화면 「새 맵」
    await type(t, '루트');
    await press(t, LogicalKeyboardKey.enter);
    expect(e.c.s!.text, '# 루트\n');
    expect(e.c.flow.handle, isNull);
    return e;
  }

  testWidgets('새 맵(저장 전): 「먼저 저장하세요」 — 취소면 아무것도 바뀌지 않는다', (t) async {
    final e = await newMapWithRoot(t);
    await pasteImage(t, e, png);
    expect(find.text('먼저 저장하세요'), findsOneWidget);
    await tapKey(t, 'dlg-cancel');
    expect(e.c.s!.text, '# 루트\n');
    expect(e.fa.files, isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('새 맵(저장 전): 「저장…」 → 저장 대화상자 → 저장한 폴더가 곧 그림 폴더(다시 묻지 않음) → 그림 단락', (t) async {
    final e = await newMapWithRoot(t);
    await pasteImage(t, e, png);
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('dlg-save')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('dlg-name')), 'r.md');
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('dlg-ok')));
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await t.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pumpAndSettle();
    }
    expect(find.byKey(const ValueKey('dlg-pick')), findsNothing, reason: 'toast: ${e.c.toastMsg}'); // 저장 위치 = 문서 폴더
    expect(e.fa.get('r.md'), isNotNull);
    expect(e.fa.files.keys.where((k) => k.startsWith('assets/')), isNotEmpty, reason: 'toast: ${e.c.toastMsg} text: ${e.c.s!.text}');
    final rel = assetRel(e);
    expect(e.c.s!.text, '# 루트\n\n![]($rel)\n');
    await close(t, e);
  }, variant: mac);

  testWidgets('시작 대상의 파일 연결이 지금과 다르면(그 사이 문서가 바뀜) 넣지 않는다', (t) async {
    final e = await openMemo(t);
    e.st.docDirs[e.c.s!.docId] = {'fake': ''};
    final c = e.c;
    await t.runAsync(() => c.insertImage(ImageInput(png.length, () async => png), at: (s: c.s!, id: c.s!.selection, fh: FakeFile('old.md'))));
    await t.pumpAndSettle();
    expect(c.s!.text, fixture);
    expect(e.fa.files.keys.where((k) => k.startsWith('assets/')), isEmpty);
    await close(t, e);
  }, variant: mac);

  testWidgets('폴더 기록 저장이 실패해도 이번 실행에서는 그 폴더로 썸네일을 그린다', (t) async {
    final st = _FailDirStore()..failDir = true;
    final fa = FakeAccess()..set('memo.md', utf(fixture));
    final e = await pumpApp(t, fa: fa, st: st);
    fa.queue.add('memo.md');
    await press(t, LogicalKeyboardKey.keyO, meta: true);
    await press(t, LogicalKeyboardKey.arrowRight);
    await pasteImage(t, e, png);
    await t.runAsync(() async {
      await t.tap(find.byKey(const ValueKey('dlg-pick')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    expect(st.docDirs, isEmpty);
    expect(e.c.s!.text, contains('![](assets/'));
    for (var i = 0; i < 5; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(find.text('그림 폴더 연결 필요'), findsNothing);
    expect(find.byKey(const ValueKey('btn-images')), findsNothing);
    await close(t, e);
  }, variant: mac);
}

class _FailDirStore extends FakeStore {
  bool failDir = false;
  @override
  Future<void> putDocDir(String docId, Object? rec) async {
    if (failDir) throw StateError('putDocDir 실패(테스트)');
    return super.putDocDir(docId, rec);
  }
}
