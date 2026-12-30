// 꾸밈 패널(오른쪽 사이드바, XMind식 상시 패널). 탭 둘: 토픽을 고르면 「스타일」, 배경을 고르면 「맵」. 누르면 바로 반영한다.
// 버튼은 마우스로 눌러도 포커스를 가져가지 않는다(맵이 키 입력을 지킨다). 글자 칸(경계 제목·요약)은 Enter·포커스를 떠날 때 반영.
// Esc는 맵으로, ⇧⌘K(패널 안)는 닫기. 휴대폰은 같은 패널을 맵 아래쪽 시트로(app.dart).
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mindmap_core/mindmap_core.dart' show RangeSel;

import '../map/deco.dart';
import '../map/layout.dart' show Connector, MapStructure, defaultConnector;
import '../map/map_style.dart';
import '../map/map_view.dart' show CheckBoxMark, MapColors;
import '../map/schedule.dart';
import '../doc/wh_session.dart' show WhSession;
import '../input/keymap.dart';
import '../ui/help_table.dart' show keyLabel;
import 'controller.dart';
import 'designs.dart' show Design;
import 'structure_thumb.dart';
import 'theme.dart';
import 'widgets.dart';

const decoColorNames = {
  DecoColor.red: '빨강', DecoColor.orange: '주황', DecoColor.yellow: '노랑', DecoColor.green: '초록', //
  DecoColor.teal: '청록', DecoColor.blue: '파랑', DecoColor.purple: '보라', DecoColor.gray: '회색',
};
const decoShapeNames = {DecoShape.rect: '상자', DecoShape.pill: '둥근', DecoShape.plain: '밑줄', DecoShape.none: '없음'};

/// 패널 대상: 노드 하나 또는 .whmind 형제 범위(range — 범위·요약만). why가 있으면 꾸밀 수 없다(이유를 보인다)
class DecoTarget {
  final String key; // 대상이 바뀌면 글자 칸을 새로
  final String name;
  final String visible; // 보이는 제목 원문(마커를 붙이거나 뗀다)
  final Deco deco;
  final bool root;
  final bool range;
  final bool tree; // .whmind: 관계선·떠 있는 토픽
  final bool images; // 「그림 넣기…」(그림을 지원하는 플랫폼만)
  final String? why;
  final List<(String, String)> relations; // 이 노드의 관계선 (id, 보일 글)
  final List<(String, String)> floats; // 문서의 떠 있는 토픽 (id, 제목)
  final String? nodeId; // 노드 하나일 때
  final bool map; // 맵 선택(배경): 맵 설정(레이아웃 등)
  final bool? checked; // 할 일(null = 체크 상자 없음)
  final bool multi; // 여러 토픽 선택 — deco.summary는 [run]을 묶은 요약(토픽마다의 요약이 아니다)
  final RangeSel? run; // 여러 선택이 같은 부모의 이어진 형제면 그 구간. null이면 요약을 쓸 수 없다
  const DecoTarget(
      {required this.key,
      this.nodeId,
      this.map = false,
      this.checked,
      this.multi = false,
      this.run,
      required this.name,
      required this.visible,
      required this.deco,
      this.root = false,
      this.range = false,
      this.tree = false,
      this.images = false,
      this.why,
      this.relations = const [],
      this.floats = const []});

  /// 꾸밀 수 없는 대상(그림만 넣을 수 있으면 images)
  factory DecoTarget.blocked(String why, List<(String, String)> floats, {String name = '', bool images = false}) =>
      DecoTarget(key: 'blocked:$why', name: name, visible: '', deco: Deco.none, why: why, images: images, tree: floats.isNotEmpty, floats: floats);
}

class DecoPanel extends StatefulWidget {
  final AppController c;
  final bool sheet; // 휴대폰 아래쪽 시트
  const DecoPanel({super.key, required this.c, this.sheet = false});

  @override
  State<DecoPanel> createState() => _DecoPanelState();
}

