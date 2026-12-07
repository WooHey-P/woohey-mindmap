// micromark-core-commonmark 2.0.4 dev/lib/character-escape.js 포팅
import '../core.dart';
import '../symbols.dart';

const Construct characterEscape = Construct(name: 'characterEscape', tokenize: _tokenizeCharacterEscape);

State _tokenizeCharacterEscape(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic inside(int? code) {
    if (asciiPunctuation(code)) {
      effects.enter(Types.characterEscapeValue);
      effects.consume(code);
      effects.exit(Types.characterEscapeValue);
      effects.exit(Types.characterEscape);
      return ok;
    }
    return nok(code);
  }

  dynamic start(int? code) {
    effects.enter(Types.characterEscape);
    effects.enter(Types.escapeMarker);
    effects.consume(code);
    effects.exit(Types.escapeMarker);
    return inside;
  }

  return start;
}
