// 마감일 알림 사용자 여정(계획 2단계 「상태별 입구」): PUSH 빌드 여부 × 기기 지원 × 로그인 × 권한 × 연결 × 알림 탭.
// 서버는 메모리 가짜(cloud_fake.dart), 플랫폼 알림은 가짜 포트.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ValueKey, AppLifecycleState;
import 'package:woohey_mindmap/app/controller.dart';
import 'package:woohey_mindmap/cloud/cloud_account.dart';
import 'package:woohey_mindmap/cloud/push.dart';
import 'package:woohey_mindmap/cloud/tokens.dart';
import 'package:woohey_mindmap/doc/wh_session.dart';
import 'package:woohey_mindmap/file/cloud_access.dart';

import 'app_harness.dart';
import 'cloud_app_test.dart' show settle, pickLogin, pickMore, tapText, savedToCloud, addChild, menu, newMap, mac;
import 'cloud_fake.dart';

class FakePort implements PushPort {
  bool supported = true;
  PushPerm perm = PushPerm.notDetermined;

  /// 권한 요청에 답할 값
  PushPerm answer = PushPerm.granted;
  String? tok = 'fcm-token-${'x' * 20}';

  /// 있으면 토큰을 이 완료까지 기다린다(APNs 대기)
  Completer<void>? tokenHold;
  String tz = 'Asia/Seoul';
  PushMessage? first;

  /// 있으면 권한 요청이 이 완료까지 기다린다(진행 중 화면)
  Completer<void>? hold;
  int requests = 0;
  final refresh = StreamController<String>.broadcast();
  final fg = StreamController<PushMessage>.broadcast();
  final tap = StreamController<PushMessage>.broadcast();

  @override
  Future<bool> init() async => supported;
  @override
  String get platform => 'ios';
  @override
  Future<PushPerm> permission() async => perm;
  @override
  Future<PushPerm> request() async {
    requests++;
    await hold?.future;
    return perm = answer;
  }

  @override
  Future<String?> token() async {
    await tokenHold?.future;
    return tok;
  }
  @override
  Stream<String> get tokenRefresh => refresh.stream;
  @override
  Stream<PushMessage> get foreground => fg.stream;
  @override
  Stream<PushMessage> get opened => tap.stream;
  @override
  Future<PushMessage?> initial() async => first;
  @override
  Future<String> timeZone() async => tz;
}

Finder get pushText => find.byKey(const ValueKey('push-text'));
String textOfPush(WidgetTester t) => (t.widget(pushText) as dynamic).data as String;

Future<({AppEnv e, FakeCloud cloud, FakePort port})> app(WidgetTester t, {bool signedIn = true, FakePort? port, CloudAccount? account, FakeCloud? cloud}) async {
  final c = cloud ?? FakeCloud();
  final a = account ?? (signedIn ? await c.signedIn('me@ex.com') : c.account());
  final p = port ?? FakePort();
  final e = await pumpApp(t, whmind: true, cloud: a, push: CloudPush(a, p));
  await settle(t);
  return (e: e, cloud: c, port: p);
}

Future<void> tapKey(WidgetTester t, String key) async {
  await t.tap(find.byKey(ValueKey(key)));
  await settle(t);
}

Future<void> turnOn(WidgetTester t) => tapKey(t, 'push-on');

/// 알림을 누른 것처럼(데이터는 서버 cron과 같은 모양)
Future<void> tapAlert(WidgetTester t, FakePort port, Map<String, String> data) async {
  port.tap.add(PushMessage(title: '내일 마감', data: data));
  await settle(t);
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400))); // 열기 차례 확인 간격
  await settle(t);
}

