// micromark-extension-gfm-footnote 2.1.0 dev/lib/syntax.js 포팅
import '../commonmark/blank_line.dart';
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

/// JS `self.parser.gfmFootnotes`(정의된 각주 식별자). ParseContext에 필드가 없어 Expando로 붙인다
final Expando<List<String>> _gfmFootnotes = Expando('gfmFootnotes');
List<String> _defined(TokenizeContext self) => _gfmFootnotes[self.parser] ??= <String>[];

const Construct _indent = Construct(tokenize: _tokenizeIndent, partial: true);

// 2.1.0 원본은 `_hiddenFootnoteSupport` 훅을 넣지 않는다(factoryLabel의 `^` 거부는 꺼진 채)
Map<String, Map<int?, Object>> gfmFootnote() => {
      'document': {
        Codes.leftSquareBracket: const Construct(
          name: 'gfmFootnoteDefinition',
          tokenize: _tokenizeDefinitionStart,
          continuation: Construct(tokenize: _tokenizeDefinitionContinuation),
          exit: _gfmFootnoteDefinitionEnd,
        ),
      },
      'text': {
        Codes.leftSquareBracket: const Construct(name: 'gfmFootnoteCall', tokenize: _tokenizeGfmFootnoteCall),
        Codes.rightSquareBracket: const Construct(
          name: 'gfmPotentialFootnoteCall',
          add: 'after',
          tokenize: _tokenizePotentialGfmFootnoteCall,
          resolveTo: _resolveToPotentialGfmFootnoteCall,
        ),
      },
    };

State _tokenizePotentialGfmFootnoteCall(TokenizeContext self, Effects effects, State ok, State nok) {
  var index = self.events.length;
  final defined = _defined(self);
  Token? labelStart;

  // 여는 괄호 찾기
  while (index-- > 0) {
    final token = self.events[index].token;
    if (token.type == Types.labelImage) {
      labelStart = token;
      break;
    }
    // 충분히 걸어왔으면 멈춘다
    if (token.type == 'gfmFootnoteCall' ||
        token.type == Types.labelLink ||
        token.type == Types.label ||
        token.type == Types.image ||
        token.type == Types.link) {
      break;
    }
  }

  dynamic start(int? code) {
    assert(code == Codes.rightSquareBracket, 'expected `]`');
    if (labelStart == null || labelStart.balanced != true) return nok(code);
    final id = normalizeIdentifier(self.sliceSerialize(Token()
      ..start = labelStart.end!
      ..end = self.now()));
    if (id.isEmpty || id.codeUnitAt(0) != Codes.caret || !defined.contains(id.substring(1))) {
      return nok(code);
    }
    effects.enter('gfmFootnoteCallLabelMarker');
    effects.consume(code);
    effects.exit('gfmFootnoteCallLabelMarker');
    return ok(code);
  }

  return start;
}

List<Event> _resolveToPotentialGfmFootnoteCall(List<Event> events, TokenizeContext context) {
  var index = events.length;
  Token? labelStart;

  while (index-- > 0) {
    if (events[index].token.type == Types.labelImage && events[index].kind == 'enter') {
      labelStart = events[index].token;
      break;
    }
  }
  assert(labelStart != null, 'expected `labelStart` to resolve');

  // `labelImageMarker`를 `data`로 바꾼다
  events[index + 1].token.type = Types.data;
  events[index + 3].token.type = 'gfmFootnoteCallLabelMarker';

  // 전체(`!` 빼고)
  final call = Token(type: 'gfmFootnoteCall')
    ..start = events[index + 3].token.start.copy()
    ..end = events[events.length - 1].token.end!.copy();
  // `^` 표시
  final marker = Token(type: 'gfmFootnoteCallMarker')
    ..start = events[index + 3].token.end!.copy()
    ..end = events[index + 3].token.end!.copy();
  // 끝을 한 글자 늘린다
  marker.end!.column++;
  marker.end!.offset++;
  marker.end!.bufferIndex++;
  final string = Token(type: 'gfmFootnoteCallString')
    ..start = marker.end!.copy()
    ..end = events[events.length - 1].token.start.copy();
  final chunk = Token(type: Types.chunkString, contentType: 'string')
    ..start = string.start.copy()
    ..end = string.end!.copy();

  final replacement = <Event>[
    // `labelImageMarker`(이제 `data`, `!`)
    events[index + 1],
    events[index + 2],
    Event('enter', call, context),
    // `[`
    events[index + 3],
    events[index + 4],
    // `^`
    Event('enter', marker, context),
    Event('exit', marker, context),
    // 그 사이 전부
    Event('enter', string, context),
    Event('enter', chunk, context),
    Event('exit', chunk, context),
    Event('exit', string, context),
    // 끝(`]`)
    events[events.length - 2],
    events[events.length - 1],
    Event('exit', call, context),
  ];

  events.replaceRange(index, events.length, replacement);
  return events;
}

