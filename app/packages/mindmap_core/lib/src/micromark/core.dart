// micromark 4.0.3 엔진 포팅: 타입·토크나이저(create-tokenizer)·유틸(chunked·edit-map·character·resolve-all·
// normalize-identifier·classify-character·decode-*). 원본은 node_modules/micromark*/dev(이름 있는 상수판).
// 규약(구문 포팅이 따른다):
// - 코드는 `int?`(null = EOF), 상태는 `State`(dynamic 함수: 다음 State 또는 null을 돌려준다)
// - JS `this`(TokenizeContext)는 tokenize 첫 인자 `self`로 받는다
// - 이벤트 `[kind, token, context]`는 `Event`(kind/token/context), 토큰의 `_x` 필드는 `x`(앞 밑줄 없음)
// - 구문 맵(`{[code]: construct}`)은 `ConstructMap = Map<int?, List<Object>>`, `null` 키가 JS의 `null`
import 'case_fold.dart';
import 'entities.dart';
import 'symbols.dart';
import 'unicode_tables.dart';

typedef State = dynamic Function(int? code);
typedef Tokenize = State Function(TokenizeContext self, Effects effects, State ok, State nok);
typedef Resolver = List<Event> Function(List<Event> events, TokenizeContext context);
typedef ConstructMap = Map<int?, List<Object>>;

/// 문서 안 위치. `index`·`bufferIndex`는 JS의 `_index`·`_bufferIndex`(청크 위치)
class Point {
  int line;
  int column;
  int offset;
  int index;
  int bufferIndex;
  Point({this.line = 1, this.column = 1, this.offset = 0, this.index = 0, this.bufferIndex = -1});
  Point copy() => Point(line: line, column: column, offset: offset, index: index, bufferIndex: bufferIndex);
}

class Token {
  String type;
  late Point start;
  Point? end;
  String? contentType;
  Token? previous;
  Token? next;
  TokenizeContext? tokenizer; // _tokenizer
  bool? open; // _open (attention)
  bool? close; // _close (attention)
  bool? balanced; // _balanced (label start)
  bool? inactive; // _inactive (label start)
  bool? loose; // _loose (list)
  bool? spread; // _spread (list, mdast 컴파일)
  bool? container; // _container (subtokenize)
  bool? isInFirstContentOfListItem; // _isInFirstContentOfListItem
  bool? gfmAutolinkLiteralWalkedInto; // _gfmAutolinkLiteralWalkedInto
  bool? contentTypeTextTrailing; // _contentTypeTextTrailing
  List<String>? align; // _align (gfm 표)
  Token({
    this.type = '',
    this.contentType,
    this.previous,
    this.next,
    this.tokenizer,
    this.open,
    this.close,
    this.balanced,
    this.inactive,
    this.loose,
    this.spread,
    this.container,
    this.contentTypeTextTrailing,
    this.align,
  });

  /// JS `Object.assign(a, b)`처럼 b의 필드로 덮는다(Text 줄 끝 공백 해석에서 씀)
  void assignFrom(Token b) {
    type = b.type;
    start = b.start;
    end = b.end;
  }
}

class Event {
  String kind; // 'enter' | 'exit'
  Token token;
  TokenizeContext context;
  Event(this.kind, this.token, this.context);
}

class Construct {
  final String? name;
  final Tokenize? tokenize;
  final Construct? continuation;
  final void Function(TokenizeContext self, Effects effects)? exit;
  final bool Function(TokenizeContext self, int? code)? previous;
  final Resolver? resolve;
  final Resolver? resolveTo;
  final Resolver? resolveAll;
  final bool partial;
  final bool concrete;
  final String? add; // 'before' | 'after'
  const Construct({
    this.name,
    this.tokenize,
    this.continuation,
    this.exit,
    this.previous,
    this.resolve,
    this.resolveTo,
    this.resolveAll,
    this.partial = false,
    this.concrete = false,
    this.add,
  });
}