class _DecoPanelState extends State<DecoPanel> {
  AppController get c => widget.c;
  final _bTitle = TextEditingController();
  final _summary = TextEditingController();
  final _bFocus = FocusNode(debugLabel: 'deco-boundary-title');
  final _sFocus = FocusNode(debugLabel: 'deco-summary');
  String? _key;
  String? _error;
  bool _one = false; // 스타일 탭의 적용 대상: 이 토픽만(false = 레벨 전체). 다음 토픽을 골라도 유지
  bool? _oneMulti; // 여러 토픽일 때 고른 대상(null = 고른 토픽만) — 고른 것이 바뀌면 처음으로
  Set<String> _multiIds = const {}; // 그때 고른 토픽들(대상 key에는 다 들어 있지 않다)
  int? _level; // 직접 고른 레벨(null = 지금 토픽의 레벨)
  bool _held = false; // 글자 칸에 반영하지 못한(검증에 걸린) 초안이 있다 — 그 글자를 반영하거나 대상이 바뀔 때만 풀린다

  @override
  void initState() {
    super.initState();
    c.decoDraft = (commit: _commit, dirty: _dirty, composing: () => _composing, reload: _reload);
    // 글자 칸을 떠나면 반영(Enter와 같다)
    _bFocus.addListener(() {
      if (!_bFocus.hasFocus) _commitText();
    });
    _sFocus.addListener(() {
      if (!_sFocus.hasFocus) _commitText();
    });
  }

  @override
  void dispose() {
    if (c.decoDraft?.commit == _commit) c.decoDraft = null;
    _bTitle.dispose();
    _summary.dispose();
    _bFocus.dispose();
    _sFocus.dispose();
    super.dispose();
  }

  /// 대상이 바뀌었거나(다른 노드) 칸을 쓰는 중이 아니면 칸을 파일 값으로 맞춘다(실행 취소 등)
  void _sync(DecoTarget t) {
    final changed = t.key != _key;
    if (changed) {
      _key = t.key;
      _error = null;
      _held = false;
    }
    final ids = c.multiActive ? c.multiIds : const <String>{};
    if (changed || !setEquals(ids, _multiIds)) {
      _multiIds = ids;
      _level = null;
      _oneMulti = null;
    }
    // 반영하지 못한(검증에 걸린) 글자는 포커스를 떠나도·다른 꾸밈을 눌러도 그대로 둔다 — 고치거나 지울 때까지
    final held = _held;
    if (changed || (!_bFocus.hasFocus && !held)) _set(_bTitle, t.deco.boundary ?? '');
    if (changed || (!_sFocus.hasFocus && !held)) _set(_summary, t.deco.summary ?? '');
  }

  void _reload() {
    if (!mounted || _held || c.s == null) return;
    final t = c.decoTarget();
    if (t.key == _key) _set(_summary, t.deco.summary ?? '');
  }

  void _set(TextEditingController ctl, String v) {
    if (ctl.text != v) ctl.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
  }

  bool get _composing => [_bTitle, _summary].any((t) => t.value.composing.isValid && !t.value.composing.isCollapsed);

  /// 버튼 꾸밈: 쓰던 글자를 먼저 반영하고(걸리면 버튼 동작도 하지 않는다 — 초안 보존) 그 뒤의 꾸밈에 f를 적용
  void _apply(Deco Function(Deco d) f, [String Function(String visible)? vis]) {
    if (!_commit()) return;
    final t = c.decoTarget();
    if (t.key != _key || t.why != null) return;
    final err = c.decoApply(t, f(t.deco), vis == null ? t.visible : vis(t.visible), each: f);
    if (mounted) setState(() => _error = err);
  }

  /// 글자 칸 값으로 만든 꾸밈
  Deco _fromFields(DecoTarget t) {
    final b = _bTitle.text.trim(), s = _summary.text.trim();
    return t.deco.copyWith(
      boundary: t.deco.boundary == null ? null : () => b,
      summary: t.root ? null : () => s.isEmpty ? null : s, // 루트 요약은 그리지 않을 뿐 지우지 않는다
    );
  }

  /// 반영할 글자(지금 대상이 칸을 채운 그 대상이고 꾸밀 수 있을 때만). 바꿀 것이 없으면 null
  (DecoTarget, Deco)? _pending() {
    if (!mounted || c.s == null) return null;
    final t = c.decoTarget();
    if (t.key != _key || t.why != null) return null;
    final next = _fromFields(t);
    return next == t.deco ? null : (t, next);
  }

  bool _dirty() => _pending() != null;

