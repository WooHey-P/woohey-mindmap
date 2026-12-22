// 제공자 로그인: state·handoff·verifier, Google(PKCE)·Apple(form_post·client_secret·revoke·알림)
import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { runRevokes } from '../src/auth';
import { cron } from '../src/cron';
import type { Env } from '../src/index';
import { b64url, clearJwksCache, decode } from '../src/oauth/jwt';
import { open, seal } from '../src/oauth/seal';
import { E, call, challengeOf, create, login, startFlow, verifierOf } from './helpers';

const enc = new TextEncoder();
let seq = 0;

async function rsa() {
  const k = (await crypto.subtle.generateKey({ name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify'])) as CryptoKeyPair;
  const kid = `k${++seq}`;
  const jwk = { ...((await crypto.subtle.exportKey('jwk', k.publicKey)) as JsonWebKey), kid, alg: 'RS256', use: 'sig' };
  const sign = async (claims: Record<string, unknown>, o: { kid?: string } = {}) => {
    const input = `${b64url(JSON.stringify({ alg: 'RS256', kid: o.kid ?? kid }))}.${b64url(JSON.stringify(claims))}`;
    return `${input}.${b64url(new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', k.privateKey, enc.encode(input))))}`;
  };
  return { jwk, sign };
}

async function ecPem() {
  const k = (await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify'])) as CryptoKeyPair;
  const der = new Uint8Array((await crypto.subtle.exportKey('pkcs8', k.privateKey)) as ArrayBuffer);
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----`;
  return { pem, pub: k.publicKey };
}

const encKey = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))));
let applePub: CryptoKey;
let OE: Env;

beforeAll(async () => {
  const { pem, pub } = await ecPem();
  applePub = pub;
  OE = {
    ...E,
    AUTH_ORIGIN: 'https://mm.example',
    AUTH_DEV: 'true',
    GOOGLE_CLIENT_ID: 'gid',
    GOOGLE_CLIENT_SECRET: 'gsecret',
    APPLE_TEAM_ID: 'TEAM123456',
    APPLE_SERVICES_ID: 'com.example.web',
    APPLE_KEY_ID: 'KEY1234567',
    APPLE_PRIVATE_KEY: pem,
    AUTH_ENC_KEYS: JSON.stringify({ k1: encKey }),
    AUTH_ENC_KEY_ID: 'k1',
  };
});

afterEach(() => clearJwksCache());

interface Seen {
  url: string;
  form: URLSearchParams;
}

/** 제공자 서버 흉내: JWKS·token·revoke. 응답은 테스트가 정한다 */
function provider(o: { jwks: JsonWebKey[]; token?: (form: URLSearchParams) => Promise<Response> | Response; revoke?: () => Response }) {
  const seen: Seen[] = [];
  const orig = globalThis.fetch;
  vi.spyOn(globalThis, 'fetch').mockImplementation(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input instanceof Request ? input.url : input);
    const form = new URLSearchParams(typeof init?.body === 'string' ? init.body : init?.body instanceof URLSearchParams ? init.body.toString() : '');
    seen.push({ url, form });
    if (url.endsWith('/oauth2/v3/certs') || url.endsWith('/auth/keys')) return Response.json({ keys: o.jwks });
    if (url.endsWith('/token')) return o.token ? o.token(form) : new Response('no', { status: 400 });
    if (url.endsWith('/auth/revoke')) return o.revoke ? o.revoke() : new Response(null, { status: 200 });
    return orig(input, init);
  });
  return seen;
}

const hOf = (r: Response) => new URL(r.headers.get('location')!, 'https://x').searchParams;

async function begin(p: string, who: string, client = 'app', env = OE) {
  const verifier = verifierOf(who);
  const challenge = await challengeOf(verifier);
  const s = await call('GET', `/api/auth/${p}/start?${new URLSearchParams({ client, challenge })}`, { env });
  expect(s.status).toBe(302);
  const to = new URL(s.headers.get('location')!);
  return { verifier, challenge, to, state: to.searchParams.get('state')!, nonce: to.searchParams.get('nonce')! };
}

const exchange = (h: string | null, verifier: string, env = OE) => call('POST', '/api/auth/exchange', { json: { h, verifier }, env });

describe('제공자 목록·시작', () => {
  it('비밀값이 있는 제공자만, 순서 고정. 개발용은 로컬 AUTH_ORIGIN에서만', async () => {
    expect(await (await call('GET', '/api/auth/providers')).json()).toEqual({ providers: [{ id: 'dev', name: '개발용' }] });
    expect(await (await call('GET', '/api/auth/providers', { env: OE })).json()).toEqual({ providers: [{ id: 'apple', name: 'Apple' }, { id: 'google', name: 'Google' }] });
    // Apple은 암호화 키가 없으면 켜지 않는다(계정 삭제 때 토큰 취소)
    const noKey = { ...OE, AUTH_ENC_KEY_ID: 'nope' };
    expect(((await (await call('GET', '/api/auth/providers', { env: noKey })).json()) as { providers: { id: string }[] }).providers.map((p) => p.id)).toEqual(['google']);
  });

  it('client·challenge 형식, 모르는·꺼진 제공자, IP당 시간 30회', async () => {
    const c = await challengeOf(verifierOf('s'));
    expect((await startFlow('dev', { client: 'evil', challenge: c })).status).toBe(400);
    expect((await startFlow('dev', { challenge: 'short' })).status).toBe(400);
    expect((await startFlow('github', { challenge: c })).status).toBe(404);
    expect((await startFlow('google', { challenge: c })).status).toBe(404);
    const st: number[] = [];
    for (let i = 0; i < 31; i++) st.push((await startFlow('dev', { challenge: c, ip: '192.0.2.77' })).status);
    expect(st.slice(0, 30).every((s) => s === 302)).toBe(true);
    expect(st[30]).toBe(429);
  });

  it('돌아갈 곳은 client별 고정(app·app-dev·web)', async () => {
    const v = verifierOf('t');
    for (const [client, to] of [['app', 'wooheymindmap://auth?h='], ['app-dev', 'wooheymindmap-dev://auth?h='], ['web', '/app/auth.html?h=']]) {
      const s = await startFlow('dev', { client, challenge: await challengeOf(v), hint: 'target' });
      const cb = await call('GET', s.headers.get('location')!);
      expect(cb.headers.get('location')!.startsWith(to)).toBe(true);
    }
  });
});

describe('state·handoff', () => {
  async function devCallback(who: string, client = 'app') {
    const verifier = verifierOf(who);
    const s = await startFlow('dev', { client, challenge: await challengeOf(verifier), hint: who });
    return { verifier, cbUrl: s.headers.get('location')! };
  }

  it('state는 한 번만, 만료되면 거부, 다른 제공자 콜백으로는 못 씀', async () => {
    const { cbUrl } = await devCallback('once');
    expect((await call('GET', cbUrl)).status).toBe(302);
    expect((await call('GET', cbUrl)).status).toBe(400);
    const b = await devCallback('late');
    await E.DB.prepare('UPDATE auth_states SET exp = 0').run();
    expect((await call('GET', b.cbUrl)).status).toBe(400);
    const c = await devCallback('cross');
    expect((await call('GET', c.cbUrl.replace('/dev/', '/google/'), { env: OE })).status).toBe(400);
    expect((await call('GET', c.cbUrl)).status).toBe(302); // 다른 제공자 시도는 소비하지 않았다
  });

  it('동시 콜백은 하나만 handoff를 받는다', async () => {
    const { cbUrl } = await devCallback('racecb');
    const rs = await Promise.all([1, 2, 3].map(() => call('GET', cbUrl)));
    expect(rs.filter((r) => r.status === 302)).toHaveLength(1);
  });

  it('제공자 오류는 앱으로 cancelled/failed', async () => {
    const { cbUrl } = await devCallback('deny');
    const u = new URL(cbUrl, 'https://x');
    const r = await call('GET', `${u.pathname}?state=${u.searchParams.get('state')}&error=access_denied`);
    expect(r.headers.get('location')).toMatch(/^wooheymindmap:\/\/auth\?error=cancelled&c=/);
  });

  it('틀린 verifier는 소비하지 않음, 맞는 verifier는 한 번만, 2분 지나면 만료', async () => {
    const { verifier, cbUrl } = await devCallback('hx');
    const h = hOf(await call('GET', cbUrl)).get('h');
    expect((await exchange(h, verifierOf('attacker'))).status).toBe(410);
    expect((await exchange(h, 'short')).status).toBe(400);
    expect((await exchange(h, verifier)).status).toBe(200);
    expect((await exchange(h, verifier)).status).toBe(410);
    const b = await devCallback('hy');
    const h2 = hOf(await call('GET', b.cbUrl)).get('h');
    await E.DB.prepare('UPDATE handoffs SET exp = 0').run();
    expect((await exchange(h2, b.verifier)).status).toBe(410);
  });

  it('동시 교환은 하나만 세션', async () => {
    const { verifier, cbUrl } = await devCallback('racex');
    const h = hOf(await call('GET', cbUrl)).get('h');
    const rs = await Promise.all([1, 2, 3].map(() => exchange(h, verifier)));
    expect(rs.filter((r) => r.status === 200)).toHaveLength(1);
  });

  it('handoff 뒤 계정이 지워지면 세션을 만들지 않는다', async () => {
    const a = await login('delmid');
    const { verifier, cbUrl } = await devCallback('delmid');
    const h = hOf(await call('GET', cbUrl)).get('h');
    expect((await call('DELETE', '/api/me', { token: a.token })).status).toBe(200);
    expect((await E.DB.prepare('SELECT count(*) AS n FROM handoffs WHERE user_id = ?').bind(a.userId).first<{ n: number }>())?.n).toBe(0);
    expect((await exchange(h, verifier)).status).toBe(410);
    // 삭제 묶음이 handoff를 못 지운 경우(사용자 행만 사라짐)도 EXISTS가 막는다
    const b = await login('delmid2');
    const c = await devCallback('delmid2');
    const h3 = hOf(await call('GET', c.cbUrl)).get('h');
    await E.DB.prepare('DELETE FROM users WHERE id = ?').bind(b.userId).run();
    expect((await exchange(h3, c.verifier)).status).toBe(410);
  });

  it('같은 이메일이라도 제공자가 다르면 다른 계정(자동 연결 안 함)', async () => {
    const g = await rsa();
    provider({
      jwks: [g.jwk],
      token: async () => Response.json({ id_token: await g.sign({ iss: 'https://accounts.google.com', aud: 'gid', sub: 'g-same', email: 'same@ex.com', email_verified: true, nonce: last.nonce, exp: Math.floor(Date.now() / 1000) + 600 }) }),
    });
    const last = await begin('google', 'same');
    const cb = await call('GET', `/api/auth/google/callback?code=c&state=${last.state}`, { env: OE });
    const viaGoogle = (await (await exchange(hOf(cb).get('h'), last.verifier)).json()) as { userId: string; display: string };
    const viaDev = await login('same@ex.com');
    expect(viaGoogle.display).toBe('same@ex.com');
    expect(viaDev.display).toBe('same@ex.com');
    expect(viaGoogle.userId).not.toBe(viaDev.userId);
  });
});

describe('Google', () => {
  it('PKCE S256·nonce·redirect_uri를 보내고 서명된 id_token으로 로그인, 미인증 이메일은 버린다', async () => {
    const g = await rsa();
    const seen = provider({
      jwks: [g.jwk],
      token: async () => Response.json({ id_token: await g.sign({ iss: 'accounts.google.com', aud: 'gid', sub: 'g-1', email: 'x@gmail.com', email_verified: false, name: '홍길동', nonce: b.nonce, exp: Math.floor(Date.now() / 1000) + 600 }) }),
    });
    const b = await begin('google', 'g1');
    expect(b.to.origin + b.to.pathname).toBe('https://accounts.google.com/o/oauth2/v2/auth');
    expect(b.to.searchParams.get('redirect_uri')).toBe('https://mm.example/api/auth/google/callback');
    expect(b.to.searchParams.get('code_challenge_method')).toBe('S256');
    const cb = await call('GET', `/api/auth/google/callback?code=the-code&state=${b.state}`, { env: OE });
    const tok = seen.find((s) => s.url === 'https://oauth2.googleapis.com/token')!;
    expect(tok.form.get('code')).toBe('the-code');
    expect(tok.form.get('client_secret')).toBe('gsecret');
    expect(await challengeOf(tok.form.get('code_verifier')!)).toBe(b.to.searchParams.get('code_challenge'));
    const r = (await (await exchange(hOf(cb).get('h'), b.verifier)).json()) as { display: string; provider: string };
    expect(r).toMatchObject({ display: '홍길동', provider: 'google' });
  });

  it('서명·aud·iss·nonce·만료가 틀리면 failed, 세션 없음', async () => {
    const g = await rsa();
    const other = await rsa();
    const now = Math.floor(Date.now() / 1000);
    const good = { iss: 'https://accounts.google.com', aud: 'gid', sub: 'g-bad', exp: now + 600 };
    const cases: ((nonce: string) => Promise<string>)[] = [
      (nonce) => other.sign({ ...good, nonce }, { kid: g.jwk.kid }), // 다른 키로 서명
      (nonce) => g.sign({ ...good, nonce, aud: 'other' }),
      (nonce) => g.sign({ ...good, nonce, iss: 'https://evil.example' }),
      () => g.sign({ ...good, nonce: 'wrong' }),
      (nonce) => g.sign({ ...good, nonce, exp: now - 3600 }),
      (nonce) => g.sign({ ...good, nonce, exp: undefined, iat: now }), // exp 없음
    ];
    for (const make of cases) {
      let n = '';
      provider({ jwks: [g.jwk], token: async () => Response.json({ id_token: await make(n) }) });
      const b = await begin('google', `bad${seq}`);
      n = b.nonce;
      const cb = await call('GET', `/api/auth/google/callback?code=c&state=${b.state}`, { env: OE });
      expect(cb.headers.get('location')).toBe(`wooheymindmap://auth?error=failed&c=${b.challenge}`);
      vi.restoreAllMocks();
      clearJwksCache();
    }
    expect((await E.DB.prepare("SELECT count(*) AS n FROM identities WHERE subject = 'g-bad'").first<{ n: number }>())?.n).toBe(0);
  });

  it('token 엔드포인트 오류도 failed', async () => {
    provider({ jwks: [], token: () => new Response('{"error":"invalid_grant"}', { status: 400 }) });
    const b = await begin('google', 'tokerr');
    const cb = await call('GET', `/api/auth/google/callback?code=c&state=${b.state}`, { env: OE });
    expect(cb.headers.get('location')).toBe(`wooheymindmap://auth?error=failed&c=${b.challenge}`);
  });
});

