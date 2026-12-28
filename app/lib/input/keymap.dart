// 바꿀 수 있는 단축키(도움말에서 키 바꾸기). 표기는 기호 그대로 저장한다 — ⇧ ⌥ ⌘ 순서 + 키(⌘ = 맥 아닌 곳의 Ctrl).
// 이동·편집 기본 키(방향키·Tab·Enter·⌫·Esc·F2)와 클립보드(⌘C·⌘X·⌘V — 웹은 브라우저 붙여넣기 동작에 묶임)는 고정이다.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 바꿀 수 있는 명령과 기본 키
enum Cmd {
  undo('실행 취소', '⌘Z'),
  redo('다시 실행', '⇧⌘Z'),
  save('저장', '⌘S'),
  saveAs('다른 이름으로 저장', '⇧⌘S'),
  open('열기', '⌘O'),
  help('단축키 도움말', '⌘/'),
  outline('아웃라인 열기·닫기', '⌘\\'),
  gantt('일정 패널 열기·닫기', '⇧⌘G'),
  deco('꾸밈 패널', '⇧⌘K'),
  layout('레이아웃 전환', '⇧⌘L'),
  relation('관계선 잇기', '⌘L'),
  boundary('경계 켜기·끄기', '⇧⌘B'),
  summary('요약 쓰기', '⇧⌘U'),
  todo('할 일', '⇧⌘X'),
  note('메모', '⌥Enter'),
  insertParent('부모 삽입', '⌘Enter'),
  fold('접기·펼치기', '⌥.'),
  selectAll('전체 선택', '⌘A'),
  selectSiblings('형제 모두 선택', '⌥⌘A'),
  selectChildren('자식 모두 선택', '⇧⌥⌘A'),
  zoomIn('확대', '⌘='),
  zoomOut('축소', '⌘-'),
  fit('전체 맞춤', '⌘0'),
  tidy('정렬(자유 배치)', '⌥⌘0');

  final String title;
  final String def;
  const Cmd(this.title, this.def);

  /// 앱 어디서든(상단 바 포함) 받는 명령 — 맵 키가 받지 않으면 앱 루트로 올라간다
  static const global = {undo, redo, save, saveAs, open, help, outline, gantt, deco, layout, relation, boundary, summary, todo, zoomIn, zoomOut, fit};

  /// 맵 선택(토픽을 고르지 않은 상태)에서도 그대로 작동하는 명령. 그 밖의 키는 직전 토픽 다시 고르기
  static const mapWide = {undo, redo, save, saveAs, open, help, outline, gantt, deco, layout, zoomIn, zoomOut, fit};
}

class _Key {
  final String label;
  final List<LogicalKeyboardKey> logical;
  final List<PhysicalKeyboardKey> physical;
  final bool looseShift; // ⇧를 눌러야 나오는 자판(+, 독일 자판 / 등)도 ⇧ 없는 키로 본다
  const _Key(this.label, this.logical, this.physical, {this.looseShift = false});
}

