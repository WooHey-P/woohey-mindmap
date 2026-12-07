// micromark-core-commonmark 2.0.4 dev/lib/label-start-image.js 포팅
import '../core.dart';
import '../symbols.dart';
import 'label_end.dart';

final Construct labelStartImage = Construct(name: 'labelStartImage', resolveAll: labelEnd.resolveAll, tokenize: _tokenizeLabelStartImage);

State _tokenizeLabelStartImage(TokenizeContext self, Effects effects, State ok, State nok) {
  late Token labelImage;

  dynamic after(int? code) {
    if (code == Codes.caret && self.parser.constructs.containsKey('_hiddenFootnoteSupport')) {
      return nok(code);
    }
    self.labelStarts = self.labelStarts ?? [];
    self.labelStarts!.add(labelImage);
    return ok(code);
  }

  dynamic open(int? code) {
    if (code == Codes.leftSquareBracket) {
      effects.enter(Types.labelMarker);
      effects.consume(code);
      effects.exit(Types.labelMarker);
      labelImage = effects.exit(Types.labelImage);
      return after;
    }
    return nok(code);
  }

  dynamic start(int? code) {
    effects.enter(Types.labelImage);
    effects.enter(Types.labelImageMarker);
    effects.consume(code);
    effects.exit(Types.labelImageMarker);
    return open;
  }

  return start;
}
