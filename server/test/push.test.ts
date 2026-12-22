import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it, vi } from 'vitest';
import { putDevice } from '../src/devices';
import { addDays, backfill, cron, local, localMidnight } from '../src/cron';
import { type Msg, type Push, type Sent, pusher, retryAt } from '../src/push';
import type { Env } from '../src/util';
import { indexWhmind, isIsoDate } from '../src/whmind';
import { E, call, login } from './helpers';

const plan = Uint8Array.from(atob((E as unknown as { PLAN_WHMIND: string }).PLAN_WHMIND), (c) => c.charCodeAt(0));
const at = (iso: string) => Date.parse(iso);
// 서울 09:30 = 00:30Z. 픽스처 마감: a 2026-12-21(내일), f 2026-12-22
const seoul0930 = at('2026-12-20T00:30:00Z');

let seq = 0;
const tokenOf = (s: string) => `${s}-${++seq}-${'x'.repeat(24)}`;

async function setup(tz = 'Asia/Seoul', email = `p${++seq}@ex.com`) {
  const u = await login(email);
  const device = tokenOf('dev');
  expect((await call('PUT', '/api/devices', { token: u.token, json: { token: device, platform: 'ios', tz } })).status).toBe(200);
  const r = await call('POST', '/api/maps?name=plan.whmind', { token: u.token, body: plan });
  expect(r.status).toBe(201);
  const { id } = (await r.json()) as { id: string };
  return { ...u, device, mapId: id };
}

/** 가짜 전송기: 받은 메시지를 모으고, 토큰별 결과를 돌려준다 */
function fake(result: (m: Msg) => Sent = () => ({ kind: 'ok' })) {
  const got: Msg[] = [];
  const push: Push = async (m) => {
    got.push(m);
    return result(m);
  };
  return { push, got, to: (t: string) => got.filter((m) => m.token === t) };
}

const rows = async (sql: string, ...binds: unknown[]) => (await E.DB.prepare(sql).bind(...binds).all<Record<string, unknown>>()).results;

describe('색인', () => {
  it('픽스처: 루트 트리의 끝난 일·시작만·없는 날짜를 빼고 end만, 제목은 첫 줄', async () => {
    const idx = await indexWhmind(plan.buffer);
    expect(idx.state).toBe('ok');
    expect(idx.rows.map((r) => [r.nodeId, r.title, r.due]).sort()).toEqual([
      ['a', '기획서 초안', '2026-12-21'],
      ['f', '첫 줄', '2026-12-22'],
    ]);
  });

  it('zip 아님·.md는 none, 깨진 zip은 failed', async () => {
    expect((await indexWhmind(new TextEncoder().encode('# 제목\n- a').buffer)).state).toBe('none');
    expect((await indexWhmind(plan.slice(0, plan.length - 30).buffer)).state).toBe('failed');
    const bad = plan.slice();
    const at = new TextDecoder('latin1').decode(bad).indexOf('content.json');
    bad[at + 20] ^= 0xff; // content.json 자료 바이트를 깨 CRC·해제 실패
    expect(['failed', 'none']).toContain((await indexWhmind(bad.buffer)).state);
  });

  it('날짜 검사는 앱과 같다', () => {
    expect(isIsoDate('2026-02-28')).toBe(true);
    expect(isIsoDate('2028-02-29')).toBe(true);
    expect(isIsoDate('2026-02-29')).toBe(false);
    expect(isIsoDate('2026-1-01')).toBe(false);
  });

  it('저장하면 색인, .md로 덮으면 비고, 진 CAS는 색인을 바꾸지 않는다, 목록에 idx', async () => {
    const { token, mapId } = await setup();
    expect(await rows('SELECT node_id FROM deadlines WHERE map_id = ? ORDER BY node_id', mapId)).toEqual([{ node_id: 'a' }, { node_id: 'f' }]);
    const list = (await (await call('GET', '/api/maps', { token })).json()) as { idx: string }[];
    expect(list[0].idx).toBe('ok');
    expect((await call('PUT', `/api/maps/${mapId}`, { token, body: 'plain', headers: { 'If-Match': '2' } })).status).toBe(412);
    expect(await rows('SELECT node_id FROM deadlines WHERE map_id = ?', mapId)).toHaveLength(2);
    expect((await call('PUT', `/api/maps/${mapId}`, { token, body: 'plain', headers: { 'If-Match': '1' } })).status).toBe(200);
    expect(await rows('SELECT node_id FROM deadlines WHERE map_id = ?', mapId)).toHaveLength(0);
    expect(await rows('SELECT idx FROM maps WHERE id = ?', mapId)).toEqual([{ idx: 'none' }]);
  });

  it('색인 전 맵(idx NULL)은 백필한다', async () => {
    const { userId, mapId } = await setup();
    await E.DB.batch([E.DB.prepare('UPDATE maps SET idx = NULL WHERE id = ?').bind(mapId), E.DB.prepare('DELETE FROM deadlines WHERE map_id = ?').bind(mapId)]);
    await backfill(E, userId);
    expect(await rows('SELECT idx FROM maps WHERE id = ?', mapId)).toEqual([{ idx: 'ok' }]);
    expect(await rows('SELECT node_id FROM deadlines WHERE map_id = ?', mapId)).toHaveLength(2);
  });

  it('맵을 지우면 마감·발송 기록도', async () => {
    const { token, device, mapId } = await setup();
    await cron(E, seoul0930, fake().push);
    expect(await rows('SELECT 1 FROM sends WHERE token = ?', device)).toHaveLength(1);
    expect((await call('DELETE', `/api/maps/${mapId}`, { token })).status).toBe(200);
    expect(await rows('SELECT 1 FROM deadlines WHERE map_id = ?', mapId)).toHaveLength(0);
    expect(await rows('SELECT 1 FROM sends WHERE map_id = ?', mapId)).toHaveLength(0);
    expect(await rows('SELECT 1 FROM devices WHERE token = ?', device)).toHaveLength(1);
  });
});

