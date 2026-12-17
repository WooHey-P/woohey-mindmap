// 웹에서 쓰는 동봉 글꼴: 한글을 Google 글꼴 CDN에서 받지 않도록 Noto Sans KR 하위 집합
// (한글 11,172자 + 라틴·문장부호, 400·700)과 UI 기호 5자(⌥⌫▾☰⤢)만 담은 기호 글꼴. 데스크톱·모바일은 시스템 글꼴.
// 이모지·드문 기호는 지금처럼 Flutter 웹 대체 글꼴(CDN). 글꼴 원본·라이선스: assets/fonts/OFL.txt
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show FontLoader, rootBundle;

const String? uiFontFamily = kIsWeb ? 'NotoSansKR' : null;
const List<String>? uiFontFallback = kIsWeb ? ['NotoSansSymbols2UI', 'NotoSansSymbolsUI'] : null;

/// 고정폭 글자의 한글·UI 기호 대체(웹은 시스템 고정폭 글꼴에 한글·⌥ 등이 없을 수 있다)
const List<String> monoKoFallback = [if (kIsWeb) ...['NotoSansKR', 'NotoSansSymbols2UI', 'NotoSansSymbolsUI']];

const codeFamily = 'Menlo'; // 맵 글자 고정폭(앱 UI 고정폭은 app/theme.dart monoFamily)
const codeFallback = ['SF Mono', 'Consolas', 'Courier New', 'monospace', ...monoKoFallback];

/// 맵 글자(노드 제목·메모·요약·경계 제목·편집 입력란) 고정폭 여부 — 맵 설정 「글꼴」, 앱이 투영 때 넣는다.
/// shortcut: 전역 상태(layoutSpacing과 같다) — 맵을 여럿 동시에 그리게 되면 NodeView 인자로
bool mapMono = false;
String? get mapFontFamily => mapMono ? codeFamily : uiFontFamily;
List<String>? get mapFontFallback => mapMono ? codeFallback : uiFontFallback;

/// 웹: 동봉 글꼴이 등록될 때까지 첫 화면을 그리지 않는다. 받는 도중 한글을 그리면 엔진이 그 틈에
/// Google 글꼴 CDN에서 대체 글꼴을 받는다(네트워크 기록으로 확인). 데스크톱·모바일은 아무것도 안 한다
Future<void> loadBundledFonts() async {
  if (!kIsWeb) return;
  Future<void> load(String family, List<String> files) {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(rootBundle.load(f));
    }
    return l.load();
  }

  try {
    await Future.wait([
      load('NotoSansKR', ['assets/fonts/NotoSansKR-Regular.ttf', 'assets/fonts/NotoSansKR-Bold.ttf']),
      load('NotoSansSymbols2UI', ['assets/fonts/NotoSansSymbols2-UI.ttf']),
      load('NotoSansSymbolsUI', ['assets/fonts/NotoSansSymbols-UI.ttf']),
    ]);
  } catch (_) {
    // 글꼴을 못 받아도 앱은 뜬다(대체 글꼴로 그린다)
  }
}
