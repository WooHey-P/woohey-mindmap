// 앱이 쓰는 문서 세션 계약. 옛 텍스트 세션(Session)과 .whmind 세션이 함께 구현한다.
// 텍스트 전용 멤버(state·dispatch·applyTextChange·execute·meta)는 .whmind 세션에서 지원 범위가 다르다(구현 쪽 주석).
import 'dart:typed_data';

import '../core/text.dart' show Decoded;
import '../core/tree.dart';
import 'cm/history.dart';
import 'session.dart' show Change, Exec, RangeSel, currentRange;

abstract interface class DocSession {
  String get docId;
  String get name;
  Decoded get meta;
  int get rev;
  ({Uint8List bytes, int rev}) get baseline;
  bool get untitled;
  Set<String> get folded;
  String get selection;
  RangeSel? get range;
  DocState get state;
  String get text;
  MNode get tree;
  bool get dirty;
  void Function() subscribe(void Function(Change c) f);
  String? idOf(MNode n);
  MNode? nodeOf(String id);
  Path? pathOf(String id);
  String? idAt(Path path);
  MNode get selectedNode;
  bool isFolded(MNode n);
  bool select(String id);
  List<MNode>? rangeNodes([Object? r = currentRange]);
  bool setRange(RangeSel? r);
  bool toggleFold(String id);
  bool revealPath(String id);

  /// 임시 자식 입력 동안 id를 화면에서만 펼친다(파일 접힘은 그대로 — E1). 펼쳤으면 true
  bool peek(String id);

  /// peek를 되돌린다(다시 접어 보인다)
  void unpeek(String id);

  /// 메모 편집기에 보일 메모 원문
  String noteOf(MNode n);
  bool dispatch(Transaction tr);
  bool applyTextChange(Object changes, [String userEvent = 'input.type']);
  Exec execute(Op o, {RangeSel? range});
  ({int rev, Uint8List bytes}) snapshotForSave();
  void rename(String name);
  void markSaved(Uint8List bytes, int rev);

  /// 맵·아웃라인·메모 공통 이력. 되돌린 뒤 선택은 그 명령 전 선택
  bool undo();
  bool redo();
}
