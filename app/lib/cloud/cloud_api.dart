// 클라우드 서버(server/) HTTP 호출. 오류는 파일 계층과 같은 AccessError 이름으로 바꿔 던진다(흐름이 같은 분기를 쓴다)
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../file/access.dart';

/// 오류 이름(AccessError.name). NotFoundError·NotAllowedError·InvalidModificationError는 파일 계층과 같은 뜻
const quotaError = 'QuotaExceededError';
const tooLargeError = 'TooLargeError';
const networkError = 'NetworkError';
const rateError = 'RateLimitError';
const expiredError = 'ExpiredError';

/// 로그인 창을 사용자가 닫음·제공자에서 거부
const cancelledError = 'CancelledError';

/// 제공자·서버 로그인 실패(다시 시도)
const signInFailedError = 'SignInFailedError';

/// 웹: 브라우저가 로그인 창(팝업)을 막음
const popupBlockedError = 'PopupBlockedError';
const badInputError = 'BadInputError';

bool isCloudError(Object e, String name) => e is AccessError && e.name == name;

class CloudMap {
  final String id;
  final String name;
  final int rev;
  final int size;
  final DateTime updatedAt;

  /// 서버 마감 색인 상태: ok · none(.md 등) · failed(읽지 못함) · null(아직)
  final String? idx;
  const CloudMap({required this.id, required this.name, required this.rev, required this.size, required this.updatedAt, this.idx});
}

class CloudMe {
  /// 화면에 보일 계정 이름(이메일 → 이름 → 제공자 이름)
  final String display;
  final String provider;
  final String userId;
  final int maps;
  final int limit;
  final int maxBytes;
  const CloudMe({required this.display, required this.provider, required this.userId, required this.maps, required this.limit, required this.maxBytes});
}

/// 로그인 방식(서버가 켠 것만, 버튼 순서 그대로)
typedef CloudProvider = ({String id, String name});

class CloudApi {
  final Uri base;
  final http.Client client;
  final Duration timeout;
  String? token;
  CloudApi(this.base, this.client, {this.timeout = const Duration(seconds: 30)});

  Future<List<CloudProvider>> providers() async {
    final l = _obj(await _send('GET', '/api/auth/providers'))['providers'];
    if (l is! List) throw const AccessError(networkError, '응답 형식');
    return [
      for (final p in l.whereType<Map>())
        if (p['id'] case final String id)
          if (p['name'] case final String name) (id: id, name: name),
    ];
  }

  /// 브라우저로 열 로그인 시작 주소. [client] = app · app-dev · web(서버가 돌아갈 곳을 고른다)
  Uri startUri(String provider, String client, String challenge) => base.replace(path: '/api/auth/$provider/start', queryParameters: {'client': client, 'challenge': challenge});

  /// 일회용 handoff + 이 기기 verifier → 세션. 만료·이미 씀·verifier 불일치는 [expiredError]
  Future<({String token, String userId, String display, String provider})> exchange(String h, String verifier) async {
    final j = _obj(await _send('POST', '/api/auth/exchange', json: {'h': h, 'verifier': verifier}));
    return (token: j['token'] as String, userId: j['userId'] as String, display: _str(j['display']), provider: _str(j['provider']));
  }

  Future<CloudMe> me() async {
    final j = _obj(await _send('GET', '/api/me'));
    return CloudMe(display: _str(j['display']), provider: _str(j['provider']), userId: j['userId'] as String, maps: _int(j['maps']), limit: _int(j['limit']), maxBytes: _int(j['maxBytes']));
  }

  /// [as]를 주면 그 토큰으로(로그아웃이 실패해 남겨 둔 세션 다시 폐기)
  Future<void> logout({String? as}) async => _send('POST', '/api/auth/logout', bearer: as);

  /// 알림 받을 기기 등록(이 세션에 묶임 — 로그아웃하면 서버가 지운다)
  Future<void> putDevice(String token, String platform, String tz) async => _send('PUT', '/api/devices', json: {'token': token, 'platform': platform, 'tz': tz});
  Future<void> deleteDevice(String token) async => _send('DELETE', '/api/devices', json: {'token': token});
  Future<void> deleteAccount() async => _send('DELETE', '/api/me');

