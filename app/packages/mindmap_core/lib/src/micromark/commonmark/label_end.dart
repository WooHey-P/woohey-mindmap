// micromark-core-commonmark 2.0.4 dev/lib/label-end.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct labelEnd = Construct(
  name: 'labelEnd',
  resolveAll: _resolveAllLabelEnd,
  resolveTo: _resolveToLabelEnd,
  tokenize: _tokenizeLabelEnd,
);

const Construct _resourceConstruct = Construct(tokenize: _tokenizeResource);
const Construct _referenceFullConstruct = Construct(tokenize: _tokenizeReferenceFull);
const Construct _referenceCollapsedConstruct = Construct(tokenize: _tokenizeReferenceCollapsed);

List<Event> _resolveAllLabelEnd(List<Event> events, TokenizeContext context) {
  var index = -1;
  final newEvents = <Event>[];
  while (++index < events.length) {
    final token = events[index].token;
    newEvents.add(events[index]);
    if (token.type == Types.labelImage || token.type == Types.labelLink || token.type == Types.labelEnd) {
      // 시작 이벤트 하나만 남겨 이어지는 exit와 내부 표지는 건너뛴다
      final offset = token.type == Types.labelImage ? 4 : 2;
      token.type = Types.data;
      index += offset;
    }
  }
  if (events.length != newEvents.length) splice(events, 0, events.length, newEvents);
  return events;
}

List<Event> _resolveToLabelEnd(List<Event> events, TokenizeContext context) {
  var index = events.length;
  var offset = 0;
  int? open;
  int? close;

  // JS 진릿값: 0은 거짓
  while (index-- > 0) {
    final token = events[index].token;
    if (open != null && open != 0) {
      if (token.type == Types.link || (token.type == Types.labelLink && token.inactive == true)) break;
      if (events[index].kind == 'enter' && token.type == Types.labelLink) token.inactive = true;
    } else if (close != null && close != 0) {
      if (events[index].kind == 'enter' &&
          (token.type == Types.labelImage || token.type == Types.labelLink) &&
          token.balanced != true) {
        open = index;
        if (token.type != Types.labelLink) {
          offset = 2;
          break;
        }
      }
    } else if (token.type == Types.labelEnd) {
      close = index;
    }
  }

  final o = open!;
  final c = close!;
  final group = Token(type: events[o].token.type == Types.labelLink ? Types.link : Types.image)
    ..start = events[o].token.start.copy()
    ..end = events[events.length - 1].token.end!.copy();
  final label = Token(type: Types.label)
    ..start = events[o].token.start.copy()
    ..end = events[c].token.end!.copy();
  final text = Token(type: Types.labelText)
    ..start = events[o + offset + 2].token.end!.copy()
    ..end = events[c - 2].token.start.copy();

  var media = <Event>[Event('enter', group, context), Event('enter', label, context)];
  media = push(media, jsSlice(events, o + 1, o + offset + 3));
  media = push(media, [Event('enter', text, context)]);
  media = push(media, resolveAll(context.parser.hook('insideSpan')[null]!, jsSlice(events, o + offset + 4, c - 3), context));
  media = push(media, [Event('exit', text, context), events[c - 2], events[c - 1], Event('exit', label, context)]);
  media = push(media, jsSlice(events, c + 1));
  media = push(media, [Event('exit', group, context)]);
  splice(events, o, events.length, media);
  return events;
}

State _tokenizeLabelEnd(TokenizeContext self, Effects effects, State ok, State nok) {
  final labelStarts = self.labelStarts;
  Token? labelStart;
  var defined = false;

  if (labelStarts != null) {
    while (labelStarts.isNotEmpty && labelStarts[labelStarts.length - 1].balanced == true) {
      labelStarts.removeLast();
    }
    labelStart = labelStarts.isEmpty ? null : labelStarts[labelStarts.length - 1];
  }

  dynamic labelEndOk(int? code) {
    labelStarts!.removeLast();
    return ok(code);
  }

  dynamic labelEndNok(int? code) {
    labelStart!.balanced = true;
    return nok(code);
  }

  dynamic referenceNotFull(int? code) => effects.attempt(_referenceCollapsedConstruct, labelEndOk, labelEndNok)(code);

  dynamic after(int? code) {
    if (code == Codes.leftParenthesis) {
      return effects.attempt(_resourceConstruct, labelEndOk, defined ? labelEndOk : labelEndNok)(code);
    }
    if (code == Codes.leftSquareBracket) {
      return effects.attempt(_referenceFullConstruct, labelEndOk, defined ? referenceNotFull : labelEndNok)(code);
    }
    return defined ? labelEndOk(code) : labelEndNok(code);
  }

  dynamic start(int? code) {
    if (labelStart == null) return nok(code);
    if (labelStart.inactive == true) return labelEndNok(code);
    defined = self.parser.defined.contains(normalizeIdentifier(self.sliceSerialize(Token()
      ..start = labelStart.end!
      ..end = self.now())));
    effects.enter(Types.labelEnd);
    effects.enter(Types.labelMarker);
    effects.consume(code);
    effects.exit(Types.labelMarker);
    effects.exit(Types.labelEnd);
    return after;
  }

  return start;
}

