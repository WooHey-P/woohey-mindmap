// micromark-core-commonmark 2.0.4 dev/lib/heading-atx.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct headingAtx = Construct(name: 'headingAtx', resolve: _resolveHeadingAtx, tokenize: _tokenizeHeadingAtx);

List<Event> _resolveHeadingAtx(List<Event> events, TokenizeContext context) {
  var contentEnd = events.length - 2;
  var contentStart = 3;

  if (events[contentStart].token.type == Types.whitespace) contentStart += 2;

  if (contentEnd - 2 > contentStart && events[contentEnd].token.type == Types.whitespace) contentEnd -= 2;

  if (events[contentEnd].token.type == Types.atxHeadingSequence &&
      (contentStart == contentEnd - 1 || (contentEnd - 4 > contentStart && events[contentEnd - 2].token.type == Types.whitespace))) {
    contentEnd -= contentStart + 1 == contentEnd ? 2 : 4;
  }

  if (contentEnd > contentStart) {
    final content = Token(type: Types.atxHeadingText)
      ..start = events[contentStart].token.start
      ..end = events[contentEnd].token.end;
    final text = Token(type: Types.chunkText, contentType: Constants.contentTypeText)
      ..start = events[contentStart].token.start
      ..end = events[contentEnd].token.end;

    splice(events, contentStart, contentEnd - contentStart + 1, [
      Event('enter', content, context),
      Event('enter', text, context),
      Event('exit', text, context),
      Event('exit', content, context),
    ]);
  }

  return events;
}

State _tokenizeHeadingAtx(TokenizeContext self, Effects effects, State ok, State nok) {
  var size = 0;
  late State sequenceOpen;
  late State atBreak;
  late State sequenceFurther;
  late State data;

  dynamic before(int? code) {
    effects.enter(Types.atxHeadingSequence);
    return sequenceOpen(code);
  }

  dynamic start(int? code) {
    effects.enter(Types.atxHeading);
    return before(code);
  }

  sequenceOpen = (int? code) {
    if (code == Codes.numberSign && size++ < Constants.atxHeadingOpeningFenceSizeMax) {
      effects.consume(code);
      return sequenceOpen;
    }
    if (code == Codes.eof || markdownLineEndingOrSpace(code)) {
      effects.exit(Types.atxHeadingSequence);
      return atBreak(code);
    }
    return nok(code);
  };

  atBreak = (int? code) {
    if (code == Codes.numberSign) {
      effects.enter(Types.atxHeadingSequence);
      return sequenceFurther(code);
    }
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.atxHeading);
      return ok(code);
    }
    if (markdownSpace(code)) return factorySpace(effects, atBreak, Types.whitespace)(code);
    effects.enter(Types.atxHeadingText);
    return data(code);
  };

  sequenceFurther = (int? code) {
    if (code == Codes.numberSign) {
      effects.consume(code);
      return sequenceFurther;
    }
    effects.exit(Types.atxHeadingSequence);
    return atBreak(code);
  };

  data = (int? code) {
    if (code == Codes.eof || code == Codes.numberSign || markdownLineEndingOrSpace(code)) {
      effects.exit(Types.atxHeadingText);
      return atBreak(code);
    }
    effects.consume(code);
    return data;
  };

  return start;
}
