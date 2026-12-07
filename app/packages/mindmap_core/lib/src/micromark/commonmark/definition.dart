// micromark-core-commonmark 2.0.4 dev/lib/definition.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct definition = Construct(name: 'definition', tokenize: _tokenizeDefinition);

const Construct _titleBefore = Construct(partial: true, tokenize: _tokenizeTitleBefore);

State _tokenizeDefinition(TokenizeContext self, Effects effects, State ok, State nok) {
  late String identifier;
  late State labelAfter;
  late State markerAfter;
  late State destinationBefore;
  late State destinationAfter;
  late State after;
  late State afterWhitespace;

  dynamic before(int? code) => factoryLabel(
        self,
        effects,
        labelAfter,
        nok,
        Types.definitionLabel,
        Types.definitionLabelMarker,
        Types.definitionLabelString,
      )(code);

  dynamic start(int? code) {
    effects.enter(Types.definition);
    return before(code);
  }

  labelAfter = (int? code) {
    final label = self.sliceSerialize(self.events.last.token);
    identifier = normalizeIdentifier(label.substring(1, label.length - 1));
    if (code == Codes.colon) {
      effects.enter(Types.definitionMarker);
      effects.consume(code);
      effects.exit(Types.definitionMarker);
      return markerAfter;
    }
    return nok(code);
  };

  markerAfter = (int? code) =>
      markdownLineEndingOrSpace(code) ? factoryWhitespace(effects, destinationBefore)(code) : destinationBefore(code);

  destinationBefore = (int? code) => factoryDestination(
        effects,
        destinationAfter,
        nok,
        Types.definitionDestination,
        Types.definitionDestinationLiteral,
        Types.definitionDestinationLiteralMarker,
        Types.definitionDestinationRaw,
        Types.definitionDestinationString,
      )(code);

  destinationAfter = (int? code) => effects.attempt(_titleBefore, after, after)(code);

  after = (int? code) => markdownSpace(code) ? factorySpace(effects, afterWhitespace, Types.whitespace)(code) : afterWhitespace(code);

  afterWhitespace = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.definition);
      self.parser.defined.add(identifier);
      return ok(code);
    }
    return nok(code);
  };

  return start;
}

State _tokenizeTitleBefore(TokenizeContext self, Effects effects, State ok, State nok) {
  late State beforeMarker;
  late State titleAfter;
  late State titleAfterOptionalWhitespace;

  dynamic titleBefore(int? code) => markdownLineEndingOrSpace(code) ? factoryWhitespace(effects, beforeMarker)(code) : nok(code);

  beforeMarker = (int? code) => factoryTitle(
        effects,
        titleAfter,
        nok,
        Types.definitionTitle,
        Types.definitionTitleMarker,
        Types.definitionTitleString,
      )(code);

  titleAfter = (int? code) =>
      markdownSpace(code) ? factorySpace(effects, titleAfterOptionalWhitespace, Types.whitespace)(code) : titleAfterOptionalWhitespace(code);

  titleAfterOptionalWhitespace = (int? code) => code == Codes.eof || markdownLineEnding(code) ? ok(code) : nok(code);

  return titleBefore;
}
