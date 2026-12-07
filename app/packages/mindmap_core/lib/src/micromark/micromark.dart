// micromark 진입점: 텍스트 → 후처리까지 끝난 이벤트 열(remark-parse·remark-gfm·remark-frontmatter(['yaml','toml'])와 같은 확장 순서)
import 'constructs.dart';
import 'core.dart';
import 'ext/frontmatter.dart';
import 'ext/gfm.dart';
import 'initialize.dart';

export 'core.dart' show Event, Token, Point, TokenizeContext, ParseContext;

ParseContext remarkParser() => createParser([defaultConstructs, gfm(), frontmatter(['yaml', 'toml'])]);

List<Event> micromarkEvents(String value, [ParseContext? parser]) =>
    postprocess((parser ?? remarkParser()).document().write(preprocess(value)));
