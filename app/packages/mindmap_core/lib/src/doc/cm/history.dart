// CodeMirror EditorState·Transaction·history 중 세션(doc/session.dart)이 쓰는 부분만 1:1 포팅.
// 원본: @codemirror/state 6.7.6(Transaction·StateEffect·SelectionRange), @codemirror/commands 6.11.2(dist/index.js 191~560행 history).
//
// CodeMirror(JS) → Dart 대응
//   EditorState.create({doc, extensions: [history(cfg), field, invertedEffects.of(f)]})
//                                  → DocState.create(doc, history: HistoryConfig(...), fields: [field], invertedEffects: [f])
//   StateField.define({create, update}) → StateField(create: ..., update: ...);  state.field(f) → state.field(f)
//   StateEffect.define<T>({map}) / T.of(v) / e.is(T) → StateEffectType<T>(map: ...) / T.of(v) / e.isType(T)
//   Annotation.define<T>() / A.of(v) / tr.annotation(A) → AnnotationType<T>() / A.of(v) / tr.annotation(A)
//   Transaction.userEvent·addToHistory·time → Transaction.userEvent·addToHistory·time
//   isolateHistory.of('full'|'before'|'after') → isolateHistory.of(Isolate.full|before|after)
//   state.update({changes, selection: {anchor, head}, effects, annotations, userEvent})
//                                  → state.update(changes: ChangeSet | ChangeSpec | List<ChangeSpec>, selection: Sel(anchor, head), ...)
//   tr.state·newDoc·docChanged·isUserEvent·changes·effects·startState → 같은 이름(doc은 String)
//   undo/redo({state, dispatch}) → undo(state, dispatch) / redo(state, dispatch);  undoDepth/redoDepth(state) → 같은 이름
//
// 빠진 것(세션·테스트가 쓰지 않거나 Flutter 쪽에 없다):
//   - 여러 범위 선택(allowMultipleSelections 기본 false와 같다) · goalColumn·bidiLevel·assoc 플래그(이력 비교는 위치만 본다)
//   - undoSelection·redoSelection, changeFilter·transactionFilter·transactionExtender, readOnly, 여러 스펙 병합(sequential)
//   - 이력 JSON 역직렬화(historyField.fromJSON), lineSeparator 설정(늘 '\n')
library;

import 'change_set.dart';

// ---------- 선택(한 범위) ----------

/// CM SelectionRange 한 개짜리 EditorSelection. 방향은 inverted로(anchor > head)
class Sel {
  final int from;
  final int to;
  final bool inverted;
  const Sel._(this.from, this.to, this.inverted);

  /// EditorSelection.single(anchor, head)
  factory Sel(int anchor, [int? head]) {
    final h = head ?? anchor;
    return h < anchor ? Sel._(h, anchor, true) : Sel._(anchor, h, false);
  }

  int get anchor => inverted ? to : from;
  int get head => inverted ? from : to;
  bool get empty => from == to;

  /// EditorSelection.map(change, assoc)
  Sel map(ChangeDesc change, [int assoc = -1]) {
    if (change.empty) return this;
    int f, t;
    if (empty) {
      f = t = change.mapPos(from, assoc)!;
    } else {
      f = change.mapPos(from, 1)!;
      t = change.mapPos(to, -1)!;
    }
    return f == from && t == to ? this : Sel._(f, t, inverted);
  }

  bool eq(Sel o) => anchor == o.anchor && head == o.head;

  /// EditorSelection.toJSON
  Map<String, Object> toJSON() => {
        'ranges': [
          {'anchor': anchor, 'head': head},
        ],
        'main': 0,
      };
}

// ---------- 효과·주석·필드 ----------

class StateEffectType<T> {
  /// 위치 매핑(null을 돌려주면 효과가 사라진다). 없으면 그대로
  final T? Function(T value, ChangeDesc mapping)? map;
  StateEffectType({this.map});
  StateEffect<T> of(T value) => StateEffect._(this, value);
}

class StateEffect<T> {
  final StateEffectType<T> type;
  final T value;
  const StateEffect._(this.type, this.value);

  bool isType(StateEffectType<Object?> t) => identical(type, t);

