import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:woohey_mindmap/cloud/cloud_api.dart';
import 'package:woohey_mindmap/cloud/tokens.dart';
import 'package:woohey_mindmap/file/access.dart';
import 'package:woohey_mindmap/file/cloud_access.dart';
import 'package:woohey_mindmap/file/fake.dart';
import 'package:woohey_mindmap/file/io/io_store.dart';
import 'package:woohey_mindmap/file/store.dart';

import 'cloud_fake.dart';

Uint8List b(String s) => Uint8List.fromList(utf8.encode(s));
String t(Uint8List v) => utf8.decode(v);

void main() {
  group('CloudAccount', () {
    test('로그인하면 토큰이 기기에 남고, 다시 읽으면 로그인 상태', () async {
      final cloud = FakeCloud();
      final tokens = MemoryTokenStore();
      final a = await cloud.signedIn('me@ex.com', tokens);
      expect(a.signedIn, isTrue);
      expect(a.email, 'me@ex.com');
      expect(a.maps, isEmpty);
      final again = cloud.account(tokens);
      await again.load();
      expect(again.signedIn, isTrue);
      expect(again.userId, a.userId);
    });

    test('틀린 코드는 WrongCodeError, 상태 그대로', () async {
      final cloud = FakeCloud();
      final a = cloud.account();
      await a.requestCode('me@ex.com');
      await expectLater(a.signIn('me@ex.com', '000000'), throwsA(isA<AccessError>().having((e) => e.name, 'name', wrongCodeError)));
      expect(a.signedIn, isFalse);
      expect(a.busy, isFalse);
    });

    test('서버가 토큰을 폐기하면(401) 로그아웃 상태가 되고 저장한 토큰도 지운다', () async {
      final cloud = FakeCloud();
      final tokens = MemoryTokenStore();
      final a = await cloud.signedIn('me@ex.com', tokens);
      cloud.sessions.clear();
      await a.refresh();
      expect(a.signedIn, isFalse);
      expect(tokens.value, isNull);
    });

    test('연결이 끊기면 목록 실패로 표시하고 로그인은 유지', () async {
      final cloud = FakeCloud();
      final a = await cloud.signedIn('me@ex.com');
      cloud.offline = true;
      await a.refresh();
      expect(a.signedIn, isTrue);
      expect(a.listFailed, isTrue);
    });

    test('로그아웃은 서버에 못 닿아도 기기 로그인을 지운다', () async {
      final cloud = FakeCloud();
      final tokens = MemoryTokenStore();
      final a = await cloud.signedIn('me@ex.com', tokens);
      final session = a.api.token!;
      cloud.offline = true;
      expect(await a.signOut(), isFalse);
      expect(a.signedIn, isFalse);
      // 로그인은 지우고, 폐기하지 못한 세션만 남겨 다음 연결에 다시 보낸다
      expect(jsonDecode(tokens.value!), {'revoke': [session]});
      cloud.offline = false;
      final b = cloud.account(tokens);
      await b.load();
      await b.refresh();
      expect(cloud.sessions.containsKey(session), isFalse);
      expect(tokens.value, isNull);
    });

    test('저장이 겹쳐도 늦게 끝난 앞 저장이 로그아웃을 덮지 않는다', () async {
      final cloud = FakeCloud();
      final tokens = _SlowFirstSave();
      final a = await cloud.signedIn('me@ex.com', tokens);
      final gate = tokens.gate = Completer();
      final on = a.setPush(true); // 이 저장이 늦게 끝난다
      cloud.offline = true;
      final out = a.signOut();
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await on;
      await out;
      final j = jsonDecode(tokens.value!) as Map;
      expect(j.containsKey('token'), isFalse);
      expect(j['revoke'], hasLength(1));
      expect(j['push'], {'u1': true});
    });

    test('계정 삭제 실패는 예외, 로그인 유지', () async {
      final cloud = FakeCloud();
      final a = await cloud.signedIn('me@ex.com');
      cloud.offline = true;
      await expectLater(a.deleteAccount(), throwsA(isA<AccessError>().having((e) => e.name, 'name', networkError)));
      expect(a.signedIn, isTrue);
    });
  });

  group('CloudAccess·RoutedAccess', () {
    late FakeCloud cloud;
    late RoutedAccess fa;
    late FakeAccess local;
    late CloudAccess ca;

    setUp(() async {
      cloud = FakeCloud();
      local = FakeAccess();
      ca = CloudAccess(await cloud.signedIn('me@ex.com'));
      fa = RoutedAccess(local, ca);
    });

    test('새 맵: create는 서버에 안 묻고, 첫 쓰기가 만든다', () async {
      final before = cloud.requests;
      final h = await fa.create(const CloudDir(), 'a.whmind') as CloudFile;
      expect(cloud.requests, before);
      expect(t(await fa.readBytes(h)), '');
      await fa.writeBytes(h, b('one'));
      expect(h.id, isNotNull);
      expect(t(cloud.maps[h.id]!.bytes), 'one');
    });

    test('읽은 rev로 조건부 쓰기, 다른 기기가 바꿨으면 InvalidModificationError', () async {
      final h = await fa.create(const CloudDir(), 'a.whmind') as CloudFile;
      await fa.writeBytes(h, b('one'));
      expect(t(await fa.readBytes(h)), 'one');
      await fa.writeBytes(h, b('two'));
      cloud.remoteWrite(h.id!, 'remote');
      await expectLater(fa.writeBytes(h, b('three')), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'InvalidModificationError')));
      expect(t(await fa.readBytes(h)), 'remote');
      await fa.writeBytes(h, b('three'));
      expect(t(cloud.maps[h.id]!.bytes), 'three');
    });

    test('rev가 같으면 HEAD만 하고 바이트는 다시 받지 않는다', () async {
      final h = await fa.create(const CloudDir(), 'a.whmind') as CloudFile;
      await fa.writeBytes(h, b('one'));
      await pumpEventQueue(); // 만든 뒤 목록 새로 고침(기다리지 않는 호출)
      cloud.log.clear();
      expect(t(await fa.readBytes(h)), 'one');
      expect(cloud.log, ['HEAD /api/maps/${h.id}']);
    });

    test('같은 이름 맵 찾기·한도·크기 오류 이름', () async {
      final h = await fa.create(const CloudDir(), 'a.whmind') as CloudFile;
      await fa.writeBytes(h, b('x'));
      final ex = await fa.existing(const CloudDir(), 'a.whmind') as CloudFile;
      expect(ex.id, h.id);
      expect(await fa.sameEntry(ex, h), isTrue);
      expect(await fa.existing(const CloudDir(), 'none.whmind'), isNull);
      final dup = await fa.create(const CloudDir(), 'a.whmind');
      await expectLater(fa.writeBytes(dup, b('y')), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'InvalidModificationError')));
      for (final n in ['b', 'c']) {
        await fa.writeBytes(await fa.create(const CloudDir(), '$n.whmind'), b(n));
      }
      await expectLater(fa.writeBytes(await fa.create(const CloudDir(), 'd.whmind'), b('d')), throwsA(isA<AccessError>().having((e) => e.name, 'name', quotaError)));
      ca.account.maxBytes = 2;
      await expectLater(fa.writeBytes(ex, b('big')), throwsA(isA<AccessError>().having((e) => e.name, 'name', tooLargeError)));
    });

    test('다른 계정의 맵: 서버에 묻지 않고 거부, 로그인은 유지', () async {
      final other = CloudFile('00000000-0000-4000-8000-000000000999', 'x.whmind', 'someone-else');
      expect(await fa.permission(other, write: true, request: true), Perm.denied);
      final before = cloud.requests;
      await expectLater(fa.readBytes(other), throwsA(isA<AccessError>().having((e) => e.name, 'name', 'NotAllowedError')));
      expect(cloud.requests, before);
      expect(ca.account.signedIn, isTrue);
    });

    test('오프라인이면 NetworkError, 지워진 맵은 NotFoundError', () async {
      final h = await fa.create(const CloudDir(), 'a.whmind') as CloudFile;
      await fa.writeBytes(h, b('x'));
      cloud.offline = true;
      await expectLater(fa.readBytes(h), throwsA(isA<AccessError>().having((e) => e.name, 'name', networkError)));
      cloud.offline = false;
      cloud.maps.clear();
      await expectLater(fa.readBytes(h), throwsA(isA<AccessError>().having((e) => isNotFound(e), 'notFound', isTrue)));
    });

    test('클라우드와 로컬은 서로 같은 파일이 아니고, 로컬은 그대로 플랫폼으로', () async {
      final d = (await local.pickDir())!;
      final lf = await fa.create(d, 'l.whmind');
      await fa.writeBytes(lf, b('local'));
      expect(t(local.files['l.whmind']!), 'local');
      final cf = await fa.create(const CloudDir(), 'l.whmind');
      expect(await fa.sameEntry(lf, cf), isFalse);
      expect(await fa.sameEntry(cf, cf), isTrue);
    });

    test('CloudFile 기록 왕복, 모양이 다르면 null', () {
      final f = CloudFile('id1', 'n.whmind', 'u1');
      final back = CloudFile.fromJson(f.toJson())!;
      expect((back.id, back.name, back.owner), ('id1', 'n.whmind', 'u1'));
      expect(CloudFile.fromJson({'cloud': 1}), isNull);
    });
  });

  test('IoStore: 클라우드 맵 최근·문서 기록 왕복', () async {
    final tmp = await Directory.systemTemp.createTemp('cloud-store');
    addTearDown(() => tmp.delete(recursive: true));
    final st = IoStore(() async => tmp)..allowWrites();
    await st.putRecent(Recent(docId: 'd1', name: 'n.whmind', handle: CloudFile('id1', 'n.whmind', 'u1'), openedAt: 1));
    await st.putDoc(DocRec(docId: 'd1', handle: CloudFile('id1', 'n.whmind', 'u1'), lastOpenedAt: 1));
    final again = IoStore(() async => tmp);
    final r = (await again.recent()).single.handle as CloudFile;
    expect((r.id, r.owner), ('id1', 'u1'));
    expect(((await again.allDocs()).single.handle as CloudFile).id, 'id1');
  });
}

/// gate가 있으면 그 다음 첫 저장만 gate까지 미룬다(값은 저장 시작 때 받은 것)
class _SlowFirstSave extends MemoryTokenStore {
  Completer<void>? gate;
  @override
  Future<void> save(String? v) async {
    final g = gate;
    gate = null;
    if (g != null) await g.future;
    value = v;
  }
}
