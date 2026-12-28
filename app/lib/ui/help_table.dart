// 단축키 도움말 표(⌘/). 라우터(input/router.dart)와 편집 세션·아웃라인·메모의 실제 배정을 옮긴 것 — 배정을 바꾸면 이 표도 함께 고친다.
// 바꿀 수 있는 키(cmd가 있는 줄)는 keymap의 지금 키로 보인다. 맥이 아니면 ⌘·⌥·⇧를 Ctrl·Alt·Shift로 보여 준다(helpTable).
import 'package:flutter/foundation.dart' show kIsWeb;

import '../input/keymap.dart';
import '../input/router.dart' show appleKeys;

/// what = 짧은 이름, keys = 키(여러 개면 ' · '), detail = 덧붙임(작은 글씨), cmd = 도움말에서 바꿀 수 있는 명령
class HelpRow {
  final String what;
  final String keys;
  final String? detail;
  final Cmd? cmd;
  const HelpRow(this.what, this.keys, {this.detail, this.cmd});
}

typedef HelpGroup = (String title, List<HelpRow> rows);

const help = <HelpGroup>[
  ('자주 쓰는 키', [
    HelpRow('자식 추가', 'Tab'),
    HelpRow('아래 형제 추가', 'Enter', detail: '루트에서는 자식'),
    HelpRow('위 형제 추가', '⇧Enter'),
    HelpRow('제목 바로 쓰기', '글자', detail: '토픽을 고르고 그냥 치면 새로 씀'),
    HelpRow('제목 끝에서 고치기', 'F2 · Space'),
    HelpRow('토픽 사이 이동', '←↑↓→', detail: '화면 방향대로'),
    HelpRow('삭제', '⌫', detail: '하위·메모까지'),
    HelpRow('실행 취소', '⌘Z', cmd: Cmd.undo),
    HelpRow('다시 실행', '⇧⌘Z', cmd: Cmd.redo),
    HelpRow('저장', '⌘S', detail: '파일로 연 맵은 손을 멈추고 3초 뒤 자동 저장', cmd: Cmd.save),
    HelpRow('단축키 도움말', '⌘/', cmd: Cmd.help),
  ]),
  ('고르기', [
    HelpRow('전체 선택', '⌘A', detail: '접혀 숨은 토픽은 빼고', cmd: Cmd.selectAll),
    HelpRow('형제 모두 선택', '⌥⌘A', cmd: Cmd.selectSiblings),
    HelpRow('자식 모두 선택', '⇧⌥⌘A', cmd: Cmd.selectChildren),
    HelpRow('형제 여러 개 고르기', '⇧↑ · ⇧↓', detail: '이 상태의 경계·꾸밈은 고른 형제들에만'),
    HelpRow('하나씩 넣고 빼기', '⌘클릭'),
    HelpRow('상자 선택', '빈 곳 끌기', detail: '⇧+끌기 = 더 고르기 · Esc 해제'),
    HelpRow('여러 토픽에 한꺼번에', '⌥. · ⇧⌘X · ⇧⌘B · ⇧⌘K', detail: '여러 개를 고른 채 접기·할 일·경계·꾸밈·일정·삭제(⌫)·복사(⌘C) — 실행 취소 한 번에 모두'),
    HelpRow('토픽 메뉴', '⇧F10 · 메뉴 키', detail: '우클릭·길게 누르기와 같음'),
  ]),
  ('구조 바꾸기', [
    HelpRow('순서 위 · 아래', '⌥↑ · ⌥↓'),
    HelpRow('내어쓰기 · 들여쓰기', '⌥← · ⌥→', detail: '왼쪽 가지는 반대'),
    HelpRow('부모 삽입', '⌘Enter', detail: '고른 토픽(들)을 새 토픽 아래로', cmd: Cmd.insertParent),
    HelpRow('접기 · 펼치기', '⌥.', cmd: Cmd.fold),
    HelpRow('복사', '⌘C', detail: '하위·꾸밈·일정까지'),
    HelpRow('잘라내기', '⌘X'),
    HelpRow('붙여넣기', '⌘V', detail: '고른 토픽의 마지막 자식으로 · 그림도 됨'),
  ]),
  ('꾸미기', [
    HelpRow('꾸밈 패널', '⇧⌘K', detail: '색·모양·마커·경계·요약·일정 — Esc는 맵으로', cmd: Cmd.deco),
    HelpRow('경계 켜기 · 끄기', '⇧⌘B', cmd: Cmd.boundary),
    HelpRow('요약 쓰기 · 고치기', '⇧⌘U', detail: '자식(여러 형제를 골랐으면 그 형제)을 괄호로 묶고 옆에 글자 · 요약 상자를 눌러도 됨', cmd: Cmd.summary),
    HelpRow('할 일', '⇧⌘X', detail: '없음 → 할 일 → 완료', cmd: Cmd.todo),
    HelpRow('메모', '⌥Enter', cmd: Cmd.note),
    HelpRow('형광펜', '==글자==', detail: '제목에 이렇게 쓰면'),
  ]),
  ('관계선', [
    HelpRow('관계선 잇기', '⌘L', detail: '이을 토픽을 누르거나 방향키로 고르고 Enter', cmd: Cmd.relation),
    HelpRow('관계선 고르기', '클릭'),
    HelpRow('이름 고치기', '더블클릭 · Enter · F2', detail: '고른 관계선'),
    HelpRow('모양 옮기기', '몸통 끌기', detail: '양 끝은 토픽에 붙은 채'),
    HelpRow('지우기', '⌫', detail: '고른 관계선'),
  ]),
  ('마우스 · 터치', [
    HelpRow('고르기', '클릭'),
    HelpRow('제목 고치기', '더블클릭'),
    HelpRow('메뉴', '우클릭 · 길게 누르기', detail: '빈 곳은 맵 메뉴'),
    HelpRow('토픽 옮기기', '끌기', detail: '가운데 = 자식 · 위·아래 끝 = 앞·뒤 · 빈 곳 = 떼어서 띄우기'),
    HelpRow('떠 있는 토픽 만들기', '빈 곳 더블클릭'),
    HelpRow('할 일 완료', '체크 상자 누르기'),
    HelpRow('화면 이동', '오른쪽 끌기 · 휠', detail: '터치는 한 손가락 끌기'),
    HelpRow('확대 · 축소', '핀치 · ⌘+휠'),
  ]),
  ('자유 배치', [
    HelpRow('켜기', '꾸밈 「맵」 → 「배치」', detail: '빈 곳을 누르고 꾸밈 패널'),
    HelpRow('자리 옮기기', '끌기'),
    HelpRow('부모 바꾸기', '⌥+끌기', detail: '터치는 잘라내기·붙여넣기'),
    HelpRow('조금씩 옮기기', '⌥⇧+방향키', detail: '20씩'),
    HelpRow('정렬', '⌥⌘0', detail: '고른 가지의 옮긴 자리를 자동 자리로 (빈 곳을 눌렀으면 전체)', cmd: Cmd.tidy),
    HelpRow('한 토픽만 되돌리기', '우클릭 → 자리 되돌리기'),
  ]),
  ('제목 쓰는 중', [
    HelpRow('확정', 'Enter', detail: '한글 조합 중에도 한 번'),
    HelpRow('확정하고 자식 추가', 'Tab'),
    HelpRow('줄바꿈', '⇧Enter'),
    HelpRow('취소', 'Esc'),
    HelpRow('되돌리기', '⌘Z', detail: '입력란 안에서만'),
  ]),
  ('아웃라인', [
    HelpRow('열기 · 닫기', '⌘\\', cmd: Cmd.outline),
    HelpRow('행 이동', '↑ · ↓'),
    HelpRow('접기 · 펼치기', '← · →'),
    HelpRow('아래에 새 노드', 'Enter'),
    HelpRow('제목 고치기 · 새로 쓰기', 'F2 · 글자'),
    HelpRow('들여쓰기 · 내어쓰기', 'Tab · ⇧Tab'),
    HelpRow('노드 옮기기', '⌥↑ · ⌥↓'),
    HelpRow('지우기', '⌫'),
    HelpRow('맵으로 (패널은 열린 채)', 'Esc · F6'),
  ]),
  ('메모', [
    HelpRow('줄바꿈', 'Enter'),
    HelpRow('들여쓰기', 'Tab'),
    HelpRow('적용하고 닫기', 'Esc · ⌘Enter'),
  ]),
  ('파일 · 화면', [
    HelpRow('열기', '⌘O', detail: '.md 가져오기도', cmd: Cmd.open),
    HelpRow('다른 이름으로 저장', '⇧⌘S', detail: '새 맵·.md 내보내기는 「파일」 메뉴', cmd: Cmd.saveAs),
    HelpRow('일정 패널', '⇧⌘G', detail: '날짜가 있는 토픽을 간트·달력으로', cmd: Cmd.gantt),
    HelpRow('레이아웃 전환', '⇧⌘L', detail: '오른쪽 트리 → 왼쪽 트리 → 방사형 → 조직도(아래) → 조직도(위)', cmd: Cmd.layout),
    HelpRow('확대', '⌘=', cmd: Cmd.zoomIn),
    HelpRow('축소', '⌘-', cmd: Cmd.zoomOut),
    HelpRow('전체 맞춤', '⌘0', cmd: Cmd.fit),
    HelpRow('상단 바로', 'Esc · ⇧Tab', detail: '첫 버튼 · 마지막 버튼 (상단 바에서 Esc는 맵으로)'),
  ]),
  ('알아 두기', [
    HelpRow('한글 조합 중에는 단축키가 작동하지 않음', '', detail: '글자를 먼저 끝내세요'),
    HelpRow('파일 이름 루트는 고칠 수 없음', '', detail: '맨 위 제목이 없는 .md는 루트가 파일 이름'),
    HelpRow('그림 넣기', '⌘V', detail: '또는 꾸밈 패널 「그림 넣기…」 — 맵 파일 안에 함께 저장'),
    // Chromium의 폴더 선택(showDirectoryPicker)은 홈·다운로드 폴더 자체를 막는다(web_access.dart pickDir)
    if (kIsWeb) HelpRow('웹에서는 다운로드·홈 폴더 자체에 저장할 수 없음', '', detail: '그 안에 폴더를 만들어 고른다'),
  ]),
];

