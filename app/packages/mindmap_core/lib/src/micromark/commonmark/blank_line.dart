// micromark-core-commonmark 2.0.4 blank-line.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct blankLine = Construct(partial: true, tokenize: _tokenizeBlankLine);

State _tokenizeBlankLine(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic after(int? code) => code == Codes.eof || markdownLineEnding(code) ? ok(code) : nok(code);
  dynamic start(int? code) => markdownSpace(code) ? factorySpace(effects, after, Types.linePrefix)(code) : after(code);
  return start;
}
