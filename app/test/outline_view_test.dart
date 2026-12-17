// 아웃라인 패널 위젯 테스트(⌥Enter 포함).
// 호스트는 앱 조정자(controller.dart)의 OutlineHost·NoteHost 구현을 줄인 것(맵 화면 대신 포커스 노드 하나). 세션은 문자열로 만든다.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' hide Clip;
import 'package:woohey_mindmap/note/note_panel.dart';
import 'package:woohey_mindmap/outline/md_commands.dart';
import 'package:woohey_mindmap/outline/outline_view.dart';

import 'input_ime_test.dart' show webComposingKey;

const sample = '''# 여름 휴가 계획

- 장소 후보
  - 제주
  - 강릉
  - 교토 `KIX`

    벚꽃 시즌은 피하기. 숙소는
    교토역 근처가 이동이 편함.

- 예산
  - 항공 **40만**
  - 숙소 1박 15만 이하
- 할 일
  - [x] 연차 신청
  - [ ] 여권 만료일 확인
''';

int lineEnd(String doc, String line) => doc.indexOf(line) + line.length;

class Host implements OutlineHost, NoteHost {
  Host(String text) : s = openSession(utf8.encode(text), name: '여름 휴가 계획') {
    outline = OutlineView(this);
    note = NotePanel(this);
    outline.attach(s);
    s.subscribe((c) {
      outline.sync(c.tr);
      if (c.reason != Reason.outline) outline.mark(s.selectedNode, !outline.hasFocus);
    });
  }

  final DocSession s;
  late final OutlineView outline;
  late final NotePanel note;
  final mapFocus = FocusNode(debugLabel: 'map');
  final toasts = <String>[];

  String? id(String title) {
    String? hit;
    void walk(MNode n) {
      if (hit == null && n.title == title) hit = s.idOf(n);
      n.children.forEach(walk);
    }

    walk(s.tree);
    return hit;
  }

  // 커서 → 맵 선택(테스트는 150ms 지연 없이 바로)
  void cursorToMap() {
    final nid = s.idOf(nodeAtPos(s.tree, outline.head))!;
    if (nid == s.selection && s.range == null) return; // 같은 노드 안 이동: 강조·맵 갱신 생략
    s.select(nid);
    outline.mark(s.selectedNode, !outline.hasFocus);
  }

  @override
  DocSession session() => s;
  @override
  void cursor(bool docChanged) => cursorToMap();
  @override
  void escape() {
    cursorToMap();
    mapFocus.requestFocus();
  }

  @override
  void f6() => escape();
  @override
  void openNote() {
    cursorToMap();
    note.show(s.selection, NoteFrom.outline);
  }

  @override
  void blur() {}
  @override
  MNode current() => s.selectedNode;
  @override
  void toast(String msg) => toasts.add(msg);
  @override
  void closed(NoteFrom from, bool refocus) {
    if (!refocus) return;
    if (from == NoteFrom.map) return mapFocus.requestFocus();
    var head = outline.head;
    final t = s.nodeOf(note.targetId);
    if (t != null && s.idOf(nodeAtPos(s.tree, head)) != note.targetId) head = t.virtual ? 0 : t.headSpan.end;
    outline.focus(head);
  }

  @override
  void stateChanged() {}
  @override
  void edited() {}

  Widget app() => MaterialApp(
        home: Scaffold(
          body: Row(children: [
            Expanded(child: Focus(focusNode: mapFocus, child: const SizedBox.expand())),
            SizedBox(
              width: 420,
              child: Stack(children: [
                Positioned.fill(child: OutlinePanel(view: outline)),
                Positioned.fill(child: NotePanelView(note: note)),
              ]),
            ),
          ]),
        ),
      );
}

Future<Host> boot(WidgetTester tester, [String text = sample]) async {
  final h = Host(text);
  await tester.pumpWidget(h.app());
  return h;
}

Future<void> outlineAt(WidgetTester tester, Host h, int pos) async {
  h.outline.focus(pos);
  await tester.pump();
}

