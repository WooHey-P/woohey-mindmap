// mdast-util-from-markdown 2.1.0(dev/lib/index.js) 컴파일러 + mdast-util-to-string 4.0.0 포팅.
// remark-gfm(mdast-util-gfm 3.1.0: autolink-literal 2.1.2·footnote 2.1.0·strikethrough 2.0.1·table 2.0.1·
// task-list-item 2.0.1)과 mdast-util-frontmatter 2.0.1(['yaml','toml'])의 from-markdown 부분을 같은 순서로 붙였다.
// 규약:
// - 노드는 `Map<String, Object?>`, 키 순서는 JS 객체 리터럴과 같다(jsonEncode == JSON.stringify)
// - JS `undefined` 속성은 맵에 없다. JS `null`은 null로 둔다
// - JS `this`(CompileContext)는 `_Compiler` 인스턴스, `this.data`는 `data` 맵(undefined 대입 = remove)
import '../micromark/core.dart' show Event, Token, Point, TokenizeContext, normalizeIdentifier, jsToLowerCase, decodeString,
    decodeNumericCharacterReference, decodeNamedCharacterReference, unicodePunctuation, unicodeWhitespace;
import '../micromark/symbols.dart';

typedef Node = Map<String, Object?>;
typedef _Handle = void Function(Token token);

/// autolink-literal 변환이 `position: undefined`로 만든 노드(JS는 키가 있고 값만 없다).
/// JSON으로는 둘 다 안 보이지만 정답 파일(`pos: null`)이 구분해서 표시한다
final jsUndefinedPosition = Expando<bool>('position: undefined');

/// 후처리까지 끝난 micromark 이벤트 → mdast 트리(remark-gfm·remark-frontmatter(['yaml','toml']) 확장 포함)
Node compileMdast(List<Event> events) => _Compiler().compile(events);

// ---------------------------------------------------------------- mdast-util-to-string

/// mdast-util-to-string(includeImageAlt·includeHtml 기본값 true)
String mdastToString(Object? value) {
  if (value is Map) {
    if (value.containsKey('value')) return (value['value'] as String?) ?? '';
    final alt = value['alt'];
    if (value.containsKey('alt') && alt is String && alt.isNotEmpty) return alt;
    if (value.containsKey('children')) return _all(value['children'] as List);
  }
  if (value is List) return _all(value);
  return '';
}

String _all(List values) => values.map(mdastToString).join();

// ---------------------------------------------------------------- 컴파일러

Node _point(Point d) => {'line': d.line, 'column': d.column, 'offset': d.offset};

Node _pos(Object? node) => (node as Node)['position'] as Node;

String _stringifyPosition(Point start, Point? end) =>
    '${start.line}:${start.column}-${end?.line ?? 1}:${end?.column ?? 1}';

class _Compiler {
  final canContainEols = ['emphasis', 'fragment', 'heading', 'paragraph', 'strong'];
  late final Map<String, _Handle> enterHandlers;
  late final Map<String, _Handle> exitHandlers;
  final List<Node Function(Node tree)> transforms = [];
  final Map<String, Object?> data = {};

  final List<Node> stack = [];
  final List<Token> tokenStack = [];
  late TokenizeContext _context; // 지금 이벤트의 context(JS `{...context, sliceSerialize}`)

  String sliceSerialize(Token token) => _context.sliceSerialize(token);

