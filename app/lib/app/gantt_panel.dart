// 일정 패널: 날짜가 있는 토픽만 모아 「간트」(문서 순서 막대) 또는 「달력」(한 달)로. 누르면 맵에서 그 토픽.
// 간트: 하루 칸 폭은 패널에 맞추되 6–32px, 넘치면 막대 쪽만 가로로 민다(이름 칸은 고정). 막대 가운데를 끌면 기간째, 양 끝을 끌면
// 시작·종료만 하루 단위로 옮긴다(놓을 때 한 번 저장 = 실행 취소 한 단계). 한쪽 날짜만 있는 마름모는 그 날짜를 옮긴다.
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:material_ui/material_ui.dart';

import '../doc/wh_session.dart';
import '../map/schedule.dart';
import '../map/title_render.dart' show plainTitle;
import '../ui/help_table.dart' show keyLabel;
import 'controller.dart';
import 'theme.dart';
import 'widgets.dart';

typedef _Row = ({String id, int depth, String? start, String? end, bool? checked});

int _days(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
DateTime _add(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

enum _Grip { move, start, end }

class GanttPanel extends StatefulWidget {
  final AppController c;
  const GanttPanel({super.key, required this.c});

  static const labelW = 150.0, rowH = 30.0, headH = 40.0;

  @override
  State<GanttPanel> createState() => _GanttPanelState();
}

class _GanttPanelState extends State<GanttPanel> {
  AppController get c => widget.c;
  bool _calendar = false;
  DateTime? _month; // 달력이 보이는 달(1일). null = 처음 열 때 정한다

  // 끄는 중인 막대: 줄, 잡은 곳, 지금까지 옮긴 거리(px)
  ({String id, _Grip grip, double dx})? _drag;

  /// 끄는 동안 그 줄의 날짜(하루 단위로 맞춤, 시작 ≤ 종료)
  ({String? start, String? end}) _shown(_Row r, double dayW) {
    final d = _drag;
    if (d == null || d.id != r.id) return (start: r.start, end: r.end);
    final n = (d.dx / dayW).round();
    final a = isoDay(r.start), b = isoDay(r.end);
    String? iso(DateTime? x) => x == null ? null : isoOf(x);
    return switch (d.grip) {
      _Grip.move => (start: iso(a == null ? null : _add(a, n)), end: iso(b == null ? null : _add(b, n))),
      _Grip.start => (start: iso(_add(a!, b == null ? n : n.clamp(-100000, _days(a, b)))), end: r.end),
      _Grip.end => (start: r.start, end: iso(_add(b!, a == null ? n : n.clamp(_days(b, a), 100000)))),
    };
  }

  void _dragEnd(_Row r, double dayW) {
    final next = _shown(r, dayW);
    setState(() => _drag = null);
    if (next.start != r.start || next.end != r.end) c.setScheduleDates(r.id, next.start, next.end);
  }

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final s = c.s;
    final rows = s is WhSession ? s.schedules() : const <_Row>[];
    Widget tab(String key, String label, IconData icon, bool on, VoidCallback run) => AppButton(
          key: ValueKey(key),
          style: BtnStyle.flat,
          height: 28,
          fontSize: 12,
          pressed: on,
          onPressed: run,
          child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 15), const SizedBox(width: 4), Text(label)]),
        );
    return DecoratedBox(
      key: const ValueKey('gantt-panel'),
      decoration: BoxDecoration(color: col.surface, border: Border(left: BorderSide(color: col.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: col.line))),
          child: Row(children: [
            Icon(Icons.view_timeline_outlined, size: 18, color: col.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                header: true,
                child: Text('일정${rows.isEmpty ? '' : ' · ${rows.length}개'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: col.text)),
              ),
            ),
            tab('gantt-tab-gantt', '간트', Icons.view_timeline_outlined, !_calendar, () => setState(() => _calendar = false)),
            const SizedBox(width: 4),
            tab('gantt-tab-cal', '달력', Icons.calendar_month_outlined, _calendar, () => setState(() => _calendar = true)),
            const SizedBox(width: 6),
            AppButton(key: const ValueKey('gantt-close'), icon: true, style: BtnStyle.flat, semanticsLabel: '일정 패널 닫기', onPressed: c.toggleGantt, child: const Icon(Icons.close_rounded, size: 18)),
          ]),
        ),
        Expanded(
          child: rows.isEmpty && !_calendar
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(keyLabel('날짜가 있는 토픽이 없습니다.\n토픽을 고르고 꾸밈 패널${c.touch ? '' : '(⇧⌘K)'} 「일정」에서 시작·종료 날짜를 넣으면 여기에 모입니다.'),
                      key: const ValueKey('gantt-empty'), style: TextStyle(fontSize: 13, color: col.muted, height: 1.6)),
                )
              : _calendar
              ? _calendarView(context, s, rows, col)
              : _chart(context, s as WhSession, rows, col),
        ),
      ]),
    );
  }

  // ---------- 간트 ----------
  Widget _chart(BuildContext context, WhSession s, List<_Row> rows, AppColors col) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dates = [for (final r in rows) ...[isoDay(r.start), isoDay(r.end)]].whereType<DateTime>().toList()..sort();
    final from = _add(dates.first, -3);
    final to = _add(dates.last, 3);
    final total = _days(from, to) + 1;
    return LayoutBuilder(builder: (context, box) {
      final dayW = ((box.maxWidth - GanttPanel.labelW - 16) / total).clamp(6.0, 32.0);
      final chartW = dayW * total;
      double x(DateTime d) => _days(from, d) * dayW;
      final sel = s.selection;

      Widget label(_Row r) => GestureDetector(
            key: ValueKey('gantt-row-${r.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => c.ganttSelect(r.id),
            child: Container(
              height: GanttPanel.rowH,
              padding: EdgeInsets.only(left: 8.0 + (r.depth * 10).clamp(0, 40), right: 6),
              alignment: Alignment.centerLeft,
              color: r.id == sel ? col.accentWeak : null,
              child: Text(_title(s, r.id),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: r.checked == true ? col.muted : col.text, decoration: r.checked == true ? TextDecoration.lineThrough : null)),
            ),
          );

      // 끌기 손잡이: 누르기만 하면 고르기, 가로로 끌면 날짜 옮기기
      Widget grip(_Row r, _Grip g, MouseCursor cursor, Widget child) => MouseRegion(
            cursor: cursor,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down, // 누른 지점부터 센다(인식 문턱만큼 덜 옮겨지지 않게)
              onTap: () => c.ganttSelect(r.id),
              onHorizontalDragStart: (_) => setState(() => _drag = (id: r.id, grip: g, dx: 0)),
              onHorizontalDragUpdate: (u) => setState(() => _drag = (id: r.id, grip: g, dx: (_drag?.dx ?? 0) + u.delta.dx)),
              onHorizontalDragEnd: (_) => _dragEnd(r, dayW),
              onHorizontalDragCancel: () => setState(() => _drag = null),
              child: child,
            ),
          );

      Widget bar(_Row r) {
        final shown = _shown(r, dayW);
        final a = isoDay(shown.start), b = isoDay(shown.end);
        final color = r.checked == true ? col.ok : col.accent;
        final tip = scheduleLabel(shown.start, shown.end) ?? '';
        final dragging = _drag?.id == r.id;
        Widget mark;
        if (a != null && b != null) {
          final w = (_days(a, b) + 1) * dayW - 2;
          mark = Positioned(
            key: ValueKey('gantt-bar-${r.id}'),
            left: x(a) + 1,
            top: 6,
            width: w,
            height: GanttPanel.rowH - 12,
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned.fill(
                child: grip(
                  r,
                  _Grip.move,
                  SystemMouseCursors.grab,
                  Tooltip(
                    message: '$tip — 끌어서 옮기기, 양 끝을 끌면 시작·종료',
                    child: Container(
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: dragging ? 1 : 0.85),
                        borderRadius: BorderRadius.circular(4),
                        boxShadow: dragging ? const [BoxShadow(color: Color(0x40000000), blurRadius: 8, offset: Offset(0, 2))] : null,
                      ),
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(tip, maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(fontSize: 10, color: col.accentText, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
              ),
              // 양 끝 손잡이(막대가 짧아도 잡히게 바깥쪽까지)
              Positioned(left: -4, top: 0, bottom: 0, width: 10, child: grip(r, _Grip.start, SystemMouseCursors.resizeLeftRight, const SizedBox.expand(key: ValueKey('gantt-grip-start')))),
              Positioned(right: -4, top: 0, bottom: 0, width: 10, child: grip(r, _Grip.end, SystemMouseCursors.resizeLeftRight, const SizedBox.expand(key: ValueKey('gantt-grip-end')))),
            ]),
          );
        } else {
          // 시작만·마감만: 그날에 마름모(끌면 그 날짜를 옮긴다)
          final d = (a ?? b)!;
          mark = Positioned(
            key: ValueKey('gantt-bar-${r.id}'),
            left: x(d) + dayW / 2 - 9,
            top: GanttPanel.rowH / 2 - 9,
            width: 18,
            height: 18,
            child: grip(
              r,
              _Grip.move,
              SystemMouseCursors.grab,
              Tooltip(
                message: '${a != null ? '시작' : '마감'} $tip — 끌어서 옮기기',
                child: Center(
                  child: Transform.rotate(angle: 0.785398, child: Container(width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)))),
                ),
              ),
            ),
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => c.ganttSelect(r.id),
          child: SizedBox(
            width: chartW,
            height: GanttPanel.rowH,
            child: Stack(clipBehavior: Clip.none, children: [
              if (r.id == sel) Positioned.fill(child: ColoredBox(color: col.accentWeak)),
              mark,
            ]),
          ),
        );
      }

      // 머리: 달(바뀌는 날에) · 날(칸이 넓으면 모두, 좁으면 1·10·20일)
      final head = SizedBox(
        width: chartW,
        height: GanttPanel.headH,
        child: Stack(children: [
          for (var i = 0; i < total; i++)
            if (_add(from, i) case final d)
              if (d.day == 1 || i == 0)
                Positioned(left: i * dayW + 2, top: 4, child: Text('${d.year == today.year ? '' : '${d.year}. '}${d.month}월', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: col.text))),
          for (var i = 0; i < total; i++)
            if (_add(from, i) case final d)
              if (dayW >= 16 || d.day == 1 || d.day % 10 == 0)
                Positioned(
                  left: i * dayW,
                  width: dayW >= 16 ? dayW : 24,
                  top: 22,
                  child: Text('${d.day}',
                      textAlign: dayW >= 16 ? TextAlign.center : TextAlign.left,
                      style: TextStyle(fontSize: 10, color: d == today ? col.accent : (d.weekday >= 6 ? col.danger : col.muted), fontWeight: d == today ? FontWeight.w700 : null)),
                ),
        ]),
      );

      final grid = Positioned.fill(
        child: IgnorePointer(
          child: CustomPaint(painter: _GridPainter(from: from, total: total, dayW: dayW, today: today, weekend: col.surface2, todayLine: col.danger, line: col.line)),
        ),
      );

      return SingleChildScrollView(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: GanttPanel.labelW,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                  height: GanttPanel.headH,
                  alignment: Alignment.bottomLeft,
                  padding: const EdgeInsets.fromLTRB(8, 0, 0, 6),
                  child: Text('토픽', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: col.muted))),
              for (final r in rows) label(r),
            ]),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Stack(children: [
                grid,
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [head, for (final r in rows) bar(r)]),
              ]),
            ),
          ),
        ]),
      );
    });
  }

  // ---------- 달력 ----------
  Widget _calendarView(BuildContext context, Object? s, List<_Row> rows, AppColors col) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // 처음: 이번 달(이번 달에 일정이 없고 다른 달에 있으면 가장 가까운 일정의 달)
    _month ??= () {
      final days = [for (final r in rows) ...[isoDay(r.start), isoDay(r.end)]].whereType<DateTime>().toList();
      final here = days.any((d) => d.year == today.year && d.month == today.month);
      if (here || days.isEmpty) return DateTime(today.year, today.month);
      days.sort((a, b) => _days(today, a).abs().compareTo(_days(today, b).abs()));
      return DateTime(days.first.year, days.first.month);
    }();
    final month = _month!;
    final first = DateTime(month.year, month.month, 1);
    final gridStart = _add(first, -(first.weekday % 7)); // 그 주 일요일
    // 날짜 → 그날에 걸친 일정(기간은 사이 모든 날, 한쪽만은 그날)
    List<_Row> on(DateTime d) => [
          for (final r in rows)
            if ((isoDay(r.start), isoDay(r.end)) case (final a, final b))
              if ((a != null && b != null && !d.isBefore(a) && !d.isAfter(b)) || (b == null && a == d) || (a == null && b == d)) r,
        ];
    final ws = s is WhSession ? s : null;
    void go(int k) => setState(() => _month = DateTime(month.year, month.month + k));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
        child: Row(children: [
          AppButton(key: const ValueKey('cal-prev'), icon: true, style: BtnStyle.flat, semanticsLabel: '이전 달', onPressed: () => go(-1), child: const Icon(Icons.chevron_left_rounded, size: 18)),
          Expanded(child: Text('${month.year}년 ${month.month}월', key: const ValueKey('cal-title'), textAlign: TextAlign.center, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: col.text))),
          AppButton(key: const ValueKey('cal-today'), style: BtnStyle.ghost, height: 28, fontSize: 12, onPressed: () => setState(() => _month = DateTime(today.year, today.month)), child: const Text('오늘')),
          AppButton(key: const ValueKey('cal-next'), icon: true, style: BtnStyle.flat, semanticsLabel: '다음 달', onPressed: () => go(1), child: const Icon(Icons.chevron_right_rounded, size: 18)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(children: [
          for (final (i, w) in const ['일', '월', '화', '수', '목', '금', '토'].indexed)
            Expanded(child: Center(child: Text(w, style: TextStyle(fontSize: 11, color: i == 0 ? col.danger : col.muted)))),
        ]),
      ),
      const SizedBox(height: 4),
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          final cellH = ((box.maxHeight - 8) / 6).clamp(64.0, 140.0);
          final maxChips = ((cellH - 22) / 18).floor().clamp(1, 6);
          Widget cell(DateTime d) {
            final items = on(d);
            final inMonth = d.month == month.month;
            final isToday = d == today;
            final shown = items.length > maxChips ? items.take(maxChips - 1).toList() : items;
            return Container(
              key: ValueKey('cal-${isoOf(d)}'),
              height: cellH,
              margin: const EdgeInsets.all(1),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: inMonth ? col.bg : col.surface,
                border: Border.all(color: isToday ? col.accent : col.line, width: isToday ? 1.5 : 1),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('${d.day}',
                    style: TextStyle(fontSize: 11, fontWeight: isToday ? FontWeight.w700 : null, color: !inMonth ? col.faint : (isToday ? col.accent : (d.weekday == DateTime.sunday ? col.danger : col.muted)))),
                const SizedBox(height: 2),
                for (final r in shown)
                  GestureDetector(
                    key: ValueKey('cal-chip-${isoOf(d)}-${r.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => c.ganttSelect(r.id),
                    child: Container(
                      height: 16,
                      margin: const EdgeInsets.only(bottom: 2),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(color: (r.checked == true ? col.ok : col.accent).withValues(alpha: r.id == ws?.selection ? 0.45 : 0.22), borderRadius: BorderRadius.circular(3)),
                      alignment: Alignment.centerLeft,
                      child: Text(ws == null ? '' : _title(ws, r.id), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: col.text, decoration: r.checked == true ? TextDecoration.lineThrough : null)),
                    ),
                  ),
                if (items.length > shown.length) Text('+${items.length - shown.length}', style: TextStyle(fontSize: 10, color: col.muted)),
              ]),
            );
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(9, 0, 9, 8),
            child: Column(children: [
              for (var w = 0; w < 6; w++)
                Row(children: [
                  for (var i = 0; i < 7; i++) Expanded(child: cell(_add(gridStart, w * 7 + i))),
                ]),
            ]),
          );
        }),
      ),
    ]);
  }

  String _title(WhSession s, String id) {
    final n = s.nodeOf(id);
    return n == null ? '?' : plainTitle(n).replaceAll('\n', ' ');
  }
}

