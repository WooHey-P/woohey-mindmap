// micromark-core-commonmark 2.0.4 dev/lib/setext-underline.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct setextUnderline = Construct(name: 'setextUnderline', resolveTo: _resolveToSetextUnderline, tokenize: _tokenizeSetextUnderline);

List<Event> _resolveToSetextUnderline(List<Event> events, TokenizeContext context) {
  final editMap = EditMap();
  var index = events.length;
  int? content;
  int? text;
  int? definition;

  while (index-- > 0) {
    if (events[index].kind == 'enter') {
      if (events[index].token.type == Types.content) {
        content = index;
        break;
      }
      if (events[index].token.type == Types.paragraph) text = index;
    } else {
      if (events[index].token.type == Types.content) editMap.add(index, 1, []);
      // JS `!definition`: 0도 거짓
      if ((definition == null || definition == 0) && events[index].token.type == Types.definition) definition = index;
    }
  }

  final heading = Token(type: Types.setextHeading)
    ..start = events[content!].token.start.copy()
    ..end = events.last.token.end!.copy();

  events[text!].token.type = Types.setextHeadingText;

  if (definition != null && definition != 0) {
    editMap.add(text, 0, [Event('enter', heading, context)]);
    editMap.add(definition + 1, 0, [Event('exit', events[content].token, context)]);
    events[content].token.end = events[definition].token.end!.copy();
  } else {
    events[content].token = heading;
  }

  editMap.add(events.length, 0, [Event('exit', heading, context)]);
  editMap.consume(events);
  return events;
}

State _tokenizeSetextUnderline(TokenizeContext self, Effects effects, State ok, State nok) {
  int? marker;
  late State inside;

  dynamic after(int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.setextHeadingLine);
      return ok(code);
    }
    return nok(code);
  }

  dynamic before(int? code) {
    effects.enter(Types.setextHeadingLineSequence);
    return inside(code);
  }

  inside = (int? code) {
    if (code == marker) {
      effects.consume(code);
      return inside;
    }
    effects.exit(Types.setextHeadingLineSequence);
    return markdownSpace(code) ? factorySpace(effects, after, Types.lineSuffix)(code) : after(code);
  };

  dynamic start(int? code) {
    var index = self.events.length;
    var paragraph = false;
    while (index-- > 0) {
      final type = self.events[index].token.type;
      if (type != Types.lineEnding && type != Types.linePrefix && type != Types.content) {
        paragraph = type == Types.paragraph;
        break;
      }
    }
    if (self.parser.lazy[self.now().line] != true && (self.interrupt == true || paragraph)) {
      effects.enter(Types.setextHeadingLine);
      marker = code;
      return before(code);
    }
    return nok(code);
  }

  return start;
}
