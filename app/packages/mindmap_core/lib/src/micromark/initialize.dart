// micromark 4.0.3 initialize/(document·flow·content·text) + preprocess + postprocess(subtokenize) + parse 포팅.
import 'commonmark/blank_line.dart';
import 'commonmark/content.dart';
import 'core.dart';
import 'factories.dart';
import 'symbols.dart';

// ---------------------------------------------------------------- document

const Construct _containerConstruct = Construct(tokenize: _tokenizeContainer);

State _tokenizeContainer(TokenizeContext self, Effects effects, State ok, State nok) {
  return factorySpace(
    effects,
    effects.attempt(self.parser.hook('document'), ok, nok),
    Types.linePrefix,
    (self.parser.hook('disable')[null] ?? const []).contains('codeIndented') ? null : Constants.tabSize,
  );
}

State _initializeDocument(TokenizeContext self, Effects effects, State ok_, State nok_) {
  final stack = <(Construct, ContainerState)>[];
  var continued = 0;
  TokenizeContext? childFlow;
  Token? childToken;
  var lineStartOffset = 0;

  late State start;
  late State checkNewContainers;
  late State documentContinued;
  late State flowStart;
  late State flowContinue;

  void exitContainers(int size) {
    var index = stack.length;
    while (index-- > size) {
      final entry = stack[index];
      self.containerState = entry.$2;
      entry.$1.exit!(self, effects);
    }
    stack.length = size;
  }

  void closeFlow() {
    childFlow!.write([Codes.eof]);
    childToken = null;
    childFlow = null;
    self.containerState!.closeFlow = null;
  }

  // 지연 이음줄·흐름 닫기에서 컨테이너 exit 이벤트를 앞 흐름 청크 뒤로 옮긴다
  void moveExits(int indexBeforeExits, int indexBeforeFlow, Point point) {
    exitContainers(continued);
    var index = indexBeforeExits;
    while (index < self.events.length) {
      self.events[index].token.end = point.copy();
      index++;
    }
    final editMap = EditMap();
    editMap.add(indexBeforeFlow + 1, 0, self.events.sublist(indexBeforeExits));
    editMap.add(indexBeforeExits, index - indexBeforeExits, []);
    editMap.consume(self.events);
  }

  void writeToChild(Token token, [bool endOfFile = false]) {
    final stream = self.sliceStream(token);
    if (endOfFile) stream.add(null);
    token.previous = childToken;
    if (childToken != null) childToken!.next = token;
    childToken = token;
    childFlow!.defineSkip(token.start);
    childFlow!.write(stream);

    if (self.parser.lazy[token.start.line] == true) {
      var index = childFlow!.events.length;
      while (index-- > 0) {
        final t = childFlow!.events[index].token;
        if (t.start.offset < lineStartOffset && (t.end == null || t.end!.offset > lineStartOffset)) return;
      }
      final indexBeforeExits = self.events.length;
      var indexBeforeFlow = indexBeforeExits;
      var seen = false;
      Point? point;
      while (indexBeforeFlow-- > 0) {
        final e = self.events[indexBeforeFlow];
        if (e.kind == 'exit' && e.token.type == Types.chunkFlow) {
          if (seen) {
            point = e.token.end;
            break;
          }
          seen = true;
        }
      }
      moveExits(indexBeforeExits, indexBeforeFlow, point!);
    }
  }

  dynamic documentContinue(int? code) {
    continued++;
    if (self.containerState!.closeFlow == true) {
      self.containerState!.closeFlow = null;
      if (childFlow != null) closeFlow();
      final indexBeforeExits = self.events.length;
      var indexBeforeFlow = indexBeforeExits;
      Point? point;
      while (indexBeforeFlow-- > 0) {
        final e = self.events[indexBeforeFlow];
        if (e.kind == 'exit' && e.token.type == Types.chunkFlow) {
          point = e.token.end;
          break;
        }
      }
      moveExits(indexBeforeExits, indexBeforeFlow, point!);
      return checkNewContainers(code);
    }
    return start(code);
  }

  start = (int? code) {
    if (continued < stack.length) {
      final item = stack[continued];
      self.containerState = item.$2;
      return effects.attempt(item.$1.continuation!, documentContinue, checkNewContainers)(code);
    }
    return checkNewContainers(code);
  };

  dynamic thereIsANewContainer(int? code) {
    if (childFlow != null) closeFlow();
    exitContainers(continued);
    return documentContinued(code);
  }

  dynamic thereIsNoNewContainer(int? code) {
    self.parser.lazy[self.now().line] = continued != stack.length;
    lineStartOffset = self.now().offset;
    return flowStart(code);
  }

  checkNewContainers = (int? code) {
    if (continued == stack.length) {
      if (childFlow == null) return documentContinued(code);
      if (childFlow!.currentConstruct != null && childFlow!.currentConstruct!.concrete) return flowStart(code);
      self.interrupt = childFlow!.currentConstruct != null && childFlow!.gfmTableDynamicInterruptHack != true;
    }
    self.containerState = ContainerState();
    return effects.check(_containerConstruct, thereIsANewContainer, thereIsNoNewContainer)(code);
  };

  dynamic containerContinue(int? code) {
    continued++;
    stack.add((self.currentConstruct!, self.containerState!));
    return documentContinued(code);
  }

  documentContinued = (int? code) {
    self.containerState = ContainerState();
    return effects.attempt(_containerConstruct, containerContinue, flowStart)(code);
  };

  flowStart = (int? code) {
    if (code == Codes.eof) {
      if (childFlow != null) closeFlow();
      exitContainers(0);
      effects.consume(code);
      return null;
    }
    childFlow ??= self.parser.flow(self.now());
    effects.enter(Types.chunkFlow, Token(tokenizer: childFlow, contentType: Constants.contentTypeFlow, previous: childToken));
    return flowContinue(code);
  };

  flowContinue = (int? code) {
    if (code == Codes.eof) {
      writeToChild(effects.exit(Types.chunkFlow), true);
      exitContainers(0);
      effects.consume(code);
      return null;
    }
    if (markdownLineEnding(code)) {
      effects.consume(code);
      writeToChild(effects.exit(Types.chunkFlow));
      continued = 0;
      self.interrupt = null;
      return start;
    }
    effects.consume(code);
    return flowContinue;
  };

  return start;
}

