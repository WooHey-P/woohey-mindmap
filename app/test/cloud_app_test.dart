// 클라우드 사용자 여정(계획 1단계 「상태별 입구」): 로그아웃·로그인·토큰 폐기 × 맵 수 × 연결 × 화면.
// 서버는 메모리 가짜(cloud_fake.dart), 로컬 파일은 FakeAccess.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ValueKey, TextField, CustomPaint, Text;
import 'package:mindmap_core/model.dart' as m;
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/app/dialogs.dart' show SignInDialog;
import 'package:woohey_mindmap/app/widgets.dart' show AppButton;
import 'package:woohey_mindmap/cloud/cloud_account.dart';
import 'package:woohey_mindmap/cloud/cloud_api.dart';
import 'package:woohey_mindmap/file/access.dart' show AccessError;
import 'package:woohey_mindmap/cloud/tokens.dart';
import 'package:woohey_mindmap/file/fake.dart' show FakeStore;
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/cloud_access.dart';
import 'package:woohey_mindmap/file/flow.dart' show SaveStatus;

import 'app_harness.dart';
import 'cloud_fake.dart';

final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

Future<void> settle(WidgetTester t) async {
  await t.pumpAndSettle();
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  await t.pumpAndSettle();
}

Future<void> menu(WidgetTester t, String item) async {
  await t.tap(find.byKey(const ValueKey('btn-file')));
  await t.pumpAndSettle();
  await t.tap(find.text(item));
  await settle(t);
}

Future<void> answer(WidgetTester t, String v) async {
  await t.enterText(find.byKey(const ValueKey('dlg-name')), v);
  await t.testTextInput.receiveAction(TextInputAction.done);
  await settle(t);
}

/// 로그인 방식 고르기 대화상자에서 [provider]를 누르고 로그인 창에서 [who]로 로그인
Future<void> pickLogin(WidgetTester t, FakeCloud cloud, String who, [String provider = 'Google']) async {
  expect(find.byType(SignInDialog), findsOneWidget);
  cloud.nextWho = who;
  await t.tap(find.byKey(ValueKey('signin-${provider.toLowerCase()}')));
  await settle(t);
}

/// 첫 화면에 보이는 클라우드 계정 이름
String accountName(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('cloud-account'))).data!;

/// 첫 화면 「⋯」([more])를 열어 [item]을 고른다
Future<void> pickMore(WidgetTester t, String more, String item) async {
  await t.tap(find.byKey(ValueKey(more)));
  await settle(t);
  await t.tap(find.byKey(ValueKey('ctx-$item')));
  await settle(t);
}

Future<void> tapText(WidgetTester t, String s) async {
  await t.tap(find.text(s));
  await settle(t);
}

/// 첫 화면에서 새 맵 → 루트 제목
Future<void> newMap(WidgetTester t, String title) async {
  await t.tap(find.byKey(const ValueKey('welcome-new')));
  await t.pumpAndSettle();
  await type(t, title);
  await press(t, LogicalKeyboardKey.enter);
}

/// 루트에 자식 하나 더(편집 → dirty)
Future<void> addChild(WidgetTester t, String title) async {
  await press(t, LogicalKeyboardKey.tab);
  await type(t, title);
  await press(t, LogicalKeyboardKey.enter);
}

String rootOf(FakeCloud cloud, String id) => m.decodePackage(cloud.maps[id]!.bytes).doc.root.title;
List<String> kidsOf(FakeCloud cloud, String id) => [for (final n in m.decodePackage(cloud.maps[id]!.bytes).doc.root.children) n.title];

/// 로그인 + 새 맵 + 「클라우드에 저장…」까지. 만든 맵 id
Future<String> savedToCloud(WidgetTester t, AppEnv e, FakeCloud cloud, [String title = '계획']) async {
  await newMap(t, title);
  await menu(t, '클라우드에 저장…');
  await answer(t, '$title.whmind');
  final id = (e.c.flow.handle as CloudFile).id!;
  expect(rootOf(cloud, id), title);
  return id;
}