/// 컨테이너(블록 인용·리스트 항목) 상태. 원본에서 쓰는 필드만
class ContainerState {
  bool? closeFlow; // _closeFlow
  bool? open; // 블록 인용 continuation
  int? size;
  int? marker;
  String? type;
  bool? initialBlankLine;
  bool? furtherBlankLines;
}

class Effects {
  final void Function(int? code) consume;
  final Token Function(String type, [Token? fields]) enter;
  final Token Function(String type) exit;
  final State Function(Object constructs, State returnState, [State? bogusState]) attempt;
  final State Function(Object constructs, State returnState, [State? bogusState]) check;
  final State Function(Object constructs, State returnState, [State? bogusState]) interrupt;
  Effects({required this.consume, required this.enter, required this.exit, required this.attempt, required this.check, required this.interrupt});
}

/// JS 토크나이저 context(`this`). `interrupt` 호출은 interrupt만 따로 가진 파생 객체를 쓴다(JS `Object.create(context)`)
abstract class TokenizeContext {
  int? get code;
  ContainerState? get containerState;
  set containerState(ContainerState? v);
  List<Event> get events;
  set events(List<Event> v);
  ParseContext get parser;
  int? get previous;
  set previous(int? v);
  Construct? get currentConstruct;
  set currentConstruct(Construct? v);
  bool? get interrupt;
  set interrupt(bool? v);
  bool? get gfmTasklistFirstContentOfListItem;
  set gfmTasklistFirstContentOfListItem(bool? v);
  bool? get contentTypeTextTrailing;
  set contentTypeTextTrailing(bool? v);
  bool? get gfmTableDynamicInterruptHack;
  set gfmTableDynamicInterruptHack(bool? v);
  List<Token>? get labelStarts;
  set labelStarts(List<Token>? v);
  Point now();
  String sliceSerialize(Token token, [bool expandTabs = false]);
  List<Object?> sliceStream(Token token);
  List<Event> write(List<Object?> slice);
  void defineSkip(Point value);
}

class _Derived implements TokenizeContext {
  final TokenizeContext base;
  @override
  bool? interrupt;
  _Derived(this.base, this.interrupt);
  @override
  int? get code => base.code;
  @override
  ContainerState? get containerState => base.containerState;
  @override
  set containerState(ContainerState? v) => base.containerState = v;
  @override
  List<Event> get events => base.events;
  @override
  set events(List<Event> v) => base.events = v;
  @override
  ParseContext get parser => base.parser;
  @override
  int? get previous => base.previous;
  @override
  set previous(int? v) => base.previous = v;
  @override
  Construct? get currentConstruct => base.currentConstruct;
  @override
  set currentConstruct(Construct? v) => base.currentConstruct = v;
  @override
  bool? get gfmTasklistFirstContentOfListItem => base.gfmTasklistFirstContentOfListItem;
  @override
  set gfmTasklistFirstContentOfListItem(bool? v) => base.gfmTasklistFirstContentOfListItem = v;
  @override
  bool? get contentTypeTextTrailing => base.contentTypeTextTrailing;
  @override
  set contentTypeTextTrailing(bool? v) => base.contentTypeTextTrailing = v;
  @override
  bool? get gfmTableDynamicInterruptHack => base.gfmTableDynamicInterruptHack;
  @override
  set gfmTableDynamicInterruptHack(bool? v) => base.gfmTableDynamicInterruptHack = v;
  @override
  List<Token>? get labelStarts => base.labelStarts;
  @override
  set labelStarts(List<Token>? v) => base.labelStarts = v;
  @override
  Point now() => base.now();
  @override
  String sliceSerialize(Token token, [bool expandTabs = false]) => base.sliceSerialize(token, expandTabs);
  @override
  List<Object?> sliceStream(Token token) => base.sliceStream(token);
  @override
  List<Event> write(List<Object?> slice) => base.write(slice);
  @override
  void defineSkip(Point value) => base.defineSkip(value);
}

