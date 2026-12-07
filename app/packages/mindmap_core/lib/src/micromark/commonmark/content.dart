// micromark-core-commonmark 2.0.4 content.js 포팅
import '../core.dart';
import '../factories.dart';
import '../initialize.dart' show subtokenize;
import '../symbols.dart';

const Construct content = Construct(resolve: _resolveContent, tokenize: _tokenizeContent);
const Construct _continuationConstruct = Construct(partial: true, tokenize: _tokenizeContinuation);

List<Event> _resolveContent(List<Event> events, TokenizeContext context) {
  subtokenize(events);
  return events;
}

State _tokenizeContent(TokenizeContext self, Effects effects, State ok, State nok) {
  Token? previous;
  late State chunkInside;

  dynamic contentEnd(int? code) {
    effects.exit(Types.chunkContent);
    effects.exit(Types.content);
    return ok(code);
  }

  dynamic contentContinue(int? code) {
    effects.consume(code);
    effects.exit(Types.chunkContent);
    previous!.next = effects.enter(Types.chunkContent, Token(contentType: Constants.contentTypeContent, previous: previous));
    previous = previous!.next;
    return chunkInside;
  }

  chunkInside = (int? code) {
    if (code == Codes.eof) return contentEnd(code);
    if (markdownLineEnding(code)) return effects.check(_continuationConstruct, contentContinue, contentEnd)(code);
    effects.consume(code);
    return chunkInside;
  };

  dynamic chunkStart(int? code) {
    effects.enter(Types.content);
    previous = effects.enter(Types.chunkContent, Token(contentType: Constants.contentTypeContent));
    return chunkInside(code);
  }

  return chunkStart;
}

State _tokenizeContinuation(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic prefixed(int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) return nok(code);
    final tail = self.events.isEmpty ? null : self.events.last;
    if (!(self.parser.hook('disable')[null] ?? const []).contains('codeIndented') &&
        tail != null &&
        tail.token.type == Types.linePrefix &&
        tail.context.sliceSerialize(tail.token, true).length >= Constants.tabSize) {
      return ok(code);
    }
    return effects.interrupt(self.parser.hook('flow'), nok, ok)(code);
  }

  dynamic startLookahead(int? code) {
    effects.exit(Types.chunkContent);
    effects.enter(Types.lineEnding);
    effects.consume(code);
    effects.exit(Types.lineEnding);
    return factorySpace(effects, prefixed, Types.linePrefix);
  }

  return startLookahead;
}
