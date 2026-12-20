// 메모 드로어 위젯 테스트(맵에서 연 경로). 아웃라인에서 연 경로는 outline_view_test.dart.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/commands.dart' as cmd;
import 'package:mindmap_core/mindmap_core.dart' hide Clip;
import 'package:woohey_mindmap/note/note_panel.dart';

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

class Host implements NoteHost {
  Host() : s = openSession(utf8.encode(sample), name: '여름 휴가 계획') {
    note = NotePanel(this);
  }
  final DocSession s;
  late final NotePanel note;
  final mapFocus = FocusNode(debugLabel: 'map');
  final toasts = <String>[];
  final closes = <(NoteFrom, bool)>[];
  int edits = 0;

  String id(String title) {
    String? hit;
    void walk(MNode n) {
      if (hit == null && n.title == title) hit = s.idOf(n);
      n.children.forEach(walk);
    }

    walk(s.tree);
    return hit!;
  }

  @override
  DocSession session() => s;
  @override
  void toast(String msg) => toasts.add(msg);
  @override
  void closed(NoteFrom from, bool refocus) {
    closes.add((from, refocus));
    if (refocus) mapFocus.requestFocus();
  }

  @override
  void stateChanged() {}
  @override
  void edited() => edits++;

  Widget app() => MaterialApp(
        home: Scaffold(
          body: Row(children: [
            Expanded(child: Focus(focusNode: mapFocus, autofocus: true, child: const SizedBox.expand())),
            SizedBox(width: 420, child: NotePanelView(note: note)),
          ]),
        ),
      );
}

Future<Host> boot(WidgetTester tester) async {
  final h = Host();
  await tester.pumpWidget(h.app());
  return h;
}

