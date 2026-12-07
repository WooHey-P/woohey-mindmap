// micromark-extension-gfm-task-list-item 2.1.0 dev/lib/syntax.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';

const Construct _tasklistCheck = Construct(name: 'tasklistCheck', tokenize: _tokenizeTasklistCheck);
const Construct _spaceThenNonSpace = Construct(tokenize: _spaceThenNonSpaceTokenize);

Map<String, Map<int?, Object>> gfmTaskListItem() => {
      'text': {Codes.leftSquareBracket: _tasklistCheck},
    };

State _tokenizeTasklistCheck(TokenizeContext self, Effects effects, State ok, State nok) {
  dynamic after(int? code) {
    // 문단 안 줄 끝이면 뒤에 다른 것이 있다
    if (markdownLineEnding(code)) return ok(code);
    // 공백·탭이면 그 뒤를 본다
    if (markdownSpace(code)) return effects.check(_spaceThenNonSpace, ok, nok)(code);
    // EOF나 공백 아닌 글자는 둘 다 안 된다
    return nok(code);
  }

  dynamic close(int? code) {
    if (code == Codes.rightSquareBracket) {
      effects.enter('taskListCheckMarker');
      effects.consume(code);
      effects.exit('taskListCheckMarker');
      effects.exit('taskListCheck');
      return after;
    }
    return nok(code);
  }

  dynamic inside(int? code) {
    // GH 파일 동작에 맞춘다(댓글 동작은 markdownSpace)
    if (markdownLineEndingOrSpace(code)) {
      effects.enter('taskListCheckValueUnchecked');
      effects.consume(code);
      effects.exit('taskListCheckValueUnchecked');
      return close;
    }
    if (code == Codes.uppercaseX || code == Codes.lowercaseX) {
      effects.enter('taskListCheckValueChecked');
      effects.consume(code);
      effects.exit('taskListCheckValueChecked');
      return close;
    }
    return nok(code);
  }

  dynamic open(int? code) {
    assert(code == Codes.leftSquareBracket, 'expected `[`');
    if (self.previous != Codes.eof || self.gfmTasklistFirstContentOfListItem != true) return nok(code);
    effects.enter('taskListCheck');
    effects.enter('taskListCheckMarker');
    effects.consume(code);
    effects.exit('taskListCheckMarker');
    return inside;
  }

  return open;
}

State _spaceThenNonSpaceTokenize(TokenizeContext self, Effects effects, State ok, State nok) {
  // EOF면 아무것도 없으니 실패, 그 밖은 성공
  dynamic after(int? code) => code == Codes.eof ? nok(code) : ok(code);
  return factorySpace(effects, after, Types.whitespace);
}