// ---------------------------------------------------------------- flow

State _initializeFlow(TokenizeContext self, Effects effects, State ok_, State nok_) {
  late State initial;
  dynamic atBlankEnding(int? code) {
    if (code == Codes.eof) {
      effects.consume(code);
      return null;
    }
    effects.enter(Types.lineEndingBlank);
    effects.consume(code);
    effects.exit(Types.lineEndingBlank);
    self.currentConstruct = null;
    return initial;
  }

  dynamic afterConstruct(int? code) {
    if (code == Codes.eof) {
      effects.consume(code);
      return null;
    }
    effects.enter(Types.lineEnding);
    effects.consume(code);
    effects.exit(Types.lineEnding);
    self.currentConstruct = null;
    return initial;
  }

  initial = effects.attempt(
    blankLine,
    atBlankEnding,
    effects.attempt(
      self.parser.hook('flowInitial'),
      afterConstruct,
      factorySpace(
        effects,
        effects.attempt(self.parser.hook('flow'), afterConstruct, effects.attempt(content, afterConstruct)),
        Types.linePrefix,
      ),
    ),
  );
  return initial;
}

// ---------------------------------------------------------------- content

State _initializeContent(TokenizeContext self, Effects effects, State ok_, State nok_) {
  late State contentStart;
  late State lineStart;
  late State data;
  Token? previous;

  dynamic afterContentStartConstruct(int? code) {
    if (code == Codes.eof) {
      effects.consume(code);
      return null;
    }
    effects.enter(Types.lineEnding);
    effects.consume(code);
    effects.exit(Types.lineEnding);
    return factorySpace(effects, contentStart, Types.linePrefix);
  }

  dynamic paragraphInitial(int? code) {
    effects.enter(Types.paragraph);
    return lineStart(code);
  }

  lineStart = (int? code) {
    final token = effects.enter(Types.chunkText, Token(contentType: Constants.contentTypeText, previous: previous));
    if (previous != null) previous!.next = token;
    previous = token;
    return data(code);
  };

  data = (int? code) {
    if (code == Codes.eof) {
      effects.exit(Types.chunkText);
      effects.exit(Types.paragraph);
      effects.consume(code);
      return null;
    }
    if (markdownLineEnding(code)) {
      effects.consume(code);
      effects.exit(Types.chunkText);
      return lineStart;
    }
    effects.consume(code);
    return data;
  };

  contentStart = effects.attempt(self.parser.hook('contentInitial'), afterContentStartConstruct, paragraphInitial);
  return contentStart;
}

// ---------------------------------------------------------------- text·string

