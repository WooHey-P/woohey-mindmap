// micromark-extension-gfm-autolink-literal 2.1.0 dev/lib/syntax.js 포팅
import '../core.dart';
import '../symbols.dart';

const Construct _wwwPrefix = Construct(tokenize: _tokenizeWwwPrefix, partial: true);
const Construct _domain = Construct(tokenize: _tokenizeDomain, partial: true);
const Construct _path = Construct(tokenize: _tokenizePath, partial: true);
const Construct _trail = Construct(tokenize: _tokenizeTrail, partial: true);
const Construct _emailDomainDotTrail = Construct(tokenize: _tokenizeEmailDomainDotTrail, partial: true);

const Construct _wwwAutolink = Construct(name: 'wwwAutolink', tokenize: _tokenizeWwwAutolink, previous: _previousWww);
const Construct _protocolAutolink =
    Construct(name: 'protocolAutolink', tokenize: _tokenizeProtocolAutolink, previous: _previousProtocol);
const Construct _emailAutolink = Construct(name: 'emailAutolink', tokenize: _tokenizeEmailAutolink, previous: _previousEmail);

final Map<int?, Object> _text = () {
  final text = <int?, Object>{};
  var code = Codes.digit0;
  // 영숫자 추가
  while (code < Codes.leftCurlyBrace) {
    text[code] = _emailAutolink;
    code++;
    if (code == Codes.colon) {
      code = Codes.uppercaseA;
    } else if (code == Codes.leftSquareBracket) {
      code = Codes.lowercaseA;
    }
  }
  text[Codes.plusSign] = _emailAutolink;
  text[Codes.dash] = _emailAutolink;
  text[Codes.dot] = _emailAutolink;
  text[Codes.underscore] = _emailAutolink;
  text[Codes.uppercaseH] = <Object>[_emailAutolink, _protocolAutolink];
  text[Codes.lowercaseH] = <Object>[_emailAutolink, _protocolAutolink];
  text[Codes.uppercaseW] = <Object>[_emailAutolink, _wwwAutolink];
  text[Codes.lowercaseW] = <Object>[_emailAutolink, _wwwAutolink];
  return text;
}();

Map<String, Map<int?, Object>> gfmAutolinkLiteral() => {'text': _text};

State _tokenizeEmailAutolink(TokenizeContext self, Effects effects, State ok, State nok) {
  bool? dot;
  var data = false;
  late State emailDomain;

  dynamic emailDomainAfter(int? code) {
    if (data && dot == true && asciiAlpha(self.previous)) {
      effects.exit('literalAutolinkEmail');
      effects.exit('literalAutolink');
      return ok(code);
    }
    return nok(code);
  }

  dynamic emailDomainDot(int? code) {
    effects.consume(code);
    dot = true;
    return emailDomain;
  }

  emailDomain = (int? code) {
    if (code == Codes.dot) {
      return effects.check(_emailDomainDotTrail, emailDomainAfter, emailDomainDot)(code);
    }
    if (code == Codes.dash || code == Codes.underscore || asciiAlphanumeric(code)) {
      data = true;
      effects.consume(code);
      return emailDomain;
    }
    return emailDomainAfter(code);
  };

  late State atext;
  atext = (int? code) {
    if (_gfmAtext(code)) {
      effects.consume(code);
      return atext;
    }
    if (code == Codes.atSign) {
      effects.consume(code);
      return emailDomain;
    }
    return nok(code);
  };

  dynamic start(int? code) {
    if (!_gfmAtext(code) || !_previousEmail(self, self.previous) || _previousUnbalanced(self.events)) {
      return nok(code);
    }
    effects.enter('literalAutolink');
    effects.enter('literalAutolinkEmail');
    return atext(code);
  }

  return start;
}

State _tokenizeWwwAutolink(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic wwwAfter(int? code) {
    effects.exit('literalAutolinkWww');
    effects.exit('literalAutolink');
    return ok(code);
  }

  dynamic wwwStart(int? code) {
    if ((code != Codes.uppercaseW && code != Codes.lowercaseW) ||
        !_previousWww(self, self.previous) ||
        _previousUnbalanced(self.events)) {
      return nok(code);
    }
    effects.enter('literalAutolink');
    effects.enter('literalAutolinkWww');
    // check라서 파싱한 `www.`는 버리고, 성공하면 도메인의 일부로 본다
    return effects.check(_wwwPrefix, effects.attempt(_domain, effects.attempt(_path, wwwAfter), nok), nok)(code);
  }

  return wwwStart;
}

