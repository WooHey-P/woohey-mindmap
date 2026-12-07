// micromark-core-commonmark 2.0.4 dev/lib/partial-non-lazy-continuation.js 포팅
import '../core.dart';
import '../symbols.dart';

const Construct nonLazyContinuation = Construct(partial: true, tokenize: _tokenizeNonLazyContinuation);

State _tokenizeNonLazyContinuation(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic after(int? code) => self.parser.lazy[self.now().line] == true ? nok(code) : ok(code);

  dynamic start(int? code) {
    if (code == Codes.eof) return nok(code);
    effects.enter(Types.lineEnding);
    effects.consume(code);
    effects.exit(Types.lineEnding);
    return after;
  }

  return start;
}
