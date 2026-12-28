// 하단 힌트 바. 문구는 ux-mockup.html(rev3) HINTS 기준. 맥이 아니면 키 기호를 Ctrl·Alt·Shift로(keyLabel).
// 힌트 바는 화면 읽기에서 숨긴다(aria-hidden — 같은 내용은 도움말에).
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../ui/help_table.dart' show keyLabel;
import 'theme.dart';
import '../ui/fonts.dart';
import 'widgets.dart';

enum HintKey { relsel, select, selectLeft, root, vroot, range, edit, rootfirst, ime, pending, outline, outline2, outlineTree, outlinePhone, relation, summary, deco, multi, map, memo, memo2, menu }

typedef HintItem = (String kb, String text);

const _hints = <HintKey, (String mode, String cls, List<HintItem> items)>{
  HintKey.select: ('선택', '', [('Tab', '자식'), ('Enter', '아래 형제'), ('글자', '바로 편집'), ('⌥←', '내어쓰기'), ('⌥→', '들여쓰기'), ('⌫', '삭제'), ('⌘Enter', '부모'), ('⌥Enter', '메모')]),
  // 왼쪽 가지는 화면 방향대로 ⌥←가 들여쓰기, ⌥→가 내어쓰기
  HintKey.selectLeft: ('선택', '', [('Tab', '자식'), ('Enter', '아래 형제'), ('글자', '바로 편집'), ('⌥→', '내어쓰기'), ('⌥←', '들여쓰기'), ('⌫', '삭제'), ('⌘Enter', '부모'), ('⌥Enter', '메모')]),
  HintKey.root: ('선택 · 루트', '', [('Tab', '자식'), ('Enter', '자식 (루트는 형제가 없음)'), ('글자', '바로 편집'), ('⌥Enter', '메모')]),
  // 가상 루트(파일명)는 제목을 쓸 수 없다
  HintKey.vroot: ('선택 · 루트(파일 이름)', '', [('Tab', '자식'), ('Enter', '자식'), ('⌥Enter', '메모'), ('', '루트 이름은 파일 이름이라 여기서 바꾸지 않음')]),
  HintKey.range: ('범위 선택', '', [('⌫', '함께 삭제'), ('⌥↑↓', '순서'), ('⌥←→', '내어·들여쓰기'), ('⌘C·⌘X', '복사·잘라내기'), ('⌘Enter', '묶어 부모'), ('Esc', '범위 해제')]),
  HintKey.edit: ('편집 중', 'edit', [('Enter', '확정'), ('Tab', '확정 후 자식'), ('⇧Enter', '줄바꿈'), ('Esc', '취소')]),
  // 루트 제목 입력 중(새 맵 첫 화면 Enter 직후 포함): Tab = 확정 후 자식(기존 자식 뒤에 추가)
  HintKey.rootfirst: ('편집 중 · 루트', 'edit', [('Tab', '확정 후 자식'), ('Enter', '확정'), ('Esc', '취소'), ('⌘S', '저장')]),
  HintKey.ime: ('한글 조합 중', 'ime', [('Enter', '확정'), ('⇧Enter', '줄바꿈'), ('Tab', '조합만 확정'), ('Esc', '조합 취소')]),
  HintKey.pending: ('새 노드', 'edit', [('Enter', '추가'), ('Tab', '추가 후 자식'), ('Esc', '취소'), ('', '제목이 비면 추가하지 않음')]),
  HintKey.outline: ('맵 · 아웃라인 열림', '', [('Tab', '자식'), ('Enter', '아래 형제'), ('⌘Enter', '부모'), ('⌥Enter', '메모'), ('F6', '아웃라인으로'), ('⌘\\', '아웃라인 닫기')]),
  HintKey.outline2: ('아웃라인 입력', 'edit', [('Tab', '들여쓰기'), ('⇧Tab', '내어쓰기'), ('⌥Enter', '메모'), ('Esc', '맵으로'), ('⌘\\', '닫고 맵으로')]),
  // 휴대폰 전체 화면 아웃라인: 맵이 가려져 있어 Esc·F6 = 닫고 맵으로
  HintKey.outlineTree: ('아웃라인 목록', '', [('↑↓', '이동'), ('Enter', '아래에 새 노드'), ('F2', '제목'), ('Tab', '들여쓰기'), ('⌥↑↓', '옮기기'), ('⌥Enter', '메모'), ('Esc', '맵으로')]),
  HintKey.relation: ('관계선 잇기', '', [('←↑↓→', '이을 노드 고르기'), ('Enter', '잇기'), ('Esc', '그만두기')]),
  HintKey.summary: ('요약 쓰는 중', 'edit', [('Enter', '반영'), ('Esc', '취소'), ('', '비우면 요약을 지움')]),
  HintKey.multi: ('여러 노드 선택', '', [('⌫', '모두 삭제'), ('⌘C·⌘X', '복사·잘라내기'), ('⌥.', '모두 접기'), ('⇧⌘K', '모두 꾸미기'), ('끌기', '함께 옮기기'), ('⌘클릭', '넣고 빼기'), ('Esc', '선택 해제')]),
  HintKey.relsel: ('관계선 선택', '', [('⌫', '삭제'), ('Enter', '이름'), ('끌기', '모양 옮기기'), ('Esc', '직전 토픽으로')]),
  HintKey.map: ('맵', '', [('아무 키', '직전 토픽 다시 고르기'), ('토픽 클릭', '그 토픽 고르기'), ('⌘Z·⌘S', '그대로'), ('⇧⌘K', '꾸밈 — 맵 설정')]),
  HintKey.deco: ('꾸밈 패널', '', [('Tab', '다음 항목'), ('Space', '누르기'), ('Enter', '글자 반영'), ('Esc', '맵으로'), ('⇧⌘K', '닫기')]),
  HintKey.outlinePhone: ('아웃라인 입력', 'edit', [('Tab', '들여쓰기'), ('⇧Tab', '내어쓰기'), ('⌥Enter', '메모'), ('Esc', '닫고 맵으로')]),
  HintKey.memo: ('메모', 'edit', [('Enter', '줄바꿈'), ('Tab', '들여쓰기'), ('Esc', '적용하고 닫기'), ('⌘Z', '되돌리기')]),
  HintKey.memo2: ('메모', 'edit', [('Enter', '줄바꿈'), ('Tab', '들여쓰기'), ('Esc', '적용하고 아웃라인으로'), ('⌘Z', '되돌리기')]),
  HintKey.menu: ('파일 메뉴', '', [('↑↓', '이동'), ('Enter', '실행'), ('Esc', '닫고 「파일」 버튼으로')]),
};

