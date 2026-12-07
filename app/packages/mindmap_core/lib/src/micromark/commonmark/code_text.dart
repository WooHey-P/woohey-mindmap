// micromark-core-commonmark 2.0.4 dev/lib/code-text.js 포팅
import '../core.dart';
import '../symbols.dart';

const Construct codeText = Construct(name: 'codeText', previous: _previous, resolve: _resolveCodeText, tokenize: _tokenizeCodeText);

List<Event> _resolveCodeText(List<Event> events, TokenizeContext context) {
  var tailExitIndex = events.length - 4;
  var headEnterIndex = 3;
  int index;
  int? enter;

  if ((events[headEnterIndex].token.type == Types.lineEnding || events[headEnterIndex].token.type == 'space') &&
      (events[tailExitIndex].token.type == Types.lineEnding || events[tailExitIndex].token.type == 'space')) {
    index = headEnterIndex;
    while (++index < tailExitIndex) {
      if (events[index].token.type == Types.codeTextData) {
        events[headEnterIndex].token.type = Types.codeTextPadding;
        events[tailExitIndex].token.type = Types.codeTextPadding;
        headEnterIndex += 2;
        tailExitIndex -= 2;
        break;
      }
    }
  }

  index = headEnterIndex - 1;
  tailExitIndex++;
  while (++index <= tailExitIndex) {
    if (enter == null) {
      if (index != tailExitIndex && events[index].token.type != Types.lineEnding) enter = index;
    } else if (index == tailExitIndex || events[index].token.type == Types.lineEnding) {
      events[enter].token.type = Types.codeTextData;
      if (index != enter + 2) {
        events[enter].token.end = events[index - 1].token.end;
        events.removeRange(enter + 2, index);
        tailExitIndex -= index - enter - 2;
        index = enter + 2;
      }
      enter = null;
    }
  }
  return events;
}

bool _previous(TokenizeContext self, int? code) =>
    code != Codes.graveAccent || self.events[self.events.length - 1].token.type == Types.characterEscape;

State _tokenizeCodeText(TokenizeContext self, Effects effects, State ok, State nok) {
  var sizeOpen = 0;
  late int size;
  late Token token;
  late State sequenceOpen;
  late State between;
  late State data;
  late State sequenceClose;

  sequenceOpen = (int? code) {
    if (code == Codes.graveAccent) {
      effects.consume(code);
      sizeOpen++;
      return sequenceOpen;
    }
    effects.exit(Types.codeTextSequence);
    return between(code);
  };

  between = (int? code) {
    if (code == Codes.eof) return nok(code);
    if (code == Codes.space) {
      effects.enter('space');
      effects.consume(code);
      effects.exit('space');
      return between;
    }
    if (code == Codes.graveAccent) {
      token = effects.enter(Types.codeTextSequence);
      size = 0;
      return sequenceClose(code);
    }
    if (markdownLineEnding(code)) {
      effects.enter(Types.lineEnding);
      effects.consume(code);
      effects.exit(Types.lineEnding);
      return between;
    }
    effects.enter(Types.codeTextData);
    return data(code);
  };

  data = (int? code) {
    if (code == Codes.eof || code == Codes.space || code == Codes.graveAccent || markdownLineEnding(code)) {
      effects.exit(Types.codeTextData);
      return between(code);
    }
    effects.consume(code);
    return data;
  };

  sequenceClose = (int? code) {
    if (code == Codes.graveAccent) {
      effects.consume(code);
      size++;
      return sequenceClose;
    }
    if (size == sizeOpen) {
      effects.exit(Types.codeTextSequence);
      effects.exit(Types.codeText);
      return ok(code);
    }
    token.type = Types.codeTextData;
    return data(code);
  };

  dynamic start(int? code) {
    effects.enter(Types.codeText);
    effects.enter(Types.codeTextSequence);
    return sequenceOpen(code);
  }

  return start;
}