describe('기기', () => {
  it('형식 검사', async () => {
    const { token } = await login(`d${++seq}@ex.com`);
    const put = (json: unknown) => call('PUT', '/api/devices', { token, json });
    expect((await put({ token: tokenOf('t'), platform: 'ios', tz: 'Mars/Base' })).status).toBe(400);
    expect((await put({ token: tokenOf('t'), platform: 'web', tz: 'Asia/Seoul' })).status).toBe(400);
    expect((await put({ token: 'short', platform: 'ios', tz: 'Asia/Seoul' })).status).toBe(400);
    expect((await put({ token: tokenOf('t'), platform: 'android', tz: 'Asia/Kathmandu' })).status).toBe(200);
  });

  it('로그아웃·계정 삭제하면 기기가 사라진다, 끄기는 내 기기만', async () => {
    const a = await setup();
    const other = await login(`o${++seq}@ex.com`);
    expect((await call('DELETE', '/api/devices', { token: other.token, json: { token: a.device } })).status).toBe(200);
    expect(await rows('SELECT 1 FROM devices WHERE token = ?', a.device)).toHaveLength(1);
    expect((await call('POST', '/api/auth/logout', { token: a.token })).status).toBe(200);
    expect(await rows('SELECT 1 FROM devices WHERE token = ?', a.device)).toHaveLength(0);

    const b = await setup();
    await cron(E, seoul0930, fake().push);
    expect((await call('DELETE', '/api/me', { token: b.token })).status).toBe(200);
    expect(await rows('SELECT 1 FROM devices WHERE user_id = ?', b.userId)).toHaveLength(0);
    expect(await rows('SELECT 1 FROM deadlines WHERE user_id = ?', b.userId)).toHaveLength(0);
    expect(await rows('SELECT 1 FROM sends WHERE token = ?', b.device)).toHaveLength(0);
  });

  it('인증 뒤 세션이 지워졌으면 등록하지 않는다(401)', async () => {
    const { userId } = await login(`r${++seq}@ex.com`);
    const ctx = createExecutionContext();
    const req = new Request('https://x/api/devices', { method: 'PUT', body: JSON.stringify({ token: tokenOf('t'), platform: 'ios', tz: 'Asia/Seoul' }) });
    const r = await putDevice(req, { userId, hash: 'gone-session' }, E, ctx);
    await waitOnExecutionContext(ctx);
    expect(r.status).toBe(401);
  });

  it('사용자당 10개, 오래된 것부터 밀려난다', async () => {
    const { token, userId } = await login(`m${++seq}@ex.com`);
    const ts = Array.from({ length: 11 }, () => tokenOf('m'));
    for (const t of ts) {
      await call('PUT', '/api/devices', { token, json: { token: t, platform: 'android', tz: 'Asia/Seoul' } });
      await new Promise((r) => setTimeout(r, 2));
    }
    const left = (await rows('SELECT token FROM devices WHERE user_id = ?', userId)).map((r) => r.token);
    expect(left).toHaveLength(10);
    expect(left).not.toContain(ts[0]);
  });
});

