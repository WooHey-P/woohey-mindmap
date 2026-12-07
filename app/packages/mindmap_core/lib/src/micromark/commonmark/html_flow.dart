// micromark-core-commonmark 2.0.4 dev/lib/html-flow.js 포팅
import '../core.dart';
import '../symbols.dart';
import 'blank_line.dart';
import 'html_tag_name.dart';
import 'partial_non_lazy_continuation.dart';

const Construct htmlFlow = Construct(concrete: true, name: 'htmlFlow', resolveTo: _resolveToHtmlFlow, tokenize: _tokenizeHtmlFlow);

const Construct _blankLineBefore = Construct(partial: true, tokenize: _tokenizeBlankLineBefore);

List<Event> _resolveToHtmlFlow(List<Event> events, TokenizeContext context) {
  var index = events.length;

  while (index-- > 0) {
    if (events[index].kind == 'enter' && events[index].token.type == Types.htmlFlow) break;
  }

  if (index > 1 && events[index - 2].token.type == Types.linePrefix) {
    events[index].token.start = events[index - 2].token.start;
    events[index + 1].token.start = events[index - 2].token.start;
    events.removeRange(index - 2, index);
  }

  return events;
}

State _tokenizeHtmlFlow(TokenizeContext self, Effects effects, State ok, State nok) {
  int? marker;
  var closingTag = false;
  var buffer = '';
  var index = 0;
  int? markerB;

  late State open;
  late State declarationOpen;
  late State commentOpenInside;
  late State cdataOpenInside;
  late State tagCloseStart;
  late State tagName;
  late State basicSelfClosing;
  late State completeClosingTagAfter;
  late State completeAttributeNameBefore;
  late State completeAttributeName;
  late State completeAttributeNameAfter;
  late State completeAttributeValueBefore;
  late State completeAttributeValueQuoted;
  late State completeAttributeValueUnquoted;
  late State completeAttributeValueQuotedAfter;
  late State completeEnd;
  late State completeAfter;
  late State continuation;
  late State continuationStart;
  late State continuationStartNonLazy;
  late State continuationBefore;
  late State continuationCommentInside;
  late State continuationRawTagOpen;
  late State continuationRawEndTag;
  late State continuationCdataInside;
  late State continuationDeclarationInside;
  late State continuationClose;
  late State continuationAfter;

  dynamic before(int? code) {
    effects.enter(Types.htmlFlow);
    effects.enter(Types.htmlFlowData);
    effects.consume(code);
    return open;
  }

  dynamic start(int? code) => before(code);

  open = (int? code) {
    if (code == Codes.exclamationMark) {
      effects.consume(code);
      return declarationOpen;
    }
    if (code == Codes.slash) {
      effects.consume(code);
      closingTag = true;
      return tagCloseStart;
    }
    if (code == Codes.questionMark) {
      effects.consume(code);
      marker = Constants.htmlInstruction;
      return self.interrupt == true ? ok : continuationDeclarationInside;
    }
    if (asciiAlpha(code)) {
      effects.consume(code);
      buffer = String.fromCharCode(code!);
      return tagName;
    }
    return nok(code);
  };

  declarationOpen = (int? code) {
    if (code == Codes.dash) {
      effects.consume(code);
      marker = Constants.htmlComment;
      return commentOpenInside;
    }
    if (code == Codes.leftSquareBracket) {
      effects.consume(code);
      marker = Constants.htmlCdata;
      index = 0;
      return cdataOpenInside;
    }
    if (asciiAlpha(code)) {
      effects.consume(code);
      marker = Constants.htmlDeclaration;
      return self.interrupt == true ? ok : continuationDeclarationInside;
    }
    return nok(code);
  };

  commentOpenInside = (int? code) {
    if (code == Codes.dash) {
      effects.consume(code);
      return self.interrupt == true ? ok : continuationDeclarationInside;
    }
    return nok(code);
  };

  cdataOpenInside = (int? code) {
    const value = Constants.cdataOpeningString;
    final at = index++;
    // JS charCodeAt 범위 밖은 NaN(어떤 코드와도 다르다)
    if (at < value.length && code == value.codeUnitAt(at)) {
      effects.consume(code);
      if (index == value.length) return self.interrupt == true ? ok : continuation;
      return cdataOpenInside;
    }
    return nok(code);
  };

  tagCloseStart = (int? code) {
    if (asciiAlpha(code)) {
      effects.consume(code);
      buffer = String.fromCharCode(code!);
      return tagName;
    }
    return nok(code);
  };

  tagName = (int? code) {
    if (code == Codes.eof || code == Codes.slash || code == Codes.greaterThan || markdownLineEndingOrSpace(code)) {
      final slash = code == Codes.slash;
      final name = buffer.toLowerCase();

      if (!slash && !closingTag && htmlRawNames.contains(name)) {
        marker = Constants.htmlRaw;
        return self.interrupt == true ? ok(code) : continuation(code);
      }

      if (htmlBlockNames.contains(buffer.toLowerCase())) {
        marker = Constants.htmlBasic;
        if (slash) {
          effects.consume(code);
          return basicSelfClosing;
        }
        return self.interrupt == true ? ok(code) : continuation(code);
      }

      marker = Constants.htmlComplete;
      return self.interrupt == true && self.parser.lazy[self.now().line] != true
          ? nok(code)
          : closingTag
              ? completeClosingTagAfter(code)
              : completeAttributeNameBefore(code);
    }

    if (code == Codes.dash || asciiAlphanumeric(code)) {
      effects.consume(code);
      buffer += String.fromCharCode(code!);
      return tagName;
    }

    return nok(code);
  };

  basicSelfClosing = (int? code) {
    if (code == Codes.greaterThan) {
      effects.consume(code);
      return self.interrupt == true ? ok : continuation;
    }
    return nok(code);
  };

  completeClosingTagAfter = (int? code) {
    if (markdownSpace(code)) {
      effects.consume(code);
      return completeClosingTagAfter;
    }
    return completeEnd(code);
  };

  completeAttributeNameBefore = (int? code) {
    if (code == Codes.slash) {
      effects.consume(code);
      return completeEnd;
    }
    if (code == Codes.colon || code == Codes.underscore || asciiAlpha(code)) {
      effects.consume(code);
      return completeAttributeName;
    }
    if (markdownSpace(code)) {
      effects.consume(code);
      return completeAttributeNameBefore;
    }
    return completeEnd(code);
  };

  completeAttributeName = (int? code) {
    if (code == Codes.dash || code == Codes.dot || code == Codes.colon || code == Codes.underscore || asciiAlphanumeric(code)) {
      effects.consume(code);
      return completeAttributeName;
    }
    return completeAttributeNameAfter(code);
  };

  completeAttributeNameAfter = (int? code) {
    if (code == Codes.equalsTo) {
      effects.consume(code);
      return completeAttributeValueBefore;
    }
    if (markdownSpace(code)) {
      effects.consume(code);
      return completeAttributeNameAfter;
    }
    return completeAttributeNameBefore(code);
  };

  completeAttributeValueBefore = (int? code) {
    if (code == Codes.eof ||
        code == Codes.lessThan ||
        code == Codes.equalsTo ||
        code == Codes.greaterThan ||
        code == Codes.graveAccent) {
      return nok(code);
    }
    if (code == Codes.quotationMark || code == Codes.apostrophe) {
      effects.consume(code);
      markerB = code;
      return completeAttributeValueQuoted;
    }
    if (markdownSpace(code)) {
      effects.consume(code);
      return completeAttributeValueBefore;
    }
    return completeAttributeValueUnquoted(code);
  };

  completeAttributeValueQuoted = (int? code) {
    if (code == markerB) {
      effects.consume(code);
      markerB = null;
      return completeAttributeValueQuotedAfter;
    }
    if (code == Codes.eof || markdownLineEnding(code)) return nok(code);
    effects.consume(code);
    return completeAttributeValueQuoted;
  };

  completeAttributeValueUnquoted = (int? code) {
    if (code == Codes.eof ||
        code == Codes.quotationMark ||
        code == Codes.apostrophe ||
        code == Codes.slash ||
        code == Codes.lessThan ||
        code == Codes.equalsTo ||
        code == Codes.greaterThan ||
        code == Codes.graveAccent ||
        markdownLineEndingOrSpace(code)) {
      return completeAttributeNameAfter(code);
    }
    effects.consume(code);
    return completeAttributeValueUnquoted;
  };

  completeAttributeValueQuotedAfter = (int? code) {
    if (code == Codes.slash || code == Codes.greaterThan || markdownSpace(code)) return completeAttributeNameBefore(code);
    return nok(code);
  };

  completeEnd = (int? code) {
    if (code == Codes.greaterThan) {
      effects.consume(code);
      return completeAfter;
    }
    return nok(code);
  };

  completeAfter = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) return continuation(code);
    if (markdownSpace(code)) {
      effects.consume(code);
      return completeAfter;
    }
    return nok(code);
  };

  continuation = (int? code) {
    if (code == Codes.dash && marker == Constants.htmlComment) {
      effects.consume(code);
      return continuationCommentInside;
    }
    if (code == Codes.lessThan && marker == Constants.htmlRaw) {
      effects.consume(code);
      return continuationRawTagOpen;
    }
    if (code == Codes.greaterThan && marker == Constants.htmlDeclaration) {
      effects.consume(code);
      return continuationClose;
    }
    if (code == Codes.questionMark && marker == Constants.htmlInstruction) {
      effects.consume(code);
      return continuationDeclarationInside;
    }
    if (code == Codes.rightSquareBracket && marker == Constants.htmlCdata) {
      effects.consume(code);
      return continuationCdataInside;
    }
    if (markdownLineEnding(code) && (marker == Constants.htmlBasic || marker == Constants.htmlComplete)) {
      effects.exit(Types.htmlFlowData);
      return effects.check(_blankLineBefore, continuationAfter, continuationStart)(code);
    }
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.htmlFlowData);
      return continuationStart(code);
    }
    effects.consume(code);
    return continuation;
  };

  continuationStart = (int? code) => effects.check(nonLazyContinuation, continuationStartNonLazy, continuationAfter)(code);

  continuationStartNonLazy = (int? code) {
    effects.enter(Types.lineEnding);
    effects.consume(code);
    effects.exit(Types.lineEnding);
    return continuationBefore;
  };

  continuationBefore = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) return continuationStart(code);
    effects.enter(Types.htmlFlowData);
    return continuation(code);
  };

  continuationCommentInside = (int? code) {
    if (code == Codes.dash) {
      effects.consume(code);
      return continuationDeclarationInside;
    }
    return continuation(code);
  };

  continuationRawTagOpen = (int? code) {
    if (code == Codes.slash) {
      effects.consume(code);
      buffer = '';
      return continuationRawEndTag;
    }
    return continuation(code);
  };

  continuationRawEndTag = (int? code) {
    if (code == Codes.greaterThan) {
      final name = buffer.toLowerCase();
      if (htmlRawNames.contains(name)) {
        effects.consume(code);
        return continuationClose;
      }
      return continuation(code);
    }
    if (asciiAlpha(code) && buffer.length < Constants.htmlRawSizeMax) {
      effects.consume(code);
      buffer += String.fromCharCode(code!);
      return continuationRawEndTag;
    }
    return continuation(code);
  };

  continuationCdataInside = (int? code) {
    if (code == Codes.rightSquareBracket) {
      effects.consume(code);
      return continuationDeclarationInside;
    }
    return continuation(code);
  };

  continuationDeclarationInside = (int? code) {
    if (code == Codes.greaterThan) {
      effects.consume(code);
      return continuationClose;
    }
    if (code == Codes.dash && marker == Constants.htmlComment) {
      effects.consume(code);
      return continuationDeclarationInside;
    }
    return continuation(code);
  };

  continuationClose = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.htmlFlowData);
      return continuationAfter(code);
    }
    effects.consume(code);
    return continuationClose;
  };

  continuationAfter = (int? code) {
    effects.exit(Types.htmlFlow);
    return ok(code);
  };

  return start;
}

State _tokenizeBlankLineBefore(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic start(int? code) {
    effects.enter(Types.lineEnding);
    effects.consume(code);
    effects.exit(Types.lineEnding);
    return effects.attempt(blankLine, ok, nok);
  }

  return start;
}
