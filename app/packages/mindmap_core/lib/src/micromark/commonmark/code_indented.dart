// micromark-core-commonmark 2.0.4 dev/lib/code-indented.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct codeIndented = Construct(name: 'codeIndented', tokenize: _tokenizeCodeIndented);

const Construct _furtherStart = Construct(partial: true, tokenize: _tokenizeFurtherStart);

State _tokenizeCodeIndented(TokenizeContext self, Effects effects, State ok, State nok) {
  late State atBreak;
  late State inside;

  dynamic after(int? code) {
    effects.exit(Types.codeIndented);
    return ok(code);
  }

  dynamic start(int? code) {
    effects.enter(Types.codeIndented);
    return factorySpaceMinMax(effects, atBreak, nok, Types.linePrefix, Constants.tabSize, Constants.tabSize)(code);
  }

  atBreak = (int? code) {
    if (code == Codes.eof) return after(code);
    if (markdownLineEnding(code)) return effects.attempt(_furtherStart, atBreak, after)(code);
    effects.enter(Types.codeFlowValue);
    return inside(code);
  };

  inside = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.codeFlowValue);
      return atBreak(code);
    }
    effects.consume(code);
    return inside;
  };

  return start;
}

State _tokenizeFurtherStart(TokenizeContext self, Effects effects, State ok, State nok) {
  late State furtherStart;

  dynamic onNotEnoughPrefix(int? code) => markdownLineEnding(code) ? furtherStart(code) : nok(code);

  furtherStart = (int? code) {
    if (self.parser.lazy[self.now().line] == true) return nok(code);
    if (markdownLineEnding(code)) {
      effects.enter(Types.lineEnding);
      effects.consume(code);
      effects.exit(Types.lineEnding);
      return furtherStart;
    }
    return factorySpaceMinMax(effects, ok, onNotEnoughPrefix, Types.linePrefix, Constants.tabSize, Constants.tabSize)(code);
  };

  return furtherStart;
}
