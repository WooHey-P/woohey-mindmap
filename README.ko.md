# woohey-mindmap

키보드로 펼치는 마인드맵입니다. 맵은 그림·꾸밈까지 `.whmind` 파일 하나에 저장되고,
마크다운(`.md`)은 가져오기·내보내기로 씁니다.

[English](README.md)

![데스크톱의 맵과 아웃라인](docs/screenshots/desktop-map-outline.png)

<p>
  <img src="docs/screenshots/ios-toolbar.png" width="260" alt="iPhone 도구줄">
  <img src="docs/screenshots/android-range.png" width="260" alt="Android 범위 선택">
</p>

## 기능

- **파일 하나에 저장** — `.whmind`는 트리(JSON)와 그림을 담은 zip 패키지입니다.
- **구조 11가지** — 마인드맵·논리흐름도·브레이스·조직도·트리·타임라인·피시본·트리 테이블·행렬·격자, 선 모양·토픽 모양.
- **꾸밈과 그림** — 토픽 모양·색·가지 색, 맵 색 테마·배경·글꼴, 그림 붙여넣기(`⇧⌘K` 꾸밈 패널).
- **관계선·경계·요약** — 떨어진 토픽 잇기(`⌘L`), 가지 묶기(`⇧⌘B`), 형제 묶음 요약, 떠 있는 토픽, 자유 배치와 정렬.
- **마크다운 가져오기·내보내기** — `.md`를 열면 새 맵으로 가져오고 원본은 그대로 둡니다. 맵은 `.md`로 내보낼 수 있습니다.
- **키보드 편집** — `Tab` 자식, `Enter` 형제, `⌘Enter` 부모 삽입, `⌥↑↓` 순서, `⌥←→` 내어쓰기·들여쓰기,
  `Space`·`F2` 제목 편집, `⌥.` 접기, `⇧↑↓` 형제 범위 선택, `⌘C`·`⌘X`·`⌘V` 하위 트리, `⌘Z`·`⇧⌘Z`
  실행 취소·다시 실행. `⌘/`로 전체 단축키를 봅니다(Windows·Android는 `Ctrl`).
- **아웃라인 패널** — 맵과 양방향으로 맞춰지며 실행 취소 이력을 함께 씁니다.
- **메모** — 노드 아래 본문(`⌥Enter`).
- **붙여넣기** — 마크다운이나 XMind식 들여쓰기 글을 하위 트리로.
- **안전한 저장** — 파일로 연 맵은 3초 뒤 자동 저장하고, 저장 전에 외부 변경을 감지하며, 저장 안 된 작업을 백업하고, 쓰다가 실패하면 원본 사본을 남깁니다.
- **한글 입력기 대응** — 글자를 조합하는 동안에는 명령이 실행되지 않습니다.
- **터치 편집** — 휴대폰·태블릿에서 하단 도구줄, 길게 누르기 메뉴, 휴대폰 전체 화면 아웃라인.

## 플랫폼

| 플랫폼 | 상태 |
|---|---|
| 웹(데스크톱 Chrome·Edge) | 확인함. File System Access API가 필요하며 다른 브라우저는 안내를 띄웁니다. |
| macOS | 확인함 |
| iOS·iPadOS | 시뮬레이터에서 확인 |
| Android | 에뮬레이터에서 확인 |
| Windows | 빌드 미확인 |

## 빌드

Flutter **3.50.1**이 필요합니다(`app/.fvmrc`에서 [fvm](https://fvm.app)으로 고정).

```sh
cd app
fvm flutter pub get
fvm flutter run -d macos            # 또는 ios / android / web-server
fvm flutter build web --no-web-resources-cdn
```

## 테스트

```sh
cd app && fvm flutter test                        # 앱(위젯) 테스트
cd app/packages/mindmap_core && fvm dart test     # 파서, 트리 연산, 안전 확인, 문서 세션
```

파서는 micromark·mdast의 Dart 포팅입니다. `app/packages/mindmap_core/test/golden/`의 정답은 원래
JavaScript 라이브러리로 만든 것이며 고정해 둡니다. `test/fixtures/`는 테스트가 읽는 예시 문서입니다.

## 구조

```
app/                          Flutter 앱(웹·macOS·Windows·iOS·Android)
  lib/                        화면, 입력, 플랫폼별 파일 접근
  packages/mindmap_core/      순수 Dart 코어: 원문 위치를 주는 마크다운 파서,
                              트리 연산, 편집 안전 확인, 문서 세션
test/fixtures/                테스트용 예시 마크다운 문서
```

## 알려진 한계

- UTF-8 파일만 열립니다. 단독 CR 줄바꿈 파일은 열지 않고, LF와 CRLF가 섞인 파일은 확인을 받은 뒤 한 가지로 맞춥니다.
- 대화상자가 열린 직후 첫 프레임(약 16ms) 안에 누른 키는 뒤에서 편집 중인 제목에 닿을 수 있습니다.
- 앱은 한 번에 창·탭 하나에서만 쓸 수 있습니다.

## 라이선스

[MIT](LICENSE). 포팅한 코드, 테스트 데이터, 글꼴은 각자의 라이선스를 따릅니다 —
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 참고.