  _Compiler() {
    enterHandlers = {
      'autolink': _opener(_link),
      'autolinkProtocol': onenterdata,
      'autolinkEmail': onenterdata,
      'atxHeading': _opener(_heading),
      'blockQuote': _opener(_blockQuote),
      'characterEscape': onenterdata,
      'characterReference': onenterdata,
      'codeFenced': _opener(_codeFlow),
      'codeFencedFenceInfo': _buffer,
      'codeFencedFenceMeta': _buffer,
      'codeIndented': _opener(_codeFlow, _buffer),
      'codeText': _opener(_codeText, _buffer),
      'codeTextData': onenterdata,
      'data': onenterdata,
      'codeFlowValue': onenterdata,
      'definition': _opener(_definition),
      'definitionDestinationString': _buffer,
      'definitionLabelString': _buffer,
      'definitionTitleString': _buffer,
      'emphasis': _opener(_emphasis),
      'hardBreakEscape': _opener(_hardBreak),
      'hardBreakTrailing': _opener(_hardBreak),
      'htmlFlow': _opener(_html, _buffer),
      'htmlFlowData': onenterdata,
      'htmlText': _opener(_html, _buffer),
      'htmlTextData': onenterdata,
      'image': _opener(_image),
      'label': _buffer,
      'link': _opener(_link),
      'listItem': _opener(_listItem),
      'listItemValue': _onenterlistitemvalue,
      'listOrdered': _opener(_list, _onenterlistordered),
      'listUnordered': _opener(_list),
      'paragraph': _opener(_paragraph),
      'reference': _onenterreference,
      'referenceString': _buffer,
      'resourceDestinationString': _buffer,
      'resourceTitleString': _buffer,
      'setextHeading': _opener(_heading),
      'strong': _opener(_strong),
      'thematicBreak': _opener(_thematicBreak),
    };
    exitHandlers = {
      'atxHeading': _closer(),
      'atxHeadingSequence': _onexitatxheadingsequence,
      'autolink': _closer(),
      'autolinkEmail': _onexitautolinkemail,
      'autolinkProtocol': _onexitautolinkprotocol,
      'blockQuote': _closer(),
      'characterEscapeValue': onexitdata,
      'characterReferenceMarkerHexadecimal': _onexitcharacterreferencemarker,
      'characterReferenceMarkerNumeric': _onexitcharacterreferencemarker,
      'characterReferenceValue': _onexitcharacterreferencevalue,
      'characterReference': _onexitcharacterreference,
      'codeFenced': _closer(_onexitcodefenced),
      'codeFencedFence': _onexitcodefencedfence,
      'codeFencedFenceInfo': _onexitcodefencedfenceinfo,
      'codeFencedFenceMeta': _onexitcodefencedfencemeta,
      'codeFlowValue': onexitdata,
      'codeIndented': _closer(_onexitcodeindented),
      'codeText': _closer(_onexitcodetext),
      'codeTextData': onexitdata,
      'data': onexitdata,
      'definition': _closer(),
      'definitionDestinationString': _onexitdefinitiondestinationstring,
      'definitionLabelString': _onexitdefinitionlabelstring,
      'definitionTitleString': _onexitdefinitiontitlestring,
      'emphasis': _closer(),
      'hardBreakEscape': _closer(_onexithardbreak),
      'hardBreakTrailing': _closer(_onexithardbreak),
      'htmlFlow': _closer(_onexithtml),
      'htmlFlowData': onexitdata,
      'htmlText': _closer(_onexithtml),
      'htmlTextData': onexitdata,
      'image': _closer(_onexitlinkorimage),
      'label': _onexitlabel,
      'labelText': _onexitlabeltext,
      'lineEnding': _onexitlineending,
      'link': _closer(_onexitlinkorimage),
      'listItem': _closer(),
      'listOrdered': _closer(),
      'listUnordered': _closer(),
      'paragraph': _closer(),
      'referenceString': _onexitreferencestring,
      'resourceDestinationString': _onexitresourcedestinationstring,
      'resourceTitleString': _onexitresourcetitlestring,
      'resource': _onexitresource,
      'setextHeading': _closer(_onexitsetextheading),
      'setextHeadingLineSequence': _onexitsetextheadinglinesequence,
      'setextHeadingText': _onexitsetextheadingtext,
      'strong': _closer(),
      'thematicBreak': _closer(),
    };
    // configure(): gfmFromMarkdown() 다섯 개, 그다음 frontmatterFromMarkdown(['yaml','toml'])
    // gfm-autolink-literal
    transforms.add(_transformGfmAutolinkLiterals);
    enterHandlers.addAll({
      'literalAutolink': (t) => enter({'type': 'link', 'title': null, 'url': '', 'children': <Object?>[]}, t),
      'literalAutolinkEmail': onenterdata, // config.enter.autolinkProtocol
      'literalAutolinkHttp': onenterdata,
      'literalAutolinkWww': onenterdata,
    });
    exitHandlers.addAll({
      'literalAutolink': exit,
      'literalAutolinkEmail': _onexitautolinkemail,
      'literalAutolinkHttp': _onexitautolinkprotocol,
      'literalAutolinkWww': (t) {
        onexitdata(t);
        stack.last['url'] = 'http://${sliceSerialize(t)}';
      },
    });
    // gfm-footnote
    enterHandlers.addAll({
      'gfmFootnoteCallString': _buffer,
      'gfmFootnoteCall': (t) => enter({'type': 'footnoteReference', 'identifier': '', 'label': ''}, t),
      'gfmFootnoteDefinitionLabelString': _buffer,
      'gfmFootnoteDefinition': (t) =>
          enter({'type': 'footnoteDefinition', 'identifier': '', 'label': '', 'children': <Object?>[]}, t),
    });
    void footnoteLabel(Token t) {
      final label = resume();
      final node = stack.last;
      node['identifier'] = jsToLowerCase(normalizeIdentifier(sliceSerialize(t)));
      node['label'] = label;
    }

    exitHandlers.addAll({
      'gfmFootnoteCallString': footnoteLabel,
      'gfmFootnoteCall': exit,
      'gfmFootnoteDefinitionLabelString': footnoteLabel,
      'gfmFootnoteDefinition': exit,
    });
    // gfm-strikethrough
    canContainEols.add('delete');
    enterHandlers['strikethrough'] = (t) => enter({'type': 'delete', 'children': <Object?>[]}, t);
    exitHandlers['strikethrough'] = exit;
    // gfm-table
    Node cell(String type) => {'type': type, 'children': <Object?>[]};
    enterHandlers.addAll({
      'table': (t) {
        enter({'type': 'table', 'align': t.align!.map((d) => d == 'none' ? null : d).toList(), 'children': <Object?>[]}, t);
        data['inTable'] = true;
      },
      'tableData': (t) => enter(cell('tableCell'), t),
      'tableHeader': (t) => enter(cell('tableCell'), t),
      'tableRow': (t) => enter(cell('tableRow'), t),
    });
    exitHandlers.addAll({
      'codeText': (t) {
        var value = resume();
        if (data['inTable'] == true) {
          value = value.replaceAllMapped(RegExp(r'\\([\\|])'), (m) => m[1] == '|' ? m[1]! : m[0]!);
        }
        stack.last['value'] = value;
        exit(t);
      },
      'table': (t) {
        exit(t);
        data.remove('inTable');
      },
      'tableData': exit,
      'tableHeader': exit,
      'tableRow': exit,
    });
    // gfm-task-list-item
    void exitCheck(Token t) => stack[stack.length - 2]['checked'] = t.type == 'taskListCheckValueChecked';
    exitHandlers.addAll({
      'taskListCheckValueChecked': exitCheck,
      'taskListCheckValueUnchecked': exitCheck,
      'paragraph': _exitParagraphWithTaskListItem,
    });
    // frontmatter(['yaml','toml'])
    for (final type in ['yaml', 'toml']) {
      enterHandlers[type] = (t) {
        enter({'type': type, 'value': ''}, t);
        _buffer(t);
      };
      exitHandlers[type] = (t) {
        final value = resume();
        final node = stack.last;
        exit(t);
        node['value'] = value.replaceAll(_initialOrFinalEol, '');
      };
      exitHandlers['${type}Value'] = (t) {
        onenterdata(t);
        onexitdata(t);
      };
    }
  }

