// @codemirror/state 6.7.6 ChangeDesc·ChangeSet·MapMode의 1:1 포팅(dist/index.js 636~1248행).
// 문서는 CodeMirror Text 대신 Dart String(둘 다 UTF-16 길이). 삽입 문자열은 CM처럼 /\r\n?|\n/을 '\n'으로 맞춘다
// (CM Text.of(insert.split(DefaultSplit)) — CM 문서에는 CR이 들어가지 않는다).
// 빠진 것: ChangeSet.fromJSON·filter·touchesRange·중첩 ChangeSet 스펙(세션이 쓰지 않는다).
library;

/// 위치 매핑 방식(CM MapMode와 같은 순서)
enum MapMode {
  /// 맥락이 지워져도 유효한 새 위치로
  simple,

  /// 삭제가 위치를 가로지르면 null
  trackDel,

  /// 위치 앞 글자가 지워지면 null
  trackBefore,

  /// 위치 뒤 글자가 지워지면 null
  trackAfter,
}

/// CM `{from, to, insert}` 변경 스펙
class ChangeSpec {
  final int from;
  final int to;
  final String insert;
  const ChangeSpec({required this.from, int? to, this.insert = ''}) : to = to ?? from;
}

final _lineSplit = RegExp(r'\r\n?|\n');

/// CM ChangeDesc. sections = [길이, 삽입 길이(-1이면 그대로)] 쌍의 나열
class ChangeDesc {
  final List<int> sections;
  ChangeDesc(this.sections);

  List<String>? get _inserted => null;

  /// 변경 전 문서 길이
  int get length {
    var result = 0;
    for (var i = 0; i < sections.length; i += 2) {
      result += sections[i];
    }
    return result;
  }

  /// 변경 뒤 문서 길이
  int get newLength {
    var result = 0;
    for (var i = 0; i < sections.length; i += 2) {
      final ins = sections[i + 1];
      result += ins < 0 ? sections[i] : ins;
    }
    return result;
  }

  /// 실제 변경이 없으면 true
  bool get empty => sections.isEmpty || sections.length == 2 && sections[1] < 0;

  /// 바뀌지 않은 구간(posA: 원래 문서, posB: 새 문서)
  void iterGaps(void Function(int posA, int posB, int length) f) {
    for (var i = 0, posA = 0, posB = 0; i < sections.length;) {
      final len = sections[i++], ins = sections[i++];
      if (ins < 0) {
        f(posA, posB, len);
        posB += len;
      } else {
        posB += ins;
      }
      posA += len;
    }
  }

  /// 바뀐 구간. individual이면 맞붙은 변경도 따로
  void iterChangedRanges(void Function(int fromA, int toA, int fromB, int toB) f, {bool individual = false}) =>
      _iterChanges(this, (fa, ta, fb, tb, _) => f(fa, ta, fb, tb), individual);

  ChangeDesc get invertedDesc {
    final out = <int>[];
    for (var i = 0; i < sections.length;) {
      final len = sections[i++], ins = sections[i++];
      if (ins < 0) {
        out.addAll([len, ins]);
      } else {
        out.addAll([ins, len]);
      }
    }
    return ChangeDesc(out);
  }

  ChangeDesc composeDesc(ChangeDesc other) => empty ? other : (other.empty ? this : _composeSets(this, other));

  ChangeDesc mapDesc(ChangeDesc other, {bool before = false}) => other.empty ? this : _mapSet(this, other, before);

  /// 위치 매핑. mode가 simple이 아니면 해당 삭제에서 null
  int? mapPos(int pos, [int assoc = -1, MapMode mode = MapMode.simple]) {
    var posA = 0, posB = 0;
    for (var i = 0; i < sections.length;) {
      final len = sections[i++], ins = sections[i++], endA = posA + len;
      if (ins < 0) {
        if (endA > pos) return posB + (pos - posA);
        posB += len;
      } else {
        if (mode != MapMode.simple &&
            endA >= pos &&
            (mode == MapMode.trackDel && posA < pos && endA > pos ||
                mode == MapMode.trackBefore && posA < pos ||
                mode == MapMode.trackAfter && endA > pos)) {
          return null;
        }
        if (endA > pos || endA == pos && assoc < 0 && len == 0) return pos == posA || assoc < 0 ? posB : posB + ins;
        posB += ins;
      }
      posA = endA;
    }
    if (pos > posA) throw RangeError('Position $pos is out of range for changeset of length $posA');
    return posB;
  }

  List<Object> toJSON() => sections;

  @override
  String toString() {
    final out = <String>[];
    for (var i = 0; i < sections.length; i += 2) {
      final len = sections[i], ins = sections[i + 1];
      out.add('$len${ins >= 0 ? ':$ins' : ''}');
    }
    return out.join(' ');
  }
}

/// CM ChangeSet: ChangeDesc + 삽입 문자열(섹션 번호 i>>1 자리)
class ChangeSet extends ChangeDesc {
  final List<String> inserted;
  ChangeSet(super.sections, this.inserted);

  @override
  List<String> get _inserted => inserted;