  /// 반영(Enter·포커스 떠남·저장·선택 바꾸기 전). 조합 중이거나 검증에 걸리면 false(글자는 그대로)
  bool _commit() {
    if (!mounted || c.s == null) return true;
    final t = c.decoTarget();
    if (t.key != _key || t.why != null) return true; // 다른 대상·꾸밀 수 없음: 반영할 것 없음(보존은 대상이 바뀔 때 _sync가 푼다)
    final next = _fromFields(t);
    if (next == t.deco) {
      // 글자를 저장된 값으로 되돌렸다: 걸려 있던 상태도 푼다(남기면 실행 취소한 값을 다음 저장이 되살린다)
      if (_held || _error != null) {
        setState(() {
          _held = false;
          _error = null;
        });
      }
      return true;
    }
    if (_composing) return false;
    final err = c.decoApply(t, next, t.visible);
    setState(() {
      _error = err;
      _held = err != null;
    });
    return err == null;
  }

  void _commitText() => _commit();

  Widget _field(BuildContext context, Key key, TextEditingController ctl, FocusNode focus, String label, {bool enabled = true}) {
    final col = AppColors.of(context);
    return Semantics(
      label: label,
      child: TextField(
        key: key,
        controller: ctl,
        focusNode: focus,
        enabled: enabled,
        autocorrect: false,
        enableSuggestions: false,
        style: TextStyle(fontSize: 13, color: col.text),
        onSubmitted: (_) {
          if (_commit()) c.focusMap(); // 거부되면 칸에 남아 고친다
        },
        decoration: InputDecoration(
          isDense: true,
          hintText: label,
          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: col.controlLine), borderRadius: BorderRadius.circular(6)),
          disabledBorder: OutlineInputBorder(borderSide: BorderSide(color: col.line), borderRadius: BorderRadius.circular(6)),
          focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: col.focus, width: 2), borderRadius: BorderRadius.circular(6)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final mc = c.view.colorsFor(context); // 견본은 맵 색(테마)으로
    final t = c.decoTarget();
    _sync(t);
    final on = t.why == null; // 누를 수 있다
    VoidCallback? act(VoidCallback f) => on ? f : null;
    final d = t.deco;
    final marker = leadingMarker(t.visible);
    Widget label(String s) => Padding(padding: const EdgeInsets.only(top: 18, bottom: 8), child: Text(s, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: col.muted, letterSpacing: 0.2)));
    Widget row(List<Widget> xs) => Wrap(spacing: 6, runSpacing: 6, children: xs);
    Widget dim(VoidCallback? run, Widget w) => run == null ? Opacity(opacity: 0.4, child: w) : w; // 지금 누를 수 없다
    // 색 고르기: 둥근 견본만(이름은 올리면 보이는 설명·화면 읽기), 고른 것은 강조 테두리
    // 9개(없음 + 8색)가 패널 한 줄(300 − 여백 32)에 들어가는 크기: 26 × 9 + 간격 4 × 8 = 266
    Widget dots(List<Widget> xs) => Wrap(spacing: 4, runSpacing: 4, children: xs);
    Widget dot(String key, Color? fill, String name, bool pressed, VoidCallback? run, {bool line = false}) => dim(run, AppButton(
          key: ValueKey(key),
          icon: true,
          height: 26,
          pressed: pressed,
          semanticsLabel: name,
          tooltip: name,
          onPressed: run,
          child: fill == null
              ? Icon(Icons.block_rounded, size: 15, color: col.muted) // 없음·기본
              : line
              ? Container(width: 16, height: 4, decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(2)))
              : Container(width: 16, height: 16, decoration: BoxDecoration(color: fill, shape: BoxShape.circle, border: Border.all(color: col.controlLine.withValues(alpha: 0.5)))),
        ));
    Widget btn(String key, String text, VoidCallback? run, {bool? pressed, String? sem, Widget? child}) =>
        dim(run, AppButton(key: ValueKey(key), pressed: pressed, semanticsLabel: sem, onPressed: run, height: 28, fontSize: 12, padding: const EdgeInsets.symmetric(horizontal: 8), child: child ?? Text(text)));
    if (t.map) return _frame(context, t, col, _mapBody(context, t, label, btn));
    Widget note(String x) => Padding(padding: const EdgeInsets.only(top: 6), child: Text(x, style: TextStyle(fontSize: 12, color: col.muted)));
    final own = t.nodeId != null; // 채우기·모양을 따로 줄 수 있는 토픽
    final one = own && (t.multi ? _oneMulti ?? true : _one);
    final body = <Widget>[
      if (own) ...[
        label('어디에 적용할까요'),
        _segments([
          ('deco-scope-level', '레벨 전체', !one, () => _setOne(t, false)),
          ('deco-scope-one', t.multi ? '고른 토픽만' : '이 토픽만', one, () => _setOne(t, true)),
        ]),
      ],
      if (one) ...[
        label('채우기'),
        dots([
          dot('deco-fill-none', null, '채우기 — 레벨 따름', d.fill == null, act(() => _apply((d) => d.copyWith(fill: () => null)))),
          for (final x in DecoColor.values) dot('deco-fill-${x.name}', mc.deco(x).$1, decoColorNames[x]!, d.fill == x, d.shape == DecoShape.none ? null : act(() => _apply((d) => d.copyWith(fill: () => x)))),
        ]),
        if (d.shape == DecoShape.none) note('상자나 둥근 모양일 때 칠해집니다.'),
        label('모양'),
        // 상자 = 기본: 레벨 모양을 따른다
        row([
          for (final x in DecoShape.values)
            btn('deco-shape-${x.name}', x == DecoShape.rect ? '레벨 따름' : decoShapeNames[x]!, act(() => _apply((d) => d.copyWith(shape: x))), pressed: d.shape == x, sem: '모양 ${x == DecoShape.rect ? '— 레벨 따름' : decoShapeNames[x]}'),
        ]),
        label('가지 색(이 노드와 하위로 가는 선)'),
        dots([
          dot('deco-branch-none', null, '가지 색 기본(자동)', d.branch == null, act(() => _apply((d) => d.copyWith(branch: () => null)))),
          for (final x in DecoColor.values) dot('deco-branch-${x.name}', mc.branchOf(x), '가지 ${decoColorNames[x]}', d.branch == x, act(() => _apply((d) => d.copyWith(branch: () => x))), line: true),
        ]),
      ] else
        ..._levelBody(label, note, row, dots, dot, btn, mc),
      Padding(padding: const EdgeInsets.only(top: 18), child: Divider(height: 1, color: col.line)),
      if (!t.multi && !t.range) Padding(padding: const EdgeInsets.only(top: 14), child: Text('이 토픽', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: col.text))),
      if (t.why != null)
        Padding(padding: const EdgeInsets.only(top: 10), child: Text(t.why!, key: const ValueKey('deco-why'), style: TextStyle(fontSize: 13, color: col.muted, height: 1.5))),
      if (!t.key.startsWith('blocked:')) ...[
        if (!t.range) ...[
          label('마커'),
          row([
            for (final m in markerEmojis)
              btn('deco-marker-$m', m, act(() => _apply((d) => d, (v) => toggleMarker(v, m))), pressed: marker == m, sem: '마커 $m'),
          ]),
          if (t.tree && t.nodeId != null) ...[
            label(keyLabel('할 일 ⇧⌘X')),
            row([
              for (final (v, text) in const [(null, '없음'), (false, '할 일'), (true, '완료')])
                btn('deco-check-${v ?? 'none'}', text, act(() {
                  c.setCheck(t.nodeId!, v);
                  c.keyTip('할 일 바꾸기', '⇧⌘X');
                }), pressed: t.checked == v),
            ]),
            // 일정(날짜만): 시작·종료 각각 달력, 하나만 있어도 된다
            label('일정'),
            Builder(builder: (context) {
              final s = c.s;
              final sc = s is WhSession ? s.scheduleOf(t.nodeId!) : null;
              Widget day(String key, String what, String? iso, bool start) {
                final d = isoDay(iso);
                return Expanded(
                  child: AppButton(
                    key: ValueKey(key),
                    height: 34,
                    fontSize: 12,
                    semanticsLabel: '$what ${d == null ? '없음' : dayLong(d)}',
                    onPressed: act(() => c.pickSchedule(t.nodeId!, start: start)),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(children: [ // 칸을 꽉 채운다(날짜가 잘리지 않게)
                      Icon(Icons.event_outlined, size: 15, color: d == null ? col.faint : col.accent),
                      const SizedBox(width: 6),
                      Flexible(child: Text(d == null ? what : dayLong(d), overflow: TextOverflow.ellipsis, style: TextStyle(color: d == null ? col.muted : col.text))),
                    ]),
                  ),
                );
              }

              return Row(children: [
                day('deco-start', '시작', sc?.start, true),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text('~', style: TextStyle(color: col.muted))),
                day('deco-end', '종료', sc?.end, false),
                if (sc != null) ...[
                  const SizedBox(width: 4),
                  AppButton(key: const ValueKey('deco-sched-clear'), icon: true, height: 34, style: BtnStyle.flat, semanticsLabel: '일정 지우기', tooltip: '일정 지우기', onPressed: act(() => c.clearSchedule(t.nodeId!)), child: const Icon(Icons.close_rounded, size: 16)),
                ],
              ]);
            }),
          ],
        ],
        label(t.range ? '범위(고른 형제들을 상자로)' : '경계(이 노드와 하위 전체를 상자로)'),
        Row(children: [
          btn('deco-boundary', d.boundary != null ? '켜짐' : '꺼짐', act(() {
            final turnOn = d.boundary == null; // 여러 토픽이면 모두 같은 쪽으로(이미 있는 경계 제목은 둔다)
            _apply((x) => x.copyWith(boundary: () => turnOn ? x.boundary ?? '' : null));
            c.keyTip('경계 켜기·끄기', '⇧⌘B');
          }),
              pressed: d.boundary != null),
          const SizedBox(width: 6),
          Expanded(child: _field(context, const ValueKey('deco-boundary-title'), _bTitle, _bFocus, '경계 제목(선택)', enabled: on && d.boundary != null)),
        ]),
        label(switch (t) {
          DecoTarget(multi: true, run: null) => '요약(같은 부모의 이어진 형제만 하나로 묶을 수 있습니다)',
          DecoTarget(multi: true) || DecoTarget(range: true) => '요약(고른 형제들을 괄호로 묶고 옆에 글자)',
          DecoTarget(root: true) => '요약(루트에는 쓸 수 없습니다)',
          _ => '요약(자식 전체를 괄호로 묶고 옆에 글자)',
        }),
        _field(context, const ValueKey('deco-summary'), _summary, _sFocus, '요약 글자 — Enter로 반영, 비우면 없음', enabled: on && !t.root && !(t.multi && t.run == null) && c.summaryEdit == null), // 맵에서 쓰는 동안은 한 곳에서만
        if (t.tree && !t.range) ...[
          label('관계선'),
          for (final (id, text) in t.relations)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(children: [
                Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: col.text), maxLines: 1, overflow: TextOverflow.ellipsis)),
                btn('deco-unrel-$id', '지우기', act(() => c.decoUnrel(id)), sem: '관계선 지우기 $text'),
              ]),
            ),
          btn('deco-relation', '관계선 잇기… ${keyLabel('⌘L')}', act(() {
            c.relationKey();
            c.keyTip('관계선 잇기', '⌘L');
          })),
        ],
      ],
      if (t.tree) ...[
        label('떠 있는 토픽(빈 곳 더블클릭으로도 추가)'),
        row([
          btn('deco-float', '추가…', act(c.decoAddFloat)),
        ]),
      ],
      if (t.images) ...[
        label('그림'),
        btn('deco-image', '그림 넣기…', c.locked || c.edit.editing ? null : c.decoImage),
      ],
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, key: const ValueKey('deco-error'), style: TextStyle(fontSize: 13, color: col.danger))),
      const SizedBox(height: 16),
    ];
    return _frame(context, t, col, body);
  }

  void _setOne(DecoTarget t, bool one) => setState(() => t.multi ? _oneMulti = one : _one = one);

  /// 하나만 고르는 버튼 줄(폭을 똑같이 나눈다)
  Widget _segments(List<(String key, String text, bool on, VoidCallback? run)> xs) => Row(children: [
        for (final (i, (key, text, on, run)) in xs.indexed) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(child: AppButton(key: ValueKey(key), pressed: on, onPressed: run, expand: true, height: 30, fontSize: 12, padding: EdgeInsets.zero, child: Text(text))),
        ],
      ]);

  /// 레벨 공통 꾸밈: 고른 레벨의 토픽 모두에(맵 설정으로 저장, 누를 때마다 실행 취소 한 단계)
  List<Widget> _levelBody(
    Widget Function(String) label,
    Widget Function(String) note,
    Widget Function(List<Widget>) row,
    Widget Function(List<Widget>) dots,
    Widget Function(String, Color?, String, bool, VoidCallback?, {bool line}) dot,
    Widget Function(String, String, VoidCallback?, {bool? pressed, String? sem, Widget? child}) btn,
    MapColors mc,
  ) {
    final i = _level ?? c.selectedLevel;
    final name = levelNames[i], v = c.view.style.levels[i];
    VoidCallback? set(String part, String value) => c.canStyleMap ? () => c.setMapOption(levelKey(i, part), value) : null;
    final boxed = v.shape == DecoShape.rect || v.shape == DecoShape.pill;
    final own = c.ownStyledCount(i);
    return [
      const SizedBox(height: 8),
      _segments([for (final (x, n) in levelNames.indexed) ('level-$x', n, x == i, () => setState(() => _level = x))]),
      label('모양'),
      row([
        for (final x in DecoShape.values) btn('level-shape-${x.name}', decoShapeNames[x]!, set('Shape', x.name), pressed: v.shape == x, sem: '$name 모양 ${decoShapeNames[x]}'),
      ]),
      label('채우기'),
      row([
        for (final x in LevelFill.values)
          // 메인은 가지 색이 없어 진하게·연하게가 뜻이 없다
          if (i > 0 || x == LevelFill.auto || x == LevelFill.none) btn('level-fill-${x.name}', x.label, boxed ? set('Fill', x.name) : null, pressed: v.color == null && v.fill == x, sem: '$name 채우기 ${x.label}'),
      ]),
      const SizedBox(height: 6),
      dots([
        for (final x in DecoColor.values) dot('level-fill-${x.name}', mc.deco(x).$1, '$name 채우기 ${decoColorNames[x]}', v.color == x, boxed ? set('Fill', x.name) : null),
      ]),
      if (!boxed) note('상자나 둥근 모양일 때 칠해집니다.'),
      label('글자 크기'),
      row([
        for (final x in LevelSize.values) btn('level-size-${x.name}', x.label, set('Size', x.name), pressed: v.size == x, sem: '$name 글자 크기 ${x.label}'),
      ]),
      if (own > 0) ...[
        label('따로 꾸민 토픽'),
        Align(alignment: Alignment.centerLeft, child: btn('level-clear-own', '$own개도 이 레벨에 맞추기', c.canStyleMap ? () => c.clearOwnStyle(i) : null)),
        note('토픽에 직접 준 채우기·모양을 지웁니다.'),
      ],
    ];
  }

  /// 맵 선택 상태의 패널: 레이아웃 고르기 · 떠 있는 토픽 추가(맵 설정은 이 자리에 더 들어온다)
  List<Widget> _mapBody(BuildContext context, DecoTarget t, Widget Function(String) label, Widget Function(String, String, VoidCallback?, {bool? pressed, String? sem, Widget? child}) btn) {
    final col = AppColors.of(context);
    final v = c.view;
    final cur = v.structure, line = v.connector, st = v.style;
    final mc = v.colorsFor(context);
    // 체크박스 모양 켜고 끄기: 표시는 CheckBoxMark, 누르기·키보드·화면 읽기(toggled)는 AppButton 하나
    Widget check(String key, String text, bool on, VoidCallback run) => AppButton(
          key: ValueKey(key),
          pressed: on,
          semanticsLabel: text,
          onPressed: run,
          height: 30,
          fontSize: 12,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            CheckBoxMark(checked: on, size: 14, color: col.text, fill: col.accent, onFill: col.accentText),
            const SizedBox(width: 6),
            Text(text),
          ]),
        );
    Widget swatch(Color fill, Color edge) => Container(width: 14, height: 14, decoration: BoxDecoration(color: fill, border: Border.all(color: edge), borderRadius: BorderRadius.circular(3)));
    // 썸네일 카드(높이 28 고정 btn에는 들어가지 않는다). 키·눌림·키보드 동작은 AppButton 그대로
    Widget card(String key, String text, VoidCallback run, bool pressed, Widget thumb) => AppButton(
          key: ValueKey(key),
          pressed: pressed,
          semanticsLabel: text,
          onPressed: run,
          height: thumb is StructureThumb ? thumb.size.height + 26 : 28,
          fontSize: 12,
          padding: const EdgeInsets.all(4),
          child: Column(mainAxisSize: MainAxisSize.min, children: [thumb, const SizedBox(height: 2), Text(text)]),
        );
    return [
      label(keyLabel('구조 ⇧⌘L')),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final s in MapStructure.gallery)
          // 그 구조로 바꿨을 때의 선(고른 선이 없으면 그 구조의 기본)
          card('map-layout-${s.name}', s.label, () => c.setLayout(s), cur == s, StructureThumb(structure: s, connector: v.pickedConnector ?? defaultConnector(s), colors: mc)),
      ]),
      label('선 모양'),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final k in Connector.values)
          card('map-connector-${k.name}', k.label, () => c.setConnector(k), line == k, StructureThumb(structure: cur, connector: k, colors: mc, size: const Size(64, 40))),
      ]),
      // ---- 맵 설정 ----
      label('색 테마'),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final x in MapTheme.values)
          btn('map-opt-theme-${x.name}', x.label, () => c.setMapOption('theme', x.name), pressed: st.theme == x, sem: '색 테마 ${x.label}', child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (x != MapTheme.auto) ...[swatch(x.colors(mc).bg, x.colors(mc).branch), const SizedBox(width: 2), swatch(x.colors(mc).root, x.colors(mc).root), const SizedBox(width: 4)],
            Text(x.label),
          ])),
      ]),
      label('가지 색'),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final x in MapPalette.values)
          btn('map-opt-palette-${x.name}', x.label, () => c.setMapOption('palette', x.name), pressed: st.palette == x.name, sem: '가지 색 ${x.label}', child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final h in paletteHues(x.name)) Container(width: 8, height: 14, color: mc.paint(h).fill),
            const SizedBox(width: 6),
            Text(x.label),
          ])),
        btn('map-palette-custom', '직접 고르기…', () => c.pickPalette([for (final h in st.hues) mc.paint(h).fill]), pressed: !MapPalette.values.any((x) => x.name == st.palette), sem: '가지 색 직접 고르기'),
      ]),
      if (!st.rainbow) Padding(padding: const EdgeInsets.only(top: 6), child: Text('아래 「보기」의 무지개 가지를 켜면 이 색을 씁니다.', style: TextStyle(fontSize: 12, color: col.muted))),
      label('바탕'),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final x in MapBg.values)
          btn('map-opt-background-${x.name}', x.label, () => c.setMapOption('background', x.name), pressed: st.background == x, sem: '바탕 ${x.label}', child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (x.color != null) ...[swatch(x.color!, col.controlLine), const SizedBox(width: 4)],
            Text(x.label),
          ])),
      ]),
      label('글꼴'),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final x in MapFont.values) btn('map-opt-font-${x.name}', x.label, () => c.setMapOption('font', x.name), pressed: st.font == x, sem: '글꼴 ${x.label}'),
      ]),
      label('선 굵기'),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final x in LineWidth.values) btn('map-opt-lineWidth-${x.name}', x.label, () => c.setMapOption('lineWidth', x.name), pressed: st.lineWidth == x, sem: '선 굵기 ${x.label}'),
      ]),
      label('보기'),
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final (key, text, _) in mapToggles)
          if (key != 'freeLayout' && key != 'overlap') // 배치 설정은 아래 「배치」 칸
            btn('map-opt-$key', text, () => c.setMapOption(key, !st.flag(key)), pressed: st.flag(key), sem: text),
      ]),
      label('내 디자인(이 기기에 저장)'),
      for (final Design d in c.designs)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(children: [
            Expanded(child: AppButton(key: ValueKey('design-${d.name}'), height: 28, fontSize: 12, semanticsLabel: '디자인 적용 ${d.name}', tooltip: '이 맵에 적용', onPressed: () => c.applyDesign(d), child: Text(d.name, overflow: TextOverflow.ellipsis))),
            const SizedBox(width: 4),
            if (t.tree) ...[
              btn('design-new-${d.name}', '새 맵', () => c.toggleDesignForNew(d.name), pressed: d.forNew, sem: '새 맵에 쓰기 ${d.name}'),
              const SizedBox(width: 4),
            ],
            AppButton(key: ValueKey('design-rename-${d.name}'), icon: true, height: 28, style: BtnStyle.flat, semanticsLabel: '디자인 이름 바꾸기 ${d.name}', tooltip: '이름 바꾸기', onPressed: () => c.renameDesign(d.name), child: const Icon(Icons.edit_outlined, size: 15)),
            AppButton(key: ValueKey('design-delete-${d.name}'), icon: true, height: 28, style: BtnStyle.flat, semanticsLabel: '디자인 지우기 ${d.name}', tooltip: '지우기', onPressed: () => c.deleteDesign(d.name), child: const Icon(Icons.close_rounded, size: 16)),
          ]),
        ),
      Wrap(children: [btn('design-save', '지금 디자인 저장…', c.saveDesign)]),
      if (t.tree && c.designs.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('이름을 누르면 이 맵에 적용, 「새 맵」을 켜면 앞으로 만드는 맵에 씁니다.', style: TextStyle(fontSize: 12, color: col.muted))),
      // ---- 배치: 기본은 정렬, 체크하면 자유 배치 — .whmind만(노드 자리를 파일에 저장) ----
      if (t.tree) ...[
        label('배치'),
        check('map-opt-freeLayout', '자유 배치 — 끌어서 자리 옮기기', st.freeLayout, () => c.setMapOption('freeLayout', !st.freeLayout)),
        if (st.freeLayout) ...[
          const SizedBox(height: 4),
          check('map-opt-overlap', '겹쳐 놓기 허용', st.overlap, () => c.setMapOption('overlap', !st.overlap)),
          if (!freeStructures.contains(cur))
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('자유 배치는 이 구조에서는 쓰지 않습니다(나무형·트리 구조도만).', style: TextStyle(fontSize: 12, color: col.muted)))
          else ...[
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('끌면 자리 옮기기, ⌥를 누르고 끌면 부모 바꾸기, ⌥⇧+방향키로 20씩. 끄면 다시 정렬된 모습(옮긴 자리는 남아 다시 켜면 돌아옴). 터치에서 부모를 바꾸려면 잘라내기·붙여넣기.', style: TextStyle(fontSize: 12, color: col.muted))),
            Padding(padding: const EdgeInsets.only(top: 4), child: btn('map-free-reset', keyLabel('전체 정렬 ⌥⌘0'), c.tidyAll, sem: '전체 정렬')),
          ],
        ],
      ],
      if (t.tree) ...[
        label('떠 있는 토픽(빈 곳 더블클릭으로도 추가)'),
        btn('deco-float', '추가…', c.decoAddFloat),
      ],
      const SizedBox(height: 16),
    ];
  }

  Widget _frame(BuildContext context, DecoTarget t, AppColors col, List<Widget> body) {
    return Focus(
      focusNode: c.decoFocus,
      onKeyEvent: (_, e) {
        if (e is KeyUpEvent || _composing) return KeyEventResult.ignored;
        // 꾸밈 패널 키(기본 ⇧⌘K, 패널 안): 닫고 맵으로. 전역 키는 패널 안에서 아웃라인·도움말만 받으므로 여기서
        if (keymap.hits(Cmd.deco, e)) {
          c.closeDeco();
          return KeyEventResult.handled;
        }
        if (e.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
        c.focusMap(); // 패널은 열린 채 맵으로
        return KeyEventResult.handled;
      },
      child: Semantics(
        container: true,
        label: '꾸밈',
        explicitChildNodes: true,
        child: DecoratedBox(
          key: const ValueKey('deco-panel'),
          decoration: BoxDecoration(
            color: col.surface,
            border: widget.sheet ? Border(top: BorderSide(color: col.line)) : Border(left: BorderSide(color: col.line)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: col.line))),
              child: Row(children: [
                Icon(Icons.palette_outlined, size: 18, color: col.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(t.name.isEmpty ? '꾸밈' : '꾸밈 — ${t.name}',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: col.text)),
                  ),
                ),
                AppButton(key: const ValueKey('deco-close'), icon: true, style: BtnStyle.flat, semanticsLabel: '꾸밈 패널 닫기', tooltip: '닫기  ${keyLabel('⇧⌘K')}', onPressed: () {
                  c.closeDeco();
                  c.keyTip('꾸밈 패널 닫기', '⇧⌘K');
                }, child: const Icon(Icons.close_rounded, size: 18)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: _segments([
                ('deco-tab-style', '스타일', !t.map, c.canStyleMap ? () => c.decoTab(map: false) : null),
                ('deco-tab-map', '맵', t.map, c.canStyleMap ? () => c.decoTab(map: true) : null),
              ]),
            ),
            Flexible(
              child: SingleChildScrollView(
                key: ValueKey(t.map), // 탭마다 맨 위에서 시작
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: body),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