Resolver _createResolver([Resolver? extraResolver]) {
  return (List<Event> events, TokenizeContext context) {
    var index = -1;
    int? enter;
    while (++index <= events.length) {
      if (enter == null) {
        if (index < events.length && events[index].token.type == Types.data) {
          enter = index;
          index++;
        }
      } else if (index >= events.length || events[index].token.type != Types.data) {
        if (index != enter + 2) {
          events[enter].token.end = events[index - 1].token.end;
          events.removeRange(enter + 2, index);
          index = enter + 2;
        }
        enter = null;
      }
    }
    return extraResolver != null ? extraResolver(events, context) : events;
  };
}

List<Event> _resolveAllLineSuffixes(List<Event> events, TokenizeContext context) {
  final editMap = EditMap();
  var eventIndex = 0;
  while (++eventIndex <= events.length) {
    if ((eventIndex == events.length || events[eventIndex].token.type == Types.lineEnding) && events[eventIndex - 1].token.type == Types.data) {
      final data = events[eventIndex - 1].token;
      final chunks = context.sliceStream(data);
      var index = chunks.length;
      var bufferIndex = -1;
      var size = 0;
      var tabs = false;
      while (index-- > 0) {
        final chunk = chunks[index];
        if (chunk is String) {
          bufferIndex = chunk.length;
          while (bufferIndex > 0 && chunk.codeUnitAt(bufferIndex - 1) == Codes.space) {
            size++;
            bufferIndex--;
          }
          if (bufferIndex != 0) break;
          bufferIndex = -1;
        } else if (chunk == Codes.horizontalTab) {
          tabs = true;
          size++;
        } else if (chunk == Codes.virtualSpace) {
          // 비어 있음
        } else {
          index++;
          break;
        }
      }
      // JS: 위 루프가 끝까지 돌면 index는 -1(break 없이 끝남)
      if (context.contentTypeTextTrailing == true && eventIndex == events.length) size = 0;
      if (size != 0) {
        final token = Token(
          type: eventIndex == events.length || tabs || size < Constants.hardBreakPrefixSizeMin ? Types.lineSuffix : Types.hardBreakTrailing,
        );
        token.start = Point(
          bufferIndex: index != 0 ? bufferIndex : data.start.bufferIndex + bufferIndex,
          index: data.start.index + index,
          line: data.end!.line,
          column: data.end!.column - size,
          offset: data.end!.offset - size,
        );
        token.end = data.end!.copy();
        data.end = token.start.copy();
        if (data.start.offset == data.end!.offset) {
          data.assignFrom(token);
        } else {
          editMap.add(eventIndex, 0, [Event('enter', token, context), Event('exit', token, context)]);
        }
      }
      eventIndex++;
    }
  }
  editMap.consume(events);
  return events;
}

Tokenize _initializeText(String field) {
  return (TokenizeContext self, Effects effects, State ok_, State nok_) {
    final constructs = self.parser.hook(field);
    late State text;
    late State data;
    bool atBreak(int? code) {
      if (code == Codes.eof) return true;
      final list = constructs[code];
      if (list != null) {
        for (final item in list) {
          final c = item as Construct;
          if (c.previous == null || c.previous!(self, self.previous)) return true;
        }
      }
      return false;
    }

    dynamic notText(int? code) {
      if (code == Codes.eof) {
        effects.consume(code);
        return null;
      }
      effects.enter(Types.data);
      effects.consume(code);
      return data;
    }

    dynamic start(int? code) => atBreak(code) ? text(code) : notText(code);

    data = (int? code) {
      if (atBreak(code)) {
        effects.exit(Types.data);
        return text(code);
      }
      effects.consume(code);
      return data;
    };
    text = effects.attempt(constructs, start, notText);
    return start;
  };
}

/// insideSpan 등에서 쓰는 텍스트 합치기 resolver(JS `resolver`)
final Construct textResolver = Construct(resolveAll: _createResolver());
final Initializer initString = Initializer(_initializeText('string'), resolveAll: _createResolver());
final Initializer initText = Initializer(_initializeText('text'), resolveAll: _createResolver(_resolveAllLineSuffixes));
const Initializer initDocument = Initializer(_initializeDocument);
const Initializer initFlow = Initializer(_initializeFlow);
const Initializer initContent = Initializer(_initializeContent);

// ---------------------------------------------------------------- preprocess

final _search = RegExp(r'[\0\t\n\r]');