/// 초기화 구문(document·flow·content·string·text)
class Initializer {
  final Tokenize tokenize;
  final Resolver? resolveAll;
  const Initializer(this.tokenize, {this.resolveAll});
}

class ParseContext {
  final Map<String, ConstructMap> constructs;
  final List<String> defined = [];
  final Map<int, bool> lazy = {};
  final Map<String, Initializer> initializers;
  ParseContext(this.constructs, this.initializers);

  TokenizeContext create(String contentType, [Point? from]) => createTokenizer(this, initializers[contentType]!, from);
  TokenizeContext document([Point? from]) => create('document', from);
  TokenizeContext flow([Point? from]) => create('flow', from);
  TokenizeContext content([Point? from]) => create('content', from);
  TokenizeContext string([Point? from]) => create('string', from);
  TokenizeContext text([Point? from]) => create('text', from);

  ConstructMap hook(String name) => constructs[name] ?? const {};
}

// ---------------------------------------------------------------- 유틸

/// micromark-util-chunked splice: start 음수·초과는 JS와 같게 맞춘다
void splice<T>(List<T> list, int start, int remove, List<T> items) {
  final end = list.length;
  if (start < 0) {
    start = -start > end ? 0 : end + start;
  } else {
    start = start > end ? end : start;
  }
  remove = remove > 0 ? remove : 0;
  final stop = start + remove > end ? end : start + remove;
  list.replaceRange(start, stop, items);
}

List<T> push<T>(List<T> list, List<T> items) {
  if (list.isNotEmpty) {
    splice(list, list.length, 0, items);
    return list;
  }
  return items;
}

/// JS `Array.prototype.slice(start, end)`(음수·초과 허용)
List<T> jsSlice<T>(List<T> list, int start, [int? end]) {
  final n = list.length;
  int clamp(int v) => v < 0 ? (n + v < 0 ? 0 : n + v) : (v > n ? n : v);
  final s = clamp(start);
  final e = end == null ? n : clamp(end);
  return s < e ? list.sublist(s, e) : <T>[];
}

class EditMap {
  final Map<int, List<Object>> _index = {};
  final List<List<Object>> _map = [];

  void add(int index, int remove, List<Event> add) => _addImpl(index, remove, add, false);
  void addBefore(int index, int remove, List<Event> add) => _addImpl(index, remove, add, true);

  void _addImpl(int at, int remove, List<Event> add, bool before) {
    if (remove == 0 && add.isEmpty) return;
    final existing = _index[at];
    if (existing != null) {
      existing[1] = (existing[1] as int) + remove;
      if (before) {
        add.addAll(existing[2] as List<Event>);
        existing[2] = add;
      } else {
        (existing[2] as List<Event>).addAll(add);
      }
      return;
    }
    final change = <Object>[at, remove, add];
    _map.add(change);
    _index[at] = change;
  }

  void consume(List<Event> events) {
    _map.sort((a, b) => (a[0] as int) - (b[0] as int)); // 키가 서로 달라 안정 정렬이 필요 없다
    if (_map.isEmpty) return;
    var index = _map.length;
    final vecs = <List<Event>>[];
    while (index > 0) {
      index -= 1;
      vecs.add(events.sublist((_map[index][0] as int) + (_map[index][1] as int) > events.length ? events.length : (_map[index][0] as int) + (_map[index][1] as int)));
      vecs.add(_map[index][2] as List<Event>);
      events.length = _map[index][0] as int;
    }
    vecs.add(events.toList());
    events.length = 0;
    while (vecs.isNotEmpty) {
      events.addAll(vecs.removeLast());
    }
    _map.clear();
    _index.clear();
  }
}