  Future<List<CloudMap>> list() async {
    final r = await _send('GET', '/api/maps');
    final l = jsonDecode(utf8.decode(r.bodyBytes));
    if (l is! List) throw const AccessError(networkError, '목록 형식');
    return [
      for (final m in l.whereType<Map>())
        CloudMap(id: m['id'] as String, name: m['name'] as String, rev: _int(m['rev']), size: _int(m['size']), updatedAt: DateTime.fromMillisecondsSinceEpoch(_int(m['updatedAt'])), idx: m['idx'] is String ? m['idx'] as String : null),
    ];
  }

  /// [id]는 앱이 만든 UUID — 응답을 잃고 다시 보내면 서버가 이미 만든 맵을 돌려준다(existed)
  Future<({String id, int rev, bool existed})> create(String name, Uint8List bytes, {required String id}) async {
    final j = _obj(await _send('POST', '/api/maps', query: {'name': name, 'id': id}, body: bytes));
    return (id: j['id'] as String, rev: _int(j['rev']), existed: j['existed'] == true);
  }

  Future<int> head(String id) async => _rev(await _send('HEAD', '/api/maps/$id'));

  Future<({Uint8List bytes, int rev})> read(String id) async {
    final r = await _send('GET', '/api/maps/$id');
    return (bytes: r.bodyBytes, rev: _rev(r));
  }

  /// 조건부 쓰기: 서버 rev가 [rev]일 때만. 아니면 InvalidModificationError
  Future<int> write(String id, Uint8List bytes, int rev) async => _int(_obj(await _send('PUT', '/api/maps/$id', body: bytes, headers: {'If-Match': '$rev'}))['rev']);

  Future<void> delete(String id) async => _send('DELETE', '/api/maps/$id');

  // ---------- 3단계 실시간 ----------
  /// 1회용 입장권(30초) → 실시간 연결 주소(wss). 브라우저 WebSocket은 헤더를 못 붙이므로 주소에 담는다
  Future<Uri> liveUri(String id, String device) async {
    final t = _obj(await _send('POST', '/api/maps/$id/ticket'))['ticket'];
    if (t is! String) throw const AccessError(networkError, '응답 형식');
    return base.replace(scheme: base.scheme == 'http' ? 'ws' : 'wss', path: '/api/maps/$id/live', queryParameters: {'ticket': t, 'device': device});
  }

  Future<void> putRes(String id, String name, Uint8List bytes) async => _send('PUT', '/api/maps/$id/res/$name', body: bytes);
  Future<Uint8List> getRes(String id, String name) async => (await _send('GET', '/api/maps/$id/res/$name')).bodyBytes;

  Future<http.Response> _send(String method, String path, {Object? json, Uint8List? body, Map<String, String>? headers, Map<String, String>? query, String? bearer}) async {
    final req = http.Request(method, base.replace(path: path, queryParameters: query));
    final t = bearer ?? token;
    if (t != null) req.headers['Authorization'] = 'Bearer $t';
    if (headers != null) req.headers.addAll(headers);
    if (json != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(json);
    } else if (body != null) {
      req.headers['content-type'] = 'application/octet-stream';
      req.bodyBytes = body;
    }
    http.Response r;
    try {
      r = await http.Response.fromStream(await client.send(req).timeout(timeout)).timeout(timeout);
    } catch (e) {
      throw AccessError(networkError, '$e');
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return r;
    throw _error(r);
  }

  static AccessError _error(http.Response r) {
    String? code;
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map && j['error'] is String) code = j['error'] as String;
    } catch (_) {}
    final s = r.statusCode;
    final name = switch (s) {
      400 => badInputError,
      401 => 'NotAllowedError',
      403 when code == 'quota' => quotaError,
      404 => 'NotFoundError',
      409 || 412 || 428 => 'InvalidModificationError',
      410 => expiredError,
      413 => tooLargeError,
      429 => rateError,
      _ => networkError,
    };
    return AccessError(name, 'HTTP $s${code == null ? '' : ' $code'}');
  }

  static Map<String, Object?> _obj(http.Response r) {
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map) throw const AccessError(networkError, '응답 형식');
    return j.cast<String, Object?>();
  }

  static int _rev(http.Response r) {
    final v = int.tryParse(r.headers['x-rev'] ?? '');
    if (v == null) throw const AccessError(networkError, 'rev 없음');
    return v;
  }

  static int _int(Object? v) => v is num ? v.toInt() : 0;
  static String _str(Object? v) => v is String ? v : '';
}