final List<_Key> _keys = [
  for (var i = 0; i < 26; i++) _Key(String.fromCharCode(65 + i), [LogicalKeyboardKey(0x61 + i)], [PhysicalKeyboardKey(0x00070004 + i)]),
  for (var d = 1; d <= 9; d++) _Key('$d', [LogicalKeyboardKey(0x30 + d)], [PhysicalKeyboardKey(0x0007001d + d)]),
  const _Key('0', [LogicalKeyboardKey.digit0, LogicalKeyboardKey.numpad0], [PhysicalKeyboardKey.digit0, PhysicalKeyboardKey.numpad0]),
  const _Key('=', [LogicalKeyboardKey.equal, LogicalKeyboardKey.add, LogicalKeyboardKey.numpadAdd], [PhysicalKeyboardKey.equal, PhysicalKeyboardKey.numpadAdd], looseShift: true),
  const _Key('-', [LogicalKeyboardKey.minus, LogicalKeyboardKey.numpadSubtract], [PhysicalKeyboardKey.minus, PhysicalKeyboardKey.numpadSubtract]),
  const _Key('/', [LogicalKeyboardKey.slash], [PhysicalKeyboardKey.slash], looseShift: true),
  const _Key('\\', [LogicalKeyboardKey.backslash], [PhysicalKeyboardKey.backslash], looseShift: true),
  const _Key('.', [LogicalKeyboardKey.period], [PhysicalKeyboardKey.period]),
  const _Key(',', [LogicalKeyboardKey.comma], [PhysicalKeyboardKey.comma]),
  const _Key(';', [LogicalKeyboardKey.semicolon], [PhysicalKeyboardKey.semicolon]),
  const _Key("'", [LogicalKeyboardKey.quote], [PhysicalKeyboardKey.quote]),
  const _Key('[', [LogicalKeyboardKey.bracketLeft], [PhysicalKeyboardKey.bracketLeft]),
  const _Key(']', [LogicalKeyboardKey.bracketRight], [PhysicalKeyboardKey.bracketRight]),
  const _Key('`', [LogicalKeyboardKey.backquote], [PhysicalKeyboardKey.backquote]),
  const _Key('Enter', [LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter], [PhysicalKeyboardKey.enter, PhysicalKeyboardKey.numpadEnter]),
  const _Key('←', [LogicalKeyboardKey.arrowLeft], [PhysicalKeyboardKey.arrowLeft]),
  const _Key('↑', [LogicalKeyboardKey.arrowUp], [PhysicalKeyboardKey.arrowUp]),
  const _Key('↓', [LogicalKeyboardKey.arrowDown], [PhysicalKeyboardKey.arrowDown]),
  const _Key('→', [LogicalKeyboardKey.arrowRight], [PhysicalKeyboardKey.arrowRight]),
  for (final (n, l, p) in const [
    (1, LogicalKeyboardKey.f1, PhysicalKeyboardKey.f1), (3, LogicalKeyboardKey.f3, PhysicalKeyboardKey.f3), (4, LogicalKeyboardKey.f4, PhysicalKeyboardKey.f4), //
    (5, LogicalKeyboardKey.f5, PhysicalKeyboardKey.f5), (7, LogicalKeyboardKey.f7, PhysicalKeyboardKey.f7), (8, LogicalKeyboardKey.f8, PhysicalKeyboardKey.f8),
    (9, LogicalKeyboardKey.f9, PhysicalKeyboardKey.f9), (11, LogicalKeyboardKey.f11, PhysicalKeyboardKey.f11), (12, LogicalKeyboardKey.f12, PhysicalKeyboardKey.f12),
  ])
    _Key('F$n', [l], [p]),
];

/// 이 키 이벤트의 키(표의 이름). 글자 키를 먼저 보고(자판 배열대로), 없으면 자리(⌥로 글자가 바뀌는 맥·한글 입력)로
_Key? _keyOf(KeyEvent e) =>
    _keys.where((k) => k.logical.contains(e.logicalKey)).firstOrNull ?? _keys.where((k) => k.physical.contains(e.physicalKey)).firstOrNull;

typedef _Combo = ({bool shift, bool alt, bool mod, String key});

_Combo? _parse(String label) {
  var i = 0;
  var shift = false, alt = false, mod = false;
  for (; i < label.length; i++) {
    switch (label[i]) {
      case '⇧':
        shift = true;
      case '⌥':
        alt = true;
      case '⌘':
        mod = true;
      default:
        final key = label.substring(i);
        return _keys.any((k) => k.label == key) ? (shift: shift, alt: alt, mod: mod, key: key) : null;
    }
  }
  return null;
}

String _labelOf(bool shift, bool alt, bool mod, String key) => '${shift ? '⇧' : ''}${alt ? '⌥' : ''}${mod ? '⌘' : ''}$key';

// 브라우저·OS가 먼저 가져가거나 고정 키와 겹쳐 쓸 수 없는 키
const _reserved = {'⌘C', '⌘X', '⌘V', '⌘W', '⌘T', '⌘N', '⌘Q', '⌘R', '⌘H', '⌘M', '⇧⌘A', '⇧⌘T', '⇧⌘N', '⇧⌘W', '⇧⌘R'};

final _token = RegExp(r"[⇧⌥⌘]+(?:Enter|F1[0-2]|F[1-9]|[A-Z0-9=\-\\/.,;'\[\]`←↑↓→])");

class Keymap extends ChangeNotifier {
  final Map<Cmd, String> _custom = {};

  /// 지금 그 명령의 키(기호 표기)
  String of(Cmd c) => _custom[c] ?? c.def;
  bool isCustom(Cmd c) => _custom.containsKey(c);
  int get customCount => _custom.length;

  /// 그 키를 쓰는 명령
  Cmd? owner(String label) => Cmd.values.where((c) => of(c) == label).firstOrNull;

  /// 누른 키의 표기. 수정 키만 눌렀거나 표에 없는 키면 null
  static String? labelOf(KeyEvent e, {required bool apple}) {
    final k = _keyOf(e);
    if (k == null) return null;
    final kb = HardwareKeyboard.instance;
    return _labelOf(kb.isShiftPressed, kb.isAltPressed, apple ? kb.isMetaPressed : kb.isControlPressed, k.label);
  }

