// micromark 4.0.3 lib/constructs.js — 기본 구문 표(확장 하나로 combineExtensions에 넣는다)
import 'commonmark/attention.dart';
import 'commonmark/autolink.dart';
import 'commonmark/block_quote.dart';
import 'commonmark/character_escape.dart';
import 'commonmark/character_reference.dart';
import 'commonmark/code_fenced.dart';
import 'commonmark/code_indented.dart';
import 'commonmark/code_text.dart';
import 'commonmark/definition.dart';
import 'commonmark/hard_break_escape.dart';
import 'commonmark/heading_atx.dart';
import 'commonmark/html_flow.dart';
import 'commonmark/html_text.dart';
import 'commonmark/label_end.dart';
import 'commonmark/label_start_image.dart';
import 'commonmark/label_start_link.dart';
import 'commonmark/line_ending.dart';
import 'commonmark/list.dart';
import 'commonmark/setext_underline.dart';
import 'commonmark/thematic_break.dart';
import 'initialize.dart' show textResolver;
import 'symbols.dart';

final Map<String, Map<int?, Object>> defaultConstructs = {
  'document': {
    Codes.asterisk: list,
    Codes.plusSign: list,
    Codes.dash: list,
    Codes.digit0: list,
    Codes.digit1: list,
    Codes.digit2: list,
    Codes.digit3: list,
    Codes.digit4: list,
    Codes.digit5: list,
    Codes.digit6: list,
    Codes.digit7: list,
    Codes.digit8: list,
    Codes.digit9: list,
    Codes.greaterThan: blockQuote,
  },
  'contentInitial': {Codes.leftSquareBracket: definition},
  'flowInitial': {Codes.horizontalTab: codeIndented, Codes.virtualSpace: codeIndented, Codes.space: codeIndented},
  'flow': {
    Codes.numberSign: headingAtx,
    Codes.asterisk: thematicBreak,
    Codes.dash: [setextUnderline, thematicBreak],
    Codes.lessThan: htmlFlow,
    Codes.equalsTo: setextUnderline,
    Codes.underscore: thematicBreak,
    Codes.graveAccent: codeFenced,
    Codes.tilde: codeFenced,
  },
  'string': {Codes.ampersand: characterReference, Codes.backslash: characterEscape},
  'text': {
    Codes.carriageReturn: lineEnding,
    Codes.lineFeed: lineEnding,
    Codes.carriageReturnLineFeed: lineEnding,
    Codes.exclamationMark: labelStartImage,
    Codes.ampersand: characterReference,
    Codes.asterisk: attention,
    Codes.lessThan: [autolink, htmlText],
    Codes.leftSquareBracket: labelStartLink,
    Codes.backslash: [hardBreakEscape, characterEscape],
    Codes.rightSquareBracket: labelEnd,
    Codes.underscore: attention,
    Codes.graveAccent: codeText,
  },
  'insideSpan': {null: [attention, textResolver]},
  'attentionMarkers': {null: <Object>[Codes.asterisk, Codes.underscore]},
  'disable': {null: <Object>[]},
};