  Node compile(List<Event> events) {
    final tree = <String, Object?>{'type': 'root', 'children': <Object?>[]};
    stack.add(tree);
    final listStack = <int>[];
    final prepared = <Event>[];

    // listItem 토큰을 넣고 spread를 정한다. 리스트는 prepared 끝에 있을 때 준비하므로 밀리는 것이 없다
    for (final event in events) {
      prepared.add(event);
      final type = event.token.type;
      if (type == Types.listOrdered || type == Types.listUnordered) {
        if (event.kind == 'enter') {
          listStack.add(prepared.length - 1);
        } else {
          _prepareList(prepared, listStack.removeLast());
        }
      }
    }
    events = prepared;

    for (final event in events) {
      _context = event.context;
      final handler = (event.kind == 'enter' ? enterHandlers : exitHandlers)[event.token.type];
      if (handler != null) handler(event.token);
    }

    // 아직 열린 토큰
    if (tokenStack.isNotEmpty) _defaultOnError(null, tokenStack.last);

    // root 위치
    final origin = Point();
    tree['position'] = {
      'start': _point(events.isNotEmpty ? events[0].token.start : origin),
      'end': _point(events.isNotEmpty ? events[events.length - 2].token.end! : origin),
    };

    var result = tree;
    for (final transform in transforms) {
      result = transform(result);
    }
    return result;
  }

