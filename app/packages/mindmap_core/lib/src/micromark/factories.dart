// micromark-factory-space·whitespace·label·title·destination 포팅(dev 원본과 1:1).
import 'core.dart';
import 'symbols.dart';

State factorySpace(Effects effects, State ok, String type, [int? max]) {
  final limit = max != null && max != 0 ? max - 1 : double.infinity;
  var size = 0;
  late State prefix;
  dynamic start(int? code) {
    if (markdownSpace(code)) {
      effects.enter(type);
      return prefix(code);
    }
    return ok(code);
  }

  prefix = (int? code) {
    if (markdownSpace(code) && size++ < limit) {
      effects.consume(code);
      return prefix;
    }
    effects.exit(type);
    return ok(code);
  };
  return start;
}

State factorySpaceMinMax(Effects effects, State ok, State nok, String type, int min, int max) {
  var size = 0;
  dynamic after(int? code) => size >= min ? ok(code) : nok(code);
  late State prefix;
  prefix = (int? code) {
    if (markdownSpace(code) && size < max) {
      effects.consume(code);
      size++;
      return prefix;
    }
    effects.exit(type);
    return after(code);
  };
  dynamic start(int? code) {
    if (max > 0 && markdownSpace(code)) {
      effects.enter(type);
      return prefix(code);
    }
    return after(code);
  }

  return start;
}

State factoryWhitespace(Effects effects, State ok) {
  var seen = false;
  late State start;
  start = (int? code) {
    if (markdownLineEnding(code)) {
      effects.enter(Types.lineEnding);
      effects.consume(code);
      effects.exit(Types.lineEnding);
      seen = true;
      return start;
    }
    if (markdownSpace(code)) {
      return factorySpace(effects, start, seen ? Types.linePrefix : Types.lineSuffix)(code);
    }
    return ok(code);
  };
  return start;
}

State factoryLabel(TokenizeContext self, Effects effects, State ok, State nok, String type, String markerType, String stringType) {
  var size = 0;
  var seen = false;
  late State atBreak;
  late State labelInside;
  late State labelEscape;
  dynamic start(int? code) {
    effects.enter(type);
    effects.enter(markerType);
    effects.consume(code);
    effects.exit(markerType);
    effects.enter(stringType);
    return atBreak;
  }

  atBreak = (int? code) {
    if (size > Constants.linkReferenceSizeMax ||
        code == Codes.eof ||
        code == Codes.leftSquareBracket ||
        (code == Codes.rightSquareBracket && !seen) ||
        (code == Codes.caret && size == 0 && self.parser.constructs.containsKey('_hiddenFootnoteSupport'))) {
      return nok(code);
    }
    if (code == Codes.rightSquareBracket) {
      effects.exit(stringType);
      effects.enter(markerType);
      effects.consume(code);
      effects.exit(markerType);
      effects.exit(type);
      return ok;
    }
    if (markdownLineEnding(code)) {
      effects.enter(Types.lineEnding);
      effects.consume(code);
      effects.exit(Types.lineEnding);
      return atBreak;
    }
    effects.enter(Types.chunkString, Token(contentType: Constants.contentTypeString));
    return labelInside(code);
  };
  labelInside = (int? code) {
    if (code == Codes.eof ||
        code == Codes.leftSquareBracket ||
        code == Codes.rightSquareBracket ||
        markdownLineEnding(code) ||
        size++ > Constants.linkReferenceSizeMax) {
      effects.exit(Types.chunkString);
      return atBreak(code);
    }
    effects.consume(code);
    if (!seen) seen = !markdownSpace(code);
    return code == Codes.backslash ? labelEscape : labelInside;
  };
  labelEscape = (int? code) {
    if (code == Codes.leftSquareBracket || code == Codes.backslash || code == Codes.rightSquareBracket) {
      effects.consume(code);
      size++;
      return labelInside;
    }
    return labelInside(code);
  };
  return start;
}

