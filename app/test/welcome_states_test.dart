// 첫 화면 상태 × 입구 표: 상태마다 있어야 할 버튼이 라이트·다크, 폭 320~데스크톱, 글자 1·2배에서 넘치지 않고 보이며 눌러 갈 수 있다
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:woohey_mindmap/app/map_sketch.dart';
import 'package:woohey_mindmap/app/widgets.dart' show AppButton;
import 'package:woohey_mindmap/cloud/push.dart';
import 'package:woohey_mindmap/file/cloud_access.dart' show CloudFile;
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/store.dart';

import 'app_harness.dart';
import 'cloud_app_test.dart' show settle, mac, pickMore, savedToCloud, menu;
import 'cloud_fake.dart';
import 'cloud_push_test.dart' show FakePort;

const longName = '아주 긴 이름의 분기별 사업 계획과 회의 기록 모음.whmind';

FakeStore store({int recents = 0, bool untitled = false, bool guard = false}) {
  final st = FakeStore();
  for (var i = 0; i < recents; i++) {
    st.recents['r$i'] = Recent(docId: 'r$i', name: i == 0 ? longName : '맵 $i.whmind', handle: CloudFile('h$i', '맵', 'u1'), openedAt: 1000 + i);
  }
  if (untitled) st.backups['n_x'] = {'docId': 'n_x', 'rev': 1, 'text': '# $longName', 'baseHash': '', 'name': '제목 없음', 'untitled': true, 'savedAt': 1};
  if (guard) st.addGuard('g', '손상.md', '/tmp/a/b/손상.md', 1, const [1]);
  return st;
}

Finder k(String key) => find.byKey(ValueKey(key));

