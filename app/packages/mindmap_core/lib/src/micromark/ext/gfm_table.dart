// micromark-extension-gfm-table 2.1.2 dev/lib/syntax.js(+ infer.js, edit-map.js는 core의 EditMap과 같은 동작) 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct _table = Construct(name: 'table', tokenize: _tokenizeTable, resolveAll: _resolveTable);

Map<String, Map<int?, Object>> gfmTable() => {
      'flow': {null: _table},
    };

State _tokenizeTable(TokenizeContext self, Effects effects, State ok, State nok) {
  var size = 0;
  var sizeB = 0;
  bool? seen;

  late State headRowBreak;
  late State headRowData;
  late State headDelimiterBefore;
  late State headDelimiterValueBefore;
  late State headDelimiterFiller;
  late State headDelimiterCellAfter;
  late State bodyRowBreak;
  late State bodyRowData;

  dynamic headDelimiterNok(int? code) => nok(code);

  dynamic headRowStart(int? code) {
    if (code == Codes.verticalBar) return headRowBreak(code);
    seen = true;
    // 파이프가 아닌 첫 글자는 두 번 센다
    sizeB += 1;
    return headRowBreak(code);
  }

  dynamic headRowBefore(int? code) {
    effects.enter('tableHead');
    effects.enter('tableRow');
    return headRowStart(code);
  }

  dynamic headDelimiterStart(int? code) {
    self.interrupt = false;
    if (self.parser.lazy[self.now().line] == true) return nok(code);
    effects.enter('tableDelimiterRow');
    seen = false;
    if (markdownSpace(code)) {
      final disable = self.parser.constructs['disable']![null]!;
      return factorySpace(
        effects,
        headDelimiterBefore,
        Types.linePrefix,
        disable.contains('codeIndented') ? null : Constants.tabSize,
      )(code);
    }
    return headDelimiterBefore(code);
  }

  headRowBreak = (int? code) {
    if (code == Codes.eof) return nok(code);
    if (markdownLineEnding(code)) {
      // 파이프 하나(공백 무시) 말고 뭔가 있었으면 된다
      if (sizeB > 1) {
        sizeB = 0;
        self.interrupt = true;
        effects.exit('tableRow');
        effects.enter(Types.lineEnding);
        effects.consume(code);
        effects.exit(Types.lineEnding);
        return headDelimiterStart;
      }
      return nok(code);
    }
    if (markdownSpace(code)) {
      return factorySpace(effects, headRowBreak, Types.whitespace)(code);
    }
    sizeB += 1;
    if (seen == true) {
      seen = false;
      // 머리 칸 수
      size += 1;
    }
    if (code == Codes.verticalBar) {
      effects.enter('tableCellDivider');
      effects.consume(code);
      effects.exit('tableCellDivider');
      seen = true;
      return headRowBreak;
    }
    effects.enter(Types.data);
    return headRowData(code);
  };

  dynamic headRowEscape(int? code) {
    if (code == Codes.backslash || code == Codes.verticalBar) {
      effects.consume(code);
      return headRowData;
    }
    return headRowData(code);
  }

  headRowData = (int? code) {
    if (code == Codes.eof || code == Codes.verticalBar || markdownLineEndingOrSpace(code)) {
      effects.exit(Types.data);
      return headRowBreak(code);
    }
    effects.consume(code);
    return code == Codes.backslash ? headRowEscape : headRowData;
  };

  dynamic headDelimiterCellBefore(int? code) {
    if (markdownSpace(code)) {
      return factorySpace(effects, headDelimiterValueBefore, Types.whitespace)(code);
    }
    return headDelimiterValueBefore(code);
  }

  headDelimiterBefore = (int? code) {
    if (code == Codes.dash || code == Codes.colon) return headDelimiterValueBefore(code);
    if (code == Codes.verticalBar) {
      seen = true;
      effects.enter('tableCellDivider');
      effects.consume(code);
      effects.exit('tableCellDivider');
      return headDelimiterCellBefore;
    }
    return headDelimiterNok(code);
  };

  dynamic headDelimiterLeftAlignmentAfter(int? code) {
    if (code == Codes.dash) {
      effects.enter('tableDelimiterFiller');
      return headDelimiterFiller(code);
    }
    return headDelimiterNok(code);
  }

  headDelimiterValueBefore = (int? code) {
    // 왼쪽 정렬
    if (code == Codes.colon) {
      sizeB += 1;
      seen = true;
      effects.enter('tableDelimiterMarker');
      effects.consume(code);
      effects.exit('tableDelimiterMarker');
      return headDelimiterLeftAlignmentAfter;
    }
    // 정렬 없음
    if (code == Codes.dash) {
      sizeB += 1;
      return headDelimiterLeftAlignmentAfter(code);
    }
    if (code == Codes.eof || markdownLineEnding(code)) return headDelimiterCellAfter(code);
    return headDelimiterNok(code);
  };

  dynamic headDelimiterRightAlignmentAfter(int? code) {
    if (markdownSpace(code)) {
      return factorySpace(effects, headDelimiterCellAfter, Types.whitespace)(code);
    }
    return headDelimiterCellAfter(code);
  }

  headDelimiterFiller = (int? code) {
    if (code == Codes.dash) {
      effects.consume(code);
      return headDelimiterFiller;
    }
    if (code == Codes.colon) {
      seen = true;
      effects.exit('tableDelimiterFiller');
      effects.enter('tableDelimiterMarker');
      effects.consume(code);
      effects.exit('tableDelimiterMarker');
      return headDelimiterRightAlignmentAfter;
    }
    effects.exit('tableDelimiterFiller');
    return headDelimiterRightAlignmentAfter(code);
  };

  headDelimiterCellAfter = (int? code) {
    if (code == Codes.verticalBar) return headDelimiterBefore(code);
    if (code == Codes.eof || markdownLineEnding(code)) {
      // `:`·`|`가 없었거나(주제 구분선·setext 밑줄) 머리 칸 수와 구분 칸 수가 다르면 실패
      if (seen != true || size != sizeB) return headDelimiterNok(code);
      effects.exit('tableDelimiterRow');
      effects.exit('tableHead');
      return ok(code);
    }
    return headDelimiterNok(code);
  };

  dynamic bodyRowStart(int? code) {
    effects.enter('tableRow');
    return bodyRowBreak(code);
  }

  bodyRowBreak = (int? code) {
    if (code == Codes.verticalBar) {
      effects.enter('tableCellDivider');
      effects.consume(code);
      effects.exit('tableCellDivider');
      return bodyRowBreak;
    }
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit('tableRow');
      return ok(code);
    }
    if (markdownSpace(code)) {
      return factorySpace(effects, bodyRowBreak, Types.whitespace)(code);
    }
    effects.enter(Types.data);
    return bodyRowData(code);
  };

  dynamic bodyRowEscape(int? code) {
    if (code == Codes.backslash || code == Codes.verticalBar) {
      effects.consume(code);
      return bodyRowData;
    }
    return bodyRowData(code);
  }

  bodyRowData = (int? code) {
    if (code == Codes.eof || code == Codes.verticalBar || markdownLineEndingOrSpace(code)) {
      effects.exit(Types.data);
      return bodyRowBreak(code);
    }
    effects.consume(code);
    return code == Codes.backslash ? bodyRowEscape : bodyRowData;
  };

  dynamic start(int? code) {
    var index = self.events.length - 1;
    while (index > -1) {
      final type = self.events[index].token.type;
      if (type == Types.lineEnding || type == Types.linePrefix) {
        index--;
      } else {
        break;
      }
    }
    final tail = index > -1 ? self.events[index].token.type : null;
    final body = tail == 'tableHead' || tail == 'tableRow';
    // 지연 본문 줄은 허용하지 않는다
    if (body && self.parser.lazy[self.now().line] == true) return nok(code);
    return body ? bodyRowStart(code) : headRowBefore(code);
  }

  return start;
}