describe('시간대', () => {
  it('현지 날짜·시각: 30·45분 오프셋, DST', () => {
    expect(local('Asia/Seoul', seoul0930)).toMatchObject({ date: '2026-12-20', hour: 9 });
    expect(local('America/New_York', seoul0930)).toMatchObject({ date: '2026-12-19', hour: 19 });
    expect(local('Asia/Kolkata', at('2026-12-20T03:30:00Z'))).toMatchObject({ date: '2026-12-20', hour: 9 });
    expect(local('Asia/Kathmandu', at('2026-12-20T03:14:00Z'))).toMatchObject({ hour: 8 });
    expect(local('Asia/Kathmandu', at('2026-12-20T03:15:00Z'))).toMatchObject({ hour: 9 });
    // 2027-03-14 02:00에 EDT 시작: 전날 14:30Z(EST) · 당일 13:30Z(EDT) 모두 09:30
    expect(local('America/New_York', at('2027-03-13T14:30:00Z'))).toMatchObject({ date: '2027-03-13', hour: 9 });
    expect(local('America/New_York', at('2027-03-14T13:30:00Z'))).toMatchObject({ date: '2027-03-14', hour: 9 });
    expect(addDays('2026-12-31', 1)).toBe('2027-01-01');
  });
});

describe('지난 기록 정리', () => {
  it('cron이 하루 지난 요청 제한·만료 로그인 상태·handoff·입장권·오래 안 쓴 세션을 지운다', async () => {
    const now = seoul0930, old = now - 2 * 86_400_000;
    await E.DB.batch([
      E.DB.prepare('INSERT INTO limits VALUES (?, ?, 1), (?, ?, 1)').bind('send:ip:192.0.2.1', old, 'send:ip:192.0.2.2', now),
      E.DB.prepare("INSERT INTO auth_states VALUES ('st-gone', 'dev', 'app', 'c', NULL, 'n', ?), ('st-keep', 'dev', 'app', 'c', NULL, 'n', ?)").bind(now - 1, now + 60_000),
      E.DB.prepare("INSERT INTO handoffs VALUES ('h-gone', 'u', 'c', 'dev', ?), ('h-keep', 'u', 'c', 'dev', ?)").bind(now - 1, now + 60_000),
      E.DB.prepare('INSERT INTO tickets VALUES (?, ?, ?, ?, ?), (?, ?, ?, ?, ?)').bind('t1', 'm', 'u', 's', now - 1, 't2', 'm', 'u', 's', now + 60_000),
      E.DB.prepare('INSERT INTO sessions VALUES (?, ?, ?, ?), (?, ?, ?, ?)').bind('s-old', 'u', 0, now - 181 * 86_400_000, 's-new', 'u', 0, now),
    ]);
    await cron(E, now, fake().push);
    expect((await rows("SELECT key FROM limits WHERE key LIKE 'send:ip:192.0.2.%'")).map((r) => r.key)).toEqual(['send:ip:192.0.2.2']);
    expect((await rows("SELECT hash FROM auth_states WHERE hash LIKE 'st-%'")).map((r) => r.hash)).toEqual(['st-keep']);
    expect((await rows("SELECT hash FROM handoffs WHERE hash LIKE 'h-%'")).map((r) => r.hash)).toEqual(['h-keep']);
    expect((await rows("SELECT hash FROM tickets WHERE hash IN ('t1', 't2')")).map((r) => r.hash)).toEqual(['t2']);
    expect((await rows("SELECT hash FROM sessions WHERE hash IN ('s-old', 's-new')")).map((r) => r.hash)).toEqual(['s-new']);
  });
});