State _tokenizeGfmFootnoteCall(TokenizeContext self, Effects effects, State ok, State nok) {
  final defined = _defined(self);
  var size = 0;
  var data = false;
  late State callData;

  dynamic callEscape(int? code) {
    if (code == Codes.leftSquareBracket || code == Codes.backslash || code == Codes.rightSquareBracket) {
      effects.consume(code);
      size++;
      return callData;
    }
    return callData(code);
  }

  callData = (int? code) {
    if (size > Constants.linkReferenceSizeMax ||
        (code == Codes.rightSquareBracket && !data) ||
        code == Codes.eof ||
        code == Codes.leftSquareBracket ||
        markdownLineEndingOrSpace(code)) {
      return nok(code);
    }
    if (code == Codes.rightSquareBracket) {
      effects.exit('chunkString');
      final token = effects.exit('gfmFootnoteCallString');
      if (!defined.contains(normalizeIdentifier(self.sliceSerialize(token)))) return nok(code);
      effects.enter('gfmFootnoteCallLabelMarker');
      effects.consume(code);
      effects.exit('gfmFootnoteCallLabelMarker');
      effects.exit('gfmFootnoteCall');
      return ok;
    }
    if (!markdownLineEndingOrSpace(code)) data = true;
    size++;
    effects.consume(code);
    return code == Codes.backslash ? callEscape : callData;
  };

  dynamic callStart(int? code) {
    if (code != Codes.caret) return nok(code);
    effects.enter('gfmFootnoteCallMarker');
    effects.consume(code);
    effects.exit('gfmFootnoteCallMarker');
    effects.enter('gfmFootnoteCallString');
    effects.enter('chunkString').contentType = 'string';
    return callData;
  }

  dynamic start(int? code) {
    assert(code == Codes.leftSquareBracket, 'expected `[`');
    effects.enter('gfmFootnoteCall');
    effects.enter('gfmFootnoteCallLabelMarker');
    effects.consume(code);
    effects.exit('gfmFootnoteCallLabelMarker');
    return callStart;
  }

  return start;
}

State _tokenizeDefinitionStart(TokenizeContext self, Effects effects, State ok, State nok) {
  final defined = _defined(self);
  late String identifier;
  var size = 0;
  bool? data;
  late State labelInside;

  dynamic whitespaceAfter(int? code) => ok(code);

  dynamic labelAfter(int? code) {
    if (code == Codes.colon) {
      effects.enter('definitionMarker');
      effects.consume(code);
      effects.exit('definitionMarker');
      if (!defined.contains(identifier)) defined.add(identifier);
      // 표시 뒤 공백은 먹는다(들여쓴 코드가 될 수 없다)
      return factorySpace(effects, whitespaceAfter, 'gfmFootnoteDefinitionWhitespace');
    }
    return nok(code);
  }

  dynamic labelEscape(int? code) {
    if (code == Codes.leftSquareBracket || code == Codes.backslash || code == Codes.rightSquareBracket) {
      effects.consume(code);
      size++;
      return labelInside;
    }
    return labelInside(code);
  }

  labelInside = (int? code) {
    if (size > Constants.linkReferenceSizeMax ||
        (code == Codes.rightSquareBracket && data != true) ||
        code == Codes.eof ||
        code == Codes.leftSquareBracket ||
        markdownLineEndingOrSpace(code)) {
      return nok(code);
    }
    if (code == Codes.rightSquareBracket) {
      effects.exit('chunkString');
      final token = effects.exit('gfmFootnoteDefinitionLabelString');
      identifier = normalizeIdentifier(self.sliceSerialize(token));
      effects.enter('gfmFootnoteDefinitionLabelMarker');
      effects.consume(code);
      effects.exit('gfmFootnoteDefinitionLabelMarker');
      effects.exit('gfmFootnoteDefinitionLabel');
      return labelAfter;
    }
    if (!markdownLineEndingOrSpace(code)) data = true;
    size++;
    effects.consume(code);
    return code == Codes.backslash ? labelEscape : labelInside;
  };

  dynamic labelAtMarker(int? code) {
    if (code == Codes.caret) {
      effects.enter('gfmFootnoteDefinitionMarker');
      effects.consume(code);
      effects.exit('gfmFootnoteDefinitionMarker');
      effects.enter('gfmFootnoteDefinitionLabelString');
      effects.enter('chunkString').contentType = 'string';
      return labelInside;
    }
    return nok(code);
  }

  dynamic start(int? code) {
    assert(code == Codes.leftSquareBracket, 'expected `[`');
    effects.enter('gfmFootnoteDefinition').container = true;
    effects.enter('gfmFootnoteDefinitionLabel');
    effects.enter('gfmFootnoteDefinitionLabelMarker');
    effects.consume(code);
    effects.exit('gfmFootnoteDefinitionLabelMarker');
    return labelAtMarker;
  }

  return start;
}

// 빈 줄이거나 들여쓴 줄이면 이어진다
State _tokenizeDefinitionContinuation(TokenizeContext self, Effects effects, State ok, State nok) =>
    effects.check(blankLine, ok, effects.attempt(_indent, ok, nok));

void _gfmFootnoteDefinitionEnd(TokenizeContext self, Effects effects) {
  effects.exit('gfmFootnoteDefinition');
}

State _tokenizeIndent(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic afterPrefix(int? code) {
    final tail = self.events.isEmpty ? null : self.events.last;
    return tail != null &&
            tail.token.type == 'gfmFootnoteDefinitionIndent' &&
            tail.context.sliceSerialize(tail.token, true).length == Constants.tabSize
        ? ok(code)
        : nok(code);
  }

  return factorySpace(effects, afterPrefix, 'gfmFootnoteDefinitionIndent', Constants.tabSize + 1);
}