Future<void> type(WidgetTester tester, Host h, String t) async {
  final v = h.note.controller.value;
  final text = v.text.replaceRange(v.selection.start, v.selection.end, t);
  tester.testTextInput.updateEditingValue(TextEditingValue(text: text, selection: TextSelection.collapsed(offset: v.selection.start + t.length)));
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
  testWidgets('맵에서 연 메모: Enter는 줄바꿈, Tab은 들여쓰기(노드 안 생김), Esc = 적용 1회·노드로 포커스, ⌘Z 한 번', (tester) async {
    final h = await boot(tester);
    final kyoto = h.id('교토 `KIX`');
    h.s.select(kyoto);
    expect(h.note.show(kyoto, NoteFrom.map), isTrue);
    await tester.pump();
    expect(h.note.focusNode.hasFocus, isTrue);
    expect(h.note.draft, '벚꽃 시즌은 피하기. 숙소는\n교토역 근처가 이동이 편함.');
    expect(h.note.title, '메모 — 교토 KIX');
    expect(h.note.button, '적용하고 닫기');
    expect(find.text('적용하고 닫기'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await type(tester, h, '추가 줄');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(h.note.draft, '벚꽃 시즌은 피하기. 숙소는\n교토역 근처가 이동이 편함.\n  추가 줄');
    expect(h.s.rev, 0);
    expect(h.edits, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(h.note.open, isFalse);
    expect(find.byType(TextField), findsNothing);
    expect(h.s.text, sample.replaceFirst('    교토역 근처가 이동이 편함.\n', '    교토역 근처가 이동이 편함.\n      추가 줄\n'));
    expect(h.s.rev, 1);
    expect(h.s.selection, kyoto);
    expect(h.closes, [(NoteFrom.map, true)]);
    expect(h.mapFocus.hasFocus, isTrue);
    expect(cmd.undo(h.s), isTrue);
    expect(h.s.text, sample);
  });

  testWidgets('조합 중 Tab·Esc는 조합만(포커스 이동·들여쓰기·적용 없음), 웹 순서로 늦게 온 Tab도 — 다음 새 Tab에만 들여쓰기', (tester) async {
    final h = await boot(tester);
    final kyoto = h.id('교토 `KIX`');
    h.note.show(kyoto, NoteFrom.map);
    await tester.pump();
    final base = h.note.draft;
    Future<void> compose(String t) async {
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: '$base$t',
        selection: TextSelection.collapsed(offset: base.length + t.length),
        composing: TextRange(start: base.length, end: base.length + t.length),
      ));
      await tester.pump();
    }

    Future<void> commit(String t) async {
      tester.testTextInput.updateEditingValue(TextEditingValue(text: '$base$t', selection: TextSelection.collapsed(offset: base.length + t.length)));
      await tester.pump();
    }

    await compose('가');
    for (final k in [LogicalKeyboardKey.tab, LogicalKeyboardKey.escape]) {
      await tester.sendKeyEvent(k); // 조합 중 도착(네이티브 순서)
      await tester.pump();
      expect(h.note.focusNode.hasFocus, isTrue);
      expect(h.note.open, isTrue);
      expect(h.note.draft, '$base가');
    }
    await webComposingKey(tester, LogicalKeyboardKey.tab, () => commit('가'));
    expect(h.note.focusNode.hasFocus, isTrue);
    expect(h.note.draft, '$base가');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(h.note.draft, '${base.replaceFirst('교토역', '  교토역')}가');
    // 조합을 끝낸 Esc·Tab을 누른 채 생기는 반복도 뗄 때까지 명령 아님(적용·들여쓰기 없음)
    final indented = h.note.draft;
    for (final k in [LogicalKeyboardKey.escape, LogicalKeyboardKey.tab]) {
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: '$indented나',
        selection: TextSelection.collapsed(offset: indented.length + 1),
        composing: TextRange(start: indented.length, end: indented.length + 1),
      ));
      await tester.pump();
      await webComposingKey(tester, k, () async {
        tester.testTextInput.updateEditingValue(TextEditingValue(text: indented, selection: TextSelection.collapsed(offset: indented.length)));
        await tester.pump();
      }, repeats: 2, late: k == LogicalKeyboardKey.escape);
      expect(h.note.open, isTrue, reason: '$k');
      expect(h.note.draft, indented, reason: '$k');
    }
  });

  testWidgets('바꾸지 않고 닫으면(⌘Enter) 이력 없음', (tester) async {
    final h = await boot(tester);
    h.note.show(h.id('예산'), NoteFrom.map);
    await tester.pump();
    await chord(tester, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.enter);
    expect(h.note.open, isFalse);
    expect(h.s.rev, 0);
  }, variant: mac);

  testWidgets('⌥Enter도 적용, `- 항목`은 닫을 때 새 노드', (tester) async {
    final h = await boot(tester);
    h.note.show(h.id('예산'), NoteFrom.map);
    await tester.pump();
    await type(tester, h, '메모 한 줄');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await type(tester, h, '- 항목A');
    await chord(tester, [LogicalKeyboardKey.altLeft], LogicalKeyboardKey.enter);
    expect(h.note.open, isFalse);
    final budget = h.s.nodeOf(h.id('예산'))!;
    expect(budget.children.map((c) => c.title).toList(), ['항목A', '항공 **40만**', '숙소 1박 15만 이하']);
  });

  testWidgets('적용이 거부되면 드로어를 연 채 알림(초안 보존), 이미 열린 드로어는 덮어쓰지 않음', (tester) async {
    final h = await boot(tester);
    final budget = h.id('예산');
    h.note.show(budget, NoteFrom.map);
    await tester.pump();
    await type(tester, h, '```');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(h.toasts, [cmd.MSG.note]);
    expect(h.note.open, isTrue);
    expect(h.s.rev, 0);
    expect(h.note.show(h.id('제주'), NoteFrom.map), isFalse);
    expect(h.note.targetId, budget);
    expect(h.note.draft, '```');
  });

  testWidgets('여는 사이 같은 메모가 바뀌었으면(다른 기기) 적용은 하되 알린다', (tester) async {
    final h = await boot(tester);
    final gang = h.id('강릉');
    h.note.show(gang, NoteFrom.map);
    await tester.pump();
    await type(tester, h, '내 메모');
    expect(cmd.setNote(h.s, gang, '원격 메모').ok, isTrue); // 실시간 반영 대신(같은 메모 칸이 바뀜)
    expect(h.note.apply(true), isTrue);
    expect(h.toasts.single, startsWith('메모를 여는 사이 다른 기기에서'));
    expect(h.s.noteOf(h.s.nodeOf(gang)!), contains('내 메모'));
  });

  testWidgets('대상 노드가 지워지면 한 번 알리고, 한 번 더 닫으면 버린다', (tester) async {
    final h = await boot(tester);
    final gang = h.id('강릉');
    h.note.show(gang, NoteFrom.map);
    await tester.pump();
    await type(tester, h, '고아');
    expect(cmd.remove(h.s, gang).ok, isTrue);
    expect(h.note.apply(true), isFalse);
    expect(h.toasts.single, startsWith('메모를 연 노드가 지워져'));
    expect(h.note.apply(true), isTrue);
    expect(h.note.open, isFalse);
    expect(h.s.rev, 1);
  });

  testWidgets('드로어 안 ⌘Z는 그 입력란만(세션 이력 불변), 포커스가 나가도 적용하지 않음', (tester) async {
    final h = await boot(tester);
    h.note.show(h.id('예산'), NoteFrom.map);
    await tester.pump();
    await type(tester, h, '초안');
    await chord(tester, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.keyZ);
    expect(h.note.draft, '');
    expect(h.s.rev, 0);
    await chord(tester, [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.shiftLeft], LogicalKeyboardKey.keyZ);
    expect(h.note.draft, '초안');
    h.mapFocus.requestFocus();
    await tester.pump();
    expect(h.note.open, isTrue);
    expect(h.note.hasFocus, isFalse);
    expect(h.s.rev, 0);
    await tester.tap(find.text('적용하고 닫기'));
    await tester.pump();
    expect(h.note.open, isFalse);
    expect(h.s.text, contains('- 예산\n\n  초안'));
  }, variant: mac);
}