  void _prepareList(List<Event> events, int start) {
    final end = events.length - 1;
    var index = start - 1;
    var containerBalance = -1;
    var listSpread = false;
    Token? listItem;
    int? lineIndex;
    int? firstBlankLineIndex;
    bool? atMarker;
    final insertions = <(int, Event)>[];
    bool truthy(int? v) => v != null && v != 0; // JS 0·undefined는 거짓

    while (++index <= end) {
      final event = events[index];

      switch (event.token.type) {
        case Types.listUnordered:
        case Types.listOrdered:
        case Types.blockQuote:
          if (event.kind == 'enter') {
            containerBalance++;
          } else {
            containerBalance--;
          }
          atMarker = null;
        case Types.lineEndingBlank:
          if (event.kind == 'enter') {
            if (listItem != null && atMarker != true && containerBalance == 0 && !truthy(firstBlankLineIndex)) {
              firstBlankLineIndex = index;
            }
            atMarker = null;
          }
        case Types.linePrefix:
        case Types.listItemValue:
        case Types.listItemMarker:
        case Types.listItemPrefix:
        case Types.listItemPrefixWhitespace:
          break;
        default:
          atMarker = null;
      }

      if ((containerBalance == 0 && event.kind == 'enter' && event.token.type == Types.listItemPrefix) ||
          (containerBalance == -1 &&
              event.kind == 'exit' &&
              (event.token.type == Types.listUnordered || event.token.type == Types.listOrdered))) {
        if (listItem != null) {
          var tailIndex = index;
          lineIndex = null;

          while (tailIndex-- > 0) {
            final tailEvent = events[tailIndex];
            final t = tailEvent.token.type;
            if (t == Types.lineEnding || t == Types.lineEndingBlank) {
              if (tailEvent.kind == 'exit') continue;
              if (truthy(lineIndex)) {
                events[lineIndex!].token.type = Types.lineEndingBlank;
                listSpread = true;
              }
              tailEvent.token.type = Types.lineEnding;
              lineIndex = tailIndex;
            } else if (t == Types.linePrefix ||
                t == Types.blockQuotePrefix ||
                t == Types.blockQuotePrefixWhitespace ||
                t == Types.blockQuoteMarker ||
                t == Types.listItemIndent) {
              // 비어 있음
            } else {
              break;
            }
          }

          if (truthy(firstBlankLineIndex) && (!truthy(lineIndex) || firstBlankLineIndex! < lineIndex!)) {
            listItem.spread = true;
          }

          // 위치 고치기
          listItem.end = (truthy(lineIndex) ? events[lineIndex!].token.start : event.token.end!).copy();

          insertions.add((truthy(lineIndex) ? lineIndex! : index, Event('exit', listItem, event.context)));
        }

        // 새 listItem
        if (event.token.type == Types.listItemPrefix) {
          final item = Token(type: 'listItem', spread: false)..start = event.token.start.copy();
          listItem = item;
          insertions.add((index, Event('enter', item, event.context)));
          firstBlankLineIndex = null;
          atMarker = true;
        }
      }
    }

    // 리스트는 events 끝에 있다: 떼어 낸 뒤 넣을 것을 끼워 다시 붙인다
    final listEvents = events.sublist(start);
    events.length = start;
    var insertion = 0;
    for (var i = 0; i < listEvents.length; i++) {
      while (insertion < insertions.length && insertions[insertion].$1 == start + i) {
        events.add(insertions[insertion++].$2);
      }
      events.add(listEvents[i]);
    }
    assert(insertion == insertions.length, 'expected insertions to be merged');

    events[start].token.spread = listSpread;
  }

  _Handle _opener(Node Function(Token token) create, [_Handle? and]) => (token) {
        enter(create(token), token);
        if (and != null) and(token);
      };

  void _buffer([Token? _]) => stack.add({'type': 'fragment', 'children': <Object?>[]});

  void enter(Node node, Token token) {
    (stack.last['children'] as List<Object?>).add(node);
    stack.add(node);
    tokenStack.add(token);
    node['position'] = {'start': _point(token.start), 'end': null};
  }

  _Handle _closer([_Handle? and]) => (token) {
        if (and != null) and(token);
        exit(token);
      };

  void exit(Token token) {
    final node = stack.removeLast();
    if (tokenStack.isEmpty) {
      throw StateError('Cannot close `${token.type}` (${_stringifyPosition(token.start, token.end)}): it’s not open');
    }
    final open = tokenStack.removeLast();
    if (open.type != token.type) _defaultOnError(token, open);
    _pos(node)['end'] = _point(token.end!);
  }

  String resume() => mdastToString(stack.removeLast());

  // ------------------------------------------------------------ 핸들러

