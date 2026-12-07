/// 코어 연산 오류(JS `new Error(message)`에 해당). guard는 이 message를 거부 사유에 넣는다
class CoreError implements Exception {
  final String message;
  CoreError(this.message);
  @override
  String toString() => 'Error: $message';
}