/// 문자열 전체를 한 번에 청크로(JS preprocess()(value, undefined, true))
List<Object?> preprocess(String value) {
  var column = 1;
  var buffer = '';
  var atCarriageReturn = false;
  final chunks = <Object?>[];
  var startPosition = 0;
  if (value.isNotEmpty && value.codeUnitAt(0) == Codes.byteOrderMarker) startPosition++;
  while (startPosition < value.length) {
    final endPosition = value.indexOf(_search, startPosition);
    if (endPosition < 0) {
      buffer = value.substring(startPosition);
      break;
    }
    final code = value.codeUnitAt(endPosition);
    if (code == Codes.lf && startPosition == endPosition && atCarriageReturn) {
      chunks.add(Codes.carriageReturnLineFeed);
      atCarriageReturn = false;
    } else {
      if (atCarriageReturn) {
        chunks.add(Codes.carriageReturn);
        atCarriageReturn = false;
      }
      if (startPosition < endPosition) {
        chunks.add(value.substring(startPosition, endPosition));
        column += endPosition - startPosition;
      }
      switch (code) {
        case Codes.nul:
          chunks.add(Codes.replacementCharacter);
          column++;
        case Codes.ht:
          final next = (column / Constants.tabSize).ceil() * Constants.tabSize;
          chunks.add(Codes.horizontalTab);
          while (column++ < next) {
            chunks.add(Codes.virtualSpace);
          }
        case Codes.lf:
          chunks.add(Codes.lineFeed);
          column = 1;
        default:
          atCarriageReturn = true;
          column = 1;
      }
    }
    startPosition = endPosition + 1;
  }
  if (atCarriageReturn) chunks.add(Codes.carriageReturn);
  if (buffer.isNotEmpty) chunks.add(buffer);
  chunks.add(Codes.eof);
  return chunks;
}

// ---------------------------------------------------------------- subtokenize

class SpliceBuffer<T> {
  List<T> left;
  List<T> right = [];
  SpliceBuffer(List<T> initial) : left = [...initial];

  T get(int index) {
    if (index < 0 || index >= left.length + right.length) throw RangeError('Cannot access index `$index`');
    if (index < left.length) return left[index];
    return right[right.length - index + left.length - 1];
  }

  int get length => left.length + right.length;

  List<T> slice(int start, [int? end]) {
    // 끝 없음(JS Infinity)은 null로 따로 다룬다: 큰 정수 표식(1 << 62)은 웹(dart2js)의 32비트 비트 연산에서 깨진다
    if (end != null && end < left.length) return jsSlice(left, start, end);
    if (start > left.length) {
      return jsSlice(right, end == null ? 0 : right.length - end + left.length, right.length - start + left.length).reversed.toList();
    }
    final tailStart = end == null ? 0 : right.length - end + left.length;
    return [...jsSlice(left, start), ...jsSlice(right, tailStart).reversed];
  }

  List<T> splice(int start, int deleteCount, [List<T>? items]) {
    final count = deleteCount;
    setCursor(start);
    final cut = right.length - count < 0 ? 0 : right.length - count;
    final removed = right.sublist(cut);
    right.length = cut;
    if (items != null) left.addAll(items);
    return removed.reversed.toList();
  }

  void setCursor(int n) {
    if (n == left.length || (n > left.length && right.isEmpty) || (n < 0 && left.isEmpty)) return;
    if (n < left.length) {
      final removed = left.sublist(n);
      left.length = n;
      right.addAll(removed.reversed);
    } else {
      final cut = left.length + right.length - n;
      final at = cut < 0 ? 0 : cut;
      final removed = right.sublist(at);
      right.length = at;
      left.addAll(removed.reversed);
    }
  }
}