  void _onenterlistordered(Token _) => data['expectingFirstListItemValue'] = true;

  void _onenterlistitemvalue(Token token) {
    if (data['expectingFirstListItemValue'] == true) {
      stack[stack.length - 2]['start'] = int.parse(sliceSerialize(token), radix: Constants.numericBaseDecimal);
      data.remove('expectingFirstListItemValue');
    }
  }

  void _onexitcodefencedfenceinfo(Token _) {
    final value = resume();
    stack.last['lang'] = value;
  }

  void _onexitcodefencedfencemeta(Token _) {
    final value = resume();
    stack.last['meta'] = value;
  }

  void _onexitcodefencedfence(Token token) {
    // 닫는 울타리면 끝
    if (data['flowCodeInside'] == true) return;
    _buffer();
    data['flowCodeInside'] = true;
  }

  void _onexitcodefenced(Token _) {
    final value = resume();
    stack.last['value'] = value.replaceAll(_initialOrFinalEol, '');
    data.remove('flowCodeInside');
  }

  void _onexitcodeindented(Token _) {
    final value = resume();
    stack.last['value'] = value.replaceAll(_finalEol, '');
  }

  void _onexitdefinitionlabelstring(Token token) {
    final label = resume();
    final node = stack.last;
    node['label'] = label;
    node['identifier'] = jsToLowerCase(normalizeIdentifier(sliceSerialize(token)));
  }

  void _onexitdefinitiontitlestring(Token _) {
    final value = resume();
    stack.last['title'] = value;
  }

  void _onexitdefinitiondestinationstring(Token _) {
    final value = resume();
    stack.last['url'] = value;
  }

  void _onexitatxheadingsequence(Token token) {
    final node = stack.last;
    if (node['depth'] == 0) {
      final depth = sliceSerialize(token).length;
      assert(depth >= 1 && depth <= 6, 'expected `depth` between `1` and `6`');
      node['depth'] = depth;
    }
  }

  void _onexitsetextheadingtext(Token _) => data['setextHeadingSlurpLineEnding'] = true;

  void _onexitsetextheadinglinesequence(Token token) {
    stack.last['depth'] = sliceSerialize(token).codeUnitAt(0) == Codes.equalsTo ? 1 : 2;
  }

  void _onexitsetextheading(Token _) => data.remove('setextHeadingSlurpLineEnding');

  void onenterdata(Token token) {
    final siblings = stack.last['children'] as List<Object?>;
    var tail = siblings.isEmpty ? null : siblings.last as Node;
    if (tail == null || tail['type'] != 'text') {
      // 새 text 노드
      tail = {
        'type': 'text',
        'value': '',
        'position': {'start': _point(token.start), 'end': null},
      };
      siblings.add(tail);
    }
    stack.add(tail);
  }

  void onexitdata(Token token) {
    final tail = stack.removeLast();
    tail['value'] = (tail['value'] as String) + sliceSerialize(token);
    _pos(tail)['end'] = _point(token.end!);
  }

  void _onexitlineending(Token token) {
    final context = stack.last;

    // 강제 줄바꿈이면 줄 끝을 그 안에 넣는다
    if (data['atHardBreak'] == true) {
      final children = context['children'] as List<Object?>;
      _pos(children.last)['end'] = _point(token.end!);
      data.remove('atHardBreak');
      return;
    }

    if (data['setextHeadingSlurpLineEnding'] != true && canContainEols.contains(context['type'])) {
      onenterdata(token);
      onexitdata(token);
    }
  }

  void _onexithardbreak(Token _) => data['atHardBreak'] = true;

  void _onexithtml(Token _) {
    final value = resume();
    stack.last['value'] = value;
  }

  void _onexitcodetext(Token _) {
    final value = resume();
    stack.last['value'] = value;
  }

  /// onexitlink·onexitimage(본문이 같다)
  void _onexitlinkorimage(Token _) {
    final node = stack.last;
    // link·image 노드에는 identifier·label도 있다. 여기서 쓰거나 지운다
    if (data['inReference'] == true) {
      final referenceType = (data['referenceType'] as String?) ?? 'shortcut';
      node['type'] = '${node['type']}Reference';
      node['referenceType'] = referenceType;
      node.remove('url');
      node.remove('title');
    } else {
      node.remove('identifier');
      node.remove('label');
    }
    data.remove('referenceType');
  }