  /// 이 키를 명령에 쓸 수 없는 까닭. 쓸 수 있으면 null
  static String? problem(String label) {
    final c = _parse(label);
    if (c == null) return '이 키는 단축키로 쓸 수 없습니다';
    if (_reserved.contains(label)) return '브라우저·시스템이 쓰는 키입니다';
    final f = c.key.startsWith('F') && c.key.length > 1;
    final arrow = '←↑↓→'.contains(c.key);
    if (!c.mod && !c.alt && !f) return '⌘·⌥와 함께 누르세요 (F키는 혼자도 됩니다)';
    if (arrow && !c.mod) return '⌥·⇧+방향키는 토픽 옮기기·범위에 씁니다';
    return null;
  }

  /// 명령에 키를 준다. 다른 명령이 쓰던 키면 서로 맞바꾸고 그 명령을 돌려준다
  Cmd? assign(Cmd c, String label) {
    if (problem(label) != null) return null;
    final other = owner(label);
    if (other == c) return null;
    final old = of(c);
    _set(c, label);
    if (other != null) _set(other, old);
    notifyListeners();
    return other;
  }

  void _set(Cmd c, String label) => label == c.def ? _custom.remove(c) : _custom[c] = label;

  /// 하나만 기본값으로(그 키를 다른 명령이 쓰고 있으면 맞바꿈) · 전부 기본값으로. 맞바꾼 명령을 돌려준다
  Cmd? reset([Cmd? c]) {
    if (c != null) return assign(c, c.def);
    if (_custom.isEmpty) return null;
    _custom.clear();
    notifyListeners();
    return null;
  }

  /// 이 키 이벤트가 부르는 명령([among] 안에서). 정확히 맞는 키를 먼저, 없으면 ⇧를 눌러야 나오는 자판을 ⇧ 없이
  Cmd? match(KeyEvent e, {required bool apple, Iterable<Cmd>? among}) {
    final k = _keyOf(e);
    if (k == null) return null;
    final kb = HardwareKeyboard.instance;
    final mod = apple ? kb.isMetaPressed : kb.isControlPressed, alt = kb.isAltPressed, shift = kb.isShiftPressed;
    for (final loose in const [false, true]) {
      for (final c in among ?? Cmd.values) {
        final b = _parse(of(c));
        if (b == null || b.key != k.label || b.mod != mod || b.alt != alt) continue;
        if (b.shift == shift || (loose && k.looseShift && !b.shift)) return c;
      }
    }
    return null;
  }

  /// 이 이벤트가 그 명령인가
  bool hits(Cmd c, KeyEvent e, {bool? apple}) => match(e, apple: apple ?? _appleHere, among: [c]) == c;

  /// 글 속 기본 키 표기를 지금 키로(「⇧⌘K 꾸밈」 → 「⌘K 꾸밈」). 바꾼 게 없으면 그대로
  String relabel(String s) {
    if (_custom.isEmpty) return s;
    return s.replaceAllMapped(_token, (m) {
      final c = Cmd.values.where((c) => c.def == m[0]).firstOrNull;
      return c == null ? m[0]! : of(c);
    });
  }

  String encode() => jsonEncode({for (final e in _custom.entries) e.key.name: e.value});

  /// 저장한 값을 읽는다. 없거나 깨졌으면 기본값. 쓸 수 없는 키·겹치는 키는 버린다
  void load(String? json) {
    _custom.clear();
    try {
      final m = json == null || json.isEmpty ? const {} : jsonDecode(json) as Map;
      for (final MapEntry(:key, :value) in m.entries) {
        final c = Cmd.values.where((c) => c.name == key).firstOrNull;
        if (c == null || value is! String || problem(value) != null) continue;
        _set(c, value);
      }
      // 나중에 생긴 명령(요약)의 기본 키를 예전에 다른 명령에 준 사용자: 남는 기본 키를 요약에 준다(아래 규칙이 바꾼 키를 모두 지우지 않게)
      if (!m.containsKey(Cmd.summary.name) && _custom.containsValue(Cmd.summary.def)) {
        final used = {for (final c in Cmd.values) if (c != Cmd.summary) of(c)};
        final free = Cmd.values.map((c) => c.def).where((d) => !used.contains(d)).firstOrNull;
        if (free != null) _custom[Cmd.summary] = free;
      }
      // 맞바꾼 값은 함께 읽어야 맞는다 — 다 읽은 뒤 두 명령이 같은 키면 전부 버린다
      if ({for (final c in Cmd.values) of(c)}.length != Cmd.values.length) _custom.clear();
    } catch (_) {
      _custom.clear();
    }
    notifyListeners();
  }
}

bool get _appleHere => defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.iOS;

/// 앱 하나에 하나(도움말·라우터·글 속 키 표기가 함께 본다)
final keymap = Keymap();
