// 터치 편집: 하단 도구줄과 길게 누르기 메뉴. 각 항목은 같은 키의 라우터 경로로 간다(InputRouter.touch·touchEdit) —
// 원문 보존·명령 1회 = 실행 취소 1회 규칙이 키와 같다. 도구줄은 엄지가 닿는 화면 맨 아래, 버튼은 누를 때 포커스를 가져가지 않는다(입력란 유지).
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../input/router.dart';
import '../map/title_render.dart' show titleLinks;
import '../doc/wh_session.dart';
import 'controller.dart';
import 'theme.dart';
import 'widgets.dart';

class TouchBar extends StatelessWidget {
  final AppController c;
  const TouchBar({super.key, required this.c});

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final r = c.router;
    Widget btn(String key, String label, VoidCallback run, {String? semantics, BtnStyle style = BtnStyle.normal, bool? pressed}) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: AppButton(
            key: ValueKey('touch-$key'),
            height: 44,
            fontSize: 15,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            style: style,
            pressed: pressed,
            semanticsLabel: semantics,
            onPressed: run,
            child: Text(label),
          ),
        );
    void act(TouchAct a) => r.touch(a);
    final s = c.s;
    final wh = s is WhSession;
    final rel = c.relationSelected;
    final range = (s?.rangeNodes()?.length ?? 0) > 1;
    final items = c.mapTexting
        ? [
            btn('text-commit', '확정', c.commitMapText, style: BtnStyle.primary),
            btn('text-cancel', '취소', c.cancelMapText),
          ]
        : c.relFrom != null
        ? [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text('이을 토픽을 누르세요', style: TextStyle(fontSize: 15, color: col.muted))),
            btn('link-cancel', '취소', c.cancelRelation, semantics: '관계선 잇기 그만두기'),
          ]
        : rel != null
        ? [
            btn('rel-edit', '이름', () => c.editRelation(rel), semantics: '관계선 이름 고치기'),
            if (c.view.relationBendOf(rel) != Offset.zero) btn('rel-reset', '모양 되돌리기', () => c.relationBend(rel, Offset.zero)),
            btn('rel-delete', '삭제', () => c.deleteRelation(rel), style: BtnStyle.danger, semantics: '관계선 삭제'),
            btn('undo', '실행 취소', () => act(TouchAct.undo)),
          ]
        : c.edit.editing
        ? [
            btn('commit', '확정', () => r.touchEdit(TouchEdit.commit), style: BtnStyle.primary),
            btn('cancel', '취소', () => r.touchEdit(TouchEdit.cancel)),
            btn('newline', '줄바꿈', () => r.touchEdit(TouchEdit.newline)),
            btn('commit-child', '확정 후 자식', () => r.touchEdit(TouchEdit.commitChild)),
          ]
        : r.rangeMode || range
            // 범위 모드: 범위에 적용되는 동작 + 실행 취소 — 모드가 도구줄로 드러난다. 삭제·잘라내기를 하면 모드가 끝난다
            ? [
                if (r.rangeMode) btn('range-end', '범위 끝', () => act(TouchAct.range), pressed: true) else btn('range-clear', '범위 해제', c.clearRange),
                btn('up', '↑', () => act(TouchAct.up), semantics: '위로 옮기기'),
                btn('down', '↓', () => act(TouchAct.down), semantics: '아래로 옮기기'),
                btn('left', '←', () => act(TouchAct.left), semantics: '왼쪽으로 옮기기'),
                btn('right', '→', () => act(TouchAct.right), semantics: '오른쪽으로 옮기기'),
                if (wh) ...[btn('summary', '요약', () => act(TouchAct.summary)), btn('boundary', '경계', () => act(TouchAct.boundary)), if (range) btn('deco', '꾸밈', () => act(TouchAct.deco))],
                btn('copy', '복사', () => act(TouchAct.copy)),
                btn('cut', '잘라내기', () => act(TouchAct.cut)),
                btn('delete', '삭제', () => act(TouchAct.delete), style: BtnStyle.danger),
                btn('undo', '실행 취소', () => act(TouchAct.undo)),
              ]
            : [
            btn('child', '+자식', () => act(TouchAct.child), semantics: '자식 추가'),
            btn('sibling', '+형제', () => act(TouchAct.sibling), semantics: '아래에 형제 추가'),
            btn('edit', '편집', () => act(TouchAct.edit)),
            btn('note', '메모', () => act(TouchAct.note)),
            btn('deco', '꾸밈', () => act(TouchAct.deco)),
            if (wh) btn('relation', '관계선', () => act(TouchAct.relation), semantics: '관계선 잇기'),
            btn('summary', '요약', () => act(TouchAct.summary)),
            btn('boundary', '경계', () => act(TouchAct.boundary)),
            if (wh) btn('todo', '할 일', () => act(TouchAct.todo)),
            btn('delete', '삭제', () => act(TouchAct.delete), style: BtnStyle.danger),
            btn('undo', '실행 취소', () => act(TouchAct.undo)),
            btn('redo', '다시', () => act(TouchAct.redo), semantics: '다시 실행'),
            btn('up', '↑', () => act(TouchAct.up), semantics: '위로 옮기기'),
            btn('down', '↓', () => act(TouchAct.down), semantics: '아래로 옮기기'),
            btn('left', '←', () => act(TouchAct.left), semantics: '왼쪽으로 옮기기'),
            btn('right', '→', () => act(TouchAct.right), semantics: '오른쪽으로 옮기기'),
          ];
    final bar = Container(
      key: const ValueKey('touch-bar'),
      width: double.infinity,
      decoration: BoxDecoration(color: col.surface, border: Border(top: BorderSide(color: col.line))),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 56,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(children: items),
          ),
        ),
      ),
    );
    return c.mapTexting ? TextFieldTapRegion(child: bar) : bar; // 마우스·펜으로 「취소」를 누를 때 먼저 반영하지 않게
  }
}