  void _onexitlabeltext(Token token) {
    final string = sliceSerialize(token);
    final ancestor = stack[stack.length - 2];
    // 참조가 될 수도 있어 노드에 넣어 둔다
    ancestor['label'] = decodeString(string);
    ancestor['identifier'] = jsToLowerCase(normalizeIdentifier(string));
  }

  void _onexitlabel(Token _) {
    final fragment = stack.last;
    final value = resume();
    final node = stack.last;

    // 참조라고 가정
    data['inReference'] = true;

    if (node['type'] == 'link') {
      node['children'] = fragment['children'];
    } else {
      node['alt'] = value;
    }
  }

  void _onexitresourcedestinationstring(Token _) {
    final value = resume();
    stack.last['url'] = value;
  }

  void _onexitresourcetitlestring(Token _) {
    final value = resume();
    stack.last['title'] = value;
  }

  void _onexitresource(Token _) => data.remove('inReference');

  void _onenterreference(Token _) => data['referenceType'] = 'collapsed';

  void _onexitreferencestring(Token token) {
    final label = resume();
    final node = stack.last;
    node['label'] = label;
    node['identifier'] = jsToLowerCase(normalizeIdentifier(sliceSerialize(token)));
    data['referenceType'] = 'full';
  }

  void _onexitcharacterreferencemarker(Token token) => data['characterReferenceType'] = token.type;

  void _onexitcharacterreferencevalue(Token token) {
    final value0 = sliceSerialize(token);
    final type = data['characterReferenceType'] as String?;
    String value;
    if (type != null) {
      value = decodeNumericCharacterReference(
          value0,
          type == Types.characterReferenceMarkerNumeric
              ? Constants.numericBaseDecimal
              : Constants.numericBaseHexadecimal);
      data.remove('characterReferenceType');
    } else {
      final result = decodeNamedCharacterReference(value0);
      assert(result != null, 'expected reference to decode');
      value = result!;
    }
    final tail = stack.last;
    tail['value'] = (tail['value'] as String) + value;
  }

  void _onexitcharacterreference(Token token) {
    final tail = stack.removeLast();
    _pos(tail)['end'] = _point(token.end!);
  }

  void _onexitautolinkprotocol(Token token) {
    onexitdata(token);
    stack.last['url'] = sliceSerialize(token);
  }

  void _onexitautolinkemail(Token token) {
    onexitdata(token);
    stack.last['url'] = 'mailto:${sliceSerialize(token)}';
  }

  /// mdast-util-gfm-task-list-item: 첫 문단 앞 공백(체크 뒤 한 칸)을 뗀다
  void _exitParagraphWithTaskListItem(Token token) {
    final parent = stack.length >= 2 ? stack[stack.length - 2] : null;
    if (parent != null && parent['type'] == 'listItem' && parent['checked'] is bool) {
      final node = stack.last;
      final children = node['children'] as List<Object?>;
      final head = children.isEmpty ? null : children.first as Node;
      if (head != null && head['type'] == 'text') {
        Node? firstParagraph;
        for (final sibling in parent['children'] as List<Object?>) {
          if ((sibling as Node)['type'] == 'paragraph') {
            firstParagraph = sibling;
            break;
          }
        }
        if (identical(firstParagraph, node)) {
          // 공백이나 탭으로 시작해야 한다
          head['value'] = (head['value'] as String).substring(1);
          if ((head['value'] as String).isEmpty) {
            children.removeAt(0);
          } else if (node['position'] != null && head['position'] != null) {
            final start = _pos(head)['start'] as Node;
            start['column'] = (start['column'] as int) + 1;
            start['offset'] = (start['offset'] as int) + 1;
            _pos(node)['start'] = Map<String, Object?>.of(start);
          }
        }
      }
    }
    exit(token);
  }

  // ------------------------------------------------------------ 노드 생성(position은 enter가 끝에 붙인다)