/// 맥이 아니면 수정 키 기호를 글자로: ⌘ → Ctrl+, ⌥ → Alt+, ⇧ → Shift+(⌫는 그대로). 바꾼 키를 반영하지 않는다(기본값 표시용)
String platformKeys(String s, {bool? apple}) {
  if (apple ?? appleKeys()) return s;
  return s.replaceAll('⌘+', 'Ctrl+').replaceAll('⇧⌘', 'Ctrl+Shift+').replaceAll('⌘', 'Ctrl+').replaceAll('⌥', 'Alt+').replaceAll('⇧', 'Shift+');
}

/// 글 속 키 표기: 도움말에서 바꾼 키를 반영하고(keymap.relabel) 플랫폼에 맞춘다. 메뉴·툴팁·힌트·알림이 모두 이것을 거친다
String keyLabel(String s, {bool? apple}) => platformKeys(keymap.relabel(s), apple: apple);

/// 플랫폼에 맞춘 도움말 표(바꾼 키 반영). 휴대폰(전체 화면 아웃라인)은 아웃라인 Esc·F6가 닫고 맵으로(controller.dart _OutlineHost.escape)
List<HelpGroup> helpTable({bool? apple, bool phone = false}) {
  final a = apple ?? appleKeys();
  return [
    for (final (title, rows) in help)
      (title, [
        for (final r in rows)
          HelpRow(
            phone && r.keys == 'Esc · F6' ? '닫고 맵으로' : r.what,
            r.cmd == null ? keyLabel(r.keys, apple: a) : platformKeys(keymap.of(r.cmd!), apple: a), // 고정 줄에 든 바꿀 수 있는 키도 지금 키로
            detail: r.detail == null ? null : keyLabel(r.detail!, apple: a),
            cmd: r.cmd,
          ),
      ]),
  ];
}