State _tokenizeProtocolAutolink(TokenizeContext self, Effects effects, State ok, State nok) {
  var buffer = '';
  var seen = false;

  dynamic protocolAfter(int? code) {
    effects.exit('literalAutolinkHttp');
    effects.exit('literalAutolink');
    return ok(code);
  }

  dynamic afterProtocol(int? code) {
    return code == Codes.eof ||
            asciiControl(code) ||
            markdownLineEndingOrSpace(code) ||
            unicodeWhitespace(code) ||
            unicodePunctuation(code)
        ? nok(code)
        : effects.attempt(_domain, effects.attempt(_path, protocolAfter), nok)(code);
  }

  late State protocolSlashesInside;
  protocolSlashesInside = (int? code) {
    if (code == Codes.slash) {
      effects.consume(code);
      if (seen) return afterProtocol;
      seen = true;
      return protocolSlashesInside;
    }
    return nok(code);
  };

  late State protocolPrefixInside;
  protocolPrefixInside = (int? code) {
    // `5`는 `https` 길이
    if (asciiAlpha(code) && buffer.length < 5) {
      buffer += String.fromCharCode(code!);
      effects.consume(code);
      return protocolPrefixInside;
    }
    if (code == Codes.colon) {
      final protocol = buffer.toLowerCase();
      if (protocol == 'http' || protocol == 'https') {
        effects.consume(code);
        return protocolSlashesInside;
      }
    }
    return nok(code);
  };

  dynamic protocolStart(int? code) {
    if ((code == Codes.uppercaseH || code == Codes.lowercaseH) &&
        _previousProtocol(self, self.previous) &&
        !_previousUnbalanced(self.events)) {
      effects.enter('literalAutolink');
      effects.enter('literalAutolinkHttp');
      buffer += String.fromCharCode(code!);
      effects.consume(code);
      return protocolPrefixInside;
    }
    return nok(code);
  }

  return protocolStart;
}

State _tokenizeWwwPrefix(TokenizeContext self, Effects effects, State ok, State nok) {
  var size = 0;

  dynamic wwwPrefixAfter(int? code) => code == Codes.eof ? nok(code) : ok(code);

  late State wwwPrefixInside;
  wwwPrefixInside = (int? code) {
    if ((code == Codes.uppercaseW || code == Codes.lowercaseW) && size < 3) {
      size++;
      effects.consume(code);
      return wwwPrefixInside;
    }
    if (code == Codes.dot && size == 3) {
      effects.consume(code);
      return wwwPrefixAfter;
    }
    return nok(code);
  };

  return wwwPrefixInside;
}

State _tokenizeDomain(TokenizeContext self, Effects effects, State ok, State nok) {
  bool? underscoreInLastSegment;
  bool? underscoreInLastLastSegment;
  bool? seen;

  dynamic domainAfter(int? code) {
    if (underscoreInLastLastSegment == true || underscoreInLastSegment == true || seen != true) {
      return nok(code);
    }
    return ok(code);
  }

  late State domainInside;

  dynamic domainAtPunctuation(int? code) {
    if (code == Codes.underscore) {
      underscoreInLastSegment = true;
    } else {
      underscoreInLastLastSegment = underscoreInLastSegment;
      underscoreInLastSegment = null;
    }
    effects.consume(code);
    return domainInside;
  }

  domainInside = (int? code) {
    if (code == Codes.dot || code == Codes.underscore) {
      return effects.check(_trail, domainAfter, domainAtPunctuation)(code);
    }
    if (code == Codes.eof ||
        markdownLineEndingOrSpace(code) ||
        unicodeWhitespace(code) ||
        (code != Codes.dash && unicodePunctuation(code))) {
      return domainAfter(code);
    }
    seen = true;
    effects.consume(code);
    return domainInside;
  };

  return domainInside;
}

