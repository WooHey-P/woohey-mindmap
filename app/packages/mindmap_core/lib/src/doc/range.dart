// 형제 범위 선택: 같은 부모의 연속된 형제만. 세션을 바꾸지 않고 다음 범위만 계산한다(적용은 Session.setRange).
library;

import 'doc_session.dart';
import 'session.dart';

/// Shift+↑·↓: 범위의 움직이는 끝(focus)을 이웃 형제로 옮긴다(anchor 쪽으로 가면 축소).
/// 범위가 없으면 현재 선택이 anchor. 더 갈 형제가 없으면 그대로, 루트면 null(범위 없음).
/// r을 주지 않으면 현재 범위(`s.range`)
RangeSel? extendRange(DocSession s, int dir, [Object? r = currentRange]) {
  final given = identical(r, currentRange) ? s.range : r as RangeSel?;
  final cur = given ?? RangeSel(anchor: s.selection, focus: s.selection);
  final f = s.nodeOf(cur.focus);
  if (f?.parent == null || s.rangeNodes(cur) == null) return null;
  final sibs = f!.parent!.children;
  final i = sibs.indexOf(f) + dir;
  return i >= 0 && i < sibs.length ? RangeSel(anchor: cur.anchor, focus: s.idOf(sibs[i])!) : cur;
}

/// Shift+클릭: anchor(범위가 없으면 현재 선택)부터 id까지. 다른 부모·루트면 null(호출부는 단일 선택으로).
/// r을 주지 않으면 현재 범위
RangeSel? rangeTo(DocSession s, String id, [Object? r = currentRange]) {
  final given = identical(r, currentRange) ? s.range : r as RangeSel?;
  final next = RangeSel(anchor: given?.anchor ?? s.selection, focus: id);
  return s.rangeNodes(next) != null ? next : null;
}