/// 길게 누르기 메뉴: 화면 아래쪽 목록. 바깥을 누르면 닫는다
class TouchMenu extends StatelessWidget {
  final AppController c;
  const TouchMenu({super.key, required this.c});

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final s = c.s!;
    final n = s.selectedNode;
    final folded = s.folded.contains(s.selection);
    final links = c.touchLinks;
    final entries = <(String, String, TouchAct)>[
      if (titleLinks(s.selectedNode).isNotEmpty) ('link', '링크 열기', TouchAct.link),
      ('parent', '부모 삽입', TouchAct.parent),
      if (s is WhSession) ('relation', '관계선 잇기', TouchAct.relation),
      if (!n.virtual && n.parent != null) ('summary', '요약 쓰기 · 고치기', TouchAct.summary),
      if (!n.virtual) ('boundary', '경계 켜기 · 끄기', TouchAct.boundary),
      if (s is WhSession && !n.virtual) ('todo', '할 일 바꾸기', TouchAct.todo),
      ('fold', folded ? '펼치기' : '접기', TouchAct.fold),
      ('copy', '복사', TouchAct.copy),
      ('cut', '잘라내기', TouchAct.cut),
      ('paste', '붙여넣기', TouchAct.paste),
      ('range', c.router.rangeMode ? '범위 선택 끝' : '범위 선택', TouchAct.range),
    ];
    Widget item(String key, VoidCallback onTap, Widget child) => Semantics(
          button: true,
          child: GestureDetector(
            key: ValueKey(key),
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: child,
            ),
          ),
        );
    return Stack(children: [
      Positioned.fill(
        child: GestureDetector(
          key: const ValueKey('touch-menu-barrier'),
          behavior: HitTestBehavior.opaque,
          onTap: c.closeTouchMenu,
          child: const ColoredBox(color: Color(0x330f1114)),
        ),
      ),
      // 화면 높이 안에 묶고(작은 가로 화면에서 위로 넘치지 않게) 넘치면 목록을 민다
      Positioned.fill(
        left: 8,
        right: 8,
        top: 8,
        bottom: 8,
        child: SafeArea(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Semantics(
                label: links != null ? '링크 고르기' : '노드 메뉴',
                explicitChildNodes: true,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  decoration: BoxDecoration(
                    color: col.surface,
                    border: Border.all(color: col.controlLine),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: const [BoxShadow(color: Color(0x14000000), offset: Offset(0, 6), blurRadius: 20)],
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (links != null)
                          // 링크가 여럿: 글과 주소를 보여 고른다
                          for (final (i, (text, href)) in links.indexed)
                            item(
                              'touch-link-$i',
                              () => c.openTouchLink(href),
                              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                if (text.isNotEmpty) Text(text, style: TextStyle(fontSize: 16, color: col.text)),
                                Text(href, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: col.muted)),
                              ]),
                            )
                        else
                          for (final (key, label, act) in entries)
                            item('touch-menu-$key', () => c.closeTouchMenu(act), Text(label, style: TextStyle(fontSize: 16, color: col.text))),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// 휴대폰·아주 좁은 창 상단 바 「⋯」: 길게 누르기 메뉴처럼 화면 아래쪽 목록이지만 대화상자(모달)로 연다.
/// 고른 항목 키를 돌려준다(Esc·바깥 탭 = null). 첫 항목에 포커스 — 외장 키보드 ↑↓·Tab·Enter
class MoreSheet extends StatelessWidget {
  final String layoutName;
  final void Function(Route<Object?> sheet) onHelp; // 도움말은 이 목록 위에 연다(controller.moreMenu)
  final bool touch; // 휴대폰: 상단 바에 없는 일정. 마우스(아주 좁은 창): 도구줄이 없으니 실행 취소, 벌릴 수 없으니 확대·축소
  const MoreSheet({super.key, required this.layoutName, required this.onHelp, required this.touch});

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    // 닫히는 중(위에 도움말이 이미 열림)에 남은 포커스로 들어온 키는 무시 — pop이 위 대화상자를 닫지 않게
    void pick(String? v) {
      if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop(v);
    }
    Widget item(String key, String label, {bool first = false, VoidCallback? run}) => AppButton(
          key: ValueKey('touch-more-$key'),
          autofocus: first,
          height: 48,
          style: BtnStyle.ghost,
          onPressed: run ?? () => pick(key),
          child: Align(alignment: Alignment.centerLeft, child: Text(label, style: TextStyle(fontSize: 16, color: col.text))),
        );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
        pick(null);
        return KeyEventResult.handled;
      },
      child: Stack(children: [
        Positioned.fill(child: Semantics(container: true, label: '닫기', button: true, child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => pick(null)))),
        Positioned.fill(
          left: 8,
          right: 8,
          top: 8,
          bottom: 8,
          child: SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Material(
                  color: col.surface,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: col.controlLine)),
                  child: Semantics(
                    label: '더 보기',
                    explicitChildNodes: true,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(4),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        if (!touch) ...[item('undo', '실행 취소', first: true), item('redo', '다시 실행')],
                        item('layout', '레이아웃: $layoutName → 전환', first: touch),
                        if (!touch) ...[item('zoom-in', '확대'), item('zoom-out', '축소')],
                        item('fit', '전체 맞춤'),
                        item('help', '단축키 도움말', run: () {
                          final route = ModalRoute.of(context);
                          if (route != null && route.isCurrent) onHelp(route);
                        }),
                        if (touch) item('gantt', '일정'),
                        if (touch) item('design', '맵 디자인(구조·색·내 디자인)'),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
