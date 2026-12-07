// micromark-core-commonmark 2.0.4 dev/lib/code-fenced.js 포팅
import '../core.dart';
import '../factories.dart';
import '../symbols.dart';
import 'partial_non_lazy_continuation.dart';

const Construct codeFenced = Construct(concrete: true, name: 'codeFenced', tokenize: _tokenizeCodeFenced);

State _tokenizeCodeFenced(TokenizeContext self, Effects effects, State ok, State nok) {
  var initialPrefix = 0;
  var sizeOpen = 0;
  int? marker;

  late State sequenceOpen;
  late State infoBefore;
  late State info;
  late State metaBefore;
  late State meta;
  late State atNonLazyBreak;
  late State contentBefore;
  late State contentStart;
  late State beforeContentChunk;
  late State contentChunk;
  late State after;

  State tokenizeCloseStart(TokenizeContext closeSelf, Effects effects, State ok, State nok) {
    var size = 0;
    late State start;
    late State beforeSequenceClose;
    late State sequenceClose;
    late State sequenceCloseAfter;

    dynamic startBefore(int? code) {
      effects.enter(Types.lineEnding);
      effects.consume(code);
      effects.exit(Types.lineEnding);
      return start;
    }

    // JS 클로저는 바깥 `self`를 쓴다
    start = (int? code) {
      effects.enter(Types.codeFencedFence);
      return markdownSpace(code)
          ? factorySpace(
              effects,
              beforeSequenceClose,
              Types.linePrefix,
              (self.parser.hook('disable')[null] ?? const []).contains('codeIndented') ? null : Constants.tabSize,
            )(code)
          : beforeSequenceClose(code);
    };

    beforeSequenceClose = (int? code) {
      if (code == marker) {
        effects.enter(Types.codeFencedFenceSequence);
        return sequenceClose(code);
      }
      return nok(code);
    };

    sequenceClose = (int? code) {
      if (code == marker) {
        size++;
        effects.consume(code);
        return sequenceClose;
      }
      if (size >= sizeOpen) {
        effects.exit(Types.codeFencedFenceSequence);
        return markdownSpace(code) ? factorySpace(effects, sequenceCloseAfter, Types.whitespace)(code) : sequenceCloseAfter(code);
      }
      return nok(code);
    };

    sequenceCloseAfter = (int? code) {
      if (code == Codes.eof || markdownLineEnding(code)) {
        effects.exit(Types.codeFencedFence);
        return ok(code);
      }
      return nok(code);
    };

    return startBefore;
  }

  final closeStart = Construct(partial: true, tokenize: tokenizeCloseStart);

  dynamic beforeSequenceOpen(int? code) {
    final tail = self.events.isEmpty ? null : self.events.last;
    initialPrefix = tail != null && tail.token.type == Types.linePrefix ? tail.context.sliceSerialize(tail.token, true).length : 0;
    marker = code;
    effects.enter(Types.codeFenced);
    effects.enter(Types.codeFencedFence);
    effects.enter(Types.codeFencedFenceSequence);
    return sequenceOpen(code);
  }

  dynamic start(int? code) => beforeSequenceOpen(code);

  sequenceOpen = (int? code) {
    if (code == marker) {
      sizeOpen++;
      effects.consume(code);
      return sequenceOpen;
    }
    if (sizeOpen < Constants.codeFencedSequenceSizeMin) return nok(code);
    effects.exit(Types.codeFencedFenceSequence);
    return markdownSpace(code) ? factorySpace(effects, infoBefore, Types.whitespace)(code) : infoBefore(code);
  };

  infoBefore = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.codeFencedFence);
      return self.interrupt == true ? ok(code) : effects.check(nonLazyContinuation, atNonLazyBreak, after)(code);
    }
    effects.enter(Types.codeFencedFenceInfo);
    effects.enter(Types.chunkString, Token(contentType: Constants.contentTypeString));
    return info(code);
  };

  info = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.chunkString);
      effects.exit(Types.codeFencedFenceInfo);
      return infoBefore(code);
    }
    if (markdownSpace(code)) {
      effects.exit(Types.chunkString);
      effects.exit(Types.codeFencedFenceInfo);
      return factorySpace(effects, metaBefore, Types.whitespace)(code);
    }
    if (code == Codes.graveAccent && code == marker) return nok(code);
    effects.consume(code);
    return info;
  };

  metaBefore = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) return infoBefore(code);
    effects.enter(Types.codeFencedFenceMeta);
    effects.enter(Types.chunkString, Token(contentType: Constants.contentTypeString));
    return meta(code);
  };

  meta = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.chunkString);
      effects.exit(Types.codeFencedFenceMeta);
      return infoBefore(code);
    }
    if (code == Codes.graveAccent && code == marker) return nok(code);
    effects.consume(code);
    return meta;
  };

  atNonLazyBreak = (int? code) => effects.attempt(closeStart, after, contentBefore)(code);

  contentBefore = (int? code) {
    effects.enter(Types.lineEnding);
    effects.consume(code);
    effects.exit(Types.lineEnding);
    return contentStart;
  };

  contentStart = (int? code) => initialPrefix > 0 && markdownSpace(code)
      ? factorySpace(effects, beforeContentChunk, Types.linePrefix, initialPrefix + 1)(code)
      : beforeContentChunk(code);

  beforeContentChunk = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) {
      return effects.check(nonLazyContinuation, atNonLazyBreak, after)(code);
    }
    effects.enter(Types.codeFlowValue);
    return contentChunk(code);
  };

  contentChunk = (int? code) {
    if (code == Codes.eof || markdownLineEnding(code)) {
      effects.exit(Types.codeFlowValue);
      return beforeContentChunk(code);
    }
    effects.consume(code);
    return contentChunk;
  };

  after = (int? code) {
    effects.exit(Types.codeFenced);
    return ok(code);
  };

  return start;
}
