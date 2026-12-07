// micromark-extension-gfm-strikethrough 2.1.0 dev/lib/syntax.js 포팅
import '../core.dart';
import '../symbols.dart';

/// `singleTilde`: null이면 true(remark-gfm은 `{}`를 넘긴다)
Map<String, Map<int?, Object>> gfmStrikethrough({bool? singleTilde}) {
  final single = singleTilde ?? true;

  List<Event> resolveAllStrikethrough(List<Event> events, TokenizeContext context) {
    var index = -1;

    // 모든 이벤트를 돈다
    while (++index < events.length) {
      // 닫을 수 있는 토큰 찾기
      if (events[index].kind == 'enter' &&
          events[index].token.type == 'strikethroughSequenceTemporary' &&
          events[index].token.close == true) {
        var open = index;

        // 뒤로 걸으며 여는 토큰 찾기
        while (open-- > 0) {
          if (events[open].kind == 'exit' &&
              events[open].token.type == 'strikethroughSequenceTemporary' &&
              events[open].token.open == true &&
              // 길이가 같으면
              events[index].token.end!.offset - events[index].token.start.offset ==
                  events[open].token.end!.offset - events[open].token.start.offset) {
            events[index].token.type = 'strikethroughSequence';
            events[open].token.type = 'strikethroughSequence';

            final strikethrough = Token(type: 'strikethrough')
              ..start = events[open].token.start.copy()
              ..end = events[index].token.end!.copy();
            final text = Token(type: 'strikethroughText')
              ..start = events[open].token.end!.copy()
              ..end = events[index].token.start.copy();

            // 여는 쪽
            final nextEvents = <Event>[
              Event('enter', strikethrough, context),
              Event('enter', events[open].token, context),
              Event('exit', events[open].token, context),
              Event('enter', text, context),
            ];

            final insideSpan = context.parser.constructs['insideSpan']?[null];
            if (insideSpan != null) {
              // 사이
              splice(nextEvents, nextEvents.length, 0, resolveAll(insideSpan, jsSlice(events, open + 1, index), context));
            }

            // 닫는 쪽
            splice(nextEvents, nextEvents.length, 0, [
              Event('exit', text, context),
              Event('enter', events[index].token, context),
              Event('exit', events[index].token, context),
              Event('exit', strikethrough, context),
            ]);

            splice(events, open - 1, index - open + 3, nextEvents);

            index = open + nextEvents.length - 2;
            break;
          }
        }
      }
    }

    index = -1;
    while (++index < events.length) {
      if (events[index].token.type == 'strikethroughSequenceTemporary') {
        events[index].token.type = Types.data;
      }
    }

    return events;
  }

  State tokenizeStrikethrough(TokenizeContext self, Effects effects, State ok, State nok) {
    final previous = self.previous;
    final events = self.events;
    var size = 0;
    late State more;

    dynamic start(int? code) {
      assert(code == Codes.tilde, 'expected `~`');
      if (previous == Codes.tilde && events[events.length - 1].token.type != Types.characterEscape) {
        return nok(code);
      }
      effects.enter('strikethroughSequenceTemporary');
      return more(code);
    }

    more = (int? code) {
      final before = classifyCharacter(previous);
      if (code == Codes.tilde) {
        // 세 번째 표시면 끝
        if (size > 1) return nok(code);
        effects.consume(code);
        size++;
        return more;
      }
      if (size < 2 && !single) return nok(code);
      final token = effects.exit('strikethroughSequenceTemporary');
      final after = classifyCharacter(code);
      token.open = after == null || (after == Constants.attentionSideAfter && before != null);
      token.close = before == null || (before == Constants.attentionSideAfter && after != null);
      return ok(code);
    };

    return start;
  }

  final tokenizer = Construct(name: 'strikethrough', tokenize: tokenizeStrikethrough, resolveAll: resolveAllStrikethrough);

  return {
    'text': {Codes.tilde: tokenizer},
    'insideSpan': {
      null: <Object>[tokenizer],
    },
    'attentionMarkers': {
      null: <Object>[Codes.tilde],
    },
  };
}