  StateEffect<T>? _map(ChangeDesc mapping) {
    final f = type.map;
    if (f == null) return this;
    final mapped = f(value, mapping);
    return mapped == null ? null : (mapped == value ? this : StateEffect._(type, mapped));
  }

  /// StateEffect.mapEffects
  static List<StateEffect<Object?>> mapEffects(List<StateEffect<Object?>> effects, ChangeDesc mapping) {
    if (effects.isEmpty) return effects;
    return [for (final e in effects) ?e._map(mapping)];
  }
}

class AnnotationType<T> {
  Annotation<T> of(T value) => Annotation._(this, value);
}

class Annotation<T> {
  final AnnotationType<T> type;
  final T value;
  const Annotation._(this.type, this.value);
}

class StateField<T> {
  final T Function() create;
  final T Function(T value, Transaction tr) update;
  StateField({required this.create, required this.update});
  Object? _update(Object? v, Transaction tr) => update(v as T, tr);
}

/// isolateHistory 주석 값
enum Isolate { full, before, after }

final isolateHistory = AnnotationType<Isolate>();

/// invertedEffects facet 하나: 트랜잭션 → 이력에 함께 둘 역효과
typedef InvertedEffects = List<StateEffect<Object?>> Function(Transaction tr);

/// history(config). joinToEvent 기본값은 CM과 같이 (tr, adjacent) => adjacent
class HistoryConfig {
  final int minDepth;
  final int newGroupDelay;
  final bool Function(Transaction tr, bool isAdjacent) joinToEvent;
  const HistoryConfig({this.minDepth = 100, this.newGroupDelay = 500, this.joinToEvent = _adjacent});
  static bool _adjacent(Transaction _, bool adj) => adj;
}

class _Config {
  final HistoryConfig history;
  final List<StateField<Object?>> fields;
  final List<InvertedEffects> invertedEffects;
  const _Config(this.history, this.fields, this.invertedEffects);
}

// ---------- 상태·트랜잭션 ----------

/// EditorState(문서 String + 선택 + 이력 + 사용자 필드). 바꾸려면 update(...).state
class DocState {
  final String doc;
  final Sel selection;
  final _Config _config;
  final HistoryState _history;
  final Map<StateField<Object?>, Object?> _fields;
  const DocState._(this.doc, this.selection, this._config, this._history, this._fields);

  factory DocState.create(
    String doc, {
    HistoryConfig history = const HistoryConfig(),
    List<StateField<Object?>> fields = const [],
    List<InvertedEffects> invertedEffects = const [],
    Sel? selection,
  }) {
    // CM 문서에는 CR이 없다(Text.of가 줄을 나눈다)
    final text = doc.split(RegExp(r'\r\n?|\n')).join('\n');
    return DocState._(text, selection ?? Sel(0), _Config(history, List.of(fields), List.of(invertedEffects)), HistoryState.empty,
        {for (final f in fields) f: f.create()});
  }

  T field<T>(StateField<T> f) {
    if (!_fields.containsKey(f)) throw ArgumentError('Field is not present in this state');
    return _fields[f] as T;
  }

  /// CM state.update(spec). changes: ChangeSet | ChangeSpec | List&lt;ChangeSpec&gt; | null
  Transaction update({
    Object? changes,
    Sel? selection,
    List<StateEffect<Object?>> effects = const [],
    List<Annotation<Object?>> annotations = const [],
    String? userEvent,
  }) {
    final cs = switch (changes) {
      null => ChangeSet.of(const [], doc.length),
      ChangeSet c => c.length == doc.length
          ? c
          : throw RangeError('Mismatched change set length (got ${c.length}, expected ${doc.length})'),
      ChangeSpec s => ChangeSet.of([s], doc.length),
      List<ChangeSpec> l => ChangeSet.of(l, doc.length),
      _ => throw ArgumentError.value(changes, 'changes'),
    };
    // CM: spec.userEvent가 참일 때만 주석을 단다(빈 문자열이면 없음)
    final anns = [...annotations, if (userEvent != null && userEvent.isNotEmpty) Transaction.userEvent.of(userEvent)];
    return Transaction._(this, cs, selection, List.of(effects), anns);
  }

  Transaction _make(ChangeSet cs, Sel? selection, List<StateEffect<Object?>> effects, List<Annotation<Object?>> anns) =>
      Transaction._(this, cs, selection, effects, anns);
}