/// 받침(ㄹ 제외)이 있으면 '으로', 아니면 '로'
String ro(String word) {
  if (word.isEmpty) return '로';
  final c = word.codeUnitAt(word.length - 1) - 0xac00;
  final jong = c >= 0 && c < 11172 ? c % 28 : 0;
  return jong != 0 && jong != 8 ? '으로' : '로';
}

/// 힌트 바에 그릴 상태
class HintState {
  final HintKey key;
  final String? parentTitle;
  final List<HintItem> extra;
  final bool noHelp; // ⌘/가 작동하지 않는 때(아웃라인·메모 한글 조합 중)
  const HintState(this.key, {this.parentTitle, this.extra = const [], this.noHelp = false});

  String get mode => _hints[key]!.$1;
  String get cls => _hints[key]!.$2;

  /// 경로에 맞춘 Esc 문구까지 반영한 항목(키 기호는 플랫폼에 맞춤)
  List<HintItem> items({bool? apple}) {
    final p = parentTitle;
    return [
      for (final (kb, text) in [..._hints[key]!.$3, ...extra])
        (
          keyLabel(kb, apple: apple),
          switch ((key, p != null && kb == 'Esc')) {
            (HintKey.pending, true) => '취소 · 「$p」${ro(p!)}',
            (HintKey.memo, true) => '적용하고 「$p」${ro(p!)}',
            _ => keyLabel(text, apple: apple),
          },
        ),
    ];
  }