void main() {
  testWidgets('PUSH를 끈 빌드(기존 사용자·클라우드 빌드 포함): 알림 줄 없음', (t) async {
    final cloud = FakeCloud();
    final e = await pumpApp(t, whmind: true, cloud: await cloud.signedIn('me@ex.com'));
    await settle(t);
    expect(find.byKey(const ValueKey('cloud-menu')), findsOneWidget);
    expect(pushText, findsNothing);
    await close(t, e);
  }, variant: mac);

  testWidgets('미지원 기기: 「받을 수 없습니다」, 켜기 버튼 없음', (t) async {
    final r = await app(t, port: FakePort()..supported = false);
    expect(textOfPush(t), contains('이 기기는 마감일 알림을 받을 수 없습니다'));
    expect(find.byKey(const ValueKey('push-on')), findsNothing);
    await close(t, r.e);
  }, variant: mac);

  testWidgets('로그아웃: 알림 줄 없음', (t) async {
    final r = await app(t, signedIn: false);
    expect(find.byKey(const ValueKey('cloud-signin')), findsOneWidget);
    expect(pushText, findsNothing);
    await close(t, r.e);
  }, variant: mac);

  testWidgets('꺼짐 → 알림 받기: 권한 → 토큰 → 서버 등록 → 켜짐(시간대·플랫폼 전달), 묻는 중엔 버튼 비활성', (t) async {
    final r = await app(t);
    expect(textOfPush(t), contains('제목이 Google·Apple 알림 서버를 거쳐'));
    r.port.hold = Completer();
    await t.tap(find.byKey(const ValueKey('push-on')));
    await t.pump();
    expect(textOfPush(t), '알림 권한을 묻는 중…');
    expect(find.byKey(const ValueKey('push-on')), findsNothing);
    r.port.hold!.complete();
    await settle(t);
    expect(textOfPush(t), startsWith('마감일 알림 켜짐'));
    expect(r.cloud.devices[r.port.tok]?.tz, 'Asia/Seoul');
    expect(r.cloud.devices[r.port.tok]?.platform, 'ios');
    await close(t, r.e);
  }, variant: mac);

  testWidgets('권한 거부: 설정 안내 + 다시 확인, 설정에서 허용하고 앱으로 돌아오면 켜짐', (t) async {
    final r = await app(t, port: FakePort()..answer = PushPerm.denied);
    await turnOn(t);
    expect(textOfPush(t), contains('기기 설정에서 이 앱의 알림을 허용'));
    expect(r.cloud.devices, isEmpty);
    r.port.perm = PushPerm.granted; // 설정에서 허용
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(textOfPush(t), startsWith('마감일 알림 켜짐'));
    expect(r.cloud.devices, hasLength(1));
    await close(t, r.e);
  }, variant: mac);

  testWidgets('실패: 토큰 없음·서버 등록 실패는 이유 + 다시 시도', (t) async {
    final r = await app(t, port: FakePort()..tok = null);
    await turnOn(t);
    expect(textOfPush(t), '이 기기의 알림 토큰을 받지 못했습니다.');
    r.port.tok = 'fcm-again-${'x' * 20}';
    r.cloud.devicesFail = 400;
    await tapKey(t, 'push-retry');
    expect(textOfPush(t), '서버에 알림 기기를 등록하지 못했습니다.');
    r.cloud.devicesFail = null;
    await tapKey(t, 'push-retry');
    expect(textOfPush(t), startsWith('마감일 알림 켜짐'));
    await close(t, r.e);
  }, variant: mac);

  testWidgets('켜짐 × 오프라인: 「연결되면 확인」, 다시 연결돼 목록을 받으면 등록', (t) async {
    final r = await app(t);
    r.cloud.offline = true;
    await turnOn(t);
    expect(textOfPush(t), '마감일 알림 켜짐 · 연결되면 서버 등록을 확인합니다.');
    r.cloud.offline = false;
    await t.runAsync(() => r.e.c.cloud!.refresh());
    await settle(t);
    expect(textOfPush(t), startsWith('마감일 알림 켜짐 · 마감'));
    expect(r.cloud.devices, hasLength(1));
    await close(t, r.e);
  }, variant: mac);

  testWidgets('켜짐 × 끄기: 서버 해제 → 꺼짐, 실패하면 이유 + 다시 시도(켜기는 바로 꺼짐)', (t) async {
    final r = await app(t);
    await turnOn(t);
    r.cloud.offline = true;
    await tapKey(t, 'push-off');
    expect(textOfPush(t), '서버에서 알림을 끄지 못했습니다. 연결되면 다시 끕니다.');
    expect(r.e.c.cloud!.pushOn, isFalse);
    expect(find.byKey(const ValueKey('push-off')), findsNothing);
    r.cloud.offline = false;
    await tapKey(t, 'push-retry');
    expect(find.byKey(const ValueKey('push-on')), findsOneWidget);
    expect(r.cloud.devices, isEmpty);
    await close(t, r.e);
  }, variant: mac);

  testWidgets('켜짐 × 로그아웃: 서버가 기기를 지운다, 서버에 못 닿으면 안내하고 다음 연결에 다시 폐기', (t) async {
    final r = await app(t);
    await turnOn(t);
    r.cloud.offline = true;
    await pickMore(t, 'cloud-menu', 'signout');
    expect(r.e.c.toastMsg, contains('마감일 알림은 서버에 닿을 때 멈춥니다'));
    expect(r.cloud.devices, hasLength(1));
    r.cloud.offline = false;
    await t.runAsync(() => r.e.c.cloud!.refresh());
    expect(r.cloud.devices, isEmpty);
    await close(t, r.e);
  }, variant: mac);

  testWidgets('계정별 켜기: 다른 계정으로 로그인하면 꺼짐, 처음 계정으로 돌아오면 다시 켜짐', (t) async {
    final tokens = MemoryTokenStore();
    final cloud = FakeCloud();
    final r = await app(t, cloud: cloud, account: await cloud.signedIn('a@ex.com', tokens));
    await turnOn(t);
    await pickMore(t, 'cloud-menu', 'signout');
    await tapKey(t, 'cloud-signin');
    await pickLogin(t, cloud, 'b@ex.com');
    expect(find.byKey(const ValueKey('push-on')), findsOneWidget);
    await pickMore(t, 'cloud-menu', 'signout');
    await tapKey(t, 'cloud-signin');
    await pickLogin(t, cloud, 'a@ex.com');
    expect(textOfPush(t), startsWith('마감일 알림 켜짐'));
    expect(jsonDecode(tokens.value!)['push'], {'u1': true});
    await close(t, r.e);
  }, variant: mac);

  testWidgets('앱이 앞에 있을 때 온 알림: 토스트', (t) async {
    final r = await app(t);
    r.port.fg.add(const PushMessage(title: '내일 마감: 기획서', data: {}));
    await settle(t);
    expect(r.e.c.toastMsg, '내일 마감: 기획서');
    await close(t, r.e);
  }, variant: mac);

  testWidgets('색인 실패 맵: 알림이 켜져 있으면 「마감일을 읽지 못함」', (t) async {
    final r = await app(t);
    final id = await savedToCloud(t, r.e, r.cloud);
    r.cloud.idx[id] = 'failed';
    await menu(t, '시작 화면');
    expect(find.textContaining('마감일을 읽지 못함'), findsNothing);
    await turnOn(t);
    await t.runAsync(() => r.e.c.cloud!.refresh());
    await settle(t);
    expect(find.textContaining('마감일을 읽지 못함'), findsOneWidget);
    await close(t, r.e);
  }, variant: mac);

  Future<void> resume(WidgetTester t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(t);
  }

  testWidgets('검토 반영: 끄기 실패는 재개·재시작에도 남고, 연결되면 재개 때 서버에서 지운다', (t) async {
    final cloud = FakeCloud();
    final tokens = MemoryTokenStore();
    final r = await app(t, cloud: cloud, account: await cloud.signedIn('me@ex.com', tokens));
    await turnOn(t);
    cloud.offline = true;
    await tapKey(t, 'push-off');
    await resume(t);
    expect(textOfPush(t), '서버에서 알림을 끄지 못했습니다. 연결되면 다시 끕니다.');
    expect(jsonDecode(tokens.value!)['unreg'], {'u1': r.port.tok});
    cloud.offline = false;
    await resume(t);
    expect(find.byKey(const ValueKey('push-on')), findsOneWidget);
    expect(cloud.devices, isEmpty);
    expect(jsonDecode(tokens.value!)['unreg'], isNull);
    await close(t, r.e);
  }, variant: mac);

  testWidgets('검토 반영: 등록이 연결 실패로 남은 채 끄면, 목록을 다시 받아도 다시 등록하지 않는다', (t) async {
    final r = await app(t);
    r.cloud
      ..devicesFail = 503
      ..devicesFailMethod = 'PUT';
    await turnOn(t);
    expect(textOfPush(t), '마감일 알림 켜짐 · 연결되면 서버 등록을 확인합니다.');
    r.cloud.devicesFail = null;
    await tapKey(t, 'push-off');
    await t.runAsync(() => r.e.c.cloud!.refresh());
    await settle(t);
    expect(find.byKey(const ValueKey('push-on')), findsOneWidget);
    expect(r.cloud.devices, isEmpty);
    await close(t, r.e);
  }, variant: mac);

  testWidgets('검토 반영: 등록 요청이 진행 중일 때 끄면 해제가 그 뒤에 닿아 기기가 남지 않는다', (t) async {
    final r = await app(t);
    final gate = Completer<void>();
    r.cloud
      ..hold = gate
      ..holdMethod = 'PUT';
    await t.tap(find.byKey(const ValueKey('push-on')));
    await settle(t);
    expect(textOfPush(t), '서버에 알림 기기를 등록하는 중…');
    r.e.c.push!.turnOff();
    await settle(t);
    gate.complete();
    r.cloud.hold = null;
    await settle(t);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(t);
    expect(r.cloud.log.where((l) => l.endsWith('/api/devices')).toList(), ['PUT /api/devices', 'DELETE /api/devices']);
    expect(r.cloud.devices, isEmpty);
    expect(find.byKey(const ValueKey('push-on')), findsOneWidget);
    await close(t, r.e);
  }, variant: mac);

  testWidgets('검토 반영: 토큰을 기다리는 중 로그아웃해도 멈추지 않고, 다시 로그인하면 이어서 켜진다', (t) async {
    final r = await app(t, port: FakePort()..tokenHold = Completer());
    await t.tap(find.byKey(const ValueKey('push-on')));
    await settle(t);
    expect(textOfPush(t), '이 기기의 알림 토큰을 받는 중…');
    await pickMore(t, 'cloud-menu', 'signout');
    r.port.tokenHold!.complete();
    await settle(t);
    expect(r.e.c.push!.state, PushState.off);
    expect(r.cloud.devices, isEmpty);
    await tapKey(t, 'cloud-signin');
    await pickLogin(t, r.cloud, 'me@ex.com');
    expect(textOfPush(t), startsWith('마감일 알림 켜짐'));
    await close(t, r.e);
  }, variant: mac);

  testWidgets('검토 반영: 못 보낸 로그아웃은 로그아웃 화면에 보이고, 재개·다시 보내기로 서버에 닿는다', (t) async {
    final r = await app(t);
    await turnOn(t);
    final session = r.e.c.cloud!.api.token!;
    r.cloud.offline = true;
    await pickMore(t, 'cloud-menu', 'signout');
    expect(find.byKey(const ValueKey('cloud-revoke')), findsOneWidget);
    await resume(t); // 아직 오프라인
    expect(find.byKey(const ValueKey('cloud-revoke')), findsOneWidget);
    r.cloud.offline = false;
    await resume(t);
    expect(r.cloud.sessions.containsKey(session), isFalse);
    expect(r.cloud.devices, isEmpty);
    expect(find.byKey(const ValueKey('cloud-revoke')), findsNothing);
    await close(t, r.e);
  }, variant: mac);

  testWidgets('검토 반영: 거부 뒤 「다시 확인」 버튼, 묻기·토큰·등록 중 진행 글', (t) async {
    final r = await app(t, port: FakePort()..answer = PushPerm.denied);
    await turnOn(t);
    r.port
      ..perm = PushPerm.granted
      ..tokenHold = Completer();
    await t.tap(find.byKey(const ValueKey('push-recheck')));
    await settle(t);
    expect(textOfPush(t), '이 기기의 알림 토큰을 받는 중…');
    final gate = Completer<void>();
    r.cloud.hold = gate;
    r.port.tokenHold!.complete();
    await settle(t);
    expect(textOfPush(t), '서버에 알림 기기를 등록하는 중…');
    expect(find.byKey(const ValueKey('push-off')), findsNothing);
    gate.complete();
    r.cloud.hold = null;
    await settle(t);
    expect(textOfPush(t), startsWith('마감일 알림 켜짐'));
    await close(t, r.e);
  }, variant: mac);

  testWidgets('검토 반영: Play 서비스 없는 기기(토큰이 PushUnsupported)는 「받을 수 없습니다」', (t) async {
    final r = await app(t, port: _NoPlayPort());
    await turnOn(t);
    expect(textOfPush(t), contains('이 기기는 마감일 알림을 받을 수 없습니다'));
    await close(t, r.e);
  }, variant: mac);

  group('알림 탭', () {
    /// 클라우드 맵(루트 + 자식 「마감」)을 만들고 첫 화면으로. 맵 id·노드 id
    Future<(String, String)> mapWithNode(WidgetTester t, AppEnv e, FakeCloud cloud) async {
      final id = await savedToCloud(t, e, cloud);
      await addChild(t, '마감');
      final node = (e.c.s! as WhSession).selection;
      await press(t, LogicalKeyboardKey.keyS, meta: true);
      await settle(t);
      await menu(t, '시작 화면');
      return (id, node);
    }

    testWidgets('첫 화면에서 탭: 그 맵을 열고 그 노드를 고른다, 같은 맵이 열려 있으면 다시 열지 않고 고르기만', (t) async {
      final r = await app(t);
      final (id, node) = await mapWithNode(t, r.e, r.cloud);
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      expect(r.e.c.screen, Screen.editor);
      expect((r.e.c.flow.handle as CloudFile).id, id);
      final s = r.e.c.s! as WhSession;
      expect(s.selection, node);
      s.select(s.idOf(s.tree)!);
      final reads = r.cloud.log.where((l) => l == 'GET /api/maps/$id').length;
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      expect((r.e.c.s! as WhSession).selection, node);
      expect(r.cloud.log.where((l) => l == 'GET /api/maps/$id').length, reads);
      await close(t, r.e);
    }, variant: mac);

    testWidgets('콜드 스타트: 처음 연 알림은 계정을 읽은 뒤 연다', (t) async {
      final cloud = FakeCloud();
      final tokens = MemoryTokenStore();
      final a = await cloud.signedIn('me@ex.com', tokens);
      final first = await app(t, cloud: cloud, account: a);
      final (id, node) = await mapWithNode(t, first.e, cloud);
      await close(t, first.e);
      final again = cloud.account(tokens); // 새로 켠 앱: 기록에서 읽는다
      final port = FakePort()..first = PushMessage(data: {'kind': 'd0', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      final r = await app(t, cloud: cloud, account: again, port: port);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await settle(t);
      expect((r.e.c.flow.handle as CloudFile).id, id);
      expect((r.e.c.s! as WhSession).selection, node);
      await close(t, r.e);
    }, variant: mac);

    testWidgets('로그아웃 상태에서 탭: 로그인 → 이어서 열기, 취소하면 그대로', (t) async {
      final cloud = FakeCloud();
      final tokens = MemoryTokenStore();
      final first = await app(t, cloud: cloud, account: await cloud.signedIn('me@ex.com', tokens));
      final (id, node) = await mapWithNode(t, first.e, cloud);
      await pickMore(t, 'cloud-menu', 'signout');
      await tapAlert(t, first.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      expect(find.byKey(const ValueKey('signin-google')), findsOneWidget);
      await tapKey(t, 'dlg-cancel');
      expect(first.e.c.screen, Screen.welcome);
      await tapAlert(t, first.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      await pickLogin(t, cloud, 'me@ex.com');
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await settle(t);
      expect((first.e.c.flow.handle as CloudFile).id, id);
      expect((first.e.c.s! as WhSession).selection, node);
      await close(t, first.e);
    }, variant: mac);

    testWidgets('다른 계정의 알림: 취소하면 계정 그대로, 「다른 계정으로 로그인…」 → 확인 → 로그아웃 → 방식 고르기 → 그 계정', (t) async {
      final r = await app(t);
      final me = r.e.c.cloud!.userId;
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u2', 'mapId': '00000000-0000-4000-8000-000000000099', 'nodeId': 'n'});
      expect(find.text('다른 클라우드 계정의 알림입니다'), findsOneWidget);
      await tapText(t, '취소');
      expect(r.e.c.cloud!.userId, me);
      expect(r.e.c.screen, Screen.welcome);
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u2', 'mapId': '00000000-0000-4000-8000-000000000099', 'nodeId': 'n'});
      await tapText(t, '다른 계정으로 로그인…');
      expect(find.text('다른 계정으로 로그인할까요?'), findsOneWidget);
      await tapText(t, '로그아웃하고 계속');
      expect(find.byKey(const ValueKey('signin-google')), findsOneWidget);
      await pickLogin(t, r.cloud, 'other@ex.com', 'Apple');
      expect(r.e.c.cloud!.userId, 'u2');
      expect(r.e.c.cloud!.provider, 'apple');
      await close(t, r.e);
    }, variant: mac);

    testWidgets('편집 중(저장 안 함) 탭: 떠나기 확인에서 취소하면 그대로', (t) async {
      final r = await app(t);
      final (id, node) = await mapWithNode(t, r.e, r.cloud);
      await newMap(t, '쓰는 중');
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      expect(find.text('변경 버리기…'), findsOneWidget);
      await tapText(t, '취소');
      expect(r.e.c.flow.handle, isNull);
      expect((r.e.c.s! as WhSession).tree.title, '쓰는 중');
      await close(t, r.e);
    }, variant: mac);

    testWidgets('묶음 알림: 첫 화면이면 목록 새로 고침, 편집 중이면 토스트', (t) async {
      final r = await app(t);
      await savedToCloud(t, r.e, r.cloud);
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1'});
      expect(r.e.c.toastMsg, contains('마감 항목이 여러 개입니다'));
      expect(r.e.c.screen, Screen.editor);
      await close(t, r.e);
    }, variant: mac);

    testWidgets('노드가 사라진 알림: 맵만 열고 안내', (t) async {
      final r = await app(t);
      final (id, _) = await mapWithNode(t, r.e, r.cloud);
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': 'gone'});
      expect((r.e.c.flow.handle as CloudFile).id, id);
      expect(r.e.c.toastMsg, contains('알림의 항목이 이 맵에 없어'));
      await close(t, r.e);
    }, variant: mac);

    testWidgets('지운 맵의 알림: 「찾을 수 없습니다」, 오프라인(백업 없음): 「열지 못했습니다」, 노드 고르기 없음', (t) async {
      final r = await app(t);
      final (id, node) = await mapWithNode(t, r.e, r.cloud);
      r.cloud.maps.remove(id);
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      expect(find.text('클라우드 맵을 찾을 수 없습니다'), findsOneWidget);
      await tapText(t, '확인');
      expect(r.e.c.screen, Screen.welcome);
      r.cloud.offline = true;
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': '00000000-0000-4000-8000-000000000077', 'nodeId': node});
      expect(find.text('클라우드 맵을 열지 못했습니다'), findsOneWidget);
      await tapText(t, '확인');
      expect(r.e.c.screen, Screen.welcome);
      await close(t, r.e);
    }, variant: mac);

    testWidgets('검토 반영: 완료한 항목의 알림은 맵만 열고 안내(노드를 고르지 않음)', (t) async {
      final r = await app(t);
      final (id, node) = await mapWithNode(t, r.e, r.cloud);
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      r.e.c.setCheck(node, true);
      await press(t, LogicalKeyboardKey.keyS, meta: true);
      await settle(t);
      await menu(t, '시작 화면');
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      expect(r.e.c.toastMsg, contains('이미 완료해 맵만 열었습니다'));
      expect((r.e.c.s! as WhSession).selection, isNot(node));
      await close(t, r.e);
    }, variant: mac);

    testWidgets('검토 반영: 묶음 알림을 첫 화면에서 누르면 목록을 다시 받는다', (t) async {
      final r = await app(t);
      final before = r.cloud.log.where((l) => l == 'GET /api/maps').length;
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1'});
      expect(r.e.c.screen, Screen.welcome);
      expect(r.cloud.log.where((l) => l == 'GET /api/maps').length, before + 1);
      await close(t, r.e);
    }, variant: mac);

    testWidgets('검토 반영: 오프라인 탭 + 백업 있음 → 백업을 새 맵으로(노드 고르지 않음), 거부 상태에서도 같은 처리', (t) async {
      final r = await app(t, port: FakePort()..answer = PushPerm.denied);
      await turnOn(t);
      final (id, node) = await mapWithNode(t, r.e, r.cloud);
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      await addChild(t, '못 올린 편집');
      r.cloud.offline = true;
      await menu(t, '시작 화면');
      await tapText(t, '변경 버리기…');
      await tapText(t, '버리기');
      await tapAlert(t, r.port, {'kind': 'd1', 'userId': 'u1', 'mapId': id, 'nodeId': node});
      await tapText(t, '백업을 새 맵으로 열기');
      expect(r.e.c.flow.handle, isNull);
      expect((r.e.c.s! as WhSession).selection, isNot(node));
      await close(t, r.e);
    }, variant: mac);
  });
}

class _NoPlayPort extends FakePort {
  @override
  Future<String?> token() async => throw const PushUnsupported();
}
