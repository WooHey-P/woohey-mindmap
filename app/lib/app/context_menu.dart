// 맵 우클릭 메뉴: 누른 자리에 뜨는 목록. 고른 항목 키를 돌려준다(Esc·바깥 누르기 = null).
// 첫 항목에 포커스, ↑↓로 이동, Enter·Space로 실행. 각 항목은 키와 같은 경로로 간다(controller.contextMenu)
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'widgets.dart';

/// (키, 글, 단축키). null은 구분선
typedef MenuEntry = (String key, String label, String shortcut)?;

class ContextMenu extends StatelessWidget {
  final Offset at; // 화면 좌표(누른 자리)
  final List<MenuEntry> items;
  const ContextMenu({super.key, required this.at, required this.items});

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final size = MediaQuery.sizeOf(context);
    const w = 240.0;
    final h = items.fold<double>(8, (a, e) => a + (e == null ? 9 : 30));
    // 화면 밖으로 넘치면 안쪽으로
    // 키보드 메뉴는 화면 밖 노드에서도 열리므로 왼쪽·위도 안쪽으로
    final double left = (at.dx + w > size.width - 8 ? at.dx - w : at.dx).clamp(8.0, math.max(8.0, size.width - 8 - w));
    final double top = (at.dy + h > size.height - 8 ? size.height - 8 - h : at.dy).clamp(8.0, math.max(8.0, size.height - 8 - h));
    void pick(String? v) {
      if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop(v);
    }

    var first = true;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, e) {
        if (e is KeyUpEvent) return KeyEventResult.ignored;
        switch (e.logicalKey) {
          case LogicalKeyboardKey.escape:
            pick(null);
          case LogicalKeyboardKey.arrowDown:
            FocusManager.instance.primaryFocus?.nextFocus();
          case LogicalKeyboardKey.arrowUp:
            FocusManager.instance.primaryFocus?.previousFocus();
          default:
            return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            key: const ValueKey('ctx-barrier'),
            behavior: HitTestBehavior.opaque,
            onTap: () => pick(null),
            onSecondaryTap: () => pick(null),
          ),
        ),
        Positioned(
          left: left,
          top: top,
          width: w,
          // 낮은 창: 화면 높이 안에 묶고 목록을 민다
          child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: math.max(0, size.height - 16)),
          child: Material(
            color: col.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: col.controlLine)),
            elevation: 6,
            shadowColor: Colors.black38,
            child: Semantics(
              label: '메뉴',
              explicitChildNodes: true,
              child: FocusTraversalGroup(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(4),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final e in items)
                      if (e == null)
                        Container(height: 1, margin: const EdgeInsets.symmetric(vertical: 4), color: col.line)
                      else
                        AppButton(
                          key: ValueKey('ctx-${e.$1}'),
                          autofocus: () {
                            final f = first;
                            first = false;
                            return f;
                          }(),
                          height: 30,
                          style: BtnStyle.ghost,
                          onPressed: () => pick(e.$1),
                          child: Row(children: [
                            Expanded(child: Text(e.$2, style: TextStyle(fontSize: 13, color: e.$1 == 'delete' ? col.danger : col.text))),
                            if (e.$3.isNotEmpty) Text(e.$3, style: TextStyle(fontSize: 11, color: col.muted)),
                          ]),
                        ),
                  ]),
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
