// micromark-core-commonmark 2.0.4 dev/lib/hard-break-escape.js 포팅
import '../core.dart';
import '../symbols.dart';

const Construct hardBreakEscape = Construct(name: 'hardBreakEscape', tokenize: _tokenizeHardBreakEscape);

State _tokenizeHardBreakEscape(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic after(int? code) {
    if (markdownLineEnding(code)) {
      effects.exit(Types.hardBreakEscape);
      return ok(code);
    }
    return nok(code);
  }

  dynamic start(int? code) {
    effects.enter(Types.hardBreakEscape);
    effects.consume(code);
    return after;
  }

  return start;
}