State factoryTitle(Effects effects, State ok, State nok, String type, String markerType, String stringType) {
  int? marker;
  late State begin;
  late State atBreak;
  late State inside;
  late State escape;
  dynamic start(int? code) {
    if (code == Codes.quotationMark || code == Codes.apostrophe || code == Codes.leftParenthesis) {
      effects.enter(type);
      effects.enter(markerType);
      effects.consume(code);
      effects.exit(markerType);
      marker = code == Codes.leftParenthesis ? Codes.rightParenthesis : code;
      return begin;
    }
    return nok(code);
  }

  begin = (int? code) {
    if (code == marker) {
      effects.enter(markerType);
      effects.consume(code);
      effects.exit(markerType);
      effects.exit(type);
      return ok;
    }
    effects.enter(stringType);
    return atBreak(code);
  };
  atBreak = (int? code) {
    if (code == marker) {
      effects.exit(stringType);
      return begin(marker);
    }
    if (code == Codes.eof) return nok(code);
    if (markdownLineEnding(code)) {
      effects.enter(Types.lineEnding);
      effects.consume(code);
      effects.exit(Types.lineEnding);
      return factorySpace(effects, atBreak, Types.linePrefix);
    }
    effects.enter(Types.chunkString, Token(contentType: Constants.contentTypeString));
    return inside(code);
  };
  inside = (int? code) {
    if (code == marker || code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.chunkString);
      return atBreak(code);
    }
    effects.consume(code);
    return code == Codes.backslash ? escape : inside;
  };
  escape = (int? code) {
    if (code == marker || code == Codes.backslash) {
      effects.consume(code);
      return inside;
    }
    return inside(code);
  };
  return start;
}

State factoryDestination(Effects effects, State ok, State nok, String type, String literalType, String literalMarkerType, String rawType,
    String stringType, [int? max]) {
  final num limit = max ?? double.infinity; // JS Number.POSITIVE_INFINITY
  var balance = 0;
  late State enclosedBefore;
  late State enclosed;
  late State enclosedEscape;
  late State raw;
  late State rawEscape;
  dynamic start(int? code) {
    if (code == Codes.lessThan) {
      effects.enter(type);
      effects.enter(literalType);
      effects.enter(literalMarkerType);
      effects.consume(code);
      effects.exit(literalMarkerType);
      return enclosedBefore;
    }
    if (code == Codes.eof || code == Codes.space || code == Codes.rightParenthesis || asciiControl(code)) return nok(code);
    effects.enter(type);
    effects.enter(rawType);
    effects.enter(stringType);
    effects.enter(Types.chunkString, Token(contentType: Constants.contentTypeString));
    return raw(code);
  }

  enclosedBefore = (int? code) {
    if (code == Codes.greaterThan) {
      effects.enter(literalMarkerType);
      effects.consume(code);
      effects.exit(literalMarkerType);
      effects.exit(literalType);
      effects.exit(type);
      return ok;
    }
    effects.enter(stringType);
    effects.enter(Types.chunkString, Token(contentType: Constants.contentTypeString));
    return enclosed(code);
  };
  enclosed = (int? code) {
    if (code == Codes.greaterThan) {
      effects.exit(Types.chunkString);
      effects.exit(stringType);
      return enclosedBefore(code);
    }
    if (code == Codes.eof || code == Codes.lessThan || markdownLineEnding(code)) return nok(code);
    effects.consume(code);
    return code == Codes.backslash ? enclosedEscape : enclosed;
  };
  enclosedEscape = (int? code) {
    if (code == Codes.lessThan || code == Codes.greaterThan || code == Codes.backslash) {
      effects.consume(code);
      return enclosed;
    }
    return enclosed(code);
  };
  raw = (int? code) {
    if (balance == 0 && (code == Codes.eof || code == Codes.rightParenthesis || markdownLineEndingOrSpace(code))) {
      effects.exit(Types.chunkString);
      effects.exit(stringType);
      effects.exit(rawType);
      effects.exit(type);
      return ok(code);
    }
    if (balance < limit && code == Codes.leftParenthesis) {
      effects.consume(code);
      balance++;
      return raw;
    }
    if (code == Codes.rightParenthesis) {
      effects.consume(code);
      balance--;
      return raw;
    }
    if (code == Codes.eof || code == Codes.space || code == Codes.leftParenthesis || asciiControl(code)) return nok(code);
    effects.consume(code);
    return code == Codes.backslash ? rawEscape : raw;
  };
  rawEscape = (int? code) {
    if (code == Codes.leftParenthesis || code == Codes.rightParenthesis || code == Codes.backslash) {
      effects.consume(code);
      return raw;
    }
    return raw(code);
  };
  return start;
}