describe('발송 cron', () => {
  it('서울 9시 반: 내일 마감 하나, 두 번째 실행은 보내지 않는다', async () => {
    const { device, userId, mapId } = await setup();
    const f = fake();
    await cron(E, seoul0930, f.push);
    expect(f.to(device)).toEqual([
      expect.objectContaining({ title: '내일 마감: 기획서 초안', body: 'plan.whmind', kind: 'd1', count: 1, data: { kind: 'd1', userId, mapId, nodeId: 'a' } }),
    ]);
    // APNs 만료 = 서울 2026-12-21 00:00 = 2026-12-20T15:00Z
    expect(f.to(device)[0].apnsExpiration).toBe(at('2026-12-20T15:00:00Z') / 1000);
    await cron(E, seoul0930 + 15 * 60_000, f.push);
    expect(f.to(device)).toHaveLength(1);
    // 다음 날 9시 반: a는 당일, f는 내일
    await cron(E, seoul0930 + 24 * 3600_000, f.push);
    expect(f.to(device).slice(1).map((m) => m.title).sort()).toEqual(['내일 마감: 첫 줄', '오늘 마감: 기획서 초안']);
  });

  it('창 밖(9시 전·15시 이후)이면 보내지 않고, 시간대마다 따로', async () => {
    const seoul = await setup('Asia/Seoul');
    const ny = await setup('America/New_York');
    const ktm = await setup('Asia/Kathmandu');
    const f = fake();
    await cron(E, at('2026-12-19T23:59:00Z'), f.push); // 서울 08:59
    await cron(E, at('2026-12-20T06:00:00Z'), f.push); // 서울 15:00, 카트만두 11:45
    expect(f.to(seoul.device)).toHaveLength(0);
    expect(f.to(ktm.device)).toHaveLength(1);
    await cron(E, at('2026-12-20T14:30:00Z'), f.push); // 뉴욕 09:30 12/20 → 12/21 내일
    expect(f.to(ny.device)).toEqual([expect.objectContaining({ title: '내일 마감: 기획서 초안' })]);
  });

  it('같은 날 여러 개는 한 알림으로 묶고 맵·노드를 넣지 않는다', async () => {
    const { device, userId, mapId } = await setup();
    await E.DB.batch(
      ['가', '나'].map((t, i) => E.DB.prepare("INSERT INTO deadlines (map_id, node_id, user_id, title, due) VALUES (?, ?, ?, ?, '2026-12-21')").bind(mapId, `x${i}`, userId, t)),
    );
    const f = fake();
    await cron(E, seoul0930, f.push);
    expect(f.to(device)).toEqual([expect.objectContaining({ title: '내일 마감 3개', body: '가, 기획서 초안 외 1개', count: 3, data: { kind: 'd1', userId } })]);
  });

  it('완료 처리(체크)하면 색인에서 빠져 보내지 않는다, 세션이 만료된 기기는 지운다', async () => {
    const a = await setup();
    await E.DB.prepare('DELETE FROM deadlines WHERE map_id = ?').bind(a.mapId).run();
    const b = await setup();
    await E.DB.prepare('UPDATE sessions SET used_at = 0 WHERE user_id = ?').bind(b.userId).run();
    const f = fake();
    await cron(E, seoul0930, f.push);
    expect(f.to(a.device)).toHaveLength(0);
    expect(f.to(b.device)).toHaveLength(0);
    expect(await rows('SELECT 1 FROM devices WHERE token = ?', b.device)).toHaveLength(0);
  });

  it('동시에 두 번 돌아도 한 번만 보낸다', async () => {
    const { device } = await setup();
    const f = fake();
    await Promise.all([cron(E, seoul0930, f.push), cron(E, seoul0930, f.push)]);
    expect(f.to(device)).toHaveLength(1);
  });

  it('결과별: gone은 기기 삭제, bad는 포기, retry는 리스 뒤 다시·5번 넘으면 포기', async () => {
    const gone = await setup();
    const bad = await setup();
    const busy = await setup();
    const f = fake((m): Sent => {
      if (m.token === gone.device) return { kind: 'gone' };
      if (m.token === bad.device) return { kind: 'bad', why: '400 INVALID_ARGUMENT' };
      if (m.token === busy.device) return { kind: 'retry', at: seoul0930 + 30 * 60_000 };
      return { kind: 'ok' };
    });
    vi.spyOn(console, 'error').mockImplementation(() => {});
    await cron(E, seoul0930, f.push);
    expect(await rows('SELECT 1 FROM devices WHERE token = ?', gone.device)).toHaveLength(0);
    expect(await rows('SELECT state FROM sends WHERE token = ?', bad.device)).toEqual([{ state: 'dead' }]);
    expect(await rows('SELECT state, next_at FROM sends WHERE token = ?', busy.device)).toEqual([{ state: 'claimed', next_at: seoul0930 + 30 * 60_000 }]);
    await cron(E, seoul0930 + 20 * 60_000, f.push); // Retry-After 전
    expect(f.to(busy.device)).toHaveLength(1);
    expect(f.to(bad.device)).toHaveLength(1);
    for (let i = 1; i <= 6; i++) await cron(E, seoul0930 + i * 30 * 60_000, f.push);
    expect(f.to(busy.device)).toHaveLength(5);
    expect(await rows('SELECT state, attempts FROM sends WHERE token = ?', busy.device)).toEqual([{ state: 'dead', attempts: 6 }]);
  });

  it('PUSH_MODE=log는 제목·토큰 원문을 남기지 않는다, 설정이 없으면 발송을 건너뛴다', async () => {
    const logs: string[] = [];
    vi.spyOn(console, 'log').mockImplementation((s: unknown) => void logs.push(String(s)));
    const send = pusher({ ...E, PUSH_MODE: 'log' } as Env)!;
    const token = tokenOf('log');
    await send({ token, title: '내일 마감: 비밀', body: 'b', data: {}, kind: 'd1', count: 1, apnsExpiration: 0 });
    expect(logs).toHaveLength(1);
    expect(logs[0]).toMatch(/^\[push\] [0-9a-f]{8} d1 1$/);
    expect(pusher({ ...E, PUSH_MODE: undefined, FCM_SA: undefined } as Env)).toBeNull();
  });
});

