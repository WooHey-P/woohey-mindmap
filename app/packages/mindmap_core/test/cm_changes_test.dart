// CodeMirror ChangeSet 정답(test/golden/cm_changes.json) 대조.
import 'dart:convert';
import 'dart:io';

import 'package:mindmap_core/src/doc/cm/change_set.dart';
import 'package:test/test.dart';

List<ChangeSpec> specsOf(Object? j) => [
      for (final s in j as List)
        ChangeSpec(from: s['from'] as int, to: s['to'] as int, insert: s['insert'] as String),
    ];

void main() {
  final cases = (jsonDecode(File('test/golden/cm_changes.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
  for (var k = 0; k < cases.length; k++) {
    final c = cases[k];
    test('changes #$k ${jsonEncode(c['doc'])}', () {
      final doc = c['doc'] as String;
      final a = ChangeSet.of(specsOf(c['a']), doc.length);
      expect(a.toJSON(), c['json'], reason: 'of');
      expect(a.desc.toJSON(), c['desc']);
      expect([a.empty, a.length, a.newLength], [c['empty'], c['length'], c['newLength']]);
      final docB = a.apply(doc);
      expect(docB, c['apply']);
      expect(a.invert(doc).toJSON(), c['invert']);
      expect(a.invert(doc).apply(docB), doc);
      expect(a.invertedDesc.toJSON(), c['invertedDesc']);

      final b = ChangeSet.of(specsOf(c['b']), docB.length);
      final ab = a.compose(b);
      expect(ab.toJSON(), c['compose'], reason: 'compose');
      expect(ab.apply(doc), c['composeApply']);
      expect(a.desc.composeDesc(b.desc).toJSON(), c['composeDesc']);

      final m = ChangeSet.of(specsOf(c['c']), doc.length);
      expect(a.map(m).toJSON(), c['mapAC'], reason: 'map');
      expect(a.map(m, before: true).toJSON(), c['mapACBefore']);
      expect(a.desc.mapDesc(m.desc, before: true).toJSON(), c['mapDescAC']);

      final rows = c['mapPos'] as List;
      for (var p = 0; p <= doc.length; p++) {
        final got = [
          for (final assoc in [-1, 1])
            for (final mode in MapMode.values) a.mapPos(p, assoc, mode),
        ];
        expect(got, rows[p], reason: 'mapPos $p');
      }

      final iter = [], ind = [], ranges = [], gaps = [];
      a.iterChanges((fa, ta, fb, tb, t) => iter.add([fa, ta, fb, tb, t]));
      a.iterChanges((fa, ta, fb, tb, t) => ind.add([fa, ta, fb, tb, t]), individual: true);
      a.desc.iterChangedRanges((fa, ta, fb, tb) => ranges.add([fa, ta, fb, tb]));
      a.iterGaps((pa, pb, l) => gaps.add([pa, pb, l]));
      expect(iter, c['iter']);
      expect(ind, c['iterInd']);
      expect(ranges, c['ranges']);
      expect(gaps, c['gaps']);
    });
  }

  test('삽입의 CR·CRLF는 CM처럼 LF 한 글자', () {
    final cs = ChangeSet.of(const [ChangeSpec(from: 0, insert: 'a\r\nb\rc')], 0);
    expect(cs.apply(''), 'a\nb\nc');
    expect(cs.toJSON(), [
      [0, 'a', 'b', 'c'],
    ]);
  });

  test('범위 밖 스펙·위치는 RangeError', () {
    expect(() => ChangeSet.of(const [ChangeSpec(from: 2, to: 1)], 3), throwsRangeError);
    expect(() => ChangeSet.empty(3).mapPos(4), throwsRangeError);
    expect(() => ChangeSet.empty(3).apply('ab'), throwsRangeError);
  });
}