bool _rx(RegExp r, int? code) => code != null && code > -1 && r.hasMatch(String.fromCharCode(code));
final _asciiAlpha = RegExp(r'[A-Za-z]');
final _asciiAlphanumeric = RegExp(r'[\dA-Za-z]');
final _asciiAtext = RegExp(r"[#-'*+\--9=?A-Z^-~]");
final _asciiDigit = RegExp(r'\d');
final _asciiHexDigit = RegExp(r'[\dA-Fa-f]');
final _asciiPunctuation = RegExp(r'[!-/:-@[-`{-~]');

/// 범위 목록([시작, 끝, ...] 오름차순)에 c가 드는가(이진 탐색)
bool inRanges(List<int> r, int c) {
  var lo = 0, hi = r.length ~/ 2 - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (c < r[mid * 2]) {
      hi = mid - 1;
    } else if (c > r[mid * 2 + 1]) {
      lo = mid + 1;
    } else {
      return true;
    }
  }
  return false;
}

bool asciiAlpha(int? c) => _rx(_asciiAlpha, c);
bool asciiAlphanumeric(int? c) => _rx(_asciiAlphanumeric, c);
bool asciiAtext(int? c) => _rx(_asciiAtext, c);
bool asciiControl(int? c) => c != null && (c < Codes.space || c == Codes.del);
bool asciiDigit(int? c) => _rx(_asciiDigit, c);
bool asciiHexDigit(int? c) => _rx(_asciiHexDigit, c);
bool asciiPunctuation(int? c) => _rx(_asciiPunctuation, c);
bool markdownLineEnding(int? c) => c != null && c < Codes.horizontalTab;
bool markdownLineEndingOrSpace(int? c) => c != null && (c < Codes.nul || c == Codes.space);
bool markdownSpace(int? c) => c == Codes.horizontalTab || c == Codes.virtualSpace || c == Codes.space;
// 유니코드 판정은 V8 표(unicode_tables.dart): Dart RegExp의 유니코드 버전이 달라 결과가 갈린다(예: U+1B4E)
bool unicodePunctuation(int? c) => c != null && c > -1 && inRanges(jsPunctuationOrSymbol, c);
bool unicodeWhitespace(int? c) => c != null && c > -1 && inRanges(jsWhitespace, c);

/// JS String.prototype.toLowerCase: V8 글자 표 + Final_Sigma 문맥 규칙(Σ가 단어 끝이면 ς)
String jsToLowerCase(String s) {
  final runes = s.runes.toList();
  final out = StringBuffer();
  for (var i = 0; i < runes.length; i++) {
    final r = runes[i];
    if (r == 0x03A3 && _finalSigma(runes, i)) {
      out.write('\u03C2');
    } else {
      out.write(jsLower[r] ?? String.fromCharCode(r));
    }
  }
  return out.toString();
}

bool _finalSigma(List<int> runes, int i) {
  var j = i - 1;
  while (j >= 0 && inRanges(jsCaseIgnorable, runes[j])) {
    j--;
  }
  if (j < 0 || !inRanges(jsCased, runes[j])) return false;
  var k = i + 1;
  while (k < runes.length && inRanges(jsCaseIgnorable, runes[k])) {
    k++;
  }
  return k >= runes.length || !inRanges(jsCased, runes[k]);
}

/// micromark-util-classify-character: 1 = 공백, 2 = 문장부호, null = 그 밖
int? classifyCharacter(int? code) {
  if (code == Codes.eof || markdownLineEndingOrSpace(code) || unicodeWhitespace(code)) {
    return Constants.characterGroupWhitespace;
  }
  if (unicodePunctuation(code)) return Constants.characterGroupPunctuation;
  return null;
}

List<Event> resolveAll(List<Object> constructs, List<Event> events, TokenizeContext context) {
  final called = <Resolver>[];
  for (final c in constructs) {
    final resolve = c is Construct ? c.resolveAll : (c is Initializer ? c.resolveAll : null);
    if (resolve != null && !called.contains(resolve)) {
      events = resolve(events, context);
      called.add(resolve);
    }
  }
  return events;
}

