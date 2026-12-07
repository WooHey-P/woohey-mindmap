// micromark-core-commonmark 2.0.4 dev/lib/attention.js 포팅
import '../core.dart';
import '../symbols.dart';

const Construct attention = Construct(name: 'attention', resolveAll: _resolveAllAttention, tokenize: _tokenizeAttention);

/// JS `str.charCodeAt(0)`: 빈 문자열은 NaN이라 어떤 값과도 같지 않다
bool _sameFirstCode(String a, String b) => a.isNotEmpty && b.isNotEmpty && a.codeUnitAt(0) == b.codeUnitAt(0);

int _size(Token t) => t.end!.offset - t.start.offset;

List<Event> _resolveAllAttention(List<Event> events, TokenizeContext context) {
  var index = -1;
  List<Event> nextEvents;

  while (++index < events.length) {
    if (events[index].kind == 'enter' && events[index].token.type == 'attentionSequence' && events[index].token.close == true) {
      var open = index;
      while (open-- > 0) {
        if (events[open].kind == 'exit' &&
            events[open].token.type == 'attentionSequence' &&
            events[open].token.open == true &&
            _sameFirstCode(context.sliceSerialize(events[open].token), context.sliceSerialize(events[index].token))) {
          if ((events[open].token.close == true || events[index].token.open == true) &&
              _size(events[index].token) % 3 != 0 &&
              (_size(events[open].token) + _size(events[index].token)) % 3 == 0) {
            continue;
          }

          final use = _size(events[open].token) > 1 && _size(events[index].token) > 1 ? 2 : 1;
          final start = events[open].token.end!.copy();
          final end = events[index].token.start.copy();
          _movePoint(start, -use);
          _movePoint(end, use);

          final openingSequence = Token(type: use > 1 ? Types.strongSequence : Types.emphasisSequence)
            ..start = start
            ..end = events[open].token.end!.copy();
          final closingSequence = Token(type: use > 1 ? Types.strongSequence : Types.emphasisSequence)
            ..start = events[index].token.start.copy()
            ..end = end;
          final text = Token(type: use > 1 ? Types.strongText : Types.emphasisText)
            ..start = events[open].token.end!.copy()
            ..end = events[index].token.start.copy();
          final group = Token(type: use > 1 ? Types.strong : Types.emphasis)
            ..start = openingSequence.start.copy()
            ..end = closingSequence.end!.copy();

          events[open].token.end = openingSequence.start.copy();
          events[index].token.start = closingSequence.end!.copy();

          nextEvents = [];

          if (_size(events[open].token) != 0) {
            nextEvents = push(nextEvents, [Event('enter', events[open].token, context), Event('exit', events[open].token, context)]);
          }

          nextEvents = push(nextEvents, [
            Event('enter', group, context),
            Event('enter', openingSequence, context),
            Event('exit', openingSequence, context),
            Event('enter', text, context),
          ]);

          nextEvents = push(nextEvents, resolveAll(context.parser.hook('insideSpan')[null]!, jsSlice(events, open + 1, index), context));

          nextEvents = push(nextEvents, [
            Event('exit', text, context),
            Event('enter', closingSequence, context),
            Event('exit', closingSequence, context),
            Event('exit', group, context),
          ]);

          var offset = 0;
          if (_size(events[index].token) != 0) {
            offset = 2;
            nextEvents = push(nextEvents, [Event('enter', events[index].token, context), Event('exit', events[index].token, context)]);
          }

          splice(events, open - 1, index - open + 3, nextEvents);

          index = open + nextEvents.length - offset - 2;
          break;
        }
      }
    }
  }

  index = -1;
  while (++index < events.length) {
    if (events[index].token.type == 'attentionSequence') events[index].token.type = 'data';
  }

  return events;
}

State _tokenizeAttention(TokenizeContext self, Effects effects, State ok, State nok) {
  final attentionMarkers = self.parser.hook('attentionMarkers')[null]!;
  final previous = self.previous;
  final before = classifyCharacter(previous);
  int? marker;
  late State inside;

  inside = (int? code) {
    if (code == marker) {
      effects.consume(code);
      return inside;
    }

    final token = effects.exit('attentionSequence');
    final after = classifyCharacter(code);

    final open = after == null ||
        (after == Constants.characterGroupPunctuation && before != null) ||
        (attentionMarkers.contains(code) && code != Codes.asterisk && code != Codes.underscore);
    final close = before == null ||
        (before == Constants.characterGroupPunctuation && after != null) ||
        (attentionMarkers.contains(previous) && previous != Codes.asterisk && previous != Codes.underscore);

    token.open = marker == Codes.asterisk ? open : open && (before != null || !close);
    token.close = marker == Codes.asterisk ? close : close && (after != null || !open);
    return ok(code);
  };

  dynamic start(int? code) {
    marker = code;
    effects.enter('attentionSequence');
    return inside(code);
  }

  return start;
}

void _movePoint(Point point, int offset) {
  point.column += offset;
  point.offset += offset;
  point.bufferIndex += offset;
}
