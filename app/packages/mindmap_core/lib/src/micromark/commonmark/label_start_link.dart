// micromark-core-commonmark 2.0.4 dev/lib/label-start-link.js 포팅
import '../core.dart';
import '../symbols.dart';
import 'label_end.dart';

final Construct labelStartLink = Construct(name: 'labelStartLink', resolveAll: labelEnd.resolveAll, tokenize: _tokenizeLabelStartLink);

State _tokenizeLabelStartLink(TokenizeContext self, Effects effects, State ok, State nok) {
  late Token labelLink;

  dynamic after(int? code) {
    if (code == Codes.caret && self.parser.constructs.containsKey('_hiddenFootnoteSupport')) {
      return nok(code);
    }
    self.labelStarts = self.labelStarts ?? [];
    self.labelStarts!.add(labelLink);
    return ok(code);
  }

  dynamic start(int? code) {
    effects.enter(Types.labelLink);
    effects.enter(Types.labelMarker);
    effects.consume(code);
    effects.exit(Types.labelMarker);
    labelLink = effects.exit(Types.labelLink);
    return after;
  }

  return start;
}