State _tokenizePath(TokenizeContext self, Effects effects, State ok, State nok) {
  var sizeOpen = 0;
  var sizeClose = 0;
  late State pathInside;

  dynamic pathAtPunctuation(int? code) {
    if (code == Codes.rightParenthesis) sizeClose++;
    effects.consume(code);
    return pathInside;
  }

  pathInside = (int? code) {
    if (code == Codes.leftParenthesis) {
      sizeOpen++;
      effects.consume(code);
      return pathInside;
    }
    if (code == Codes.rightParenthesis && sizeClose < sizeOpen) {
      return pathAtPunctuation(code);
    }
    if (code == Codes.exclamationMark ||
        code == Codes.quotationMark ||
        code == Codes.ampersand ||
        code == Codes.apostrophe ||
        code == Codes.rightParenthesis ||
        code == Codes.asterisk ||
        code == Codes.comma ||
        code == Codes.dot ||
        code == Codes.colon ||
        code == Codes.semicolon ||
        code == Codes.lessThan ||
        code == Codes.questionMark ||
        code == Codes.rightSquareBracket ||
        code == Codes.underscore ||
        code == Codes.tilde) {
      return effects.check(_trail, ok, pathAtPunctuation)(code);
    }
    if (code == Codes.eof || markdownLineEndingOrSpace(code) || unicodeWhitespace(code)) {
      return ok(code);
    }
    effects.consume(code);
    return pathInside;
  };

  return pathInside;
}

State _tokenizeTrail(TokenizeContext self, Effects effects, State ok, State nok) {
  late State trail;
  late State trailCharacterReferenceInside;

  dynamic trailBracketAfter(int? code) {
    if (code == Codes.eof ||
        code == Codes.leftParenthesis ||
        code == Codes.leftSquareBracket ||
        markdownLineEndingOrSpace(code) ||
        unicodeWhitespace(code)) {
      return ok(code);
    }
    return trail(code);
  }

  dynamic trailCharacterReferenceStart(int? code) => asciiAlpha(code) ? trailCharacterReferenceInside(code) : nok(code);

  trailCharacterReferenceInside = (int? code) {
    if (code == Codes.semicolon) {
      effects.consume(code);
      return trail;
    }
    if (asciiAlpha(code)) {
      effects.consume(code);
      return trailCharacterReferenceInside;
    }
    return nok(code);
  };

  trail = (int? code) {
    if (code == Codes.exclamationMark ||
        code == Codes.quotationMark ||
        code == Codes.apostrophe ||
        code == Codes.rightParenthesis ||
        code == Codes.asterisk ||
        code == Codes.comma ||
        code == Codes.dot ||
        code == Codes.colon ||
        code == Codes.semicolon ||
        code == Codes.questionMark ||
        code == Codes.underscore ||
        code == Codes.tilde) {
      effects.consume(code);
      return trail;
    }
    if (code == Codes.ampersand) {
      effects.consume(code);
      return trailCharacterReferenceStart;
    }
    if (code == Codes.rightSquareBracket) {
      effects.consume(code);
      return trailBracketAfter;
    }
    if (code == Codes.lessThan || code == Codes.eof || markdownLineEndingOrSpace(code) || unicodeWhitespace(code)) {
      return ok(code);
    }
    return nok(code);
  };

  return trail;
}

State _tokenizeEmailDomainDotTrail(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic after(int? code) => asciiAlphanumeric(code) ? nok(code) : ok(code);

  dynamic start(int? code) {
    effects.consume(code);
    return after;
  }

  return start;
}

bool _previousWww(TokenizeContext self, int? code) =>
    code == Codes.eof ||
    code == Codes.leftParenthesis ||
    code == Codes.asterisk ||
    code == Codes.underscore ||
    code == Codes.leftSquareBracket ||
    code == Codes.rightSquareBracket ||
    code == Codes.tilde ||
    markdownLineEndingOrSpace(code);

bool _previousProtocol(TokenizeContext self, int? code) => !asciiAlpha(code);

bool _previousEmail(TokenizeContext self, int? code) => !(code == Codes.slash || _gfmAtext(code));

bool _gfmAtext(int? code) =>
    code == Codes.plusSign || code == Codes.dash || code == Codes.dot || code == Codes.underscore || asciiAlphanumeric(code);

bool _previousUnbalanced(List<Event> events) {
  var index = events.length;
  var result = false;
  while (index-- > 0) {
    final token = events[index].token;
    if ((token.type == 'labelLink' || token.type == 'labelImage') && token.balanced != true) {
      result = true;
      break;
    }
    // 이미 지나온(앞에 짝 없는 괄호가 없다고 표시된) 토큰이면 멈춘다
    if (token.gfmAutolinkLiteralWalkedInto == true) {
      result = false;
      break;
    }
  }
  if (events.isNotEmpty && !result) {
    events.last.token.gfmAutolinkLiteralWalkedInto = true;
  }
  return result;
}
