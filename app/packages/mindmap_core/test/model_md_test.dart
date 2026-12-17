// md 가져오기·내보내기: 루트 규칙, 메모, 체크, frontmatter, 참조 풀기, 그림, 두 왕복 계약, fixtures.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mindmap_core/model.dart';
import 'package:test/test.dart';

String shape(TNode t) => t.children.isEmpty ? t.title : '${t.title}(${t.children.map(shape).join(',')})';

/// 구조·글만(id 무시)
String dump(TNode t, [int d = 0]) => '${'  ' * d}${t.checked == null ? '' : (t.checked! ? '[x]' : '[ ]')}${t.title}'
    '${t.note.isEmpty ? '' : ' {${t.note}}'}\n${t.children.map((c) => dump(c, d + 1)).join()}';

final png = Uint8List.fromList(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));

void main() {
  test('루트 규칙(지금 파서 그대로): 단일 H1 = 루트, H1 없음·여럿 = 파일명 루트, 앞 글 = 루트 메모', () async {
    expect(shape((await importMarkdown('# 제목\n\n- a\n- b\n', 'f')).doc.root), '제목(a,b)');
    expect(shape((await importMarkdown('- a\n- b\n', 'f')).doc.root), 'f(a,b)');
    expect(shape((await importMarkdown('# A\n\n# B\n', 'f')).doc.root), 'f(A,B)');
    expect(shape((await importMarkdown('- x\n\n# A\n', 'f')).doc.root), 'f(x,A)'); // 앞에 목록이면 승격 안 함
    final r = (await importMarkdown('앞 글\n\n# 제목\n\n- a\n', 'f')).doc.root;
    expect(r.title, '제목');
    expect(r.note, '앞 글');
    expect(shape((await importMarkdown('', '빈')).doc.root), '빈');
  });

  test('메모·체크·여러 줄 제목·frontmatter', () async {
    final d = (await importMarkdown('---\na: 1\n---\n# R\n\n- [x] 끝남\n- 두\\\n  줄\n\n  메모 **굵게**\n\n  - 자식\n', 'f')).doc;
    expect(d.root.note, startsWith('---\na: 1\n---'));
    expect(d.root.children[0].checked, true);
    expect(d.root.children[1].title, '두\n줄');
    expect(d.root.children[1].note, '메모 **굵게**');
    expect(d.root.children[1].children.single.title, '자식');
  });

  test('참조 링크: 제목·메모 모두 인라인으로 풀고, 각주 정의는 메모 끝으로', () async {
    final d = (await importMarkdown('# R\n\n- [글][a] 제목\n\n  메모 [b]와 각주[^1]\n\n[a]: https://a.com\n[b]: https://b.com "B"\n[^1]: 각주 본문\n', 'f')).doc;
    final n = d.root.children.single;
    expect(n.title, '[글](https://a.com) 제목');
    expect(n.note, contains('[b](https://b.com "B")')); // 참조는 인라인으로
    expect(n.note, contains('[^1]: 각주 본문'));
  });

  test('꾸밈 훅: 제목 분리 → 스타일·경계·요약', () async {
    TitleSplit split(String t) {
      final m = RegExp(r'^(.*) <!-- mm: (.*) -->$').firstMatch(t);
      if (m == null) return (title: t, style: null, boundary: null, summary: null);
      return (title: m[1]!, style: {'fill': 'red'}, boundary: m[2]!.contains('boundary') ? '' : null, summary: null);
    }

    final d = (await importMarkdown('# R\n\n- a <!-- mm: fill=red boundary -->\n', 'f', split: split)).doc;
    final a = d.root.children.single;
    expect(a.title, 'a');
    expect(a.style, {'fill': 'red'});
    expect(d.boundaryOf(a.id), isNotNull);
  });

  test('그림: 상대 경로는 resources/로 옮기고, 못 읽은 그림은 원래 링크 + 목록, 원격은 건드리지 않음', () async {
    final r = await importMarkdown('# R\n\n- a\n\n  ![사진](img/a.png) ![x](img/없음.png) ![w](https://x.com/a.png)\n', 'f',
        readImage: (segs) async => segs.join('/') == 'img/a.png' ? png : null);
    final note = r.doc.root.children.single.note;
    final rn = resourceName(png, 'png');
    expect(note, contains('![사진]($rn)'));
    expect(note, contains('![x](img/없음.png)'));
    expect(note, contains('https://x.com/a.png'));
    expect(r.resources[rn], png);
    expect(r.missingImages, ['img/없음.png']);
  });

  test('왕복 ①: .whmind → md → .whmind 구조·글 동일(목록이 든 메모는 인용으로 보호)', () async {
    final rn = resourceName(png, 'png');
    final doc = TDoc(root: TNode(title: '루트', note: '루트 메모', children: [
      TNode(title: 'a', note: '메모\n\n- 목록처럼 보이는 메모\n# 헤딩도', checked: false, children: [TNode(title: '두\n줄', checked: true)]),
      TNode(title: '[링크](https://x.com) **굵게**', image: {'src': rn}),
      TNode(title: '# 해시로 시작', note: '평범한 메모'),
    ]));
    final md = exportMarkdown(doc, resourcePath: (r) => '이름 assets/${r.substring(10)}');
    expect(md, contains('> - 목록처럼 보이는 메모'));
    expect(md, contains('![](<이름 assets/'));
    final back = (await importMarkdown(md, '이름', readImage: (s) async => s.last == rn.substring(10) ? png : null)).doc;
    // 인용 기호·그림 링크만 다르고 나머지는 같다
    // 인용 기호·그림 링크·제목 앞 # 이스케이프(\#)만 다르다
    String norm(TNode t) =>
        dump(t).replaceAll(RegExp(r'!\[\]\([^)]*\)\n*'), '').replaceAll(' {}', '').replaceAll(r'\#', '#'); // 인용 기호는 지우지 않는다 — 메모 원문 그대로여야
    final want = TDoc(root: TNode(title: '루트', note: '루트 메모', children: [
      TNode(title: 'a', note: '메모\n\n- 목록처럼 보이는 메모\n# 헤딩도', checked: false, children: [TNode(title: '두\n줄', checked: true)]),
      TNode(title: '[링크](https://x.com) **굵게**'),
      TNode(title: '# 해시로 시작', note: '평범한 메모'),
    ]));
    expect(norm(back.root), norm(want.root));
    expect(back.root.children[1].note, contains(rn)); // 그림은 resources로 돌아온다
  });

  test('왕복 ②: fixtures md → .whmind → md → .whmind 트리 동일, 불변식', () async {
    final dir = Directory('../../../test/fixtures');
    for (final f in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.md'))) {
      final text = f.readAsStringSync().replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceFirst('﻿', '');
      final a = (await importMarkdown(text, 'fx')).doc;
      expect(checkInvariants(a), isNull, reason: f.path);
      final b = (await importMarkdown(exportMarkdown(a), 'fx')).doc;
      expect(dump(b.root), dump(a.root), reason: f.path);
    }
  });

  test('목록 든 메모와 원래 인용 메모가 각각 그대로 돌아온다', () async {
    final doc = TDoc(root: TNode(title: 'R', children: [TNode(title: 'a', note: '메모\n\n- 항목'), TNode(title: 'b', note: '> 원래 인용')]));
    final back = (await importMarkdown(exportMarkdown(doc), 'R')).doc;
    expect(back.root.children[0].note, '메모\n\n- 항목');
    expect(back.root.children[1].note, '> 원래 인용');
  });

  test('메모의 참조 그림도 resources로, 링크 정의 제목 속성 유지', () async {
    final r = await importMarkdown('# R\n\n- [글][a]\n\n  ![사진][p] 그리고 [b]\n\n[p]: img/a.png\n[a]: https://x "설명"\n[b]: https://b.com\n', 'f',
        readImage: (segs) async => segs.join('/') == 'img/a.png' ? png : null);
    final n = r.doc.root.children.single;
    expect(n.title, '[글](https://x "설명")');
    expect(n.note, contains('![사진](${resourceName(png, 'png')})'));
    expect(n.note, contains('[b](https://b.com)'));
  });

  test('내보내기 경로는 실제 그림·링크 목적지만, 공백이면 <>·제목 속성 유지', () {
    final rn = resourceName(png, 'png');
    final doc = TDoc(root: TNode(title: 'R', children: [
      TNode(title: '![사진]($rn)', note: '![사진]($rn "설명") 그리고 `$rn` 코드'),
    ]));
    final md = exportMarkdown(doc, resourcePath: (x) => '이름 assets/${x.substring(10)}');
    expect(md, contains('![사진](<이름 assets/${rn.substring(10)}>)'));
    expect(md, contains('![사진](<이름 assets/${rn.substring(10)}> "설명")'));
    expect(md, contains('`$rn` 코드'));
  });

  test('루트 체크·여러 줄 루트 제목 왕복', () async {
    final a = (await importMarkdown('# [x] R\n', 'f')).doc;
    expect(a.root.checked, true);
    expect((await importMarkdown(exportMarkdown(a), 'f')).doc.root.checked, true);
    final b = TDoc(root: TNode(title: '첫\n둘'));
    expect((await importMarkdown(exportMarkdown(b), 'f')).doc.root.title, '첫\n둘');
  });

  test('코드·이스케이프 속 [a]는 그대로, 그림 제목 속성 유지', () async {
    final r = await importMarkdown('# R\n\n- `[a]` 그리고 \\[a\\] 그리고 [a]\n\n  ```\n  [a]\n  ```\n\n  ![사진](img/a.png "설명")\n\n[a]: https://x\n', 'f',
        readImage: (segs) async => png);
    final n = r.doc.root.children.single;
    expect(n.title, '`[a]` 그리고 \\[a\\] 그리고 [a](https://x)');
    expect(n.note, contains('```\n[a]\n```'));
    expect(n.note, contains('![사진](${resourceName(png, 'png')} "설명")'));
  });

  test('20MB 넘는 그림은 가져오지 않고 원래 링크로', () async {
    final big = Uint8List(maxResourceBytes + 1)..setAll(0, png);
    final r = await importMarkdown('# R\n\n- a\n\n  ![](img/big.png)\n', 'f', readImage: (segs) async => big);
    expect(r.resources, isEmpty);
    expect(r.missingImages, ['img/big.png']);
    expect(r.doc.root.children.single.note, '![](img/big.png)');
  });

  test('그림을 감싼 링크의 두 경로를 모두 겹치지 않게 바꾼다', () {
    final a = resourceName(png, 'png'), b = 'resources/${'2' * 16}.png';
    final doc = TDoc(root: TNode(title: 'R', children: [TNode(title: 'x', note: '[![x]($a)]($b) 끝')]));
    final md = exportMarkdown(doc, resourcePath: (x) => '이름 assets/${x.substring(10)}');
    expect(md, contains('[![x](<이름 assets/${a.substring(10)}>)](<이름 assets/${b.substring(10)}>) 끝'));
  });

  test('코드 안 [^1]·[a]로는 정의를 붙이지 않는다', () async {
    final r = await importMarkdown('# R\n\n- a\n\n  `[^1]` 그리고 `[b]`\n\n[^1]: 실제 각주\n[b]: https://b\n', 'f');
    final n = r.doc.root.children.single;
    expect(n.note, '`[^1]` 그리고 `[b]`');
  });

  test('setext 꼴 메모는 보호 인용으로 내보내 왕복', () async {
    final d = TDoc(root: TNode(title: 'R', note: '메모\n---', children: [TNode(title: 'a')]));
    final back = (await importMarkdown(exportMarkdown(d), 'f')).doc;
    expect(back.root.note, '메모\n---');
    expect(back.root.children.single.title, 'a');
  });
}
