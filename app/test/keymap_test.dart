import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/input/keymap.dart';

void main() {
  test('keymap: 쓸 수 없는 키 · 맞바꾸기 · 되돌리기 · 글 속 표기', () {
    final k = Keymap();
    expect(Keymap.problem('⌘K'), isNull);
    expect(Keymap.problem('F8'), isNull); // F키는 혼자도
    expect(Keymap.problem('⌥K'), isNull);
    expect(Keymap.problem('K'), isNotNull); // 글자 혼자는 제목 쓰기
    expect(Keymap.problem('⇧K'), isNotNull);
    expect(Keymap.problem('⌘C'), isNotNull); // 클립보드 고정
    expect(Keymap.problem('⌘W'), isNotNull); // 브라우저 탭 닫기
    expect(Keymap.problem('⌥↑'), isNotNull); // 토픽 옮기기
    expect(Keymap.problem('⌘↑'), isNull);
    expect(Keymap.problem('⌘Tab'), isNotNull); // 표에 없는 키
    for (final c in Cmd.values) {
      expect(Keymap.problem(c.def), isNull, reason: c.name); // 기본 키는 모두 쓸 수 있는 키
    }
    expect({for (final c in Cmd.values) c.def}.length, Cmd.values.length); // 기본 키가 겹치지 않음

    expect(k.assign(Cmd.deco, '⌘K'), isNull);
    expect(k.of(Cmd.deco), '⌘K');
    expect(k.assign(Cmd.relation, '⇧⌘L'), Cmd.layout); // 레이아웃 키 → 맞바꿈
    expect([k.of(Cmd.relation), k.of(Cmd.layout)], ['⇧⌘L', '⌘L']);
    expect(k.assign(Cmd.todo, 'K'), isNull); // 쓸 수 없는 키는 그대로
    expect(k.of(Cmd.todo), '⇧⌘X');
    expect(k.relabel('꾸밈 ⇧⌘K · 레이아웃 ⇧⌘L · 관계선 ⌘L · 실행 취소 ⌘Z'), '꾸밈 ⌘K · 레이아웃 ⌘L · 관계선 ⇧⌘L · 실행 취소 ⌘Z');
    expect(k.relabel('자식 ⇧⌥⌘A'), '자식 ⇧⌥⌘A'); // ⌘A가 들어 있어도 통째로 본다

    // 저장 → 읽기: 맞바꾼 값도 함께
    final json = k.encode();
    final k2 = Keymap()..load(json);
    expect([k2.of(Cmd.deco), k2.of(Cmd.relation), k2.of(Cmd.layout)], ['⌘K', '⇧⌘L', '⌘L']);
    // 깨졌거나 겹치는 값은 기본값으로
    expect((Keymap()..load('{깨짐')).customCount, 0);
    expect((Keymap()..load('{"deco":"⌘L"}')).customCount, 0); // 관계선 기본 키와 겹침
    expect((Keymap()..load('{"deco":"K","zzz":"⌘J"}')).customCount, 0);

    // 하나만 기본값으로: 그 키를 쓰던 명령과 다시 맞바꿈
    expect(k.reset(Cmd.relation), Cmd.layout);
    expect([k.of(Cmd.relation), k.of(Cmd.layout)], ['⌘L', '⇧⌘L']);
    k.reset();
    expect(k.customCount, 0);
  });

  test('요약 단축키가 생기기 전에 ⇧⌘U를 다른 명령에 준 사용자: 바꾼 키가 모두 그대로 남고 요약은 남는 기본 키', () {
    final k = Keymap()..load('{"deco":"⇧⌘U","relation":"⇧⌘K"}');
    expect([k.of(Cmd.deco), k.of(Cmd.relation), k.of(Cmd.summary)], ['⇧⌘U', '⇧⌘K', '⌘L']);
    final again = Keymap()..load(k.encode());
    expect([again.of(Cmd.deco), again.of(Cmd.relation), again.of(Cmd.summary)], ['⇧⌘U', '⇧⌘K', '⌘L']);
  });
}
