// micromark-extension-frontmatter 2.0.0 dev/lib/syntax.js + to-matters.js 포팅
import '../core.dart';
import '../symbols.dart';

/// to-matters.js Info: 여는·닫는 열이 다를 때
typedef MatterInfo = ({String open, String close});

/// to-matters.js Matter. `marker`·`fence`는 `String` 또는 [MatterInfo](둘 중 하나만)
class Matter {
  final String type;
  final bool anywhere;
  final Object? marker;
  final Object? fence;
  const Matter({required this.type, this.marker, this.fence, this.anywhere = false})
      : assert((marker == null) != (fence == null), 'Missing `marker` or `fence` in matter');
}

const _markers = {'yaml': '-', 'toml': '+'};

/// `options`: 프리셋 이름(`'yaml'`·`'toml'`)·[Matter]·그 목록. null이면 `'yaml'`
Map<String, Map<int?, Object>> frontmatter([Object? options]) {
  final matters = toMatters(options);
  final flow = <int?, Object>{};
  var index = -1;

  while (++index < matters.length) {
    final matter = matters[index];
    final code = _fence(matter, 'open').codeUnitAt(0);
    final construct = _createConstruct(matter);
    final existing = flow[code];
    if (existing is List<Object>) {
      existing.add(construct);
    } else {
      // 항상 목록
      flow[code] = <Object>[construct];
    }
  }

  return {'flow': flow};
}

List<Matter> toMatters(Object? options) {
  final presetsOrMatters = options is List ? options : (options != null ? [options] : ['yaml']);
  return [for (final option in presetsOrMatters) _matter(option)];
}

Matter _matter(Object? option) {
  if (option is String) {
    final marker = _markers[option];
    if (marker == null) throw ArgumentError('Missing matter definition for `$option`');
    return Matter(type: option, marker: marker);
  }
  if (option is Matter) return option;
  throw ArgumentError('Expected matter to be an object, not `$option`');
}

Construct _createConstruct(Matter matter) {
  final anywhere = matter.anywhere;
  final frontmatterType = matter.type;
  final fenceType = '${frontmatterType}Fence';
  final sequenceType = '${fenceType}Sequence';
  final valueType = '${frontmatterType}Value';

  // 찾을 열(여는 쪽과 닫는 쪽 토크나이저가 함께 쓴다)
  late String buffer;
  var bufferIndex = 0;

  State tokenizeClosingFence(TokenizeContext self, Effects effects, State ok, State nok) {
    var bufferIndex = 0;
    late State closeSequence;

    dynamic closeAfter(int? code) {
      if (code == Codes.eof || markdownLineEnding(code)) {
        effects.exit(fenceType);
        return ok(code);
      }
      return nok(code);
    }

    late State closeSequenceWhitespace;
    closeSequenceWhitespace = (int? code) {
      if (markdownSpace(code)) {
        effects.consume(code);
        return closeSequenceWhitespace;
      }
      effects.exit(Types.whitespace);
      return closeAfter(code);
    };

    closeSequence = (int? code) {
      if (bufferIndex == buffer.length) {
        effects.exit(sequenceType);
        if (markdownSpace(code)) {
          effects.enter(Types.whitespace);
          return closeSequenceWhitespace(code);
        }
        return closeAfter(code);
      }
      if (code == buffer.codeUnitAt(bufferIndex++)) {
        effects.consume(code);
        return closeSequence;
      }
      return nok(code);
    };

    dynamic closeStart(int? code) {
      if (code == buffer.codeUnitAt(bufferIndex)) {
        effects.enter(fenceType);
        effects.enter(sequenceType);
        return closeSequence(code);
      }
      return nok(code);
    }

    return closeStart;
  }

  final closingFenceConstruct = Construct(tokenize: tokenizeClosingFence, partial: true);

  State tokenizeFrontmatter(TokenizeContext self, Effects effects, State ok, State nok) {
    late State contentStart;
    late State contentInside;

    dynamic after(int? code) {
      // `code`는 줄 끝 또는 EOF
      effects.exit(frontmatterType);
      return ok(code);
    }

    dynamic contentEnd(int? code) {
      // 닫는 열이 있어야 한다
      if (code == Codes.eof) return nok(code);
      effects.enter(Types.lineEnding);
      effects.consume(code);
      effects.exit(Types.lineEnding);
      return effects.attempt(closingFenceConstruct, after, contentStart);
    }

    contentStart = (int? code) {
      if (code == Codes.eof || markdownLineEnding(code)) return contentEnd(code);
      effects.enter(valueType);
      return contentInside(code);
    };

    contentInside = (int? code) {
      if (code == Codes.eof || markdownLineEnding(code)) {
        effects.exit(valueType);
        return contentEnd(code);
      }
      effects.consume(code);
      return contentInside;
    };

    dynamic openAfter(int? code) {
      if (markdownLineEnding(code)) {
        effects.exit(fenceType);
        effects.enter(Types.lineEnding);
        effects.consume(code);
        effects.exit(Types.lineEnding);
        // 닫는 열 준비
        buffer = _fence(matter, 'close');
        bufferIndex = 0;
        return effects.attempt(closingFenceConstruct, after, contentStart);
      }
      // EOF는 안 된다
      return nok(code);
    }

    late State openSequenceWhitespace;
    openSequenceWhitespace = (int? code) {
      if (markdownSpace(code)) {
        effects.consume(code);
        return openSequenceWhitespace;
      }
      effects.exit(Types.whitespace);
      return openAfter(code);
    };

    late State openSequence;
    openSequence = (int? code) {
      if (bufferIndex == buffer.length) {
        effects.exit(sequenceType);
        if (markdownSpace(code)) {
          effects.enter(Types.whitespace);
          return openSequenceWhitespace(code);
        }
        return openAfter(code);
      }
      if (code == buffer.codeUnitAt(bufferIndex++)) {
        effects.consume(code);
        return openSequence;
      }
      return nok(code);
    };

    dynamic start(int? code) {
      final position = self.now();
      // 들여쓰기 불가, 보통은 첫 줄에서만
      if (position.column == 1 && (position.line == 1 || anywhere)) {
        buffer = _fence(matter, 'open');
        bufferIndex = 0;
        if (code == buffer.codeUnitAt(bufferIndex)) {
          effects.enter(frontmatterType);
          effects.enter(fenceType);
          effects.enter(sequenceType);
          return openSequence(code);
        }
      }
      return nok(code);
    }

    return start;
  }

  return Construct(tokenize: tokenizeFrontmatter, concrete: true);
}

String _fence(Matter matter, String prop) =>
    matter.marker != null ? _pick(matter.marker!, prop) * 3 : _pick(matter.fence!, prop);

String _pick(Object schema, String prop) {
  if (schema is String) return schema;
  final info = schema as MatterInfo;
  return prop == 'open' ? info.open : info.close;
}