void main() {
  const views = [(Size(320, 640), 1.0), (Size(320, 640), 2.0), (Size(700, 900), 1.0), (Size(900, 420), 1.0), (Size(900, 600), 2.0), (Size(1400, 900), 1.0)];

  // 상태 이름 → (저장소, 로그인, 켬 뒤 할 일, 있어야 할 것, 없어야 할 것)
  final states = <String, ({FakeStore Function() st, bool? signedIn, Future<void> Function(WidgetTester, AppEnv, FakeCloud, FakePort)? act, List<Finder> has, List<Finder> no})>{
    '클라우드가 꺼진 빌드 · 파일 없음': (st: store, signedIn: null, act: null, has: [find.textContaining('최근에 연 파일은 여기에 표시됩니다')], no: [k('welcome-cloud'), k('cloud-signin'), find.text('최근 파일')]),
    '로그아웃 · 최근 파일 많음': (st: () => store(recents: 12), signedIn: false, act: null, has: [k('cloud-signin'), k('recent-r0'), k('recent-r11')], no: [k('welcome-hero'), k('cloud-menu'), find.text('클라우드 맵')]),
    '복구 · 원본 사본': (
      st: () => store(recents: 1, untitled: true, guard: true),
      signedIn: false,
      act: null,
      has: [find.text('복구'), find.text('백업 버리기…'), find.text('원본 사본 다른 이름으로 저장'), find.text('버리기…'), k('recent-r0'), k('cloud-signin')],
      no: [k('welcome-hero')],
    ),
    '로그인 · 맵 없음 · 알림 꺼짐': (st: store, signedIn: true, act: null, has: [k('cloud-menu'), k('push-on'), find.textContaining('아직 클라우드 맵이 없습니다'), find.text('0 / 3개 사용')], no: [k('cloud-signin')]),
    '목록을 못 받음': (
      st: store,
      signedIn: true,
      act: (t, e, cloud, port) async {
        cloud.offline = true;
        await t.runAsync(() => e.c.cloud!.refresh());
        await settle(t);
      },
      has: [k('cloud-retry'), k('cloud-menu')],
      no: [k('cloud-signin')],
    ),
    '못 보낸 로그아웃': (
      st: store,
      signedIn: true,
      act: (t, e, cloud, port) async {
        cloud.offline = true;
        await t.runAsync(() => e.c.cloud!.signOut());
        await settle(t);
      },
      has: [k('cloud-revoke'), k('cloud-revoke-retry'), k('cloud-signin')],
      no: [k('cloud-menu')],
    ),
    '알림 거부': (
      st: store,
      signedIn: true,
      act: (t, e, cloud, port) async {
        port.answer = PushPerm.denied;
        unawaited(e.c.push!.turnOn());
        await settle(t);
      },
      has: [k('push-recheck'), k('push-off')],
      no: [k('push-on')],
    ),
  };

  for (final MapEntry(key: name, value: s) in states.entries) {
    testWidgets('상태별 입구: $name', (t) async {
      addTearDown(t.platformDispatcher.clearAllTestValues);
      for (final b in Brightness.values) {
        for (final (size, scale) in views) {
          final why = '$name $b $size ×$scale';
          t.platformDispatcher.platformBrightnessTestValue = b;
          t.platformDispatcher.textScaleFactorTestValue = scale;
          final cloud = FakeCloud(), port = FakePort();
          final a = switch (s.signedIn) { null => null, true => await cloud.signedIn('a-rather-long-address@example.com'), false => cloud.account() };
          final e = await pumpApp(t, whmind: true, st: s.st(), cloud: a, push: a == null ? null : CloudPush(a, port), size: size);
          await settle(t);
          await s.act?.call(t, e, cloud, port);
          expect(t.takeException(), isNull, reason: why);
          for (final f in [k('welcome-new'), k('welcome-open'), ...s.has]) {
            expect(f, findsOneWidget, reason: '$why $f');
            await t.ensureVisible(f);
            await t.pump();
            expect(f.hitTestable(), findsOneWidget, reason: '$why $f'); // 굴리면 닿는다
          }
          for (final f in s.no) {
            expect(f, findsNothing, reason: '$why $f');
          }
          await close(t, e);
        }
      }
    }, variant: mac);
  }

  testWidgets('첫 화면 그림: 터치 기기는 키 이름 없이, 키보드 기기는 Tab·Enter와 함께', (t) async {
    for (final (touch, labels) in [(true, ['자식', '형제', '']), (false, ['Tab 자식', 'Enter 형제', ''])]) {
      final e = await pumpApp(t, whmind: true, touch: touch, size: const Size(390, 844));
      await settle(t);
      expect([for (final (label, _) in t.widget<MapSketch>(find.byType(MapSketch)).kids) label], labels);
      await close(t, e);
    }
  }, variant: mac);

  testWidgets('로그인 · 한도를 다 씀: 안내, 맵마다 「⋯」 삭제, 계정 「⋯」 로그아웃·계정 삭제, Esc면 포커스가 「⋯」로', (t) async {
    final cloud = FakeCloud()..limit = 1;
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    final id = await savedToCloud(t, e, cloud);
    await menu(t, '홈');
    expect(find.text('1 / 1개 사용'), findsOneWidget);
    expect(find.text('새로 올리려면 클라우드 맵 하나를 지우세요.'), findsOneWidget);
    Focus.of(t.element(find.descendant(of: k('cloud-menu'), matching: find.byIcon(Icons.more_horiz)))).requestFocus();
    await t.pump();
    await press(t, LogicalKeyboardKey.enter); // 키보드로
    expect(k('ctx-signout'), findsOneWidget);
    expect(k('ctx-delete-account'), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    expect(k('ctx-signout'), findsNothing);
    expect(focusIn(const ValueKey('cloud-menu')), true);
    await pickMore(t, 'cloud-more-$id', 'delete');
    expect(find.text('클라우드 맵을 지울까요?'), findsOneWidget);
    await close(t, e);
  }, variant: mac);

  testWidgets('저장소를 못 읽음: 안내와 클라우드 로그인·새 맵은 그대로, 소개 없음', (t) async {
    final e = await pumpApp(t, whmind: true, st: _BrokenStore(), cloud: FakeCloud().account());
    await settle(t);
    expect(find.text(e.c.ui.storeError), findsOneWidget);
    expect(k('cloud-signin'), findsOneWidget);
    expect(t.widget<AppButton>(k('welcome-new')).onPressed, isNotNull);
    expect(k('welcome-hero'), findsNothing);
    await close(t, e);
  }, variant: mac);
}

class _BrokenStore extends FakeStore {
  @override
  Future<List<Recent>> recent() async => throw StateError('막힘');
}