class _GridPainter extends CustomPainter {
  final DateTime from, today;
  final int total;
  final double dayW;
  final Color weekend, todayLine, line;
  _GridPainter({required this.from, required this.total, required this.dayW, required this.today, required this.weekend, required this.todayLine, required this.line});

  @override
  void paint(Canvas canvas, Size size) {
    final wk = Paint()..color = weekend;
    for (var i = 0; i < total; i++) {
      final d = _add(from, i);
      if (d.weekday >= 6) canvas.drawRect(Rect.fromLTWH(i * dayW, GanttPanel.headH, dayW, size.height - GanttPanel.headH), wk);
      if (d.day == 1) canvas.drawLine(Offset(i * dayW, 0), Offset(i * dayW, size.height), Paint()..color = line);
    }
    canvas.drawLine(Offset(0, GanttPanel.headH - 0.5), Offset(size.width, GanttPanel.headH - 0.5), Paint()..color = line);
    final t = _days(from, today);
    if (t >= 0 && t < total) {
      final x = t * dayW + dayW / 2;
      canvas.drawLine(Offset(x, GanttPanel.headH - 4), Offset(x, size.height), Paint()
        ..color = todayLine
        ..strokeWidth = 1.5);
    }
  }

  @override
  bool shouldRepaint(_GridPainter o) => o.from != from || o.total != total || o.dayW != dayW || o.today != today || o.weekend != weekend;
}
