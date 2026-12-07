// micromark-core-commonmark 2.0.4 line-ending.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct lineEnding = Construct(name: 'lineEnding', tokenize: _tokenizeLineEnding);

State _tokenizeLineEnding(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic start(int? code) {
    effects.enter(Types.lineEnding);
    effects.consume(code);
    effects.exit(Types.lineEnding);
    return factorySpace(effects, ok, Types.linePrefix);
  }

  return start;
}
