// 토픽 일정(날짜만) 표기 — 맵 배지·꾸밈 패널·간트가 같은 글을 쓴다

/// 'YYYY-MM-DD' → 그날 0시(현지). null·손상이면 null
DateTime? isoDay(String? v) {
  if (v == null) return null;
  final d = DateTime.tryParse(v);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

String isoOf(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// 12.20 (올해가 아니면 2027.1.5)
String dayLabel(DateTime d, {DateTime? now}) => d.year == (now ?? DateTime.now()).year ? '${d.month}.${d.day}' : '${d.year}.${d.month}.${d.day}';

const weekdays = ['월', '화', '수', '목', '금', '토', '일'];

/// 12. 20. (토) — 올해가 아니면 2027. 1. 5. (화)
String dayLong(DateTime d, {DateTime? now}) => '${d.year == (now ?? DateTime.now()).year ? '' : '${d.year}. '}${d.month}. ${d.day}. (${weekdays[d.weekday - 1]})';

/// 배지 글: 12.20–12.31 · 12.20~(시작만) · ~12.31(마감만) · 같은 날이면 하루
String? scheduleLabel(String? start, String? end, {DateTime? now}) {
  final s = isoDay(start), e = isoDay(end);
  if (s == null && e == null) return null;
  if (s == null) return '~${dayLabel(e!, now: now)}';
  if (e == null) return '${dayLabel(s, now: now)}~';
  return s == e ? dayLabel(s, now: now) : '${dayLabel(s, now: now)}–${dayLabel(e, now: now)}';
}
