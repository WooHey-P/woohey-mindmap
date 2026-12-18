// 맵 영역 조립(맵 + 겹침 층의 입력란·+ 버튼). 키는 맵 Focus(입력란의 조상)가 라우터로 먼저 받는다
import 'package:material_ui/material_ui.dart';

import '../input/router.dart';
import 'add_handles.dart';
import 'edit_session.dart';
import 'map_view.dart';

class MapStage extends StatelessWidget {
  final MapController view;
  final EditSession edit;
  final InputRouter router;
  final bool touch;
  const MapStage({super.key, required this.view, required this.edit, required this.router, this.touch = false});

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: router.mapFocus,
    onKeyEvent: router.onMapKey,
    child: Stack(fit: StackFit.expand, children: [
      MapView(
        controller: view,
        onPointerDown: router.onPointerDown,
        onPointerUp: router.onPointerUp,
        onClick: router.onClick,
        onDoubleClick: router.onDoubleClick,
        onLongPress: touch ? router.onLongPress : null,
        onContext: router.h.contextMenu,
        dragAllowed: router.h.dragAllowed,
        onDropNode: router.h.dropNode,
        onDetach: router.h.detachNode,
        dragGroup: (id) => router.h.multiCount > 1 && router.h.inMulti(id) ? router.h.multiIds : {id},
        marqueeAllowed: router.h.marqueeAllowed,
        onMarquee: router.h.marquee,
        onFloatMoved: router.h.floatMoved,
        floatAllowed: router.h.floatAllowed,
        onFreeMove: router.h.freeMove,
        onRelationBend: router.h.relationBend,
        relationAllowed: router.h.relationAllowed,
      ),
      EditField(edit: edit, view: view, touch: touch),
      AddHandles(view: view, edit: edit, onAdd: router.addFromHandle),
    ]),
  );
}
