// micromark-core-commonmark 2.0.4 dev/lib/list.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';
import 'blank_line.dart';
import 'thematic_break.dart';

const Construct list = Construct(
  continuation: Construct(tokenize: _tokenizeListContinuation),
  exit: _tokenizeListEnd,
  name: 'list',
  tokenize: _tokenizeListStart,
);

const Construct _listItemPrefixWhitespaceConstruct = Construct(partial: true, tokenize: _tokenizeListItemPrefixWhitespace);

const Construct _indentConstruct = Construct(partial: true, tokenize: _tokenizeIndent);

bool _disableCodeIndented(TokenizeContext self) => (self.parser.hook('disable')[null] ?? const []).contains('codeIndented');

State _tokenizeListStart(TokenizeContext self, Effects effects, State ok, State nok) {
  final tail = self.events.isEmpty ? null : self.events.last;
  var initialSize = tail != null && tail.token.type == Types.linePrefix ? tail.context.sliceSerialize(tail.token, true).length : 0;
  var size = 0;
  late State inside;

  dynamic endOfPrefix(int? code) {
    self.containerState!.size = initialSize + self.sliceSerialize(effects.exit(Types.listItemPrefix), true).length;
    return ok(code);
  }

  dynamic onBlank(int? code) {
    self.containerState!.initialBlankLine = true;
    initialSize++;
    return endOfPrefix(code);
  }

  dynamic otherPrefix(int? code) {
    if (markdownSpace(code)) {
      effects.enter(Types.listItemPrefixWhitespace);
      effects.consume(code);
      effects.exit(Types.listItemPrefixWhitespace);
      return endOfPrefix;
    }
    return nok(code);
  }

  dynamic atMarker(int? code) {
    effects.enter(Types.listItemMarker);
    effects.consume(code);
    effects.exit(Types.listItemMarker);
    self.containerState!.marker = self.containerState!.marker ?? code;
    return effects.check(
      blankLine,
      self.interrupt == true ? nok : onBlank,
      effects.attempt(_listItemPrefixWhitespaceConstruct, endOfPrefix, otherPrefix),
    );
  }

  dynamic start(int? code) {
    final state = self.containerState!;
    final kind = state.type ??
        (code == Codes.asterisk || code == Codes.plusSign || code == Codes.dash ? Types.listUnordered : Types.listOrdered);

    if (kind == Types.listUnordered ? state.marker == null || code == state.marker : asciiDigit(code)) {
      if (state.type == null) {
        state.type = kind;
        effects.enter(kind, Token(container: true));
      }

      if (kind == Types.listUnordered) {
        effects.enter(Types.listItemPrefix);
        return code == Codes.asterisk || code == Codes.dash ? effects.check(thematicBreak, nok, atMarker)(code) : atMarker(code);
      }

      if (self.interrupt != true || code == Codes.digit1) {
        effects.enter(Types.listItemPrefix);
        effects.enter(Types.listItemValue);
        return inside(code);
      }
    }

    return nok(code);
  }

  inside = (int? code) {
    if (asciiDigit(code) && ++size < Constants.listItemValueSizeMax) {
      effects.consume(code);
      return inside;
    }
    final marker = self.containerState!.marker;
    if ((self.interrupt != true || size < 2) &&
        (marker != null ? code == marker : code == Codes.rightParenthesis || code == Codes.dot)) {
      effects.exit(Types.listItemValue);
      return atMarker(code);
    }
    return nok(code);
  };

  return start;
}

State _tokenizeListContinuation(TokenizeContext self, Effects effects, State ok, State nok) {
  self.containerState!.closeFlow = null;

  dynamic onBlank(int? code) {
    final state = self.containerState!;
    state.furtherBlankLines = state.furtherBlankLines == true ? true : state.initialBlankLine;
    return factorySpace(effects, ok, Types.listItemIndent, state.size! + 1)(code);
  }

  dynamic notInCurrentItem(int? code) {
    self.containerState!.closeFlow = true;
    self.interrupt = null;
    return factorySpace(
      effects,
      effects.attempt(list, ok, nok),
      Types.linePrefix,
      _disableCodeIndented(self) ? null : Constants.tabSize,
    )(code);
  }

  dynamic notBlank(int? code) {
    final state = self.containerState!;
    if (state.furtherBlankLines == true || !markdownSpace(code)) {
      state.furtherBlankLines = null;
      state.initialBlankLine = null;
      return notInCurrentItem(code);
    }
    state.furtherBlankLines = null;
    state.initialBlankLine = null;
    return effects.attempt(_indentConstruct, ok, notInCurrentItem)(code);
  }

  return effects.check(blankLine, onBlank, notBlank);
}

State _tokenizeIndent(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic afterPrefix(int? code) {
    final tail = self.events.isEmpty ? null : self.events.last;
    return tail != null &&
            tail.token.type == Types.listItemIndent &&
            tail.context.sliceSerialize(tail.token, true).length == self.containerState!.size
        ? ok(code)
        : nok(code);
  }

  return factorySpace(effects, afterPrefix, Types.listItemIndent, self.containerState!.size! + 1);
}

void _tokenizeListEnd(TokenizeContext self, Effects effects) {
  effects.exit(self.containerState!.type!);
}

State _tokenizeListItemPrefixWhitespace(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic afterPrefix(int? code) {
    final tail = self.events.isEmpty ? null : self.events.last;
    return !markdownSpace(code) && tail != null && tail.token.type == Types.listItemPrefixWhitespace ? ok(code) : nok(code);
  }

  return factorySpace(effects, afterPrefix, Types.listItemPrefixWhitespace, _disableCodeIndented(self) ? null : Constants.tabSize + 1);
}