  /// 오른쪽 끝 「⌘/ 모든 단축키」: 한글 조합 중·파일 메뉴에는 쓰지 않는다
  bool get showHelp => key != HintKey.ime && key != HintKey.menu && !noHelp;
}

class HintBar extends StatelessWidget {
  final HintState state;
  const HintBar({super.key, required this.state});

  static const _gap = 16.0;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final items = state.items();
    final helpKey = keyLabel('⌘/');
    const text = TextStyle(fontFamily: uiFontFamily, fontFamilyFallback: uiFontFallback, fontSize: 12); // 잴 때도 동봉 글꼴(웹)
    final kbdStyle = const TextStyle(fontFamily: monoFamily, fontFamilyFallback: monoFallback, fontSize: 11);
    // 그리기(Text)와 같은 글자 크기 배율로 잰다(시스템 글자 크기를 키우면 항목이 넓어진다)
    final scaler = MediaQuery.textScalerOf(context);
    double w(String s, TextStyle st) {
      final tp = TextPainter(text: TextSpan(text: s, style: st), textDirection: TextDirection.ltr, maxLines: 1, textScaler: scaler)..layout();
      final r = tp.width;
      tp.dispose();
      return r;
    }

    double kbdW(String s) => w(s, kbdStyle) + 12;
    double itemW(HintItem it) => (it.$1.isEmpty ? 0 : kbdW(it.$1) + w(' ', text)) + w(it.$2, text);
    final modeStyle = text.copyWith(fontWeight: FontWeight.w600);
    final (modeBg, modeFg, modeBorder) = switch (state.cls) {
      'edit' => (c.accent, c.accentText, c.accent),
      'ime' => (c.warnWeak, c.warn, c.warn),
      _ => (c.surface2, c.text, c.controlLine),
    };
    return ExcludeSemantics(
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(color: c.bg, border: Border(top: BorderSide(color: c.line))),
        child: LayoutBuilder(builder: (context, box) {
          // 넘치면 덜 중요한 뒤쪽 항목부터 뺀다(상태와 「⌘/」는 남긴다)
          final help = state.showHelp ? _gap + kbdW(helpKey) + w(' 모든 단축키', text) : 0.0;
          var used = w(state.mode, modeStyle) + 18 + help;
          final shown = <HintItem>[];
          for (final it in items) {
            final add = _gap + itemW(it);
            if (used + add > box.maxWidth) break;
            used += add;
            shown.add(it);
          }
          return Row(children: [
            // 상태 이름만으로도 넘치면(좁은 폭·큰 글자) 상태 이름을 줄인다 — 「⌘/」는 남긴다
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: math.max(0, box.maxWidth - help)),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), // 가로 8 + 테두리 1 = 잴 때 더하는 18
                decoration: BoxDecoration(color: modeBg, border: Border.all(color: modeBorder), borderRadius: BorderRadius.circular(99)),
                child: Text(state.mode, maxLines: 1, overflow: TextOverflow.ellipsis, style: modeStyle.copyWith(color: modeFg)),
              ),
            ),
            for (final (kb, t) in shown) ...[
              const SizedBox(width: _gap),
              if (kb.isNotEmpty) ...[Kbd(kb), Text(' ', style: text)],
              Text(t, style: text.copyWith(color: c.muted)),
            ],
            const Spacer(),
            if (state.showHelp) ...[Kbd(helpKey), Text(' 모든 단축키', style: text.copyWith(color: c.muted))],
          ]);
        }),
      ),
    );
  }
}