/// 커서 자리에 글자 입력(플랫폼 입력과 같은 경로)
Future<void> type(WidgetTester tester, Host h, String t, {bool composing = false}) async {
  final v = h.outline.controller.value;
  final at = v.selection.start;
  final start = v.composing.isValid ? v.composing.start : at;
  final end = v.composing.isValid ? v.composing.end : v.selection.end;
  final text = v.text.replaceRange(start, end, t);
  tester.testTextInput.updateEditingValue(TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: start + t.length),
    composing: composing ? TextRange(start: start, end: start + t.length) : TextRange.empty,
  ));
  await tester.pump();
}

Future<void> commit(WidgetTester tester, Host h) async {
  final v = h.outline.controller.value;
  tester.testTextInput.updateEditingValue(v.copyWith(composing: TextRange.empty));
  await tester.pump();
}

Future<void> chord(WidgetTester tester, List<LogicalKeyboardKey> mods, LogicalKeyboardKey key) async {
  for (final m in mods) {
    await tester.sendKeyDownEvent(m);
  }
  await tester.sendKeyEvent(key);
  for (final m in mods.reversed) {
    await tester.sendKeyUpEvent(m);
  }
  await tester.pump();
}

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

void main() {
  testWidgets('아웃라인 타이핑 → 세션 원문·트리(같은 노드 id), 포커스는 아웃라인', (tester) async {
    final h = await boot(tester);
    final gang = h.id('강릉');
    await outlineAt(tester, h, lineEnd(sample, '  - 강릉'));
    expect(h.s.selection, gang); // 커서 줄의 노드가 맵에서 선택
    await type(tester, h, '역');
    expect(h.s.text, sample.replaceFirst('  - 강릉\n', '  - 강릉역\n'));
    expect(h.id('강릉역'), gang);
    expect(h.s.selection, gang);
    expect(h.outline.focusNode.hasFocus, isTrue);
    expect(h.outline.controller.text, h.s.text);
  });

  testWidgets('맵 ⌘Z가 아웃라인 편집을 되돌림(교차 이력), 다시 실행', (tester) async {
    final h = await boot(tester);
    await outlineAt(tester, h, lineEnd(sample, '  - 강릉'));
    await type(tester, h, '역');
    h.escape();
    await tester.pump();
    expect(h.mapFocus.hasFocus, isTrue);
    expect(cmd.undo(h.s), isTrue);
    await tester.pump();
    expect(h.s.text, sample);
    expect(h.outline.controller.text, sample);
    expect(cmd.redo(h.s), isTrue);
    await tester.pump();
    expect(h.outline.controller.text, sample.replaceFirst('  - 강릉\n', '  - 강릉역\n'));
  });

  testWidgets('맵 명령 → 아웃라인 원문 반영(커서는 변경으로 옮김)·제목 줄 강조, 아웃라인 ⌘Z가 맵 명령을 되돌림', (tester) async {
    final h = await boot(tester);
    final at = lineEnd(sample, '- 예산');
    await outlineAt(tester, h, at);
    expect(cmd.addChild(h.s, h.id('제주')!, '한라산').ok, isTrue);
    await tester.pump();
    const added = '    - 한라산\n';
    expect(h.outline.controller.text, contains('  - 제주\n$added'));
    expect(h.outline.head, at + added.length);
    expect(h.outline.controller.selection.extentOffset, at + added.length);
    final t = h.outline.controller.text;
    expect(h.outline.titleLines, [t.indexOf('    - 한라산')]);
    await chord(tester, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.keyZ);
    expect(h.s.text, sample);
    expect(h.outline.controller.text, sample);
    expect(h.outline.head, at);
    expect(h.outline.focusNode.hasFocus, isTrue);
    expect(redoDepth(h.s.state), 1); // TextField 자체 이력이 아니라 세션 이력으로 되돌렸다
  }, variant: mac);

  testWidgets('커서 ↔ 선택: 줄 → 맵 선택(포커스는 아웃라인), 숨은 노드 줄이면 그 조상만 펼침, 메모 줄은 그 노드', (tester) async {
    final h = await boot(tester);
    h.s.toggleFold(h.id('장소 후보')!);
    h.s.toggleFold(h.id('할 일')!);
    await outlineAt(tester, h, sample.indexOf('- 예산') + 3);
    expect(h.s.selection, h.id('예산'));
    expect(h.outline.focusNode.hasFocus, isTrue);
    await outlineAt(tester, h, lineEnd(sample, '  - 강릉') - 1);
    expect(h.s.selection, h.id('강릉'));
    expect(h.s.folded, {h.id('할 일')}); // 장소 후보만 펼쳐짐
    await outlineAt(tester, h, sample.indexOf('    교토역'));
    expect(h.s.selection, h.id('교토 `KIX`'));
    await tester.pump();
    expect(h.outline.titleLines, [sample.indexOf('  - 교토')]);
    expect(h.outline.noteLines, [sample.indexOf('    벚꽃'), sample.indexOf('    교토역')]);
    expect(h.s.text, sample);
  });

  testWidgets('같은 노드 안 커서 이동은 강조를 다시 하지 않음', (tester) async {
    final h = await boot(tester);
    await outlineAt(tester, h, sample.indexOf('    벚꽃'));
    await tester.pump();
    final m0 = h.outline.marks;
    for (var i = 1; i <= 5; i++) {
      h.outline.controller.selection = TextSelection.collapsed(offset: sample.indexOf('    벚꽃') + i);
      await tester.pump();
    }
    expect(h.outline.marks, m0);
    h.outline.controller.selection = TextSelection.collapsed(offset: sample.indexOf('- 예산') + 2);
    await tester.pump();
    expect(h.s.selection, h.id('예산'));
    expect(h.outline.marks, m0 + 1);
  });

  testWidgets('Tab·⇧Tab = 원문 줄 들여·내어쓰기(세션 이력 한 단계씩)', (tester) async {
    final h = await boot(tester);
    final at = lineEnd(sample, '  - 강릉');
    await outlineAt(tester, h, at);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(h.s.text, sample.replaceFirst('  - 강릉\n', '    - 강릉\n'));
    expect(h.outline.head, at + 2);
    expect(h.s.nodeOf(h.s.selection)!.parent!.title, '제주'); // 커서 노드가 제주 자식
    await chord(tester, [LogicalKeyboardKey.shiftLeft], LogicalKeyboardKey.tab);
    expect(h.s.text, sample);
    expect(h.outline.focusNode.hasFocus, isTrue);
  });

  testWidgets('Enter = 목록 기호 이어 쓰기, 곧바로 Esc → 맵 선택은 새 줄 노드', (tester) async {
    const md = '# Root\n\n- A\n- B\n';
    final h = await boot(tester, md);
    await outlineAt(tester, h, md.indexOf('- A') + 3);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(h.s.text, '# Root\n\n- A\n- \n- B\n');
    await type(tester, h, 'New');
    expect(h.s.text, '# Root\n\n- A\n- New\n- B\n');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(h.s.selection, h.id('New'));
    expect(h.mapFocus.hasFocus, isTrue);
  });

  testWidgets('조합 중 Enter는 조합만 확정(줄바꿈·노드 없음), 다음 Enter는 원문 줄바꿈 + 목록 기호, 조합은 ⌘Z 한 번', (tester) async {
    final h = await boot(tester);
    final nodes = h.s.tree.children.length;
    await outlineAt(tester, h, lineEnd(sample, '  - 강릉'));
    await type(tester, h, 'ㄱ', composing: true);
    expect(h.outline.composing, isTrue);
    await type(tester, h, '가', composing: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter); // IME가 가져가는 키: 아웃라인은 처리하지 않는다
    await commit(tester, h);
    expect(h.outline.composing, isFalse);
    expect(h.s.text, sample.replaceFirst('  - 강릉\n', '  - 강릉가\n'));
    expect(h.s.tree.children.length, nodes);
    expect(h.outline.focusNode.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(h.s.text, sample.replaceFirst('  - 강릉\n', '  - 강릉가\n  - \n'));
    expect(cmd.undo(h.s), isTrue); // 줄바꿈
    expect(cmd.undo(h.s), isTrue); // 조합(시작 + 조합 중 변경이 한 단계)
    await tester.pump();
    expect(h.s.text, sample);
  });

  testWidgets('조합 중 Tab은 조합만(포커스 이동·들여쓰기 없음), 웹 순서로 늦게 온 Tab도 — 다음 새 Tab에만 들여쓰기', (tester) async {
    final h = await boot(tester);
    await outlineAt(tester, h, lineEnd(sample, '  - 강릉'));
    await type(tester, h, '가', composing: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab); // 조합 중 도착(네이티브 순서)
    await tester.pump();
    expect(h.outline.focusNode.hasFocus, isTrue);
    await commit(tester, h);
    await type(tester, h, '나', composing: true);
    await webComposingKey(tester, LogicalKeyboardKey.tab, () => commit(tester, h));
    expect(h.outline.focusNode.hasFocus, isTrue);
    expect(h.s.text, sample.replaceFirst('  - 강릉\n', '  - 강릉가나\n'));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(h.s.text, sample.replaceFirst('  - 강릉\n', '    - 강릉가나\n'));
  });

  testWidgets('조합을 끝낸 Tab을 누른 채 생기는 반복은 뗄 때까지 명령 아님(웹·네이티브 순서), 일반 Tab 반복은 들여쓰기', (tester) async {
    final h = await boot(tester);
    await outlineAt(tester, h, lineEnd(sample, '  - 강릉'));
    await type(tester, h, '가', composing: true);
    await webComposingKey(tester, LogicalKeyboardKey.tab, () => commit(tester, h), repeats: 3);
    expect(h.s.text, sample.replaceFirst('  - 강릉\n', '  - 강릉가\n'));
    await type(tester, h, '나', composing: true);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.tab); // 네이티브: 조합 중 도착
    await commit(tester, h);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(h.s.text, sample.replaceFirst('  - 강릉\n', '  - 강릉가나\n'));
    expect(h.outline.focusNode.hasFocus, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(h.s.text, sample.replaceFirst('  - 강릉\n', '      - 강릉가나\n'));
  });

  testWidgets('아웃라인 조합 중에는 busy(맵 명령 금지 계약) — 조합이 끝나면 미룬 강조를 다시', (tester) async {
    final h = await boot(tester);
    await outlineAt(tester, h, lineEnd(sample, '  - 강릉'));
    await type(tester, h, 'ㄱ', composing: true);
    final m0 = h.outline.marks;
    h.outline.mark(h.s.selectedNode, true);
    await tester.pump();
    expect(h.outline.marks, m0); // 조합 줄을 건드리지 않게 미룸
    await commit(tester, h);
    await tester.pump();
    expect(h.outline.marks, m0 + 1);
  });

  testWidgets('세션이 거부한 입력(고립 surrogate)은 입력란에서도 되돌린다', (tester) async {
    final h = await boot(tester);
    await outlineAt(tester, h, 2);
    await type(tester, h, '\ud800');
    expect(h.s.text, sample);
    expect(h.outline.controller.text, sample);
    expect(h.s.rev, 0);
  });

  testWidgets('⌥Enter: 아웃라인 커서 노드의 메모를 열고, Esc로 적용하면 열기 직전 커서로 돌아감', (tester) async {
    final h = await boot(tester);
    await outlineAt(tester, h, sample.indexOf('  - 강릉') + 5);
    await chord(tester, [LogicalKeyboardKey.altLeft], LogicalKeyboardKey.enter);
    expect(h.note.open, isTrue);
    expect(h.note.targetId, h.id('강릉'));
    expect(h.note.title, '메모 — 강릉');
    h.note.discard();
    await tester.pump();

    final at = lineEnd(sample, '- 예산');
    await outlineAt(tester, h, at);
    await chord(tester, [LogicalKeyboardKey.altLeft], LogicalKeyboardKey.enter);
    expect(h.note.focusNode.hasFocus, isTrue);
    expect(h.note.button, '적용하고 아웃라인으로');
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: '메모 문단', selection: TextSelection.collapsed(offset: 5)));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(h.note.open, isFalse);
    expect(h.s.text, sample.replaceFirst('- 예산\n', '- 예산\n\n  메모 문단\n\n'));
    expect(h.outline.focusNode.hasFocus, isTrue);
    expect(h.outline.head, at);
    expect(h.s.selection, h.id('예산'));
  });

  test('insertNewlineContinueMarkup: 빈 항목 Enter는 두 항목 목록을 느슨하게, 다시 Enter는 기호를 지움(lang-markdown 규칙)', () {
    const a = '- A\n- ';
    final r1 = insertNewlineContinueMarkup(a, a.length, a.length)!;
    final b = r1.apply(a);
    expect(b, '- A\n\n- ');
    final r2 = insertNewlineContinueMarkup(b, r1.head, r1.head)!;
    expect(r2.apply(b), '- A\n\n');
    // 번호 목록은 다음 번호, 뒤 항목 번호를 민다
    const o = '1. a\n2. b\n';
    final r3 = insertNewlineContinueMarkup(o, 4, 4)!;
    expect(r3.apply(o), '1. a\n2. \n3. b\n');
    // 목록 밖·코드 안은 거절(→ 들여쓰기 이어 쓰기)
    expect(insertNewlineContinueMarkup('para', 4, 4), isNull);
    const code = '- a\n  ```\n  x\n  ```\n';
    expect(insertNewlineContinueMarkup(code, code.indexOf('x') + 1, code.indexOf('x') + 1), isNull);
    expect(newlineAndIndent('    x', 5, 5).apply('    x'), '    x\n    ');
  });

  test('deleteMarkupBackward: @codemirror/lang-markdown 6.5.3 실행 결과와 같다(| = 커서)', () {
    // 기대값은 node에서 lang-markdown deleteMarkupBackward를 같은 입력으로 실행해 얻었다
    const cases = {
      '- a\n- |': '- a\n  |',
      '- |': '|',
      '- a\n  - |': '- a\n  |',
      '- a\n  - b\n  - |': '- a\n  - b\n    |',
      '- a\n-   |': '- a\n- |',
      '> |': '|',
      '> a\n> |': '> a\n|',
      '1. a\n2. |': '1. a\n   |',
      '- [ ] |': '|',
      '- a\n  |': '- a\n|',
      '- a\n- b\n  |': '- a\n- b\n|',
      '# R\n\n- A\n  - |\n- B\n': '# R\n\n- A\n  |\n- B\n',
    };
    cases.forEach((src, want) {
      final pos = src.indexOf('|');
      final doc = src.replaceFirst('|', '');
      final r = deleteMarkupBackward(doc, pos, pos);
      expect(r, isNotNull, reason: src);
      final out = r!.apply(doc);
      expect('${out.substring(0, r.head)}|${out.substring(r.head)}', want, reason: src);
    });
    for (final src in ['- a|', 'text|']) {
      final pos = src.indexOf('|');
      expect(deleteMarkupBackward(src.replaceFirst('|', ''), pos, pos), isNull, reason: src);
    }
  });

  test('deleteLine: 선택한 줄을 앞 줄바꿈과 함께(첫 줄이면 뒤 줄바꿈과), 커서는 다음 줄 같은 열', () {
    String run(String src, [int? anchor]) {
      final head = src.indexOf('|');
      final doc = src.replaceFirst('|', '');
      final r = deleteLine(doc, anchor ?? head, head);
      final out = r.apply(doc);
      return '${out.substring(0, r.head)}|${out.substring(r.head)}';
    }

    expect(run('a\nb|c\nde'), 'a\nd|e');
    expect(run('a|b\ncd'), 'c|d');
    expect(run('a\nb|c'), 'a|');
    expect(run('a\nbc\nd|e\nf', 2), 'a\nf|'); // 두 줄 선택(anchor는 bc 줄 맨 앞)
    expect(deleteLine('x', 1, 1).userEvent, 'delete.line');
  });

  testWidgets('아웃라인 Backspace는 목록 기호 한 단계, ⇧⌘K 줄 삭제, ⌘[·⌘] 내어·들여쓰기(CodeMirror keymap)', (tester) async {
    const md = '# R\n\n- A\n  - \n- B\n';
    final h = await boot(tester, md);
    await outlineAt(tester, h, md.indexOf('  - \n') + 4);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(h.s.text, '# R\n\n- A\n  \n- B\n');
    await chord(tester, [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.shiftLeft], LogicalKeyboardKey.keyK);
    expect(h.s.text, '# R\n\n- A\n- B\n');
    await outlineAt(tester, h, h.s.text.length - 1);
    await chord(tester, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.bracketRight);
    expect(h.s.text, '# R\n\n- A\n  - B\n');
    await chord(tester, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.bracketLeft);
    expect(h.s.text, '# R\n\n- A\n- B\n');
    expect(h.outline.focusNode.hasFocus, isTrue);
  }, variant: mac);
}
