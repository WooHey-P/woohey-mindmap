import 'package:flutter_test/flutter_test.dart';
import 'package:mindmap_core/mindmap_core.dart';
import 'package:woohey_mindmap/map/deco.dart';
import 'package:woohey_mindmap/map/title_render.dart';

/// `# 루트` 아래 리스트 항목들
List<MNode> kids(String md) => parse('# 루트\n\n$md\n', 'x.md').children;

void main() {
  group('꾸밈 주석 인식(규칙 1·2)', () {
    test('제목 끝 mm 주석만 꾸밈 — 보이는 제목과 원문으로 나뉜다', () {
      final n = kids('- 생활비 <!-- mm: summary="4~50" -->')[0];
      final s = splitDeco(n);
      expect(s.visible, '생활비');
      expect(s.raw, '<!-- mm: summary="4~50" -->');
      expect(parseDeco(s.raw).summary, '4~50');
      expect(plainTitle(n), '생활비');
      expect(titleRuns(n).map((r) => r.text).join(), '생활비');
    });

    test('헤딩도 같다', () {
      final n = parse('# 자취 준비 <!-- mm: fill=red shape=pill boundary -->\n', 'x.md');
      final d = parseDeco(splitDeco(n).raw);
      expect(d.fill, DecoColor.red);
      expect(d.shape, DecoShape.pill);
      expect(d.boundary, '');
      expect(plainTitle(n), '자취 준비');
    });

    test('접두어 없는 주석·중간 주석·블록 주석은 꾸밈이 아니다(지금처럼 글자/메모)', () {
      final ns = kids('- a <!-- 내 메모 -->\n- b <!-- mm: fill=red --> 뒤\n- c\n\n  <!-- mm: fill=red -->');
      expect(splitDeco(ns[0]).raw, isNull);
      expect(plainTitle(ns[0]), 'a <!-- 내 메모 -->');
      expect(splitDeco(ns[1]).raw, isNull);
      expect(splitDeco(ns[2]).raw, isNull);
      expect(ns[2].notes, isNotEmpty);
    });

    test('여러 줄 주석은 꾸밈이 아니다', () {
      final n = kids('- a <!-- mm: fill=red\n  -->')[0];
      expect(splitDeco(n).raw, isNull);
    });
  });

  group('해석·직렬화(규칙 4·5)', () {
    test('모르는 키는 원문 보존, 바꾼 키만 다시 쓴다', () {
      const raw = '<!-- mm: x-foo="a b" fill=red fill=blue shape=pill -->';
      final d = parseDeco(raw);
      expect(d.fill, DecoColor.red); // 중복은 첫 값
      final out = writeDeco(raw, d.copyWith(fill: () => DecoColor.green));
      expect(out, '<!-- mm: x-foo="a b" fill=green shape=pill -->'); // 바꾼 키의 중복은 함께 지운다
    });

    test('같은 값이면 원문 토큰 그대로(따옴표 방식 유지)', () {
      const raw = '<!-- mm: summary="ab" -->';
      expect(writeDeco(raw, parseDeco(raw).copyWith(fill: () => DecoColor.blue)), '<!-- mm: summary="ab" fill=blue -->');
    });

    test('꾸밈을 모두 끄면 주석 제거, 모르는 키가 남으면 유지', () {
      expect(writeDeco('<!-- mm: fill=red -->', Deco.none), isNull);
      expect(writeDeco('<!-- mm: k=v fill=red -->', Deco.none), '<!-- mm: k=v -->');
    });

    test('공백·따옴표 값은 따옴표와 이스케이프, 다시 읽으면 같다', () {
      final raw = writeDeco(null, const Deco(summary: 'a "b" c', boundary: '경계 제목'))!;
      expect(raw, r'<!-- mm: boundary="경계 제목" summary="a \"b\" c" -->');
      final d = parseDeco(raw);
      expect(d.summary, 'a "b" c');
      expect(d.boundary, '경계 제목');
    });

    test('손상 주석: 꾸밈 없음 + broken, 원문 불변', () {
      const raw = '<!-- mm: summary="안 닫힘 -->';
      final d = parseDeco(raw);
      expect(d.broken, true);
      expect(d.summary, isNull);
      expect(writeDeco(raw, const Deco(fill: DecoColor.red)), raw);
    });

    test('주석을 깨는 글자는 거부(규칙 3)', () {
      expect(decoTextOk('4~50'), true);
      expect(decoTextOk('a-->b'), false);
      expect(decoTextOk('a--b'), false);
      expect(decoTextOk('a>b'), false);
      expect(decoTextOk('a\nb'), false);
    });

    test('joinTitle·stripDecoSuffix', () {
      const raw = '<!-- mm: fill=red -->';
      expect(joinTitle('a', raw), 'a $raw');
      expect(joinTitle('a', null), 'a');
      expect(stripDecoSuffix('a $raw', raw), 'a');
      expect(stripDecoSuffix('a', raw), 'a');
    });

    test('다시 붙인 제목을 파싱하면 같은 꾸밈', () {
      final raw = writeDeco(null, const Deco(fill: DecoColor.teal, summary: '4~50'));
      final n = kids('- ${joinTitle('생활비 **굵게**', raw)}')[0];
      expect(splitDeco(n).visible, '생활비 **굵게**');
      expect(parseDeco(splitDeco(n).raw), const Deco(fill: DecoColor.teal, summary: '4~50'));
    });
  });

  group('검토 회귀', () {
    test('NBSP는 제목 글자 — 나눴다 붙여도 남는다', () {
      final n = kids('- a\u00a0 <!-- mm: fill=red -->')[0];
      final sp = splitDeco(n);
      expect(sp.visible, 'a\u00a0');
      expect(stripDecoSuffix('a\u00a0 ${sp.raw}', sp.raw), 'a\u00a0');
    });

    test('중복 키: 그 키를 바꾸면 중복도 지워져 다시 읽어도 새 값', () {
      for (final raw in ['<!-- mm: fill=red fill=blue -->', '<!-- mm: boundary boundary=t -->', '<!-- mm: shape=pill shape=plain -->', '<!-- mm: summary=a summary=b -->']) {
        final next = Deco.none;
        expect(parseDeco(writeDeco(raw, next)), next, reason: raw);
      }
      // 안 바꾼 키의 중복은 원문 그대로
      expect(writeDeco('<!-- mm: fill=red fill=blue -->', const Deco(fill: DecoColor.red, summary: 's')), '<!-- mm: fill=red fill=blue summary=s -->');
    });
  });

  group('이모지 마커', () {
    test('넣기·바꾸기·빼기', () {
      expect(toggleMarker('할 일', '🔴'), '🔴 할 일');
      expect(toggleMarker('🔴 할 일', '⭐'), '⭐ 할 일');
      expect(toggleMarker('⭐ 할 일', '⭐'), '할 일');
    });
  });

  group('==강조==', () {
    List<(String, bool)> m(String s) => markSplit(s);
    test('기본', () {
      expect(m('a ==b== c'), [('a ', false), ('b', true), (' c', false)]);
      expect(m('==전체=='), [('전체', true)]);
    });
    test('강조 아님: 세 개 이상·빈 강조·공백 경계·안 닫힘', () {
      expect(m('a ===b=== c'), [('a ===b=== c', false)]);
      expect(m('a ==== b'), [('a ==== b', false)]);
      expect(m('a == b == c'), [('a == b == c', false)]);
      expect(m('x ==y'), [('x ==y', false)]);
    });
    test('여러 개', () {
      expect(m('==a== 와 ==b=='), [('a', true), (' 와 ', false), ('b', true)]);
    });
    test('맵 조각·보이는 글자', () {
      final n = kids('- 예산 ==중요== `==코드==`')[0];
      final runs = titleRuns(n);
      expect(runs.where((r) => r.mark).map((r) => r.text).toList(), ['중요']);
      expect(runs.firstWhere((r) => r.code).text, '==코드==');
      expect(plainTitle(n), '예산 중요 ==코드==');
    });
  });
}