describe('FCM 전송기', () => {
  async function serviceAccount() {
    const k = (await crypto.subtle.generateKey({ name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify'])) as CryptoKeyPair;
    const der = (await crypto.subtle.exportKey('pkcs8', k.privateKey)) as ArrayBuffer;
    const tag = ['PRIVATE', 'KEY'].join(' '); // 실행 때 만든 키 — 비밀 탐지기가 테스트 문자열을 키로 보지 않게
    const pem = `-----BEGIN ${tag}-----\n${btoa(String.fromCharCode(...new Uint8Array(der)))}\n-----END ${tag}-----\n`;
    return { sa: JSON.stringify({ client_email: 'sa@example.iam', private_key: pem, project_id: 'demo' }), pub: k.publicKey };
  }

  function server(answers: Response[]) {
    const calls: { url: string; init: RequestInit }[] = [];
    let oauth = 0;
    const f = (async (url: string, init: RequestInit) => {
      calls.push({ url, init });
      if (url.startsWith('https://oauth2.googleapis.com/')) return Response.json({ access_token: `at${++oauth}`, expires_in: 3600 });
      return answers.shift() ?? new Response('{}');
    }) as typeof fetch;
    return { f, calls, oauth: () => oauth };
  }

  const msg = (token = tokenOf('fcm')): Msg => ({ token, title: 't', body: 'b', data: { kind: 'd1' }, kind: 'd1', count: 1, apnsExpiration: 123 });

  it('JWT 서명·토큰 재사용·동시 요청 병합, 메시지 형식', async () => {
    const { sa, pub } = await serviceAccount();
    const s = server([]);
    const send = pusher({ ...E, PUSH_MODE: undefined, FCM_SA: sa } as Env, s.f)!;
    expect(await Promise.all([send(msg()), send(msg())])).toEqual([{ kind: 'ok' }, { kind: 'ok' }]);
    await send(msg());
    expect(s.oauth()).toBe(1);
    const tokenCall = s.calls.find((c) => c.url.startsWith('https://oauth2'))!;
    const jwt = new URLSearchParams(String(tokenCall.init.body)).get('assertion')!;
    const [h, p, sig] = jwt.split('.');
    const un = (v: string) => Uint8Array.from(atob(v.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
    expect(await crypto.subtle.verify('RSASSA-PKCS1-v1_5', pub, un(sig), new TextEncoder().encode(`${h}.${p}`))).toBe(true);
    expect(JSON.parse(new TextDecoder().decode(un(p)))).toMatchObject({ iss: 'sa@example.iam', scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: 'https://oauth2.googleapis.com/token' });
    const sendCall = s.calls.find((c) => c.url.includes('/messages:send'))!;
    expect(sendCall.url).toBe('https://fcm.googleapis.com/v1/projects/demo/messages:send');
    expect((sendCall.init.headers as Record<string, string>).authorization).toBe('Bearer at1');
    expect(JSON.parse(String(sendCall.init.body)).message).toMatchObject({ android: { ttl: '21600s' }, apns: { headers: { 'apns-expiration': '123' } } });
  });

  it('응답 코드: 401은 토큰을 새로 받아 한 번 더, 404 UNREGISTERED는 gone, 400은 bad, 429는 Retry-After', async () => {
    const { sa } = await serviceAccount();
    const unreg = JSON.stringify({ error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] } });
    const s = server([
      new Response('', { status: 401 }),
      new Response('{}'),
      new Response(unreg, { status: 404 }),
      new Response(JSON.stringify({ error: { status: 'INVALID_ARGUMENT' } }), { status: 400 }),
      new Response('', { status: 429, headers: { 'retry-after': '120' } }),
      new Response('', { status: 503 }),
    ]);
    const now = 1_000_000;
    const send = pusher({ ...E, PUSH_MODE: undefined, FCM_SA: sa } as Env, s.f, () => now)!;
    expect(await send(msg())).toEqual({ kind: 'ok' });
    expect(s.oauth()).toBe(2);
    expect(await send(msg())).toEqual({ kind: 'gone' });
    expect(await send(msg())).toEqual({ kind: 'bad', why: '400 INVALID_ARGUMENT' });
    expect(await send(msg())).toEqual({ kind: 'retry', at: now + 120_000 });
    expect(await send(msg())).toEqual({ kind: 'retry', at: now });
  });

  it('네트워크 오류·timeout은 retry', async () => {
    const { sa } = await serviceAccount();
    const f = (async (url: string) => {
      if (url.startsWith('https://oauth2')) return Response.json({ access_token: 'a', expires_in: 3600 });
      throw new DOMException('timeout', 'TimeoutError');
    }) as typeof fetch;
    vi.spyOn(console, 'error').mockImplementation(() => {});
    expect(await pusher({ ...E, PUSH_MODE: undefined, FCM_SA: sa } as Env, f, () => 5)!(msg())).toEqual({ kind: 'retry', at: 5 });
  });
});

/** 테스트용 stored zip(앱 형식: mimetype 첫 엔트리). [rename]이면 그 엔트리의 local header 이름만 바꾼다 */
function zip(files: [string, string][], rename?: [string, string]): ArrayBuffer {
  const enc = new TextEncoder();
  const crc = (b: Uint8Array) => {
    let c = 0xffffffff;
    for (const x of b) {
      c ^= x;
      for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    return (c ^ 0xffffffff) >>> 0;
  };
  const locals: number[] = [];
  const central: number[] = [];
  for (const [name, text] of files) {
    const data = enc.encode(text);
    const n = enc.encode(name);
    const ln = enc.encode(rename?.[0] === name ? rename[1] : name);
    const head = (sig: number, extra: number) => {
      const h = new DataView(new ArrayBuffer(extra));
      h.setUint32(0, sig, true);
      return h;
    };
    const off = locals.length;
    const l = head(0x04034b50, 30);
    l.setUint32(14, crc(data), true);
    l.setUint32(18, data.length, true);
    l.setUint32(22, data.length, true);
    l.setUint16(26, ln.length, true);
    locals.push(...new Uint8Array(l.buffer), ...ln, ...data);
    const c = head(0x02014b50, 46);
    c.setUint32(16, crc(data), true);
    c.setUint32(20, data.length, true);
    c.setUint32(24, data.length, true);
    c.setUint16(28, n.length, true);
    c.setUint32(42, off, true);
    central.push(...new Uint8Array(c.buffer), ...n);
  }
  const e = new DataView(new ArrayBuffer(22));
  e.setUint32(0, 0x06054b50, true);
  e.setUint16(8, files.length, true);
  e.setUint16(10, files.length, true);
  e.setUint32(12, central.length, true);
  e.setUint32(16, locals.length, true);
  return new Uint8Array([...locals, ...central, ...new Uint8Array(e.buffer)]).buffer;
}

const pkg = (root: unknown): [string, string][] => [
  ['mimetype', 'application/vnd.woohey.whmind+zip'],
  ['manifest.json', JSON.stringify({ format: 'whmind' })],
  ['content.json', JSON.stringify({ root })],
];
const due = (id: string, end: string) => ({ id, title: id, style: { schedule: { end } }, children: [] });

describe('검토 반영(서버)', () => {
  it('직접 만든 zip은 ok, 중복 노드 id는 failed(저장은 막지 않음), local header 이름이 다르면 failed', async () => {
    const root = { id: 'r', title: 'r', children: [due('a', '2026-12-21')] };
    expect((await indexWhmind(zip(pkg(root)))).state).toBe('ok');
    const dup = { id: 'r', title: 'r', children: [due('a', '2026-12-21'), due('a', '2026-12-22')] };
    expect((await indexWhmind(zip(pkg(dup)))).state).toBe('failed');
    expect((await indexWhmind(zip(pkg(root), ['content.json', 'Xontent.json']))).state).toBe('failed');
    const { token } = await login(`z${++seq}@ex.com`);
    expect((await call('POST', '/api/maps?name=dup.whmind', { token, body: zip(pkg(dup)) })).status).toBe(201);
  });

  it('앞 알림을 보내는 사이 로그아웃하면 다음 종류는 보내지 않는다', async () => {
    const u = await setup();
    await E.DB.prepare("INSERT INTO deadlines (map_id, node_id, user_id, title, due) VALUES (?, 'today', ?, '오늘 것', '2026-12-20')").bind(u.mapId, u.userId).run();
    const got: Msg[] = [];
    const push: Push = async (m) => {
      if (m.token === u.device) {
        got.push(m);
        await call('POST', '/api/auth/logout', { token: u.token });
      }
      return { kind: 'ok' };
    };
    await cron(E, seoul0930, push);
    expect(got.map((m) => m.kind)).toEqual(['d1']);
  });

  it('마감이 많아도(1500개) 한 번에 모두 선점해 한 알림으로', async () => {
    const u = await setup();
    const stmts = Array.from({ length: 1500 }, (_, i) =>
      E.DB.prepare("INSERT INTO deadlines (map_id, node_id, user_id, title, due) VALUES (?, ?, ?, ?, '2026-12-20')").bind(u.mapId, `n${i}`, u.userId, `t${i}`),
    );
    await E.DB.batch(stmts);
    const f = fake();
    await cron(E, seoul0930, f.push);
    expect(f.to(u.device).find((m) => m.kind === 'd0')?.count).toBe(1500);
    expect(await rows("SELECT count(*) AS n FROM sends WHERE token = ? AND state = 'sent'", u.device)).toEqual([{ n: 1501 }]);
  });

  it('DST가 바뀌는 날의 현지 자정, Retry-After 날짜', () => {
    expect(localMidnight('Asia/Seoul', '2026-12-21', seoul0930)).toBe(at('2026-12-20T15:00:00Z'));
    // 칠레: 2027-04-03 24:00(-03)에 23:00(-04)로 — 04-04는 04:00Z에 시작
    expect(localMidnight('America/Santiago', '2027-04-04', at('2027-04-03T12:00:00Z'))).toBe(at('2027-04-04T04:00:00Z'));
    // 뉴욕: 2027-03-14 02:00 EDT 시작 — 03-15 자정은 04:00Z
    expect(localMidnight('America/New_York', '2027-03-15', at('2027-03-13T14:30:00Z'))).toBe(at('2027-03-15T04:00:00Z'));
    const now = at('2026-12-20T00:00:00Z');
    expect(retryAt('120', now)).toBe(now + 120_000);
    expect(retryAt('Sun, 20 Dec 2026 04:00:00 GMT', now)).toBe(at('2026-12-20T04:00:00Z'));
    expect(retryAt('nonsense', now)).toBe(now);
  });
});