class Transaction {
  static final userEvent = AnnotationType<String>();
  static final addToHistory = AnnotationType<bool>();

  /// 밀리초. 주지 않으면 DateTime.now()
  static final time = AnnotationType<int>();

  final DocState startState;
  final ChangeSet changes;

  /// 트랜잭션이 직접 정한 선택(없으면 null)
  final Sel? selection;
  final List<StateEffect<Object?>> effects;
  final List<Annotation<Object?>> annotations;

  Transaction._(this.startState, this.changes, this.selection, this.effects, List<Annotation<Object?>> annotations)
      : annotations = annotations.any((a) => identical(a.type, time))
            ? annotations
            : [...annotations, time.of(DateTime.now().millisecondsSinceEpoch)] {
    if (selection != null && selection!.to > changes.newLength) throw RangeError('Selection points outside of document');
  }

  String? _newDoc;
  DocState? _state;

  String get newDoc => _newDoc ??= changes.apply(startState.doc);
  Sel get newSelection => selection ?? startState.selection.map(changes);
  bool get docChanged => !changes.empty;

  T? annotation<T>(AnnotationType<T> type) {
    for (final a in annotations) {
      if (identical(a.type, type)) return a.value as T;
    }
    return null;
  }

  bool isUserEvent(String event) {
    final e = annotation(userEvent);
    return e != null &&
        (e == event || e.length > event.length && e.startsWith(event) && e[event.length] == '.');
  }

  DocState get state => _state ??= _apply();

  DocState _apply() {
    final s = startState;
    final fields = {for (final f in s._config.fields) f: f._update(s._fields[f], this)};
    return DocState._(newDoc, newSelection, s._config, _updateHistory(s._history, this), fields);
  }
}

// ---------- 이력 ----------

class _FromHistory {
  final int side; // 0 = done, 1 = undone
  final List<HistEvent> rest;
  final Sel selection;
  const _FromHistory(this.side, this.rest, this.selection);
}

final _fromHistory = AnnotationType<_FromHistory>();

const _done = 0;

/// 실행 취소·다시 실행 단위. changes == null이면 선택만 담은 특수 이벤트
class HistEvent {
  final ChangeSet? changes;
  final List<StateEffect<Object?>> effects;
  final ChangeDesc? mapped;
  final Sel? startSelection;
  final List<Sel> selectionsAfter;
  const HistEvent(this.changes, this.effects, this.mapped, this.startSelection, this.selectionsAfter);

  HistEvent setSelAfter(List<Sel> after) => HistEvent(changes, effects, mapped, startSelection, after);

  /// CM HistEvent.toJSON(효과는 CM처럼 빠진다)
  Map<String, Object> toJSON() => {
        if (changes != null) 'changes': changes!.toJSON(),
        if (mapped != null) 'mapped': mapped!.toJSON(),
        if (startSelection != null) 'startSelection': startSelection!.toJSON(),
        'selectionsAfter': [for (final s in selectionsAfter) s.toJSON()],
      };

  static HistEvent? fromTransaction(Transaction tr, [Sel? selection]) {
    var effects = const <StateEffect<Object?>>[];
    for (final invert in tr.startState._config.invertedEffects) {
      final result = invert(tr);
      if (result.isNotEmpty) effects = [...effects, ...result];
    }
    if (effects.isEmpty && tr.changes.empty) return null;
    return HistEvent(tr.changes.invert(tr.startState.doc), effects, null, selection ?? tr.startState.selection, const []);
  }

  static HistEvent selection(List<Sel> selections) => HistEvent(null, const [], null, null, selections);
}

List<HistEvent> _updateBranch(List<HistEvent> branch, int to, int maxLen, HistEvent newEvent) {
  final start = to + 1 > maxLen + 20 ? to - maxLen - 1 : 0;
  return [...branch.sublist(start, to), newEvent];
}

bool _isAdjacent(ChangeDesc a, ChangeDesc b) {
  final ranges = <int>[];
  var adjacent = false;
  a.iterChangedRanges((f, t, _, _) => ranges.addAll([f, t]));
  b.iterChangedRanges((_, _, f, t) {
    for (var i = 0; i < ranges.length;) {
      final from = ranges[i++], to = ranges[i++];
      if (t >= from && f <= to) adjacent = true;
    }
  });
  return adjacent;
}