  Node _blockQuote(Token _) => {'type': 'blockquote', 'children': <Object?>[]};
  Node _codeFlow(Token _) => {'type': 'code', 'lang': null, 'meta': null, 'value': ''};
  Node _codeText(Token _) => {'type': 'inlineCode', 'value': ''};
  Node _definition(Token _) => {'type': 'definition', 'identifier': '', 'label': null, 'title': null, 'url': ''};
  Node _emphasis(Token _) => {'type': 'emphasis', 'children': <Object?>[]};
  Node _heading(Token _) => {'type': 'heading', 'depth': 0, 'children': <Object?>[]};
  Node _hardBreak(Token _) => {'type': 'break'};
  Node _html(Token _) => {'type': 'html', 'value': ''};
  Node _image(Token _) => {'type': 'image', 'title': null, 'url': '', 'alt': null};
  Node _link(Token _) => {'type': 'link', 'title': null, 'url': '', 'children': <Object?>[]};
  Node _list(Token token) => {
        'type': 'list',
        'ordered': token.type == 'listOrdered',
        'start': null,
        if (token.spread != null) 'spread': token.spread,
        'children': <Object?>[],
      };
  Node _listItem(Token token) => {
        'type': 'listItem',
        if (token.spread != null) 'spread': token.spread,
        'checked': null,
        'children': <Object?>[],
      };
  Node _paragraph(Token _) => {'type': 'paragraph', 'children': <Object?>[]};
  Node _strong(Token _) => {'type': 'strong', 'children': <Object?>[]};
  Node _thematicBreak(Token _) => {'type': 'thematicBreak'};
}

final _initialOrFinalEol = RegExp(r'^(\r?\n|\r)|(\r?\n|\r)$');
final _finalEol = RegExp(r'(\r?\n|\r)$');

Never _defaultOnError(Token? left, Token right) {
  if (left != null) {
    throw StateError('Cannot close `${left.type}` (${_stringifyPosition(left.start, left.end)}): a different token '
        '(`${right.type}`, ${_stringifyPosition(right.start, right.end)}) is open');
  }
  throw StateError(
      'Cannot close document, a token (`${right.type}`, ${_stringifyPosition(right.start, right.end)}) is still open');
}

// ---------------------------------------------------------------- gfm-autolink-literal 변환
// mdast-util-find-and-replace 3.0.5 + unist-util-visit-parents 6.1.0 + ccount 2.0.1 중 여기서 쓰는 부분만

typedef _Replace = Object Function(RegExpMatch match); // false | Node | List<Node>

Node _transformGfmAutolinkLiterals(Node tree) {
  _findAndReplace(tree, [
    (RegExp(r'(?<![\da-z])(https?:\/\/|www(?=\.))([\w-]*\.[\w\-.]*)([^\t\n\r ]*)', caseSensitive: false), _findUrl),
    (RegExp(r'(?<![\w+\-.@])xmpp:([\w+\-.]+)@([\w-]+(?:\.[\w-]+)+)(\/(?:[\w\-/]|\.(?=[\dA-Za-z]))*)?'), _findXmpp),
    (RegExp(r'(?<![\w+\-.@])mailto:([\w+\-.]+)@([\w-]+(?:\.[\w-]+)+)'), _findMailto),
    (RegExp(r'(?<![\w+\-.]|(?:^|[^\d@A-Za-z])(?:mailto|xmpp):)([\w+\-.]+)@([\w-]+(?:\.[\w-]+)+)'), _findEmail),
  ]);
  return tree;
}

/// ignore: ['link', 'linkReference']
void _findAndReplace(Node tree, List<(RegExp, _Replace)> pairs) {
  for (final (find, replace) in pairs) {
    // visitParents(전위). 반환값: 부모에서 다음에 볼 자식 번호(null = 다음 자식)
    int? visit(Node node, int? index, List<Node> parents) {
      if (node['type'] == 'text' && index != null) return _replaceText(node, parents.last, index, find, replace);
      if (node['type'] == 'link' || node['type'] == 'linkReference') return null; // SKIP
      final children = node['children'];
      if (children is List<Object?>) {
        final grandparents = [...parents, node];
        var offset = 0;
        while (offset < children.length) {
          offset = visit(children[offset] as Node, offset, grandparents) ?? offset + 1;
        }
      }
      return null;
    }

    visit(tree, null, []);
  }
}

