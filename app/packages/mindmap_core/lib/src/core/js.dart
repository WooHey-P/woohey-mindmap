// 정답 파일과 같은 결과를 내기 위한 JS 의미의 작은 도구(String.slice·`\s`·trim·안정 정렬·범위 밖 인덱스).

/// JS `String.prototype.slice`: 음수는 끝에서, 범위 밖은 잘라내고, a ≥ b면 ''.
String sl(String s, int a, [int? b]) {
  final n = s.length;
  var x = a < 0 ? (n + a < 0 ? 0 : n + a) : (a > n ? n : a);
  var y = b == null ? n : (b < 0 ? (n + b < 0 ? 0 : n + b) : (b > n ? n : b));
  return x >= y ? '' : s.substring(x, y);
}

/// `s[i]`의 코드 단위. 범위 밖이면 -1(JS의 undefined 비교와 같게 어떤 글자와도 다르다)
int cu(String s, int i) => i >= 0 && i < s.length ? s.codeUnitAt(i) : -1;

/// 리스트 범위 밖이면 null(JS의 `xs[i]` undefined)
T? at<T>(List<T> xs, int i) => i >= 0 && i < xs.length ? xs[i] : null;

/// JS 정규식 `\s`(= trim이 지우는 글자): WhiteSpace + LineTerminator
bool isWs(int c) =>
    c == 0x09 || c == 0x0A || c == 0x0B || c == 0x0C || c == 0x0D || c == 0x20 || c == 0xA0 || c == 0x1680 ||
    (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000 || c == 0xFEFF;

/// `!/\S/.test(s)`
bool allWs(String s) {
  for (var i = 0; i < s.length; i++) {
    if (!isWs(s.codeUnitAt(i))) return false;
  }
  return true;
}

/// JS `trim()`(Dart trim은 U+0085도 지워 다르다)
String jsTrim(String s) {
  var a = 0, b = s.length;
  while (a < b && isWs(s.codeUnitAt(a))) {
    a++;
  }
  while (b > a && isWs(s.codeUnitAt(b - 1))) {
    b--;
  }
  return s.substring(a, b);
}

/// JS `trimEnd()`
String jsTrimEnd(String s) {
  var b = s.length;
  while (b > 0 && isWs(s.codeUnitAt(b - 1))) {
    b--;
  }
  return s.substring(0, b);
}

/// `/^[ \t]*$/.test(s)`
bool blankLine(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c != 0x20 && c != 0x09) return false;
  }
  return true;
}

/// JS `Array.prototype.sort`는 안정 정렬이다(Dart List.sort는 보장하지 않는다). 새 리스트를 돌려준다
List<T> stableSorted<T>(Iterable<T> xs, int Function(T a, T b) cmp) {
  final idx = [for (final (i, x) in xs.indexed) (i, x)];
  idx.sort((p, q) {
    final c = cmp(p.$2, q.$2);
    return c != 0 ? c : p.$1 - q.$1;
  });
  return [for (final p in idx) p.$2];
}