List<T> _conc<T>(List<T> a, List<T> b) => a.isEmpty ? b : (b.isEmpty ? a : [...a, ...b]);

const _maxSelectionsPerEvent = 200;

List<HistEvent> _addSelection(List<HistEvent> branch, Sel selection) {
  if (branch.isEmpty) return [HistEvent.selection([selection])];
  final lastEvent = branch.last;
  final sa = lastEvent.selectionsAfter;
  final sels = sa.sublist(sa.length - _maxSelectionsPerEvent < 0 ? 0 : sa.length - _maxSelectionsPerEvent);
  if (sels.isNotEmpty && sels.last.eq(selection)) return branch;
  sels.add(selection);
  return _updateBranch(branch, branch.length - 1, 1000000000, lastEvent.setSelAfter(sels));
}

List<HistEvent> _addMappingToBranch(List<HistEvent> branch, ChangeDesc mapping) {
  if (branch.isEmpty) return branch;
  var length = branch.length;
  var selections = const <Sel>[];
  while (length > 0) {
    final event = _mapEvent(branch[length - 1], mapping, selections);
    if (event.changes != null && !event.changes!.empty || event.effects.isNotEmpty) {
      final result = branch.sublist(0, length);
      result[length - 1] = event;
      return result;
    }
    // 선택 전용 이벤트(mapped 없음)는 늘 맨 아래라 이후 mapping을 쓰지 않는다(CM은 undefined를 넣는다)
    if (event.mapped case final m?) mapping = m;
    length--;
    selections = event.selectionsAfter;
  }
  return selections.isNotEmpty ? [HistEvent.selection(selections)] : const [];
}

HistEvent _mapEvent(HistEvent event, ChangeDesc mapping, List<Sel> extraSelections) {
  final selections = _conc(
      event.selectionsAfter.isNotEmpty ? [for (final s in event.selectionsAfter) s.map(mapping)] : const <Sel>[],
      extraSelections);
  if (event.changes == null) return HistEvent.selection(selections);
  final mappedChanges = event.changes!.map(mapping), before = mapping.mapDesc(event.changes!, before: true);
  final fullMapping = event.mapped != null ? event.mapped!.composeDesc(before) : before;
  return HistEvent(mappedChanges, StateEffect.mapEffects(event.effects, mapping), fullMapping, event.startSelection!.map(before),
      selections);
}

final _joinableUserEvent = RegExp(r'^(input\.type|delete)($|\.)');
final _selectUserEvent = RegExp(r'^select($|\.)');

class HistoryState {
  final List<HistEvent> done;
  final List<HistEvent> undone;
  final int prevTime;
  final String? prevUserEvent;
  const HistoryState(this.done, this.undone, [this.prevTime = 0, this.prevUserEvent]);

  static const empty = HistoryState([], []);

  HistoryState isolate() => prevTime != 0 ? HistoryState(done, undone) : this;

  HistoryState addChanges(HistEvent event, int time, String? userEvent, HistoryConfig config, Transaction tr) {
    var done = this.done;
    final lastEvent = done.isEmpty ? null : done.last;
    if (lastEvent != null &&
        lastEvent.changes != null &&
        !lastEvent.changes!.empty &&
        event.changes != null &&
        (userEvent == null || userEvent.isEmpty || _joinableUserEvent.hasMatch(userEvent)) && // JS: 빈 문자열은 거짓
        ((lastEvent.selectionsAfter.isEmpty &&
                time - prevTime < config.newGroupDelay &&
                config.joinToEvent(tr, _isAdjacent(lastEvent.changes!, event.changes!))) ||
            // 조합(compose.start 아님) 입력은 늘 앞 이벤트에 합친다
            userEvent == 'input.type.compose')) {
      done = _updateBranch(
          done,
          done.length - 1,
          config.minDepth,
          HistEvent(event.changes!.compose(lastEvent.changes!), _conc(StateEffect.mapEffects(event.effects, lastEvent.changes!), lastEvent.effects),
              lastEvent.mapped, lastEvent.startSelection, const []));
    } else {
      done = _updateBranch(done, done.length, config.minDepth, event);
    }
    return HistoryState(done, const [], time, userEvent);
  }