  /// 길이 length 문서의 빈 변경
  factory ChangeSet.empty(int length) => ChangeSet(length > 0 ? [length, -1] : [], []);

  /// CM ChangeSet.of(specs, length). 위치가 앞으로 돌아가는 스펙은 앞선 변경 뒤로 매핑해 합친다(CM과 같다)
  factory ChangeSet.of(List<ChangeSpec> changes, int length) {
    var sections = <int>[];
    var inserted = <String>[];
    var pos = 0;
    ChangeSet? total;
    void flush([bool force = false]) {
      if (!force && sections.isEmpty) return;
      if (pos < length) _addSection(sections, length - pos, -1);
      final set = ChangeSet(sections, inserted);
      total = total == null ? set : total!.compose(set.map(total!));
      sections = [];
      inserted = [];
      pos = 0;
    }

    for (final spec in changes) {
      final from = spec.from, to = spec.to;
      if (from > to || from < 0 || to > length) {
        throw RangeError('Invalid change range $from to $to (in doc of length $length)');
      }
      final insText = spec.insert.split(_lineSplit).join('\n');
      final insLen = insText.length;
      if (from == to && insLen == 0) continue;
      if (from < pos) flush();
      if (from > pos) _addSection(sections, from - pos, -1);
      _addSection(sections, to - from, insLen);
      _addInsert(inserted, sections, insText);
      pos = to;
    }
    flush(total == null);
    return total!;
  }

  /// 변경 적용
  String apply(String doc) {
    if (length != doc.length) throw RangeError('Applying change set to a document with the wrong length');
    _iterChanges(this, (fromA, toA, fromB, _, text) => doc = doc.replaceRange(fromB, fromB + (toA - fromA), text), false);
    return doc;
  }

  /// 변경 전 문서 doc 기준의 역변경
  ChangeSet invert(String doc) {
    final s = [...sections];
    final ins = <String>[];
    for (var i = 0, pos = 0; i < s.length; i += 2) {
      final len = s[i], n = s[i + 1];
      if (n >= 0) {
        s[i] = n;
        s[i + 1] = len;
        final index = i >> 1;
        while (ins.length < index) {
          ins.add('');
        }
        ins.add(len > 0 ? doc.substring(pos, pos + len) : '');
      }
      pos += len;
    }
    return ChangeSet(s, ins);
  }

  /// this 뒤에 other를 적용한 합성
  ChangeSet compose(ChangeSet other) => empty ? other : (other.empty ? this : _composeSets(this, other, true) as ChangeSet);

  /// 같은 문서에서 시작한 other 뒤로 매핑
  ChangeSet map(ChangeDesc other, {bool before = false}) => other.empty ? this : _mapSet(this, other, before, true) as ChangeSet;

  @override
  ChangeDesc mapDesc(ChangeDesc other, {bool before = false}) => _mapSet(this, other, before, true);

  /// 바뀐 구간과 그 자리에 들어간 문자열
  void iterChanges(void Function(int fromA, int toA, int fromB, int toB, String inserted) f, {bool individual = false}) =>
      _iterChanges(this, f, individual);

  ChangeDesc get desc => ChangeDesc(sections);

  /// CM toJSON: 그대로면 길이, 삭제면 [길이], 교체면 [길이, ...줄]
  @override
  List<Object> toJSON() {
    final parts = <Object>[];
    for (var i = 0; i < sections.length; i += 2) {
      final len = sections[i], ins = sections[i + 1];
      if (ins < 0) {
        parts.add(len);
      } else if (ins == 0) {
        parts.add([len]);
      } else {
        parts.add([len, ...inserted[i >> 1].split('\n')]);
      }
    }
    return parts;
  }
}

void _addSection(List<int> sections, int len, int ins, [bool forceJoin = false]) {
  if (len == 0 && ins <= 0) return;
  final last = sections.length - 2;
  if (last >= 0 && ins <= 0 && ins == sections[last + 1]) {
    sections[last] += len;
  } else if (last >= 0 && len == 0 && sections[last] == 0) {
    sections[last + 1] += ins;
  } else if (forceJoin) {
    sections[last] += len;
    sections[last + 1] += ins;
  } else {
    sections.addAll([len, ins]);
  }
}

void _addInsert(List<String> values, List<int> sections, String value) {
  if (value.isEmpty) return;
  final index = (sections.length - 2) >> 1;
  if (index < values.length) {
    values[values.length - 1] = values[values.length - 1] + value;
  } else {
    while (values.length < index) {
      values.add('');
    }
    values.add(value);
  }
}

void _iterChanges(ChangeDesc desc, void Function(int fromA, int toA, int fromB, int toB, String text) f, bool individual) {
  final inserted = desc._inserted, sections = desc.sections;
  for (var posA = 0, posB = 0, i = 0; i < sections.length;) {
    var len = sections[i++], ins = sections[i++];
    if (ins < 0) {
      posA += len;
      posB += len;
    } else {
      var endA = posA, endB = posB;
      final text = StringBuffer();
      for (;;) {
        endA += len;
        endB += ins;
        if (ins != 0 && inserted != null) text.write(inserted[(i - 2) >> 1]);
        if (individual || i == sections.length || sections[i + 1] < 0) break;
        len = sections[i++];
        ins = sections[i++];
      }
      f(posA, endA, posB, endB, text.toString());
      posA = endA;
      posB = endB;
    }
  }
}

