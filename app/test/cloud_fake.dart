// 테스트용 클라우드 서버(server/와 같은 응답 규칙을 메모리로). MockClient로 CloudApi에 꽂는다
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:woohey_mindmap/cloud/cloud_account.dart';
import 'package:woohey_mindmap/cloud/cloud_api.dart';
import 'package:woohey_mindmap/cloud/tokens.dart';
import 'package:woohey_mindmap/file/access.dart';

class FakeMap {
  final String id;
  final String user;
  String name;
  int rev;
  Uint8List bytes;
  int at;
  FakeMap(this.id, this.user, this.name, this.rev, this.bytes, this.at);
}

class FakeCloud {
  final users = <String, String>{}; // 'provider:subject' → userId (같은 이메일도 제공자가 다르면 다른 계정)
  final sessions = <String, String>{}; // token → userId
  final displays = <String, ({String display, String provider})>{}; // userId → 최근 로그인 신원
  final handoffs = <String, ({String uid, String challenge, String display, String provider})>{};

  /// 서버가 켠 로그인 방식
  var providers = <(String, String)>[('apple', 'Apple'), ('google', 'Google')];

  /// 다음 로그인 창에서 고를 신원(subject). null = 사용자가 창을 닫음
  String? nextWho = 'me@ex.com';

  /// 있으면 로그인 창이 서버 오류로 돌아온다(?error=…)
  String? browserError;
  final starts = <Uri>[];
  final maps = <String, FakeMap>{};

  /// 알림 기기: FCM 토큰 → (세션 토큰, tz). 서버처럼 로그아웃·계정 삭제와 함께 사라진다
  final devices = <String, ({String session, String platform, String tz})>{};

  /// 목록 응답의 색인 상태(맵 id → idx)
  final idx = <String, String>{};

  /// 있으면 /api/devices가 이 상태 코드로 실패([devicesFailMethod]가 있으면 그 메서드만)
  int? devicesFail;
  String? devicesFailMethod;
  int limit = 3;
  int maxBytes = 25 * 1024 * 1024;
  bool offline = false;
  int requests = 0;

  /// 다음 POST /api/maps는 서버에선 만들고 응답만 잃는다(전송 예외)
  bool loseCreateResponse = false;

  /// 있으면 응답을 이 완료까지 미룬다(요청 진행 중 상태)
  Completer<void>? hold;

  /// 있으면 그 메서드 요청만 [hold]로 붙잡는다
  String? holdMethod;
  final log = <String>[];

  /// 실시간 그림(맵 id/이름 → 바이트)
  final res = <String, Uint8List>{};
  var _seq = 0;
  var _clock = 0;

  /// 다른 기기에서 쓴 것처럼 서버 내용을 바꾼다
  void remoteWrite(String id, String text) {
    final m = maps[id]!;
    m.bytes = Uint8List.fromList(utf8.encode(text));
    m.rev++;
    m.at = ++_clock;
  }

  String _id() => '00000000-0000-4000-8000-${(++_seq).toString().padLeft(12, '0')}';

  http.Client client() => MockClient(_handle);

  CloudAccount account([TokenStore? tokens]) => CloudAccount(CloudApi(Uri.parse('https://cloud.test'), client()), tokens ?? MemoryTokenStore(), browser: browser);

  /// 로그인 창 흉내: 서버가 제공자와 끝낸 것처럼 handoff를 만들어 돌아온 주소를 준다
  Future<Uri> browser(Uri start, String scheme) async {
    starts.add(start);
    final who = nextWho;
    if (who == null) throw const AccessError(cancelledError, '창을 닫음');
    if (browserError case final e?) return Uri.parse('$scheme://auth?error=$e');
    final provider = start.pathSegments[2];
    final uid = users.putIfAbsent('$provider:$who', () => 'u${users.length + 1}');
    final h = 'h${handoffs.length + 1}_${starts.length}';
    handoffs[h] = (uid: uid, challenge: start.queryParameters['challenge']!, display: who, provider: provider);
    return Uri.parse('$scheme://auth?h=$h');
  }

  /// 로그인한 계정을 바로 만든다
  Future<CloudAccount> signedIn(String who, [TokenStore? tokens, String provider = 'google']) async {
    final a = account(tokens);
    nextWho = who;
    await a.signIn(provider);
    return a;
  }

  http.Response _json(Object body, [int status = 200, Map<String, String> headers = const {}]) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json', ...headers});
  http.Response _err(int status, String code, [Map<String, Object> extra = const {}]) => _json({'error': code, ...extra}, status);