  HistoryState addSelection(Sel selection, int time, String? userEvent, int newGroupDelay) {
    final last = done.isNotEmpty ? done.last.selectionsAfter : const <Sel>[];
    if (last.isNotEmpty &&
        time - prevTime < newGroupDelay &&
        userEvent == prevUserEvent &&
        userEvent != null &&
        _selectUserEvent.hasMatch(userEvent) &&
        last.last.empty == selection.empty) {
      return this;
    }
    return HistoryState(_addSelection(done, selection), undone, time, userEvent);
  }

  HistoryState addMapping(ChangeDesc mapping) =>
      HistoryState(_addMappingToBranch(done, mapping), _addMappingToBranch(undone, mapping), prevTime, prevUserEvent);

  /// 선택만 되돌리는 경우(undoSelection)는 포팅하지 않았다
  Transaction? pop(int side, DocState state) {
    final branch = side == _done ? done : undone;
    if (branch.isEmpty) return null;
    final event = branch.last;
    final selection = event.selectionsAfter.isNotEmpty
        ? event.selectionsAfter[0]
        : (event.startSelection != null ? event.startSelection!.map(event.changes!.invertedDesc, 1) : state.selection);
    if (event.changes == null) return null;
    var rest = branch.length == 1 ? const <HistEvent>[] : branch.sublist(0, branch.length - 1);
    if (event.mapped != null) rest = _addMappingToBranch(rest, event.mapped!);
    return state._make(event.changes!, event.startSelection, event.effects, [
      _fromHistory.of(_FromHistory(side, rest, selection)),
      Transaction.userEvent.of(side == _done ? 'undo' : 'redo'),
    ]);
  }

  Map<String, Object> toJSON() => {
        'done': [for (final e in done) e.toJSON()],
        'undone': [for (final e in undone) e.toJSON()],
      };
}

HistoryState _updateHistory(HistoryState state, Transaction tr) {
  final config = tr.startState._config.history;
  final fromHist = tr.annotation(_fromHistory);
  if (fromHist != null) {
    final item = HistEvent.fromTransaction(tr, fromHist.selection);
    final from = fromHist.side;
    var other = from == _done ? state.undone : state.done;
    other = item != null ? _updateBranch(other, other.length, config.minDepth, item) : _addSelection(other, tr.startState.selection);
    return from == _done ? HistoryState(fromHist.rest, other) : HistoryState(other, fromHist.rest);
  }
  final isolate = tr.annotation(isolateHistory);
  if (isolate == Isolate.full || isolate == Isolate.before) state = state.isolate();
  if (tr.annotation(Transaction.addToHistory) == false) return !tr.changes.empty ? state.addMapping(tr.changes.desc) : state;
  final event = HistEvent.fromTransaction(tr);
  final time = tr.annotation(Transaction.time)!, userEvent = tr.annotation(Transaction.userEvent);
  if (event != null) {
    state = state.addChanges(event, time, userEvent, config, tr);
  } else if (tr.selection != null) {
    state = state.addSelection(tr.startState.selection, time, userEvent, config.newGroupDelay);
  }
  if (isolate == Isolate.full || isolate == Isolate.after) state = state.isolate();
  return state;
}

// ---------- 명령 ----------

bool _cmd(int side, DocState state, void Function(Transaction tr) dispatch) {
  final tr = state._history.pop(side, state);
  if (tr == null) return false;
  dispatch(tr);
  return true;
}

/// 이력 한 묶음 실행 취소. 없으면 false
bool undo(DocState state, void Function(Transaction tr) dispatch) => _cmd(_done, state, dispatch);

/// 다시 실행. 없으면 false
bool redo(DocState state, void Function(Transaction tr) dispatch) => _cmd(1, state, dispatch);

int _depth(List<HistEvent> branch) => branch.length - (branch.isNotEmpty && branch[0].changes == null ? 1 : 0);

int undoDepth(DocState state) => _depth(state._history.done);
int redoDepth(DocState state) => _depth(state._history.undone);

/// CM historyField.toJSON(정답 대조용)
Map<String, Object> historyToJSON(DocState state) => state._history.toJSON();