final _wsRun = RegExp(r'[\t\n\r ]+');
final _edgeSpace = RegExp(r'^ | $');
String normalizeIdentifier(String value) {
  final v = value.replaceAll(_wsRun, Values.space).replaceAll(_edgeSpace, '');
  // JS toLowerCase().toUpperCase()를 글자마다 JS 결과표로(case_fold.dart)
  final out = StringBuffer();
  for (final r in v.runes) {
    out.write(jsLowerUpper[r] ?? String.fromCharCode(r));
  }
  return out.toString();
}

String decodeNumericCharacterReference(String value, int base) {
  final code = int.parse(value, radix: base);
  if (code < Codes.ht ||
      code == Codes.vt ||
      (code > Codes.cr && code < Codes.space) ||
      (code > Codes.tilde && code < 160) ||
      (code > 55295 && code < 57344) ||
      (code > 64975 && code < 65008) ||
      (code & 65535) == 65535 ||
      (code & 65535) == 65534 ||
      code > 1114111) {
    return Values.replacementCharacter;
  }
  return String.fromCharCode(code);
}

/// decode-named-character-reference: 없으면 null(JS false)
String? decodeNamedCharacterReference(String value) => characterEntities[value];

final _escapeOrReference = RegExp(r'\\([!-/:-@[-`{-~])|&(#(?:\d{1,7}|x[\da-f]{1,6})|[\da-z]{1,31});', caseSensitive: false);
String decodeString(String value) => value.replaceAllMapped(_escapeOrReference, (m) {
      final g1 = m.group(1);
      if (g1 != null) return g1;
      final g2 = m.group(2)!;
      if (g2.codeUnitAt(0) == Codes.numberSign) {
        final head = g2.codeUnitAt(1);
        final hex = head == Codes.lowercaseX || head == Codes.uppercaseX;
        return decodeNumericCharacterReference(g2.substring(hex ? 2 : 1), hex ? Constants.numericBaseHexadecimal : Constants.numericBaseDecimal);
      }
      return decodeNamedCharacterReference(g2) ?? m.group(0)!;
    });

/// micromark-util-combine-extensions(syntax). 확장: 훅 이름 → (코드 → 구문 하나 또는 목록)
Map<String, ConstructMap> combineExtensions(List<Map<String, Map<int?, Object>>> extensions) {
  final all = <String, ConstructMap>{};
  for (final extension in extensions) {
    for (final hook in extension.entries) {
      final left = all.putIfAbsent(hook.key, () => {});
      for (final e in hook.value.entries) {
        final existing = left.putIfAbsent(e.key, () => []);
        final value = e.value;
        final list = value is List ? value.cast<Object>() : [value];
        final before = <Object>[];
        for (final item in list) {
          (item is Construct && item.add == 'after' ? existing : before).add(item);
        }
        existing.insertAll(0, before);
      }
    }
  }
  return all;
}

// ---------------------------------------------------------------- 토크나이저

class Tokenizer implements TokenizeContext {
  @override
  final ParseContext parser;
  final Initializer initialize;
  Point point;
  final Map<int, int> columnStart = {};
  final List<Object> resolveAllConstructs = [];
  List<Object?> chunks = [];
  List<Token> stack = [];
  late final Effects effects;
  State? state;

  @override
  int? code;
  @override
  ContainerState? containerState = ContainerState();
  @override
  List<Event> events = [];
  @override
  int? previous;
  @override
  Construct? currentConstruct;
  @override
  bool? interrupt;
  @override
  bool? gfmTasklistFirstContentOfListItem;
  @override
  bool? contentTypeTextTrailing;
  @override
  bool? gfmTableDynamicInterruptHack;
  @override
  List<Token>? labelStarts;

