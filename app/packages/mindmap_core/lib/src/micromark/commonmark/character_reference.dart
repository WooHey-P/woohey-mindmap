// micromark-core-commonmark 2.0.4 dev/lib/character-reference.js 포팅
import '../core.dart';
import '../symbols.dart';

const Construct characterReference = Construct(name: 'characterReference', tokenize: _tokenizeCharacterReference);

State _tokenizeCharacterReference(TokenizeContext self, Effects effects, State ok, State nok) {
  var size = 0;
  late int max;
  late bool Function(int?) test;
  late State value;

  dynamic numeric(int? code) {
    if (code == Codes.uppercaseX || code == Codes.lowercaseX) {
      effects.enter(Types.characterReferenceMarkerHexadecimal);
      effects.consume(code);
      effects.exit(Types.characterReferenceMarkerHexadecimal);
      effects.enter(Types.characterReferenceValue);
      max = Constants.characterReferenceHexadecimalSizeMax;
      test = asciiHexDigit;
      return value;
    }
    effects.enter(Types.characterReferenceValue);
    max = Constants.characterReferenceDecimalSizeMax;
    test = asciiDigit;
    return value(code);
  }

  dynamic open(int? code) {
    if (code == Codes.numberSign) {
      effects.enter(Types.characterReferenceMarkerNumeric);
      effects.consume(code);
      effects.exit(Types.characterReferenceMarkerNumeric);
      return numeric;
    }
    effects.enter(Types.characterReferenceValue);
    max = Constants.characterReferenceNamedSizeMax;
    test = asciiAlphanumeric;
    return value(code);
  }

  value = (int? code) {
    if (code == Codes.semicolon && size != 0) {
      final token = effects.exit(Types.characterReferenceValue);
      if (test == asciiAlphanumeric && decodeNamedCharacterReference(self.sliceSerialize(token)) == null) {
        return nok(code);
      }
      effects.enter(Types.characterReferenceMarker);
      effects.consume(code);
      effects.exit(Types.characterReferenceMarker);
      effects.exit(Types.characterReference);
      return ok;
    }
    if (test(code) && size++ < max) {
      effects.consume(code);
      return value;
    }
    return nok(code);
  };

  dynamic start(int? code) {
    effects.enter(Types.characterReference);
    effects.enter(Types.characterReferenceMarker);
    effects.consume(code);
    effects.exit(Types.characterReferenceMarker);
    return open;
  }

  return start;
}