describe('Apple', () => {
  async function appleLogin(sub: string, o: { user?: string; refresh?: string } = {}) {
    const a = await rsa();
    let nonce = '';
    const seen = provider({
      jwks: [a.jwk],
      token: async () => Response.json({ id_token: await a.sign({ iss: 'https://appleid.apple.com', aud: 'com.example.web', sub, email: 'r@privaterelay.appleid.com', nonce, exp: Math.floor(Date.now() / 1000) + 600 }), refresh_token: o.refresh ?? `rt-${sub}` }),
    });
    const b = await begin('apple', sub, 'web');
    nonce = b.nonce;
    const form = new URLSearchParams({ code: 'ac', state: b.state, ...(o.user ? { user: o.user } : {}) });
    const cb = await call('POST', '/api/auth/apple/callback', { body: form.toString(), headers: { 'content-type': 'application/x-www-form-urlencoded', origin: 'https://appleid.apple.com' }, env: OE });
    expect(cb.status).toBe(302);
    expect(cb.headers.get('location')!.startsWith('/app/auth.html?h=')).toBe(true);
    expect(hOf(cb).get('c')).toBe(b.challenge); // 웹 수신부가 자기 요청인지 가린다
    const r = (await (await exchange(hOf(cb).get('h'), b.verifier)).json()) as { token: string; userId: string; display: string };
    return { ...r, seen, b, key: a };
  }

  it('form_post 콜백, client_secret(ES256) 클레임, 이름은 첫 user 본문에서, refresh_token은 암호문으로', async () => {
    const r = await appleLogin('a-1', { user: JSON.stringify({ name: { firstName: '길동\u0000', lastName: '홍' }, email: 'ignored@ex.com' }) });
    expect(r.b.to.searchParams.get('response_mode')).toBe('form_post');
    expect(r.b.to.searchParams.get('scope')).toBe('name email');
    expect(r.b.to.searchParams.has('code_challenge')).toBe(false);
    const tok = r.seen.find((s) => s.url === 'https://appleid.apple.com/auth/token')!;
    const cs = decode(tok.form.get('client_secret')!)!;
    expect(cs.header).toMatchObject({ alg: 'ES256', kid: 'KEY1234567' });
    expect(cs.claims).toMatchObject({ iss: 'TEAM123456', aud: 'https://appleid.apple.com', sub: 'com.example.web' });
    expect(await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, applePub, cs.sig, cs.signed)).toBe(true);
    expect(r.display).toBe('r@privaterelay.appleid.com');
    const row = await E.DB.prepare("SELECT name, secret FROM identities WHERE subject = 'a-1'").first<{ name: string; secret: string }>();
    expect(row?.name).toBe('길동 홍');
    expect(row?.secret.startsWith('v1.k1.')).toBe(true);
    expect(row?.secret).not.toContain('rt-a-1');
    expect(await open(OE, row!.secret)).toBe('rt-a-1');
  });

  it('계정 삭제: 취소 작업을 먼저 적고 Apple revoke 호출, 성공하면 작업 삭제', async () => {
    const r = await appleLogin('a-del');
    expect((await call('DELETE', '/api/me', { token: r.token, env: OE })).status).toBe(200);
    const rv = r.seen.find((s) => s.url === 'https://appleid.apple.com/auth/revoke')!;
    expect(rv.form.get('token')).toBe('rt-a-del');
    expect(rv.form.get('token_type_hint')).toBe('refresh_token');
    expect((await E.DB.prepare('SELECT count(*) AS n FROM revokes').first<{ n: number }>())?.n).toBe(0);
  });

  it('revoke 실패는 2^n시간 뒤 다시, 5회면 failed_at. 푸시 설정이 없어도 cron이 처리', async () => {
    await E.DB.prepare('DELETE FROM revokes').run();
    await E.DB.prepare("INSERT INTO revokes VALUES ('r1', 'apple', ?, 0, 0, NULL), ('r2', 'apple', 'v1.k1.broken.x', 0, 0, NULL)").bind(await seal(OE, 'rt-x')).run();
    let calls = 0;
    provider({ jwks: [], revoke: () => (++calls, new Response('{"error":"invalid_client"}', { status: 400 })) });
    let now = 1_000_000;
    for (let i = 1; i <= 5; i++) {
      await runRevokes(OE, now);
      const r = await E.DB.prepare("SELECT attempts, next_at, failed_at FROM revokes WHERE id = 'r1'").first<{ attempts: number; next_at: number; failed_at: number | null }>();
      expect(r?.attempts).toBe(i);
      expect(r?.next_at).toBe(now + 2 ** i * 3_600_000);
      expect(r?.failed_at).toBe(i === 5 ? now : null);
      now = r!.next_at;
    }
    expect(calls).toBe(5);
    await runRevokes(OE, now + 1e12);
    expect(calls).toBe(5); // 멈춤
    // 깨진 암호문(r2)이 r1을 막지 않았다
    expect((await E.DB.prepare("SELECT attempts FROM revokes WHERE id = 'r2'").first<{ attempts: number }>())?.attempts).toBe(5);
    // cron(push 없음)에서도
    await E.DB.prepare("INSERT INTO revokes VALUES ('r3', 'apple', ?, 0, 0, NULL)").bind(await seal(OE, 'rt-y')).run();
    vi.restoreAllMocks();
    provider({ jwks: [] });
    vi.spyOn(console, 'error').mockImplementation(() => {});
    await cron(OE, Date.now(), null);
    expect(await E.DB.prepare("SELECT id FROM revokes WHERE id = 'r3'").first()).toBeNull();
  });

  describe('서버 알림', () => {
    /** 로그인 뒤에 생긴 이벤트(event_time = 지금+1초)로 서명. 같은 [payload]를 다시 보내면 재전송 */
    async function sign(key: Awaited<ReturnType<typeof rsa>>, events: Record<string, unknown>, o: { aud?: string; signer?: Awaited<ReturnType<typeof rsa>>; iat?: number } = {}) {
      const now = Math.floor(Date.now() / 1000);
      return (o.signer ?? key).sign({ iss: 'https://appleid.apple.com', aud: o.aud ?? 'com.example.web', iat: o.iat ?? now, jti: `j${++seq}`, events: JSON.stringify({ event_time: now + 1, ...events }) }, { kid: key.jwk.kid });
    }
    const post = (payload: string) => call('POST', '/api/auth/apple/notify', { json: { payload }, env: OE });
    const notify = async (key: Awaited<ReturnType<typeof rsa>>, events: Record<string, unknown>, o: Parameters<typeof sign>[2] = {}) => post(await sign(key, events, o));

    it('서명·aud가 틀리면 401이고 아무것도 안 바뀜', async () => {
      const r = await appleLogin('a-n1');
      const evil = await rsa();
      expect((await notify(r.key, { type: 'consent-revoked', sub: 'a-n1' }, { signer: evil })).status).toBe(401);
      expect((await notify(r.key, { type: 'consent-revoked', sub: 'a-n1' }, { aud: 'other' })).status).toBe(401);
      const now = Math.floor(Date.now() / 1000);
      expect((await notify(r.key, { type: 'consent-revoked', sub: 'a-n1' }, { iat: now + 3600 })).status).toBe(401); // 미래
      expect((await notify(r.key, { type: 'consent-revoked', sub: 'a-n1' }, { iat: now - 8 * 86_400 })).status).toBe(401); // 7일 넘음
      expect((await call('GET', '/api/me', { token: r.token, env: OE })).status).toBe(200);
    });

    it('consent-revoked: 모든 세션 로그아웃, 다시 Apple로 들어오면 같은 계정', async () => {
      const r = await appleLogin('a-n2');
      await create(r.token, 'keep.whmind');
      const payload = await sign(r.key, { type: 'consent-revoked', sub: 'a-n2' });
      expect((await post(payload)).status).toBe(200);
      expect((await post(payload)).status).toBe(200); // 재전송 멱등
      expect((await call('GET', '/api/me', { token: r.token, env: OE })).status).toBe(401);
      vi.restoreAllMocks();
      await new Promise((ok) => setTimeout(ok, 1100)); // 이벤트(지금+1초) 뒤에 다시 로그인
      const again = await appleLogin('a-n2');
      expect(again.userId).toBe(r.userId);
      expect(((await (await call('GET', '/api/maps', { token: again.token, env: OE })).json()) as unknown[]).length).toBe(1);
      // 다시 로그인한 뒤 같은 알림이 또 와도 새 세션·새 토큰을 지우지 않는다
      vi.restoreAllMocks();
      provider({ jwks: [r.key.jwk] });
      expect((await post(payload)).status).toBe(200);
      expect((await call('GET', '/api/me', { token: again.token, env: OE })).status).toBe(200);
      expect((await E.DB.prepare("SELECT secret FROM identities WHERE subject = 'a-n2'").first<{ secret: string | null }>())?.secret).not.toBeNull();
    });

    it('consent-revoked: 콜백은 끝났지만 아직 교환 안 한 로그인도 막는다', async () => {
      const r = await appleLogin('a-n6');
      // 두 번째 로그인: 콜백까지만
      vi.restoreAllMocks();
      clearJwksCache();
      let nonce = '';
      provider({ jwks: [r.key.jwk], token: async () => Response.json({ id_token: await r.key.sign({ iss: 'https://appleid.apple.com', aud: 'com.example.web', sub: 'a-n6', nonce, exp: Math.floor(Date.now() / 1000) + 600 }) }) });
      const b = await begin('apple', 'a-n6b', 'web');
      nonce = b.nonce;
      const cb = await call('POST', '/api/auth/apple/callback', { body: new URLSearchParams({ code: 'ac', state: b.state }).toString(), headers: { 'content-type': 'application/x-www-form-urlencoded' }, env: OE });
      await new Promise((ok) => setTimeout(ok, 5)); // used_at < event_time
      expect((await notify(r.key, { type: 'consent-revoked', sub: 'a-n6', event_time: Math.floor(Date.now() / 1000) + 2 })).status).toBe(200);
      expect((await exchange(hOf(cb).get('h'), b.verifier)).status).toBe(410);
    });

    it('consent-revoked: 교환이 handoff를 먼저 꺼낸 경쟁에서도 세션을 만들지 않는다', async () => {
      const r = await appleLogin('a-n7');
      vi.restoreAllMocks();
      clearJwksCache();
      let nonce = '';
      provider({ jwks: [r.key.jwk], token: async () => Response.json({ id_token: await r.key.sign({ iss: 'https://appleid.apple.com', aud: 'com.example.web', sub: 'a-n7', nonce, exp: Math.floor(Date.now() / 1000) + 600 }) }) });
      const b = await begin('apple', 'a-n7b', 'web');
      nonce = b.nonce;
      const cb = await call('POST', '/api/auth/apple/callback', { body: new URLSearchParams({ code: 'ac', state: b.state }).toString(), headers: { 'content-type': 'application/x-www-form-urlencoded' }, env: OE });
      const row = await E.DB.prepare('SELECT * FROM handoffs WHERE user_id = ?').bind(r.userId).first<Record<string, string | number>>();
      await new Promise((ok) => setTimeout(ok, 5));
      expect((await notify(r.key, { type: 'consent-revoked', sub: 'a-n7', event_time: Math.floor(Date.now() / 1000) + 2 })).status).toBe(200);
      // 알림이 지우기 직전에 교환이 꺼낸 것처럼 되돌려 둔다
      await E.DB.prepare('INSERT INTO handoffs (hash, user_id, challenge, provider, exp) VALUES (?, ?, ?, ?, ?)').bind(row!.hash, row!.user_id, row!.challenge, row!.provider, row!.exp).run();
      expect((await exchange(hOf(cb).get('h'), b.verifier)).status).toBe(410);
    });

    it('email-enabled: 표시 이메일 갱신', async () => {
      const r = await appleLogin('a-n3');
      await notify(r.key, { type: 'email-enabled', sub: 'a-n3', email: 'new@privaterelay.appleid.com', is_private_email: 'true' });
      expect(await (await call('GET', '/api/me', { token: r.token, env: OE })).json()).toMatchObject({ display: 'new@privaterelay.appleid.com' });
    });

    it('account-deleted: 다른 로그인 방식이 없으면 계정째 삭제', async () => {
      const r = await appleLogin('a-n4');
      await create(r.token, 'x.whmind');
      expect((await notify(r.key, { type: 'account-deleted', sub: 'a-n4' })).status).toBe(200);
      expect(await E.DB.prepare('SELECT id FROM users WHERE id = ?').bind(r.userId).first()).toBeNull();
      expect((await E.DB.prepare('SELECT count(*) AS n FROM maps WHERE user_id = ?').bind(r.userId).first<{ n: number }>())?.n).toBe(0);
    });

    it('모르는 subject는 200(아무것도 안 함)', async () => {
      const r = await appleLogin('a-n5');
      expect((await notify(r.key, { type: 'account-deleted', sub: 'nobody' })).status).toBe(200);
      expect((await call('GET', '/api/me', { token: r.token, env: OE })).status).toBe(200);
    });
  });
});

describe('암호화', () => {
  it('매번 다른 IV, 키 교체 뒤에도 이전 암호문을 연다, 모르는 키는 실패', async () => {
    const a = await seal(OE, 'secret');
    const b = await seal(OE, 'secret');
    expect(a).not.toBe(b);
    const k2 = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(32))));
    const rotated = { ...OE, AUTH_ENC_KEYS: JSON.stringify({ k1: encKey, k2 }), AUTH_ENC_KEY_ID: 'k2' };
    expect(await open(rotated, a)).toBe('secret');
    expect((await seal(rotated, 'n')).startsWith('v1.k2.')).toBe(true);
    await expect(open({ ...OE, AUTH_ENC_KEYS: JSON.stringify({ k2 }) }, a)).rejects.toThrow();
    const tampered = a.slice(0, -2) + (a.endsWith('A') ? 'BB' : 'AA');
    await expect(open(OE, tampered)).rejects.toThrow();
  });
});