int _replaceText(Node node, Node parent, int index, RegExp find, _Replace replace) {
  final value = node['value'] as String;
  var start = 0;
  var change = false;
  var nodes = <Node>[];

  void add(Node child) {
    final previous = nodes.isEmpty ? null : nodes.last;
    if (previous != null && previous['type'] == 'text' && child['type'] == 'text') {
      previous['value'] = (previous['value'] as String) + (child['value'] as String);
    } else {
      nodes.add(child);
    }
  }

  var lastIndex = 0;
  RegExpMatch? exec() => lastIndex > value.length ? null : find.allMatches(value, lastIndex).firstOrNull;
  var match = exec();
  while (match != null) {
    final position = match.start;
    final result = replace(match);
    if (result != false) {
      if (start != position) add({'type': 'text', 'value': value.substring(start, position)});
      if (result is List<Node>) {
        result.forEach(add);
      } else {
        add(result as Node);
      }
      start = position + match[0]!.length;
      change = true;
    }
    lastIndex = match.end; // JS exec가 lastIndex를 끝으로 옮긴다
    if (result == false || match[0]!.isEmpty) lastIndex = position + 1; // 플래그에 u·v가 없다
    match = exec();
  }

  if (change) {
    if (start < value.length) add({'type': 'text', 'value': value.substring(start)});
    (parent['children'] as List<Object?>).replaceRange(index, index + 1, nodes);
  } else {
    nodes = [node];
  }
  return index + nodes.length;
}

/// `position: undefined`인 노드
Node _undef(Node node) {
  jsUndefinedPosition[node] = true;
  return node;
}

Node _linkNode(String url, String text) => _undef({
      'type': 'link',
      'title': null,
      'url': url,
      'children': <Object?>[
        _undef({'type': 'text', 'value': text}),
      ],
    });

Object _findUrl(RegExpMatch match) {
  var protocol = match[1]!;
  var domain = match[2]!;
  final path = match[3]!;
  // 앞 글자가 맞지 않다
  if (!_previous(match)) return false;

  var prefix = '';
  // `www`는 도메인에 넣는다
  if (RegExp('^w', caseSensitive: false).hasMatch(protocol)) {
    domain = protocol + domain;
    protocol = '';
    prefix = 'http://';
  }

  if (unicodePunctuation(domain.codeUnitAt(0)) || !_isCorrectDomain(domain)) return false;

  final (url, trail) = _splitUrl(domain + path);
  final result = _linkNode(prefix + protocol + url, protocol + url);
  if (trail != null && trail.isNotEmpty) return [result, _undef({'type': 'text', 'value': trail})];
  return result;
}

final _badLabelEnd = RegExp(r'[\d\-_]$');

Object _findEmail(RegExpMatch match) {
  final atext = match[1]!;
  final label = match[2]!;
  if (_badLabelEnd.hasMatch(label)) return false;
  return _linkNode('mailto:$atext@$label', '$atext@$label');
}

Object _findMailto(RegExpMatch match) {
  final label = match[2]!;
  if (_badLabelEnd.hasMatch(label)) return false;
  final value = 'mailto:${match[1]}@$label';
  return _linkNode(value, value);
}

Object _findXmpp(RegExpMatch match) {
  final label = match[2]!;
  final resource = match[3];
  final after = match.start + match[0]!.length;
  if (_badLabelEnd.hasMatch(label) ||
      (resource != null &&
          resource.isNotEmpty &&
          (!RegExp(r'[A-Za-z]$').hasMatch(resource) || (after < match.input.length && match.input[after] == '@')))) {
    return false;
  }
  final value = 'xmpp:${match[1]}@$label${resource ?? ''}';
  return _linkNode(value, value);
}

bool _isCorrectDomain(String domain) {
  final parts = domain.split('.');
  bool bad(String part) => part.isNotEmpty && (part.contains('_') || !RegExp(r'[\dA-Za-z]').hasMatch(part));
  return !(parts.length < 2 || bad(parts[parts.length - 1]) || bad(parts[parts.length - 2]));
}

const _trailing = {33, 34, 38, 39, 41, 44, 46, 58, 59, 60, 62, 63, 93, 125}; // !"&'),.:;<>?]}

(String, String?) _splitUrl(String url) {
  var index = url.length;
  while (index > 0 && _trailing.contains(url.codeUnitAt(index - 1))) {
    index--;
  }
  if (index == url.length) return (url, null);

  var trail = url.substring(index);
  url = url.substring(0, index);
  var closingParenIndex = trail.indexOf(')');
  final openingParens = _ccount(url, '(');
  var closingParens = _ccount(url, ')');

  while (closingParenIndex != -1 && openingParens > closingParens) {
    url += trail.substring(0, closingParenIndex + 1);
    trail = trail.substring(closingParenIndex + 1);
    closingParenIndex = trail.indexOf(')');
    closingParens++;
  }
  return (url, trail);
}

int _ccount(String value, String character) => character.allMatches(value).length;

bool _previous(RegExpMatch match) {
  if (match.start == 0) return true;
  final code = match.input.codeUnitAt(match.start - 1);
  return unicodeWhitespace(code) || unicodePunctuation(code);
}