List<Event> _resolveTable(List<Event> events, TokenizeContext context) {
  var index = -1;
  var inFirstCellAwaitingPipe = true;
  var rowKind = 0;
  var lastCell = <int>[0, 0, 0, 0];
  var cell = <int>[0, 0, 0, 0];
  var afterHeadAwaitingFirstBodyRow = false;
  var lastTableEnd = 0;
  Token? currentTable;
  Token? currentBody;
  Token? currentCell;

  final map = EditMap();

  while (++index < events.length) {
    final event = events[index];
    final token = event.token;

    if (event.kind == 'enter') {
      if (token.type == 'tableHead') {
        afterHeadAwaitingFirstBodyRow = false;
        // 앞 표(와 본문)의 끝을 넣는다
        if (lastTableEnd != 0) {
          _flushTableEnd(map, context, lastTableEnd, currentTable!, currentBody);
          currentBody = null;
          lastTableEnd = 0;
        }
        currentTable = Token(type: 'table')
          ..start = token.start.copy()
          ..end = token.end!.copy();
        map.add(index, 0, [Event('enter', currentTable, context)]);
      } else if (token.type == 'tableRow' || token.type == 'tableDelimiterRow') {
        inFirstCellAwaitingPipe = true;
        currentCell = null;
        lastCell = [0, 0, 0, 0];
        cell = [0, index + 1, 0, 0];

        if (afterHeadAwaitingFirstBodyRow) {
          afterHeadAwaitingFirstBodyRow = false;
          currentBody = Token(type: 'tableBody')
            ..start = token.start.copy()
            ..end = token.end!.copy();
          map.add(index, 0, [Event('enter', currentBody, context)]);
        }

        rowKind = token.type == 'tableDelimiterRow' ? 2 : (currentBody != null ? 3 : 1);
      } else if (rowKind != 0 &&
          (token.type == Types.data || token.type == 'tableDelimiterMarker' || token.type == 'tableDelimiterFiller')) {
        inFirstCellAwaitingPipe = false;
        // 칸의 첫 값
        if (cell[2] == 0) {
          if (lastCell[1] != 0) {
            cell[0] = cell[1];
            currentCell = _flushCell(map, context, lastCell, rowKind, null, currentCell);
            lastCell = [0, 0, 0, 0];
          }
          cell[2] = index;
        }
      } else if (token.type == 'tableCellDivider') {
        if (inFirstCellAwaitingPipe) {
          inFirstCellAwaitingPipe = false;
        } else {
          if (lastCell[1] != 0) {
            cell[0] = cell[1];
            currentCell = _flushCell(map, context, lastCell, rowKind, null, currentCell);
          }
          lastCell = cell;
          cell = [lastCell[1], index, 0, 0];
        }
      }
    } else if (token.type == 'tableHead') {
      afterHeadAwaitingFirstBodyRow = true;
      lastTableEnd = index;
    } else if (token.type == 'tableRow' || token.type == 'tableDelimiterRow') {
      lastTableEnd = index;
      if (lastCell[1] != 0) {
        cell[0] = cell[1];
        currentCell = _flushCell(map, context, lastCell, rowKind, index, currentCell);
      } else if (cell[1] != 0) {
        currentCell = _flushCell(map, context, cell, rowKind, index, currentCell);
      }
      rowKind = 0;
    } else if (rowKind != 0 &&
        (token.type == Types.data || token.type == 'tableDelimiterMarker' || token.type == 'tableDelimiterFiller')) {
      cell[3] = index;
    }
  }

  if (lastTableEnd != 0) {
    _flushTableEnd(map, context, lastTableEnd, currentTable!, currentBody);
  }

  map.consume(context.events);

  // 표 정렬(html이 이벤트를 받게 되면 그리로 옮길 것 — 원본 주석)
  index = -1;
  while (++index < context.events.length) {
    final event = context.events[index];
    if (event.kind == 'enter' && event.token.type == 'table') {
      event.token.align = _gfmTableAlign(context.events, index);
    }
  }

  return events;
}

