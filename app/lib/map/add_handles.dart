// 선택 노드 옆 + 버튼: 바깥쪽(왼쪽 가지면 왼쪽) = 자식, 아래 = 형제(루트는 자식만). 편집·조합·범위 중 숨김.
// 클릭은 Tab·Enter와 같은 pending 경로. 포커스를 받지 않는다(입력란 포커스·Tab 순서에 끼지 않게).
// 위치·크기는 화면 좌표(맵 확대와 무관하게 22px)
import 'package:material_ui/material_ui.dart';

import 'edit_session.dart';
import 'layout.dart' show Dir;
import 'map_view.dart';

class AddHandles extends StatelessWidget {
  final MapController view;
  final EditSession edit;
  final void Function(PendingHow how) onAdd;
  const AddHandles({super.key, required this.view, required this.edit, required this.onAdd});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([view.geometry, view.marks, edit, view.styleRev]),
    builder: (context, _) {
      final s = view.session;
      final range = (s.rangeNodes()?.length ?? 0) > 1;
      final r = !edit.editing && !edit.composing && !range && !view.selectionHidden ? view.screenRectOf(s.selection) : null;
      if (r == null) return const SizedBox.shrink();
      final c = view.colorsFor(context);
      final left = view.isLeft(s.selection);
      final root = s.selectedNode.parent == null || view.isFloatRoot(s.selection); // 떠 있는 토픽도 자식만
      // 조직도: 자식은 아래(위로 조직도는 위), 형제는 오른쪽
      final down = view.down;
      final p = view.layout?.nodes[s.selection];
      Offset at(Dir f) => switch (f) {
            Dir.right => Offset(r.right + 16, r.center.dy),
            Dir.left => Offset(r.left - 16, r.center.dy),
            Dir.down => Offset(r.center.dx, r.bottom + 16),
            Dir.up => Offset(r.center.dx, r.top - 16),
          };
      String name(Dir f) => switch (f) { Dir.right => '오른쪽에', Dir.left => '왼쪽에', Dir.down => '아래에', Dir.up => '위에' };
      // 새 배치는 노드의 방향 정보(자식 쪽 flow, 다음 형제 쪽 sibDir)
      // 세로로 자식이 붙는 새 배치(트리 구조도·타임라인·피시본)는 확장 버튼이 노드 왼쪽 아래·위에 있어 + 버튼을 오른쪽에 둔다
      final vflow = p?.flow == Dir.down || p?.flow == Dir.up;
      final child = p?.flow != null
          ? (vflow ? Offset(r.right + 16, r.center.dy) : at(p!.flow!))
          : view.up
          ? Offset(r.center.dx, r.top - 16)
          : (down ? Offset(r.center.dx, r.bottom + 16) : Offset(left ? r.left - 16 : r.right + 16, r.center.dy));
      final sib = p?.sibDir ?? (down ? Dir.right : Dir.down);
      final sibAt = vflow && sib != Dir.left ? Offset(r.right + 40, r.center.dy) : at(sib); // 자식 + 버튼 옆(오른쪽)
      // 새 배치: 다른 노드·확장 버튼을 덮을 자리면 그 버튼은 보이지 않는다(키보드 Tab·Enter는 그대로) — 축소·촘촘하게에서 이웃 클릭을 가로채지 않게.
      // shortcut: 옛 배치(오른쪽 트리 등)의 + 형제 버튼이 바로 아래 형제 위쪽을 덮는 것은 지금 동작 그대로 — 바꾸면 기존 배치의 버튼 자리 결정부터
      bool free(Offset o) => p?.flow == null || !view.coversNode(Rect.fromCenter(center: o, width: 22, height: 22), s.selection);
      return Stack(clipBehavior: Clip.none, children: [
        if (free(child)) _button(c, const ValueKey('addh-child'), '자식 추가', child, PendingHow.child),
        if (!root && free(sibAt)) _button(c, const ValueKey('addh-sibling'), '${name(sib)} 형제 추가', sibAt, PendingHow.after),
      ]);
    },
  );

  Widget _button(MapColors c, Key key, String label, Offset center, PendingHow how) => Positioned(
    left: center.dx - 11,
    top: center.dy - 11,
    child: Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        container: true,
        excludeSemantics: true, // aria-label이 글자 「+」를 대신한다
        button: true,
        label: label,
        child: GestureDetector(
          key: key,
          onTap: () => onAdd(how),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.surface,
                shape: BoxShape.circle,
                border: Border.all(color: c.accent, width: 1.5),
                boxShadow: const [
                  BoxShadow(color: Color(0x0f000000), offset: Offset(0, 1), blurRadius: 2),
                  BoxShadow(color: Color(0x14000000), offset: Offset(0, 6), blurRadius: 20),
                ],
              ),
              child: Text('+', style: TextStyle(color: c.accent, fontWeight: FontWeight.w700, fontSize: 15, height: 18 / 15)),
            ),
          ),
        ),
      ),
    ),
  );
}
