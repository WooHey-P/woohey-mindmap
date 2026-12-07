// micromark-core-commonmark 2.0.4 dev/lib/autolink.js 포팅
import '../core.dart';
import '../symbols.dart';

const Construct autolink = Construct(name: 'autolink', tokenize: _tokenizeAutolink);

State _tokenizeAutolink(TokenizeContext self, Effects effects, State ok, State nok) {
  var size = 0;
  late State schemeInsideOrEmailAtext;
  late State urlInside;
  late State emailAtext;
  late State emailAtSignOrDot;
  late State emailLabel;
  late State emailValue;

  dynamic schemeOrEmailAtext(int? code) {
    if (code == Codes.plusSign || code == Codes.dash || code == Codes.dot || asciiAlphanumeric(code)) {
      size = 1;
      return schemeInsideOrEmailAtext(code);
    }
    return emailAtext(code);
  }

  dynamic open(int? code) {
    if (asciiAlpha(code)) {
      effects.consume(code);
      return schemeOrEmailAtext;
    }
    if (code == Codes.atSign) return nok(code);
    return emailAtext(code);
  }

  schemeInsideOrEmailAtext = (int? code) {
    if (code == Codes.colon) {
      effects.consume(code);
      size = 0;
      return urlInside;
    }
    if ((code == Codes.plusSign || code == Codes.dash || code == Codes.dot || asciiAlphanumeric(code)) &&
        size++ < Constants.autolinkSchemeSizeMax) {
      effects.consume(code);
      return schemeInsideOrEmailAtext;
    }
    size = 0;
    return emailAtext(code);
  };

  urlInside = (int? code) {
    if (code == Codes.greaterThan) {
      effects.exit(Types.autolinkProtocol);
      effects.enter(Types.autolinkMarker);
      effects.consume(code);
      effects.exit(Types.autolinkMarker);
      effects.exit(Types.autolink);
      return ok;
    }
    if (code == Codes.eof || code == Codes.space || code == Codes.lessThan || asciiControl(code)) return nok(code);
    effects.consume(code);
    return urlInside;
  };

  emailAtext = (int? code) {
    if (code == Codes.atSign) {
      effects.consume(code);
      return emailAtSignOrDot;
    }
    if (asciiAtext(code)) {
      effects.consume(code);
      return emailAtext;
    }
    return nok(code);
  };

  emailAtSignOrDot = (int? code) => asciiAlphanumeric(code) ? emailLabel(code) : nok(code);

  emailLabel = (int? code) {
    if (code == Codes.dot) {
      effects.consume(code);
      size = 0;
      return emailAtSignOrDot;
    }
    if (code == Codes.greaterThan) {
      effects.exit(Types.autolinkProtocol).type = Types.autolinkEmail;
      effects.enter(Types.autolinkMarker);
      effects.consume(code);
      effects.exit(Types.autolinkMarker);
      effects.exit(Types.autolink);
      return ok;
    }
    return emailValue(code);
  };

  emailValue = (int? code) {
    if ((code == Codes.dash || asciiAlphanumeric(code)) && size++ < Constants.autolinkDomainSizeMax) {
      final next = code == Codes.dash ? emailValue : emailLabel;
      effects.consume(code);
      return next;
    }
    return nok(code);
  };

  dynamic start(int? code) {
    effects.enter(Types.autolink);
    effects.enter(Types.autolinkMarker);
    effects.consume(code);
    effects.exit(Types.autolinkMarker);
    effects.enter(Types.autolinkProtocol);
    return open;
  }

  return start;
}