Token? _flushCell(EditMap map, TokenizeContext context, List<int> range, int rowKind, int? rowEnd, Token? previousCell) {
  final groupName = rowKind == 1
      ? 'tableHeader'
      : rowKind == 2
          ? 'tableDelimiter'
          : 'tableData';
  const valueName = 'tableContent';

  // 앞 칸의 exit
  if (range[0] != 0) {
    previousCell!.end = _getPoint(context.events, range[0]).copy();
    map.add(range[0], 0, [Event('exit', previousCell, context)]);
  }

  // 이 칸의 enter
  final now = _getPoint(context.events, range[1]);
  previousCell = Token(type: groupName)
    ..start = now.copy()
    ..end = now.copy();
  map.add(range[1], 0, [Event('enter', previousCell, context)]);

  // 첫 data 시작~마지막 data 끝에 내용 토큰, 사이 이벤트는 지운다
  if (range[2] != 0) {
    final relatedStart = _getPoint(context.events, range[2]);
    final relatedEnd = _getPoint(context.events, range[3]);
    final valueToken = Token(type: valueName)
      ..start = relatedStart.copy()
      ..end = relatedEnd.copy();
    map.add(range[2], 0, [Event('enter', valueToken, context)]);
    assert(range[3] != 0);

    if (rowKind != 2) {
      final start = context.events[range[2]];
      final end = context.events[range[3]];
      start.token.end = end.token.end!.copy();
      start.token.type = Types.chunkText;
      start.token.contentType = Constants.contentTypeText;

      if (range[3] > range[2] + 1) {
        final a = range[2] + 1;
        final b = range[3] - range[2] - 1;
        map.add(a, b, []);
      }
    }

    map.add(range[3] + 1, 0, [Event('exit', valueToken, context)]);
  }

  // 줄 끝이면 마지막 칸의 exit
  if (rowEnd != null) {
    previousCell.end = _getPoint(context.events, rowEnd).copy();
    map.add(rowEnd, 0, [Event('exit', previousCell, context)]);
    return null;
  }

  return previousCell;
}

