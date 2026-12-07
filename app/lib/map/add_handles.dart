// 선택 노드 옆 + 버튼: 바깥쪽(왼쪽 가지면 왼쪽) = 자식, 아래 = 형제(루트는 자식만). 편집·조합·범위 중 숨김.
// 클릭은 Tab·Enter와 같은 pending 경로. 포커스를 받지 않는다(입력란 포커스·Tab 순서에 끼지 않게).
// 위치·크기는 화면 좌표(맵 확대와 무관하게 22px)
import 'package:material_ui/material_ui.dart';

import 'edit_session.dart';
import 'map_view.dart';

class AddHandles extends StatelessWidget {
  final MapController view;
  final EditSession edit;
  final void Function(PendingHow how) onAdd;
  const AddHandles({super.key, required this.view, required this.edit, required this.onAdd});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([view.geometry, view.marks, edit]),
    builder: (context, _) {
      final s = view.session;
      final range = (s.rangeNodes()?.length ?? 0) > 1;
      final r = !edit.editing && !edit.composing && !range ? view.screenRectOf(s.selection) : null;
      if (r == null) return const SizedBox.shrink();
      final c = MapColors.of(context);
      final left = view.isLeft(s.selection);
      final root = s.selectedNode.parent == null;
      return Stack(clipBehavior: Clip.none, children: [
        _button(c, const ValueKey('addh-child'), '자식 추가', Offset(left ? r.left - 16 : r.right + 16, r.center.dy), PendingHow.child),
        if (!root) _button(c, const ValueKey('addh-sibling'), '아래에 형제 추가', Offset(r.center.dx, r.bottom + 16), PendingHow.after),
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