State _tokenizeResource(TokenizeContext self, Effects effects, State ok, State nok) {
  late State resourceOpen;
  late State resourceBetween;
  late State resourceEnd;

  dynamic resourceBefore(int? code) =>
      markdownLineEndingOrSpace(code) ? factoryWhitespace(effects, resourceOpen)(code) : resourceOpen(code);

  dynamic resourceTitleAfter(int? code) =>
      markdownLineEndingOrSpace(code) ? factoryWhitespace(effects, resourceEnd)(code) : resourceEnd(code);

  dynamic resourceDestinationAfter(int? code) =>
      markdownLineEndingOrSpace(code) ? factoryWhitespace(effects, resourceBetween)(code) : resourceEnd(code);

  dynamic resourceDestinationMissing(int? code) => nok(code);

  resourceOpen = (int? code) {
    if (code == Codes.rightParenthesis) return resourceEnd(code);
    return factoryDestination(
      effects,
      resourceDestinationAfter,
      resourceDestinationMissing,
      Types.resourceDestination,
      Types.resourceDestinationLiteral,
      Types.resourceDestinationLiteralMarker,
      Types.resourceDestinationRaw,
      Types.resourceDestinationString,
      Constants.linkResourceDestinationBalanceMax,
    )(code);
  };

  resourceBetween = (int? code) {
    if (code == Codes.quotationMark || code == Codes.apostrophe || code == Codes.leftParenthesis) {
      return factoryTitle(effects, resourceTitleAfter, nok, Types.resourceTitle, Types.resourceTitleMarker, Types.resourceTitleString)(code);
    }
    return resourceEnd(code);
  };

  resourceEnd = (int? code) {
    if (code == Codes.rightParenthesis) {
      effects.enter(Types.resourceMarker);
      effects.consume(code);
      effects.exit(Types.resourceMarker);
      effects.exit(Types.resource);
      return ok;
    }
    return nok(code);
  };

  dynamic resourceStart(int? code) {
    effects.enter(Types.resource);
    effects.enter(Types.resourceMarker);
    effects.consume(code);
    effects.exit(Types.resourceMarker);
    return resourceBefore;
  }

  return resourceStart;
}

State _tokenizeReferenceFull(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic referenceFullAfter(int? code) {
    final s = self.sliceSerialize(self.events[self.events.length - 1].token);
    return self.parser.defined.contains(normalizeIdentifier(s.substring(1, s.length - 1))) ? ok(code) : nok(code);
  }

  dynamic referenceFullMissing(int? code) => nok(code);

  dynamic referenceFull(int? code) => factoryLabel(
        self,
        effects,
        referenceFullAfter,
        referenceFullMissing,
        Types.reference,
        Types.referenceMarker,
        Types.referenceString,
      )(code);

  return referenceFull;
}

State _tokenizeReferenceCollapsed(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic referenceCollapsedOpen(int? code) {
    if (code == Codes.rightSquareBracket) {
      effects.enter(Types.referenceMarker);
      effects.consume(code);
      effects.exit(Types.referenceMarker);
      effects.exit(Types.reference);
      return ok;
    }
    return nok(code);
  }

  dynamic referenceCollapsedStart(int? code) {
    effects.enter(Types.reference);
    effects.enter(Types.referenceMarker);
    effects.consume(code);
    effects.exit(Types.referenceMarker);
    return referenceCollapsedOpen;
  }

  return referenceCollapsedStart;
}