void _flushTableEnd(EditMap map, TokenizeContext context, int index, Token table, Token? tableBody) {
  final exits = <Event>[];
  final related = _getPoint(context.events, index);

  if (tableBody != null) {
    tableBody.end = related.copy();
    exits.add(Event('exit', tableBody, context));
  }

  table.end = related.copy();
  exits.add(Event('exit', table, context));

  map.add(index + 1, 0, exits);
}

/// enter면 시작점, exit면 끝점
Point _getPoint(List<Event> events, int index) {
  final event = events[index];
  return event.kind == 'enter' ? event.token.start : event.token.end!;
}

/// infer.js gfmTableAlign
List<String> _gfmTableAlign(List<Event> events, int index) {
  assert(events[index].token.type == 'table', 'expected table');
  var inDelimiterRow = false;
  final align = <String>[];

  while (index < events.length) {
    final event = events[index];
    if (inDelimiterRow) {
      if (event.kind == 'enter') {
        // 정렬 값 시작: 새 열
        if (event.token.type == 'tableContent') {
          align.add(events[index + 1].token.type == 'tableDelimiterMarker' ? 'left' : 'none');
        }
      } else if (event.token.type == 'tableContent') {
        // 정렬 값 끝: 열 정렬 바꾸기
        if (events[index - 1].token.type == 'tableDelimiterMarker') {
          final alignIndex = align.length - 1;
          align[alignIndex] = align[alignIndex] == 'left' ? 'center' : 'right';
        }
      } else if (event.token.type == 'tableDelimiterRow') {
        break;
      }
    } else if (event.kind == 'enter' && event.token.type == 'tableDelimiterRow') {
      inDelimiterRow = true;
    }
    index += 1;
  }

  return align;
}