  Future<http.Response> _handle(http.Request r) async {
    requests++;
    log.add('${r.method} ${r.url.path}');
    if (holdMethod == null || holdMethod == r.method) await hold?.future;
    if (offline) throw http.ClientException('offline');
    final p = r.url.path;
    if (p == '/api/auth/providers') return _json({'providers': [for (final (id, name) in providers) {'id': id, 'name': name}]});
    if (p == '/api/auth/exchange') {
      final b = jsonDecode(r.body) as Map;
      final ho = handoffs[b['h']];
      final challenge = base64Url.encode(sha256.convert(utf8.encode(b['verifier'] as String)).bytes).replaceAll('=', '');
      if (ho == null || ho.challenge != challenge || !users.containsValue(ho.uid)) return _err(410, 'expired');
      handoffs.remove(b['h']);
      final token = 'tok_${sessions.length + 1}_${'x' * 24}';
      sessions[token] = ho.uid;
      displays[ho.uid] = (display: ho.display, provider: ho.provider);
      return _json({'token': token, 'userId': ho.uid, 'display': ho.display, 'provider': ho.provider});
    }
    final auth = r.headers['Authorization'];
    final uid = auth == null ? null : sessions[auth.substring(7)];
    if (uid == null) return _err(401, 'auth');
    final mine = maps.values.where((m) => m.user == uid).toList()..sort((a, b) => b.at.compareTo(a.at));
    if (p == '/api/auth/logout') {
      sessions.remove(auth!.substring(7));
      devices.removeWhere((_, d) => d.session == auth.substring(7));
      return _json({'ok': true});
    }
    if (p == '/api/me' && r.method == 'GET') {
      final d = displays[uid];
      return _json({'display': d?.display ?? '', 'provider': d?.provider ?? '', 'userId': uid, 'maps': mine.length, 'limit': limit, 'maxBytes': maxBytes});
    }
    if (p == '/api/me' && r.method == 'DELETE') {
      maps.removeWhere((_, m) => m.user == uid);
      devices.removeWhere((_, d) => sessions[d.session] == uid);
      sessions.removeWhere((_, u) => u == uid);
      users.removeWhere((_, u) => u == uid);
      return _json({'ok': true});
    }
    if (p == '/api/maps' && r.method == 'GET') {
      return _json([for (final m in mine) {'id': m.id, 'name': m.name, 'rev': m.rev, 'size': m.bytes.length, 'updatedAt': m.at, 'idx': idx[m.id]}]);
    }
    if (p == '/api/devices') {
      if (devicesFail case final code? when devicesFailMethod == null || devicesFailMethod == r.method) return _err(code, 'device');
      final b = jsonDecode(r.body) as Map;
      final t = b['token'] as String;
      if (r.method == 'PUT') {
        devices[t] = (session: auth!.substring(7), platform: b['platform'] as String, tz: b['tz'] as String);
      } else if (devices[t] != null && sessions[devices[t]!.session] == uid) {
        devices.remove(t);
      }
      return _json({'ok': true});
    }
    if (p == '/api/maps' && r.method == 'POST') {
      final name = r.url.queryParameters['name']!;
      final want = r.url.queryParameters['id'];
      final had = maps[want];
      if (had != null && had.user == uid) return _json({'id': had.id, 'name': had.name, 'rev': had.rev, 'existed': true});
      if (r.bodyBytes.length > maxBytes) return _err(413, 'size');
      if (mine.length >= limit) return _err(403, 'quota', {'limit': limit});
      if (mine.any((m) => m.name == name)) return _err(409, 'name');
      final m = FakeMap(want ?? _id(), uid, name, 1, Uint8List.fromList(r.bodyBytes), ++_clock);
      maps[m.id] = m;
      if (loseCreateResponse) {
        loseCreateResponse = false;
        throw http.ClientException('connection reset');
      }
      return _json({'id': m.id, 'name': name, 'rev': 1}, 201);
    }
    // 3단계 실시간: 입장권(주소에 담김)·그림
    final live = RegExp(r'^/api/maps/([^/]+)/(ticket|res/(.+))$').firstMatch(p);
    if (live != null) {
      final lm = maps[live[1]];
      if (lm == null || lm.user != uid) return _err(404, 'map');
      if (live[2] == 'ticket') return _json({'ticket': 'ticket_${'x' * 24}'});
      final key = '${live[1]}/${live[3]}';
      if (r.method == 'PUT') {
        res[key] = Uint8List.fromList(r.bodyBytes);
        return _json({'ok': true});
      }
      final b = res[key];
      return b == null ? _err(404, 'res') : http.Response.bytes(b, 200);
    }
    final id = p.startsWith('/api/maps/') ? p.substring(10) : '';
    final m = maps[id];
    if (m == null || m.user != uid) return _err(404, 'map');
    switch (r.method) {
      case 'HEAD':
        return http.Response('', 200, headers: {'x-rev': '${m.rev}'});
      case 'GET':
        return http.Response.bytes(m.bytes, 200, headers: {'x-rev': '${m.rev}'});
      case 'PUT':
        if (r.bodyBytes.length > maxBytes) return _err(413, 'size');
        if (int.tryParse(r.headers['If-Match'] ?? '') != m.rev) return _err(412, 'rev', {'rev': m.rev});
        m.bytes = Uint8List.fromList(r.bodyBytes);
        m.rev++;
        m.at = ++_clock;
        return _json({'rev': m.rev});
      case 'DELETE':
        maps.remove(id);
        return _json({'ok': true});
    }
    return _err(405, 'method');
  }
}