bool subtokenize(List<Event> eventsArray) {
  final jumps = <int, int>{};
  var index = -1;
  var more = false;
  final events = SpliceBuffer<Event>(eventsArray);

  while (++index < events.length) {
    while (jumps.containsKey(index)) {
      index = jumps[index]!;
    }
    final event = events.get(index);

    if (index > 0 && event.token.type == Types.chunkFlow && events.get(index - 1).token.type == Types.listItemPrefix) {
      final subevents = event.token.tokenizer!.events;
      var otherIndex = 0;
      if (otherIndex < subevents.length && subevents[otherIndex].token.type == Types.lineEndingBlank) otherIndex += 2;
      if (otherIndex < subevents.length && subevents[otherIndex].token.type == Types.content) {
        while (++otherIndex < subevents.length) {
          if (subevents[otherIndex].token.type == Types.content) break;
          if (subevents[otherIndex].token.type == Types.chunkText) {
            subevents[otherIndex].token.isInFirstContentOfListItem = true;
            otherIndex++;
          }
        }
      }
    }

    if (event.kind == 'enter') {
      if (event.token.contentType != null) {
        jumps.addAll(_subcontent(events, index));
        index = jumps[index]!;
        more = true;
      }
    } else if (event.token.container == true) {
      var otherIndex = index;
      int? lineIndex;
      while (otherIndex-- > 0) {
        final otherEvent = events.get(otherIndex);
        if (otherEvent.token.type == Types.lineEnding || otherEvent.token.type == Types.lineEndingBlank) {
          if (otherEvent.kind == 'enter') {
            if (lineIndex != null) events.get(lineIndex).token.type = Types.lineEndingBlank;
            otherEvent.token.type = Types.lineEnding;
            lineIndex = otherIndex;
          }
        } else if (otherEvent.token.type == Types.linePrefix || otherEvent.token.type == Types.listItemIndent) {
          // 그대로
        } else {
          break;
        }
      }
      if (lineIndex != null) {
        event.token.end = events.get(lineIndex).token.start.copy();
        final parameters = events.slice(lineIndex, index);
        parameters.insert(0, event);
        events.splice(lineIndex, index - lineIndex + 1, parameters);
      }
    }
  }
  final all = events.slice(0);
  eventsArray
    ..clear()
    ..addAll(all);
  return !more;
}

Map<int, int> _subcontent(SpliceBuffer<Event> events, int eventIndex) {
  final token = events.get(eventIndex).token;
  final context = events.get(eventIndex).context;
  var startPosition = eventIndex - 1;
  final startPositions = <int>[];
  var tokenizer = token.tokenizer;
  if (tokenizer == null) {
    tokenizer = context.parser.create(token.contentType!, token.start);
    if (token.contentTypeTextTrailing == true) tokenizer.contentTypeTextTrailing = true;
  }
  final childEvents = tokenizer.events;
  final jumps = <(int, int)>[];
  final gaps = <int, int>{};
  Token? previous;
  var index = -1;
  Token? current = token;
  var adjust = 0;
  var start = 0;
  final breaks = <int>[start];

  while (current != null) {
    while (!identical(events.get(++startPosition).token, current)) {}
    startPositions.add(startPosition);
    if (current.tokenizer == null) {
      final stream = context.sliceStream(current);
      if (current.next == null) stream.add(Codes.eof);
      if (previous != null) tokenizer.defineSkip(current.start);
      if (current.isInFirstContentOfListItem == true) tokenizer.gfmTasklistFirstContentOfListItem = true;
      tokenizer.write(stream);
      if (current.isInFirstContentOfListItem == true) tokenizer.gfmTasklistFirstContentOfListItem = null;
    }
    previous = current;
    current = current.next;
  }

  current = token;
  while (++index < childEvents.length) {
    if (childEvents[index].kind == 'exit' &&
        childEvents[index - 1].kind == 'enter' &&
        childEvents[index].token.type == childEvents[index - 1].token.type &&
        childEvents[index].token.start.line != childEvents[index].token.end!.line) {
      start = index + 1;
      breaks.add(start);
      current!.tokenizer = null;
      current.previous = null;
      current = current.next;
    }
  }

  tokenizer.events = [];
  if (current != null) {
    current.tokenizer = null;
    current.previous = null;
  } else {
    breaks.removeLast();
  }

  index = breaks.length;
  while (index-- > 0) {
    final slice = jsSlice(childEvents, breaks[index], index + 1 < breaks.length ? breaks[index + 1] : null);
    final s = startPositions.removeLast();
    jumps.add((s, s + slice.length - 1));
    events.splice(s, 2, slice);
  }
  final rev = jumps.reversed.toList();
  for (final j in rev) {
    gaps[adjust + j.$1] = adjust + j.$2;
    adjust += j.$2 - j.$1 - 1;
  }
  return gaps;
}

List<Event> postprocess(List<Event> events) {
  while (!subtokenize(events)) {}
  return events;
}

/// micromark parse(options): 기본 구문 + 확장으로 파서 문맥
ParseContext createParser(List<Map<String, Map<int?, Object>>> extensions) => ParseContext(
      combineExtensions(extensions),
      {'document': initDocument, 'flow': initFlow, 'content': initContent, 'string': initString, 'text': initText},
    );