ChangeDesc _mapSet(ChangeDesc setA, ChangeDesc setB, bool before, [bool mkSet = false]) {
  final sections = <int>[];
  final insert = mkSet ? <String>[] : null;
  final a = _SectionIter(setA), b = _SectionIter(setB);
  for (var inserted = -1;;) {
    if (a.done && b.len != 0 || b.done && a.len != 0) {
      throw StateError('Mismatched change set lengths');
    } else if (a.ins == -1 && b.ins == -1) {
      final len = a.len < b.len ? a.len : b.len;
      _addSection(sections, len, -1);
      a.forward(len);
      b.forward(len);
    } else if (b.ins >= 0 && (a.ins < 0 || inserted == a.i || a.off == 0 && (b.len < a.len || b.len == a.len && !before))) {
      var len = b.len;
      _addSection(sections, b.ins, -1);
      while (len != 0) {
        final piece = a.len < len ? a.len : len;
        if (a.ins >= 0 && inserted < a.i && a.len <= piece) {
          _addSection(sections, 0, a.ins);
          if (insert != null) _addInsert(insert, sections, a.text);
          inserted = a.i;
        }
        a.forward(piece);
        len -= piece;
      }
      b.next();
    } else if (a.ins >= 0) {
      var len = 0, left = a.len;
      while (left != 0) {
        if (b.ins == -1) {
          final piece = left < b.len ? left : b.len;
          len += piece;
          left -= piece;
          b.forward(piece);
        } else if (b.ins == 0 && b.len < left) {
          left -= b.len;
          b.next();
        } else {
          break;
        }
      }
      _addSection(sections, len, inserted < a.i ? a.ins : 0);
      if (insert != null && inserted < a.i) _addInsert(insert, sections, a.text);
      inserted = a.i;
      a.forward(a.len - left);
    } else if (a.done && b.done) {
      return insert != null ? ChangeSet(sections, insert) : ChangeDesc(sections);
    } else {
      throw StateError('Mismatched change set lengths');
    }
  }
}

ChangeDesc _composeSets(ChangeDesc setA, ChangeDesc setB, [bool mkSet = false]) {
  final sections = <int>[];
  final insert = mkSet ? <String>[] : null;
  final a = _SectionIter(setA), b = _SectionIter(setB);
  for (var open = false;;) {
    if (a.done && b.done) {
      return insert != null ? ChangeSet(sections, insert) : ChangeDesc(sections);
    } else if (a.ins == 0) {
      _addSection(sections, a.len, 0, open);
      a.next();
    } else if (b.len == 0 && !b.done) {
      _addSection(sections, 0, b.ins, open);
      if (insert != null) _addInsert(insert, sections, b.text);
      b.next();
    } else if (a.done || b.done) {
      throw StateError('Mismatched change set lengths');
    } else {
      final len = a.len2 < b.len ? a.len2 : b.len, sectionLen = sections.length;
      if (a.ins == -1) {
        final insB = b.ins == -1 ? -1 : (b.off != 0 ? 0 : b.ins);
        _addSection(sections, len, insB, open);
        if (insert != null && insB != 0) _addInsert(insert, sections, b.text);
      } else if (b.ins == -1) {
        _addSection(sections, a.off != 0 ? 0 : a.len, len, open);
        if (insert != null) _addInsert(insert, sections, a.textBit(len));
      } else {
        _addSection(sections, a.off != 0 ? 0 : a.len, b.off != 0 ? 0 : b.ins, open);
        if (insert != null && b.off == 0) _addInsert(insert, sections, b.text);
      }
      open = (a.ins > len || b.ins >= 0 && b.len > len) && (open || sections.length > sectionLen);
      a.forward2(len);
      b.forward(len);
    }
  }
}

class _SectionIter {
  final ChangeDesc set;
  int i = 0;
  int len = 0;
  int ins = 0;
  int off = 0;
  _SectionIter(this.set) {
    next();
  }

  void next() {
    final s = set.sections;
    if (i < s.length) {
      len = s[i++];
      ins = s[i++];
    } else {
      len = 0;
      ins = -2;
    }
    off = 0;
  }

  bool get done => ins == -2;
  int get len2 => ins < 0 ? len : ins;

  String get text {
    final inserted = set._inserted ?? const <String>[], index = (i - 2) >> 1;
    return index >= inserted.length ? '' : inserted[index];
  }

  String textBit(int len) {
    final inserted = set._inserted ?? const <String>[], index = (i - 2) >> 1;
    return index >= inserted.length && len == 0 ? '' : inserted[index].substring(off, off + len);
  }

  void forward(int len) {
    if (len == this.len) {
      next();
    } else {
      this.len -= len;
      off += len;
    }
  }

  void forward2(int len) {
    if (ins == -1) {
      forward(len);
    } else if (len == ins) {
      next();
    } else {
      ins -= len;
      off += len;
    }
  }
}
