// 백업 기록의 순수 부분(Backup 모양·normBackup). 저장소 자체는 앱(Flutter) 쪽 몫이다.
library;

/// 저장소의 백업 레코드(JSON 그대로). 키:
///   docId: String, rev: int, text: String(LF 원문), baseHash: String(디스크 기준선 바이트의 SHA-256, 새 맵은 빈 바이트),
///   name: String, untitled: bool, meta?: {eol, bom, mixedCounts?}, editing?: List(미확정 입력들), savedAt: int
/// editing 항목: {kind: 'title'|'note', pos, check, text} | {kind: 'pending', pos, check, text, how, range?: {anchor, focus}}
///   | {kind: 'orphan', text}
typedef Backup = Map<String, Object?>;

/// 같은 v1 DB의 초기 판 백업은 editing이 단일 객체 → 읽을 때 한 칸 배열로. 배열·없음은 그대로(같은 객체)
Backup? normBackup(Backup? b) {
  if (b == null) return b;
  final e = b['editing'];
  // JS 참·거짓: null·빈 문자열·0·false·NaN은 거짓 → 그대로
  final truthy = e != null && e != false && e != '' && e != 0 && !(e is double && e.isNaN);
  return truthy && e is! List ? {...b, 'editing': [e]} : b;
}
