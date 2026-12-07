// micromark-core-commonmark 2.0.4 dev/lib/thematic-break.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct thematicBreak = Construct(name: 'thematicBreak', tokenize: _tokenizeThematicBreak);

State _tokenizeThematicBreak(TokenizeContext self, Effects effects, State ok, State nok) {
  var size = 0;
  int? marker;
  late State atBreak;
  late State sequence;

  dynamic before(int? code) {
    marker = code;
    return atBreak(code);
  }

  dynamic start(int? code) {
    effects.enter(Types.thematicBreak);
    return before(code);
  }

  atBreak = (int? code) {
    if (code == marker) {
      effects.enter(Types.thematicBreakSequence);
      return sequence(code);
    }
    if (size >= Constants.thematicBreakMarkerCountMin && (code == Codes.eof || markdownLineEnding(code))) {
      effects.exit(Types.thematicBreak);
      return ok(code);
    }
    return nok(code);
  };

  sequence = (int? code) {
    if (code == marker) {
      effects.consume(code);
      size++;
      return sequence;
    }
    effects.exit(Types.thematicBreakSequence);
    return markdownSpace(code) ? factorySpace(effects, atBreak, Types.whitespace)(code) : atBreak(code);
  };

  return start;
}
