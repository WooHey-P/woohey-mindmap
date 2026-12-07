// micromark-core-commonmark 2.0.4 dev/lib/html-text.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct htmlText = Construct(name: 'htmlText', tokenize: _tokenizeHtmlText);

State _tokenizeHtmlText(TokenizeContext self, Effects effects, State ok, State nok) {
  int? marker;
  late int index;
  late State returnState;

  late State open;
  late State declarationOpen;
  late State commentOpenInside;
  late State comment;
  late State commentClose;
  late State commentEnd;
  late State cdataOpenInside;
  late State cdata;
  late State cdataClose;
  late State cdataEnd;
  late State declaration;
  late State instruction;
  late State instructionClose;
  late State tagCloseStart;
  late State tagClose;
  late State tagCloseBetween;
  late State tagOpen;
  late State tagOpenBetween;
  late State tagOpenAttributeName;
  late State tagOpenAttributeNameAfter;
  late State tagOpenAttributeValueBefore;
  late State tagOpenAttributeValueQuoted;
  late State tagOpenAttributeValueUnquoted;
  late State tagOpenAttributeValueQuotedAfter;
  late State end;
  late State lineEndingBefore;
  late State lineEndingAfter;
  late State lineEndingAfterPrefix;

  dynamic start(int? code) {
    effects.enter(Types.htmlText);
    effects.enter(Types.htmlTextData);
    effects.consume(code);
    return open;
  }

  open = (int? code) {
    if (code == Codes.exclamationMark) {
      effects.consume(code);
      return declarationOpen;
    }
    if (code == Codes.slash) {
      effects.consume(code);
      return tagCloseStart;
    }
    if (code == Codes.questionMark) {
      effects.consume(code);
      return instruction;
    }
    if (asciiAlpha(code)) {
      effects.consume(code);
      return tagOpen;
    }
    return nok(code);
  };

  declarationOpen = (int? code) {
    if (code == Codes.dash) {
      effects.consume(code);
      return commentOpenInside;
    }
    if (code == Codes.leftSquareBracket) {
      effects.consume(code);
      index = 0;
      return cdataOpenInside;
    }
    if (asciiAlpha(code)) {
      effects.consume(code);
      return declaration;
    }
    return nok(code);
  };

  commentOpenInside = (int? code) {
    if (code == Codes.dash) {
      effects.consume(code);
      return commentEnd;
    }
    return nok(code);
  };

  comment = (int? code) {
    if (code == Codes.eof) return nok(code);
    if (code == Codes.dash) {
      effects.consume(code);
      return commentClose;
    }
    if (markdownLineEnding(code)) {
      returnState = comment;
      return lineEndingBefore(code);
    }
    effects.consume(code);
    return comment;
  };

  commentClose = (int? code) {
    if (code == Codes.dash) {
      effects.consume(code);
      return commentEnd;
    }
    return comment(code);
  };

  commentEnd = (int? code) => code == Codes.greaterThan
      ? end(code)
      : code == Codes.dash
          ? commentClose(code)
          : comment(code);

  cdataOpenInside = (int? code) {
    const value = Constants.cdataOpeningString;
    // JS charCodeAt 범위 밖은 NaN(어떤 코드와도 다름)
    final i = index++;
    if (i < value.length && code == value.codeUnitAt(i)) {
      effects.consume(code);
      return index == value.length ? cdata : cdataOpenInside;
    }
    return nok(code);
  };

  cdata = (int? code) {
    if (code == Codes.eof) return nok(code);
    if (code == Codes.rightSquareBracket) {
      effects.consume(code);
      return cdataClose;
    }
    if (markdownLineEnding(code)) {
      returnState = cdata;
      return lineEndingBefore(code);
    }
    effects.consume(code);
    return cdata;
  };

  cdataClose = (int? code) {
    if (code == Codes.rightSquareBracket) {
      effects.consume(code);
      return cdataEnd;
    }
    return cdata(code);
  };

  cdataEnd = (int? code) {
    if (code == Codes.greaterThan) return end(code);
    if (code == Codes.rightSquareBracket) {
      effects.consume(code);
      return cdataEnd;
    }
    return cdata(code);
  };

  declaration = (int? code) {
    if (code == Codes.eof || code == Codes.greaterThan) return end(code);
    if (markdownLineEnding(code)) {
      returnState = declaration;
      return lineEndingBefore(code);
    }
    effects.consume(code);
    return declaration;
  };

  instruction = (int? code) {
    if (code == Codes.eof) return nok(code);
    if (code == Codes.questionMark) {
      effects.consume(code);
      return instructionClose;
    }
    if (markdownLineEnding(code)) {
      returnState = instruction;
      return lineEndingBefore(code);
    }
    effects.consume(code);
    return instruction;
  };

  instructionClose = (int? code) => code == Codes.greaterThan ? end(code) : instruction(code);

  tagCloseStart = (int? code) {
    if (asciiAlpha(code)) {
      effects.consume(code);
      return tagClose;
    }
    return nok(code);
  };

  tagClose = (int? code) {
    if (code == Codes.dash || asciiAlphanumeric(code)) {
      effects.consume(code);
      return tagClose;
    }
    return tagCloseBetween(code);
  };

  tagCloseBetween = (int? code) {
    if (markdownLineEnding(code)) {
      returnState = tagCloseBetween;
      return lineEndingBefore(code);
    }
    if (markdownSpace(code)) {
      effects.consume(code);
      return tagCloseBetween;
    }
    return end(code);
  };

  tagOpen = (int? code) {
    if (code == Codes.dash || asciiAlphanumeric(code)) {
      effects.consume(code);
      return tagOpen;
    }
    if (code == Codes.slash || code == Codes.greaterThan || markdownLineEndingOrSpace(code)) {
      return tagOpenBetween(code);
    }
    return nok(code);
  };

  tagOpenBetween = (int? code) {
    if (code == Codes.slash) {
      effects.consume(code);
      return end;
    }
    if (code == Codes.colon || code == Codes.underscore || asciiAlpha(code)) {
      effects.consume(code);
      return tagOpenAttributeName;
    }
    if (markdownLineEnding(code)) {
      returnState = tagOpenBetween;
      return lineEndingBefore(code);
    }
    if (markdownSpace(code)) {
      effects.consume(code);
      return tagOpenBetween;
    }
    return end(code);
  };

  tagOpenAttributeName = (int? code) {
    if (code == Codes.dash || code == Codes.dot || code == Codes.colon || code == Codes.underscore || asciiAlphanumeric(code)) {
      effects.consume(code);
      return tagOpenAttributeName;
    }
    return tagOpenAttributeNameAfter(code);
  };

  tagOpenAttributeNameAfter = (int? code) {
    if (code == Codes.equalsTo) {
      effects.consume(code);
      return tagOpenAttributeValueBefore;
    }
    if (markdownLineEnding(code)) {
      returnState = tagOpenAttributeNameAfter;
      return lineEndingBefore(code);
    }
    if (markdownSpace(code)) {
      effects.consume(code);
      return tagOpenAttributeNameAfter;
    }
    return tagOpenBetween(code);
  };

  tagOpenAttributeValueBefore = (int? code) {
    if (code == Codes.eof ||
        code == Codes.lessThan ||
        code == Codes.equalsTo ||
        code == Codes.greaterThan ||
        code == Codes.graveAccent) {
      return nok(code);
    }
    if (code == Codes.quotationMark || code == Codes.apostrophe) {
      effects.consume(code);
      marker = code;
      return tagOpenAttributeValueQuoted;
    }
    if (markdownLineEnding(code)) {
      returnState = tagOpenAttributeValueBefore;
      return lineEndingBefore(code);
    }
    if (markdownSpace(code)) {
      effects.consume(code);
      return tagOpenAttributeValueBefore;
    }
    effects.consume(code);
    return tagOpenAttributeValueUnquoted;
  };

  tagOpenAttributeValueQuoted = (int? code) {
    // JS marker는 undefined로 비운다: eof(null)와 같아지지 않게 marker != null을 함께 본다
    if (marker != null && code == marker) {
      effects.consume(code);
      marker = null;
      return tagOpenAttributeValueQuotedAfter;
    }
    if (code == Codes.eof) return nok(code);
    if (markdownLineEnding(code)) {
      returnState = tagOpenAttributeValueQuoted;
      return lineEndingBefore(code);
    }
    effects.consume(code);
    return tagOpenAttributeValueQuoted;
  };

  tagOpenAttributeValueUnquoted = (int? code) {
    if (code == Codes.eof ||
        code == Codes.quotationMark ||
        code == Codes.apostrophe ||
        code == Codes.lessThan ||
        code == Codes.equalsTo ||
        code == Codes.graveAccent) {
      return nok(code);
    }
    if (code == Codes.slash || code == Codes.greaterThan || markdownLineEndingOrSpace(code)) {
      return tagOpenBetween(code);
    }
    effects.consume(code);
    return tagOpenAttributeValueUnquoted;
  };

  tagOpenAttributeValueQuotedAfter = (int? code) {
    if (code == Codes.slash || code == Codes.greaterThan || markdownLineEndingOrSpace(code)) {
      return tagOpenBetween(code);
    }
    return nok(code);
  };

  end = (int? code) {
    if (code == Codes.greaterThan) {
      effects.consume(code);
      effects.exit(Types.htmlTextData);
      effects.exit(Types.htmlText);
      return ok;
    }
    return nok(code);
  };

  lineEndingBefore = (int? code) {
    effects.exit(Types.htmlTextData);
    effects.enter(Types.lineEnding);
    effects.consume(code);
    effects.exit(Types.lineEnding);
    return lineEndingAfter;
  };

  lineEndingAfter = (int? code) {
    return markdownSpace(code)
        ? factorySpace(effects, lineEndingAfterPrefix, Types.linePrefix,
            (self.parser.hook('disable')[null] ?? const []).contains('codeIndented') ? null : Constants.tabSize)(code)
        : lineEndingAfterPrefix(code);
  };

  lineEndingAfterPrefix = (int? code) {
    effects.enter(Types.htmlTextData);
    return returnState(code);
  };

  return start;
}