  Tokenizer(this.parser, this.initialize, Point? from)
      : point = Point(line: from?.line ?? 1, column: from?.column ?? 1, offset: from?.offset ?? 0, index: 0, bufferIndex: -1) {
    effects = Effects(
      attempt: _constructFactory(_onSuccessfulConstruct, false),
      check: _constructFactory(_onSuccessfulCheck, false),
      consume: _consume,
      enter: _enter,
      exit: _exit,
      interrupt: _constructFactory(_onSuccessfulCheck, true),
    );
    state = initialize.tokenize(this, effects, _never, _never);
    if (initialize.resolveAll != null) resolveAllConstructs.add(initialize);
  }

  static dynamic _never(int? code) => throw StateError('initializer ok/nok');

  @override
  List<Event> write(List<Object?> slice) {
    chunks = push(chunks, slice);
    _main();
    if (chunks.isEmpty || chunks.last != null) return [];
    _addResult(initialize, 0);
    events = resolveAll(resolveAllConstructs, events, this);
    return events;
  }

  @override
  String sliceSerialize(Token token, [bool expandTabs = false]) => serializeChunks(sliceStream(token), expandTabs);

  @override
  List<Object?> sliceStream(Token token) => sliceChunks(chunks, token);

  @override
  Point now() => point.copy();

  @override
  void defineSkip(Point value) {
    columnStart[value.line] = value.column;
    _accountForPotentialSkip();
  }

  void _main() {
    while (point.index < chunks.length) {
      final chunk = chunks[point.index];
      if (chunk is String) {
        final chunkIndex = point.index;
        if (point.bufferIndex < 0) point.bufferIndex = 0;
        while (point.index == chunkIndex && point.bufferIndex < chunk.length) {
          _go(chunk.codeUnitAt(point.bufferIndex));
        }
      } else {
        _go(chunk as int?);
      }
    }
  }

  void _go(int? code) {
    state = state!(code) as State?;
  }

  void _consume(int? code) {
    if (markdownLineEnding(code)) {
      point.line++;
      point.column = 1;
      point.offset += code == Codes.carriageReturnLineFeed ? 2 : 1;
      _accountForPotentialSkip();
    } else if (code != Codes.virtualSpace) {
      point.column++;
      point.offset++;
    }
    if (point.bufferIndex < 0) {
      point.index++;
    } else {
      point.bufferIndex++;
      if (point.bufferIndex == (chunks[point.index] as String).length) {
        point.bufferIndex = -1;
        point.index++;
      }
    }
    previous = code;
  }

  Token _enter(String type, [Token? fields]) {
    final token = fields ?? Token();
    token.type = type;
    token.start = now();
    events.add(Event('enter', token, this));
    stack.add(token);
    return token;
  }

  Token _exit(String type) {
    final token = stack.removeLast();
    token.end = now();
    events.add(Event('exit', token, this));
    return token;
  }

  void _onSuccessfulConstruct(Object construct, _Info info) => _addResult(construct, info.from);
  void _onSuccessfulCheck(Object construct, _Info info) => info.restore();

  State Function(Object, State, [State?]) _constructFactory(void Function(Object, _Info) onreturn, bool interruptFlag) {
    return (Object constructs, State returnState, [State? bogusState]) {
      late List<Object> listOfConstructs;
      var constructIndex = 0;
      late Object currentConstruct;
      late _Info info;

      late State Function(Object construct) handleConstruct;

      dynamic nok(int? code) {
        info.restore();
        if (++constructIndex < listOfConstructs.length) return handleConstruct(listOfConstructs[constructIndex]);
        return bogusState;
      }

      dynamic ok(int? code) {
        onreturn(currentConstruct, info);
        return returnState;
      }

      handleConstruct = (Object construct) {
        return (int? code) {
          info = _store();
          currentConstruct = construct;
          final c = construct as Construct;
          if (!c.partial) this.currentConstruct = c;
          if (c.name != null && (parser.hook('disable')[null] ?? const []).contains(c.name)) return nok(code);
          final ctx = interruptFlag ? _Derived(this, true) : this;
          return c.tokenize!(ctx, effects, ok, nok)(code);
        };
      };

      State handleListOfConstructs(List<Object> list) {
        listOfConstructs = list;
        constructIndex = 0;
        if (list.isEmpty) return bogusState!;
        return handleConstruct(list[constructIndex]);
      }

      if (constructs is List) return handleListOfConstructs(constructs.cast<Object>());
      if (constructs is Construct) return handleListOfConstructs([constructs]);
      final map = constructs as ConstructMap;
      return (int? code) {
        final left = code != null ? map[code] : null;
        final all = code != null ? map[null] : null;
        return handleListOfConstructs([...?left, ...?all])(code);
      };
    };
  }

