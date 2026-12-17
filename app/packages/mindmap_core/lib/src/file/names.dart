// 파일 이름·안내 문구 순수 함수. 파일 API 부분은 앱(Flutter) 쪽 몫이다.
library;

import '../core/js.dart';

final _forbidden = RegExp(r'[/\\:*?"<>|]');
final _control = RegExp(r'\p{Cc}', unicode: true);
final _spaces = RegExp(r'\s+');
final _ext = RegExp(r'\.(md|markdown|whmind)$', caseSensitive: false);
final _nameChars = RegExp(r'[/\\:*?"<>|\p{Cc}\s.]', unicode: true);

/// 입력한 파일 이름 정리: 금지·제어 문자 제거, .md 보장. 비면 null
String? fileNameFrom(String input, {String ext = 'md'}) {
  // 앞뒤 공백을 먼저 정리한 뒤 확장자를 본다(` target.md `가 target.md.md가 되지 않게)
  final base = suggestedName(jsTrim(jsTrim(input).replaceFirst(_ext, '')), ext: ext);
  return input.replaceAll(_nameChars, '').isNotEmpty ? base : null;
}

/// 새 맵 첫 저장 이름: 루트 제목에서 `/ \ : * ? " < > |` 제거, 비면 "제목 없음"
String suggestedName(String rootTitle, {String ext = 'md'}) {
  // 금지 문자·제어 문자 제거, 길이는 글자(코드 포인트) 단위로 잘라 surrogate 쌍이 갈리지 않게
  final clean = jsTrim(rootTitle.replaceAll(_forbidden, '').replaceAll(_control, ' ').replaceAll(_spaces, ' '));
  final base = jsTrim(String.fromCharCodes(clean.runes.take(100)));
  return '${base.isEmpty ? '제목 없음' : base}.$ext';
}

/// 표시·가상 루트용 이름(확장자 뺌)
String baseName(String fileName) => fileName.replaceFirst(_ext, '');

/// 혼합 줄바꿈 안내 문구(많이 쓰인 쪽, 같으면 LF)
String mixedNotice({required int lf, required int crlf}) {
  final to = crlf > lf ? 'CRLF' : 'LF';
  final why = crlf == lf ? '두 형식이 같은 수라 $to로' : '많이 쓰인 $to로';
  return 'LF $lf줄 · CRLF $crlf줄. 저장하면 $why 통일됩니다. 저장하기 전에는 파일이 바뀌지 않습니다.';
}
