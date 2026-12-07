// micromark-core-commonmark 2.0.4 dev/lib/block-quote.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct blockQuote = Construct(
  continuation: Construct(tokenize: _tokenizeBlockQuoteContinuation),
  exit: _exit,
  name: 'blockQuote',
  tokenize: _tokenizeBlockQuoteStart,
);


State _tokenizeBlockQuoteStart(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic after(int? code) {
    if (markdownSpace(code)) {
      effects.enter(Types.blockQuotePrefixWhitespace);
      effects.consume(code);
      effects.exit(Types.blockQuotePrefixWhitespace);
      effects.exit(Types.blockQuotePrefix);
      return ok;
    }
    effects.exit(Types.blockQuotePrefix);
    return ok(code);
  }

  dynamic start(int? code) {
    if (code == Codes.greaterThan) {
      final state = self.containerState!;
      if (state.open != true) {
        effects.enter(Types.blockQuote, Token(container: true));
        state.open = true;
      }
      effects.enter(Types.blockQuotePrefix);
      effects.enter(Types.blockQuoteMarker);
      effects.consume(code);
      effects.exit(Types.blockQuoteMarker);
      return after;
    }
    return nok(code);
  }

  return start;
}

State _tokenizeBlockQuoteContinuation(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic contBefore(int? code) => effects.attempt(blockQuote, ok, nok)(code);

  dynamic contStart(int? code) {
    if (markdownSpace(code)) {
      return factorySpace(
        effects,
        contBefore,
        Types.linePrefix,
        (self.parser.hook('disable')[null] ?? const []).contains('codeIndented') ? null : Constants.tabSize,
      )(code);
    }
    return contBefore(code);
  }

  return contStart;
}

void _exit(TokenizeContext self, Effects effects) {
  effects.exit(Types.blockQuote);
}