  void _addResult(Object construct, int from) {
    final c = construct;
    final resolveAllFn = c is Construct ? c.resolveAll : (c is Initializer ? c.resolveAll : null);
    if (resolveAllFn != null && !resolveAllConstructs.contains(c)) resolveAllConstructs.add(c);
    if (c is Construct && c.resolve != null) {
      splice(events, from, events.length - from, c.resolve!(events.sublist(from), this));
    }
    if (c is Construct && c.resolveTo != null) events = c.resolveTo!(events, this);
  }

  _Info _store() {
    final startPoint = now();
    final startPrevious = previous;
    final startCurrentConstruct = currentConstruct;
    final startEventsIndex = events.length;
    final startStack = List<Token>.of(stack);
    return _Info(startEventsIndex, () {
      point = startPoint;
      previous = startPrevious;
      currentConstruct = startCurrentConstruct;
      events.length = startEventsIndex;
      stack = startStack;
      _accountForPotentialSkip();
    });
  }

  void _accountForPotentialSkip() {
    final col = columnStart[point.line];
    if (col != null && point.column < 2) {
      point.column = col;
      point.offset += col - 1;
    }
  }
}

class _Info {
  final int from;
  final void Function() restore;
  _Info(this.from, this.restore);
}

TokenizeContext createTokenizer(ParseContext parser, Initializer initialize, Point? from) => Tokenizer(parser, initialize, from);

List<Object?> sliceChunks(List<Object?> chunks, Token token) {
  final startIndex = token.start.index;
  final startBufferIndex = token.start.bufferIndex;
  final endIndex = token.end!.index;
  final endBufferIndex = token.end!.bufferIndex;
  List<Object?> view;
  if (startIndex == endIndex) {
    view = [(chunks[startIndex] as String).substring(startBufferIndex, endBufferIndex)];
  } else {
    view = jsSlice(chunks, startIndex, endIndex);
    if (startBufferIndex > -1) {
      final head = view[0];
      if (head is String) {
        view[0] = head.substring(startBufferIndex);
      } else {
        view.removeAt(0);
      }
    }
    if (endBufferIndex > 0) view.add((chunks[endIndex] as String).substring(0, endBufferIndex));
  }
  return view;
}

String serializeChunks(List<Object?> chunks, bool expandTabs) {
  final result = StringBuffer();
  var atTab = false;
  for (final chunk in chunks) {
    String value;
    if (chunk is String) {
      value = chunk;
    } else {
      switch (chunk) {
        case Codes.carriageReturn:
          value = '\r';
        case Codes.lineFeed:
          value = '\n';
        case Codes.carriageReturnLineFeed:
          value = '\r\n';
        case Codes.horizontalTab:
          value = expandTabs ? ' ' : '\t';
        case Codes.virtualSpace:
          if (!expandTabs && atTab) continue; // JS continue: atTab 갱신을 건너뛴다
          value = ' ';
        default:
          value = String.fromCharCode(chunk as int);
      }
    }
    atTab = chunk == Codes.horizontalTab;
    result.write(value);
  }
  return result.toString();
}