void main() {
  testWidgets('클라우드를 끈 빌드(기존 사용자): 첫 화면·파일 메뉴에 클라우드 입구 없음', (t) async {
    final e = await pumpApp(t, whmind: true);
    expect(find.byKey(const ValueKey('welcome-cloud')), findsNothing);
    await newMap(t, '계획');
    await t.tap(find.byKey(const ValueKey('btn-file')));
    await t.pumpAndSettle();
    expect(find.text('클라우드에 저장…'), findsNothing);
    expect(find.text('시작 화면'), findsNothing);
    expect(find.text('다른 이름으로 저장…'), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    await close(t, e);
  }, variant: mac);

  testWidgets('A 로그아웃 → 첫 화면 로그인: 방식 고르기 → 창 닫음(조용히) → 실패 안내 → 다시 → 빈 목록 안내·0/3', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: cloud.account());
    await settle(t);
    expect(find.byKey(const ValueKey('cloud-signin')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('cloud-signin')));
    await settle(t);
    expect(find.byType(SignInDialog), findsOneWidget);
    expect(find.textContaining('방식이 다르면 다른 계정입니다'), findsOneWidget);
    expect(find.text('Apple로 계속하기'), findsOneWidget);
    expect(find.text('Google 계정으로 계속하기'), findsOneWidget);
    // 로그인 창을 닫음: 대화상자 없이 원래 화면
    cloud.nextWho = null;
    await t.tap(find.byKey(const ValueKey('signin-google')));
    await settle(t);
    expect(find.byType(SignInDialog), findsNothing);
    expect(e.c.cloud!.signedIn, false);
    // 제공자 거부: 같은 대화상자에 안내
    await t.tap(find.byKey(const ValueKey('cloud-signin')));
    await settle(t);
    cloud.nextWho = 'me@ex.com';
    cloud.browserError = 'cancelled';
    await t.tap(find.byKey(const ValueKey('signin-google')));
    await settle(t);
    expect(find.descendant(of: find.byKey(const ValueKey('signin-note')), matching: find.text('로그인하지 못했습니다')), findsOneWidget); // 제목이 실패 안내로
    expect(find.descendant(of: find.byKey(const ValueKey('signin-google')), matching: find.byType(CustomPaint)), findsOneWidget); // G 로고
    cloud.browserError = null;
    await pickLogin(t, cloud, 'me@ex.com');
    expect(e.c.cloud!.signedIn, true);
    expect(e.c.toastMsg, contains('클라우드에 로그인했습니다 · me@ex.com'));
    expect(accountName(t), 'me@ex.com');
    expect(find.textContaining('아직 클라우드 맵이 없습니다'), findsOneWidget);
    expect(find.text('0 / 3개 사용'), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  // 웹은 로그인 창이 닫혀도 알 수 없다: 기다리는 동안 버튼이 막히면 대기 시간 내내 막다른 길
  for (final reopen in [true, false]) {
    testWidgets('A 로그인 창을 기다리는 동안 「클라우드 로그인…」: ${reopen ? '웹 — 다시 눌러 새로 시작' : '앱 — 막음(시스템 창이 닫힘을 알린다)'}', (t) async {
      final cloud = FakeCloud();
      final first = Completer<Uri>();
      var calls = 0;
      final a = CloudAccount(CloudApi(Uri.parse('https://cloud.test'), cloud.client()), MemoryTokenStore(), reopenSignIn: reopen, browser: (u, s) {
        if (++calls == 1) return first.future;
        if (!first.isCompleted) first.completeError(const AccessError(cancelledError, '새 로그인으로 바뀜')); // auth_web.dart처럼
        return cloud.browser(u, s);
      });
      final e = await pumpApp(t, whmind: true, cloud: a);
      await settle(t);
      await t.tap(find.byKey(const ValueKey('cloud-signin')));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('signin-apple')));
      await t.pump();
      expect(a.canSignIn, reopen);
      if (!reopen) {
        expect(t.widget<AppButton>(find.byKey(const ValueKey('cloud-signin'))).onPressed, isNull);
        first.completeError(const AccessError(cancelledError, '창 닫음'));
        await settle(t);
        expect(a.canSignIn, true);
        await close(t, e);
        return;
      }
      await t.tap(find.byKey(const ValueKey('cloud-signin')));
      await settle(t);
      await pickLogin(t, cloud, 'me@ex.com');
      expect(a.signedIn, true);
      expect(accountName(t), 'me@ex.com');
      expect(find.byType(SignInDialog), findsNothing); // 앞 요청은 조용히 끝남
      await close(t, e);
    }, variant: mac);
  }

  testWidgets('A 로그인 방식 목록을 못 받음: 다시 시도 → 목록', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: cloud.account());
    await settle(t);
    cloud.offline = true;
    await t.tap(find.byKey(const ValueKey('cloud-signin')));
    await settle(t);
    expect(find.text('클라우드에 연결하지 못했습니다'), findsOneWidget);
    cloud.offline = false;
    await tapText(t, '다시 시도');
    await pickLogin(t, cloud, 'me@ex.com');
    expect(e.c.cloud!.signedIn, true);
    await close(t, e);
  }, variant: mac);

  testWidgets('A 편집 중 「클라우드에 저장…」: 로그인부터 하고 편집은 그대로 이어서 저장, 이후 ⌘S는 클라우드로', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: cloud.account());
    await newMap(t, '여행');
    await menu(t, '클라우드에 저장…');
    await pickLogin(t, cloud, 'me@ex.com');
    expect(find.text('저장할 파일 이름'), findsOneWidget); // 로그인 뒤 바로 이름
    expect(t.widget<TextField>(find.byKey(const ValueKey('dlg-name'))).controller!.text, '여행.whmind');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    final h = e.c.flow.handle as CloudFile;
    expect(rootOf(cloud, h.id!), '여행');
    expect(e.c.saveStatus, SaveStatus.saved);
    await addChild(t, '제주');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await settle(t);
    expect(kidsOf(cloud, h.id!), ['제주']);
    expect(cloud.maps[h.id!]!.rev, 2);
    await close(t, e);
  }, variant: mac);

  testWidgets('G 다른 기기에서 바뀜 → ⌘S: 「다른 기기에서」 충돌 4선택, 다시 열기로 그쪽 내용', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    final other = m.TDoc(root: m.TNode(title: '다른 기기'));
    cloud.remoteWrite(id, '');
    cloud.maps[id]!.bytes = m.encodePackage(m.Package(other, const {}));
    await addChild(t, '내 편집');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await settle(t);
    expect(find.text('다른 기기에서 맵이 바뀌었습니다'), findsOneWidget);
    expect(find.text('덮어쓰기…'), findsOneWidget);
    await tapText(t, '파일 다시 열기…');
    await tapText(t, '버리고 다시 열기');
    expect((e.c.s! as WhSession).tree.title, '다른 기기');
    expect(rootOf(cloud, id), '다른 기기');
    await close(t, e);
  }, variant: mac);

  testWidgets('G 자동 저장 중 다른 기기 변경: 대화상자 없이 자동 저장 멈춤 안내', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    cloud.remoteWrite(id, 'x');
    await addChild(t, '내 편집');
    await t.runAsync(() => e.c.flow.autoSave());
    await settle(t);
    expect(find.text('다른 기기에서 맵이 바뀌었습니다'), findsNothing);
    expect(e.c.toastMsg, contains('다른 기기에서 맵이 바뀌어 자동 저장을 멈췄습니다'));
    await close(t, e);
  }, variant: mac);

  testWidgets('E 오프라인 ⌘S: 연결 안내 + 다시 시도·다른 이름으로 저장, 다시 연결되면 다시 시도로 저장', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    await addChild(t, '오프라인 편집');
    cloud.offline = true;
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await settle(t);
    expect(find.textContaining('클라우드에 연결하지 못했습니다'), findsOneWidget);
    expect(find.text('다른 이름으로 저장'), findsOneWidget);
    cloud.offline = false;
    await tapText(t, '다시 시도');
    expect(kidsOf(cloud, id), ['오프라인 편집']);
    expect(e.c.saveStatus, SaveStatus.saved);
    await close(t, e);
  }, variant: mac);

  testWidgets('E 새 맵 생성 응답을 잃음(서버엔 만들어짐) → 다시 시도: 같은 맵으로 이어 저장, 한도·같은 이름에 안 막힘', (t) async {
    final cloud = FakeCloud()..limit = 1;
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    await newMap(t, '계획');
    cloud.loseCreateResponse = true;
    await menu(t, '클라우드에 저장…');
    await answer(t, '계획.whmind');
    expect(find.textContaining('클라우드에 연결하지 못했습니다'), findsOneWidget);
    expect(cloud.maps, hasLength(1));
    await tapText(t, '다시 시도');
    final h = e.c.flow.handle as CloudFile;
    expect(cloud.maps.keys, [h.id]);
    expect(rootOf(cloud, h.id!), '계획');
    expect(e.c.saveStatus, SaveStatus.saved);
    await addChild(t, '이어서');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await settle(t);
    expect(kidsOf(cloud, h.id!), ['이어서']);
    await close(t, e);
  }, variant: mac);

  testWidgets('D 한도(3개)에서 새로 저장: 맵 수 안내, 다시 시도 없음, 편집 그대로', (t) async {
    final cloud = FakeCloud()..limit = 1;
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    await savedToCloud(t, e, cloud, '하나');
    await menu(t, '시작 화면');
    await newMap(t, '둘');
    await menu(t, '클라우드에 저장…');
    await answer(t, '둘.whmind');
    expect(find.textContaining('맵 수를 다 썼습니다'), findsOneWidget);
    expect(find.text('다시 시도'), findsNothing);
    expect(e.c.flow.handle, isNull);
    expect(cloud.maps, hasLength(1));
    await close(t, e);
  }, variant: mac);

  testWidgets('같은 이름이 클라우드에 있으면 「같은 이름」 확인부터, 덮어쓰기(확인)는 그 맵에 쓴다', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud, '계획');
    await menu(t, '시작 화면');
    await newMap(t, '계획');
    await addChild(t, '새 내용');
    await menu(t, '클라우드에 저장…');
    await answer(t, '계획.whmind');
    expect(find.text('같은 이름의 파일이 이미 있습니다'), findsOneWidget);
    await tapText(t, '덮어쓰기…');
    await tapText(t, '덮어쓰기');
    expect((e.c.flow.handle as CloudFile).id, id);
    expect(kidsOf(cloud, id), ['새 내용']);
    expect(cloud.maps.length, 1);
    expect(e.c.saveStatus, SaveStatus.saved);
    await close(t, e);
  }, variant: mac);

  testWidgets('「시작 화면」: 저장 안 된 변경 확인 → 첫 화면 클라우드 목록에서 다시 열기', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    await addChild(t, '버릴 편집');
    await menu(t, '시작 화면');
    expect(find.text('저장하지 않은 변경이 있습니다'), findsOneWidget);
    await tapText(t, '저장');
    expect(e.c.screen, Screen.welcome);
    expect(kidsOf(cloud, id), ['버릴 편집']);
    expect(find.byKey(ValueKey('cloud-$id')), findsOneWidget);
    expect(find.text('1 / 3개 사용'), findsOneWidget);
    await t.tap(find.byKey(ValueKey('cloud-$id')));
    await settle(t);
    expect(e.c.screen, Screen.editor);
    expect((e.c.flow.handle as CloudFile).id, id);
    await close(t, e);
  }, variant: mac);

  testWidgets('E 오프라인 + 백업 있음: 목록·최근에서 열면 「백업을 새 맵으로 열기」', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    await addChild(t, '못 올린 편집');
    cloud.offline = true;
    await menu(t, '시작 화면');
    await tapText(t, '변경 버리기…');
    await tapText(t, '버리기');
    expect(e.c.screen, Screen.welcome);
    await t.tap(find.byKey(ValueKey('cloud-$id')));
    await settle(t);
    expect(find.text('클라우드 맵을 열지 못했습니다'), findsOneWidget);
    await tapText(t, '백업을 새 맵으로 열기');
    expect(e.c.screen, Screen.editor);
    expect(e.c.flow.handle, isNull); // 새 맵(클라우드 맵은 그대로)
    expect([for (final n in (e.c.s! as WhSession).tree.children) n.title], ['못 올린 편집']);
    await close(t, e);
  }, variant: mac);

  testWidgets('F 서버가 토큰 폐기: 첫 화면이 로그인 버튼으로, 편집 중 ⌘S는 로그인 → 같은 저장', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    cloud.sessions.clear();
    await addChild(t, '나중 편집');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await settle(t);
    expect(find.text('클라우드 로그인이 필요합니다'), findsOneWidget);
    await tapText(t, '로그인…');
    await pickLogin(t, cloud, 'me@ex.com');
    expect(kidsOf(cloud, id), ['나중 편집']);
    await close(t, e);
  }, variant: mac);

  testWidgets('F 다른 계정으로 로그인해 저장 못 함: 「다른 계정으로 로그인…」 → 확인 → 원래 계정 → 같은 저장(막다른 길 없음)', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    cloud.sessions.clear();
    await addChild(t, '돌아와 저장');
    await press(t, LogicalKeyboardKey.keyS, meta: true);
    await settle(t);
    await tapText(t, '로그인…');
    await pickLogin(t, cloud, 'me@ex.com', 'Apple'); // 다른 방식 = 다른 계정
    expect(find.text('이 맵에 저장할 수 없습니다'), findsOneWidget);
    expect(kidsOf(cloud, id), isEmpty);
    await tapText(t, '다른 계정으로 로그인…');
    await tapText(t, '로그아웃하고 계속');
    await pickLogin(t, cloud, 'me@ex.com');
    expect(kidsOf(cloud, id), ['돌아와 저장']);
    expect(e.c.cloud!.provider, 'google');
    await close(t, e);
  }, variant: mac);

  testWidgets('F 첫 화면 새로 고침 중 401 → 로그아웃 상태로', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    await settle(t);
    expect(find.byKey(const ValueKey('cloud-menu')), findsOneWidget);
    cloud.sessions.clear();
    await t.runAsync(() => e.c.cloud!.refresh());
    await settle(t);
    expect(find.byKey(const ValueKey('cloud-signin')), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('다른 계정의 최근 클라우드 맵: 열지 않고 안내(백업 이동 없음)', (t) async {
    final cloud = FakeCloud();
    final a = await cloud.signedIn('a@ex.com');
    final e = await pumpApp(t, whmind: true, cloud: a);
    await savedToCloud(t, e, cloud);
    await menu(t, '시작 화면');
    await pickMore(t, 'cloud-menu', 'signout');
    await t.runAsync(() async {
      cloud.nextWho = 'b@ex.com';
      await a.signIn('google');
    });
    await settle(t);
    final recent = (await e.st.recent()).single;
    await t.tap(find.byKey(ValueKey('recent-${recent.docId}')));
    await settle(t);
    expect(find.textContaining('다른 클라우드 계정의 맵입니다'), findsOneWidget);
    expect(e.c.screen, Screen.welcome);
    await close(t, e);
  }, variant: mac);

  testWidgets('맵 삭제(확인) · 로그아웃 · 계정 삭제(두 번 확인)', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    await menu(t, '시작 화면');
    await pickMore(t, 'cloud-more-$id', 'delete');
    await tapText(t, '지우기');
    expect(cloud.maps, isEmpty);
    expect(find.text('0 / 3개 사용'), findsOneWidget);
    // 최근 목록에 남은 지운 맵: 「클라우드에 없습니다」 + 목록에서 지우기만(로컬 다시 찾기 없음)
    await t.tap(find.byKey(ValueKey('recent-${(await e.st.recent()).single.docId}')));
    await settle(t);
    expect(find.text('계획.whmind — 클라우드에 없습니다'), findsOneWidget);
    expect(find.text('다시 찾기…'), findsNothing);
    await tapText(t, '목록에서 지우기');
    await savedToCloud(t, e, cloud, '둘');
    await menu(t, '시작 화면');
    await pickMore(t, 'cloud-menu', 'delete-account');
    await t.tap(find.text('계정 삭제…'));
    await settle(t);
    await tapText(t, '삭제');
    expect(cloud.users, isEmpty);
    expect(cloud.maps, isEmpty);
    expect(find.byKey(const ValueKey('cloud-signin')), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('탭 넘김: 클라우드 요청 진행 중이면 거절, 끝나면 허용', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    await settle(t);
    cloud.hold = Completer<void>();
    final pending = e.c.cloud!.refresh();
    await t.pump();
    expect(await e.inst.prepare!(), '그 탭에서 클라우드 작업 중입니다.');
    cloud.hold!.complete();
    cloud.hold = null;
    await t.runAsync(() => pending);
    await settle(t);
    expect(await e.inst.prepare!(), isNull);
    e.inst.resume!();
    await close(t, e);
  }, variant: mac);

  testWidgets('E 오프라인 재시작 + 최근 파일에서 밀려난 맵: 마지막 목록 행으로 백업에 닿는다', (t) async {
    final cloud = FakeCloud();
    final st = FakeStore();
    final tokens = MemoryTokenStore();
    final e = await pumpApp(t, whmind: true, st: st, cloud: await cloud.signedIn('me@ex.com', tokens));
    final id = await savedToCloud(t, e, cloud);
    await addChild(t, '못 올린 편집');
    await menu(t, '시작 화면');
    await tapText(t, '변경 버리기…');
    await tapText(t, '버리기');
    await close(t, e);
    for (final r in await st.recent()) {
      await st.removeRecent(r.docId);
    }
    cloud.offline = true;
    final e2 = await pumpApp(t, whmind: true, st: st, cloud: cloud.account(tokens));
    await settle(t);
    expect(find.text('클라우드에 연결하지 못했습니다. 마지막으로 받은 목록입니다.'), findsOneWidget);
    await t.tap(find.byKey(ValueKey('cloud-$id')));
    await settle(t);
    await tapText(t, '백업을 새 맵으로 열기');
    expect([for (final n in (e2.c.s! as WhSession).tree.children) n.title], ['못 올린 편집']);
    await close(t, e2);
  }, variant: mac);

  testWidgets('다른 기기에서 지운 맵: 목록에서 열면 백업을 복구 목록으로 옮기고 행을 뺀다, 메뉴의 최근에서 열면 안내', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    await addChild(t, '남은 편집');
    await menu(t, '시작 화면');
    await tapText(t, '변경 버리기…');
    await tapText(t, '버리기');
    cloud.maps.remove(id);
    await t.tap(find.byKey(ValueKey('cloud-$id')));
    await settle(t);
    expect(find.textContaining('「복구할 수 있는 새 맵」에 있습니다'), findsOneWidget);
    await tapText(t, '확인');
    expect(find.byKey(ValueKey('cloud-$id')), findsNothing);
    expect(find.text('복구할 수 있는 새 맵'), findsOneWidget);
    // 편집기에서 메뉴의 최근 파일로 같은 맵
    await newMap(t, '다른 맵');
    await menu(t, '☁ 계획.whmind');
    await tapText(t, '변경 버리기…'); // 새 맵 「다른 맵」은 저장 안 됨
    await tapText(t, '버리기');
    expect(e.c.toastMsg, contains('클라우드에 없습니다'));
    await close(t, e);
  }, variant: mac);

  testWidgets('이 기기 저장소를 못 읽어도 첫 화면에 클라우드 구역(로그인 입구)', (t) async {
    final cloud = FakeCloud();
    final st = FakeStore()..failStore = true;
    await pumpApp(t, whmind: true, st: st, cloud: cloud.account());
    await settle(t);
    expect(find.byKey(const ValueKey('cloud-signin')), findsOneWidget);
  }, variant: mac);

  testWidgets('F 토큰 폐기 뒤: 자동 저장은 「로그인이 끝나」 멈춤, 맵 삭제는 다시 로그인 안내', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    await savedToCloud(t, e, cloud);
    cloud.sessions.clear();
    await addChild(t, '편집');
    await t.runAsync(() => e.c.flow.autoSave());
    await settle(t);
    expect(e.c.toastMsg, contains('클라우드 로그인이 끝나'));
    // 다시 로그인한 뒤 다른 곳에서 세션이 끊긴 상태로 삭제
    await menu(t, '시작 화면');
    await tapText(t, '변경 버리기…');
    await tapText(t, '버리기');
    await t.tap(find.byKey(const ValueKey('cloud-signin')));
    await settle(t);
    await pickLogin(t, cloud, 'me@ex.com');
    final id = cloud.maps.keys.single;
    cloud.sessions.clear();
    await pickMore(t, 'cloud-more-$id', 'delete');
    await tapText(t, '지우기');
    expect(e.c.toastMsg, contains('로그인이 끝났습니다'));
    expect(find.byKey(const ValueKey('cloud-signin')), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('.md 모드: 오프라인 백업을 새 맵으로 열면 .md 세션 그대로', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, cloud: await cloud.signedIn('me@ex.com'));
    await newMap(t, '노트');
    await menu(t, '클라우드에 저장…');
    await answer(t, '노트.md');
    final id = (e.c.flow.handle as CloudFile).id!;
    await addChild(t, '못 올림');
    cloud.offline = true;
    await menu(t, '시작 화면');
    await tapText(t, '변경 버리기…');
    await tapText(t, '버리기');
    await t.tap(find.byKey(ValueKey('cloud-$id')));
    await settle(t);
    await tapText(t, '백업을 새 맵으로 열기');
    expect(e.c.s, isNot(isA<WhSession>()));
    expect(e.c.s!.text, contains('못 올림'));
    await close(t, e);
  }, variant: mac);

  test('클라우드 기본은 꺼짐(배포 빌드에 입구 없음)', () {
    expect(cloudEnabled, isFalse);
    expect(utf8.encode('x'), isNotEmpty);
  });
}
