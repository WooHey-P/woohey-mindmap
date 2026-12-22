// 제공자 로그인(Google·Apple…). 서버가 제공자와 OAuth를 끝내고 앱에는 일회용 handoff만 돌려준다.
// 앱은 handoff + 자기 verifier로 세션을 받는다(커스텀 스킴을 가로채도 verifier 없이는 세션 없음)
import { destroyRoom } from './maps';
import { s256, verifyJwt } from './oauth/jwt';
import { apple, appleJwks, clean, type Provider, providerOf, providers } from './oauth/providers';
import { open, seal } from './oauth/seal';
import { type Env, err, hit, json, purge, randomToken, sha256 } from './util';

type Fetch = typeof fetch;

const minute = 60_000;
const hour = 60 * minute;
const day = 24 * hour;
const stateTtl = 10 * minute;
const handoffTtl = 2 * minute;
export const sessionIdle = 180 * day;
const maxRevokes = 5;
/** Apple 알림 iat 허용 범위(재전송 여유) */
const notifyMaxAge = 7 * 24 * 3600;

export interface Auth {
  userId: string;
  hash: string;
}

export async function body(req: Request): Promise<Record<string, unknown>> {
  try {
    const v = await req.json();
    return v && typeof v === 'object' ? (v as Record<string, unknown>) : {};
  } catch {
    return {};
  }
}

const ip = (req: Request) => req.headers.get('CF-Connecting-IP') ?? 'local';

/** 돌아갈 곳은 이 표에서만 고른다(요청값·Host로 만들지 않음) */
const targets: Record<string, string> = {
  app: 'wooheymindmap://auth',
  'app-dev': 'wooheymindmap-dev://auth',
  web: '/app/auth.html',
};

// RFC 7636 verifier/challenge 문자
const pkceRe = /^[A-Za-z0-9._~-]{43,128}$/;

const redirectUri = (env: Env, p: Provider) => `${env.AUTH_ORIGIN}/api/auth/${p.id}/callback`;

const back = (client: string, q: Record<string, string>) => new Response(null, { status: 302, headers: { location: `${targets[client]}?${new URLSearchParams(q)}`, 'cache-control': 'no-store' } });

function page(status: number, text: string): Response {
  return new Response(`<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>woohey-mindmap</title><p style="font:16px system-ui;margin:2em">${text}</p>`, {
    status,
    headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' },
  });
}

export function listProviders(env: Env): Response {
  return json({ providers: providers.filter((p) => p.enabled(env)).map((p) => ({ id: p.id, name: p.name })) });
}

export async function start(req: Request, url: URL, id: string, env: Env): Promise<Response> {
  const p = providerOf(id, env);
  if (!p) return page(404, '지원하지 않는 로그인 방식입니다.');
  const client = url.searchParams.get('client') ?? '';
  const challenge = url.searchParams.get('challenge') ?? '';
  if (!targets[client] || !pkceRe.test(challenge)) return page(400, '잘못된 로그인 요청입니다. 앱에서 다시 시도하세요.');
  if (!(await hit(env.DB, `auth:ip:${ip(req)}`, 30, hour))) return page(429, '로그인 시도가 너무 많습니다. 잠시 뒤 다시 시도하세요.');
  const state = randomToken();
  const nonce = randomToken();
  const verifier = p.pkce ? randomToken() : null;
  await env.DB.prepare('INSERT INTO auth_states (hash, provider, client, challenge, verifier, nonce, exp) VALUES (?, ?, ?, ?, ?, ?, ?)')
    .bind(await sha256(state), p.id, client, challenge, verifier, nonce, Date.now() + stateTtl)
    .run();
  const to = p.authorizeUrl(env, { state, nonce, challenge: verifier ? await s256(verifier) : undefined, redirectUri: redirectUri(env, p), hint: clean(url.searchParams.get('hint'), 40) });
  return new Response(null, { status: 302, headers: { location: to, 'cache-control': 'no-store' } });
}

/** 제공자 → 우리. Apple은 form_post(교차 사이트 POST)라 쿠키 결속 대신 state(서버) + verifier(앱)로 묶는다 */
export async function callback(req: Request, url: URL, id: string, env: Env, f: Fetch = fetch): Promise<Response> {
  const q = req.method === 'POST' ? await form(req) : url.searchParams;
  const state = q.get('state') ?? '';
  const p = providers.find((x) => x.id === id);
  if (!state || !p) return page(400, '로그인 요청을 찾을 수 없습니다. 앱에서 다시 시도하세요.');
  // 원자적 1회 소비: 동시에 두 번 와도 한쪽만
  const s = await env.DB.prepare('DELETE FROM auth_states WHERE hash = ? AND provider = ? AND exp > ? RETURNING client, challenge, verifier, nonce')
    .bind(await sha256(state), p.id, Date.now())
    .first<{ client: string; challenge: string; verifier: string | null; nonce: string }>();
  if (!s || !targets[s.client]) return page(400, '로그인 시간이 지났거나 이미 처리된 요청입니다. 앱에서 다시 시도하세요.');
  const e = q.get('error');
  // c = 앱이 보낸 challenge(공개값): 앱 창이 여럿이거나 늦게 끝난 창이 있어도 자기 요청의 결과만 받게
  const c = s.challenge;
  if (e) return back(s.client, { error: e === 'access_denied' || e === 'user_cancelled_authorize' ? 'cancelled' : 'failed', c });
  const code = q.get('code');
  if (!code || !p.enabled(env)) return back(s.client, { error: 'failed', c });
  try {
    const t = await p.exchange(env, { code, verifier: s.verifier ?? undefined, redirectUri: redirectUri(env, p) }, f);
    const who = await p.identity(env, t, { nonce: s.nonce, callback: q }, f);
    if (!who) return back(s.client, { error: 'failed', c });
    const userId = await upsert(env, p.id, who);
    const h = randomToken();
    await env.DB.prepare('INSERT INTO handoffs (hash, user_id, challenge, provider, exp) VALUES (?, ?, ?, ?, ?)')
      .bind(await sha256(h), userId, s.challenge, p.id, Date.now() + handoffTtl)
      .run();
    return back(s.client, { h, c });
  } catch (x) {
    console.error('auth callback', p.id, x instanceof Error ? x.message : 'error');
    return back(s.client, { error: 'failed', c });
  }
}

async function form(req: Request): Promise<URLSearchParams> {
  try {
    return new URLSearchParams(await req.text());
  } catch {
    return new URLSearchParams();
  }
}

/** (provider, subject) = 계정. 이메일이 같아도 다른 제공자는 다른 계정(자동 연결 안 함) */
async function upsert(env: Env, provider: string, who: { subject: string; email?: string; name?: string; secret?: string }): Promise<string> {
  const db = env.DB;
  const now = Date.now();
  const secret = who.secret ? await seal(env, who.secret) : null;
  const row = await db.prepare('SELECT user_id FROM identities WHERE provider = ? AND subject = ?').bind(provider, who.subject).first<{ user_id: string }>();
  if (row) {
    await db.prepare('UPDATE identities SET email = coalesce(?, email), name = coalesce(?, name), secret = coalesce(?, secret), used_at = ? WHERE provider = ? AND subject = ?')
      .bind(who.email ?? null, who.name ?? null, secret, now, provider, who.subject)
      .run();
    return row.user_id;
  }
  const id = crypto.randomUUID();
  await db.batch([
    db.prepare('INSERT INTO users (id, created_at) VALUES (?, ?)').bind(id, now),
    db.prepare('INSERT INTO identities (provider, subject, user_id, email, name, secret, created_at, used_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT DO NOTHING').bind(provider, who.subject, id, who.email ?? null, who.name ?? null, secret, now, now),
  ]);
  const won = await db.prepare('SELECT user_id FROM identities WHERE provider = ? AND subject = ?').bind(provider, who.subject).first<{ user_id: string }>();
  if (!won) throw new Error('identity insert');
  // 첫 로그인이 동시에 두 번: 진 쪽 빈 사용자는 지운다
  if (won.user_id !== id) await db.prepare('DELETE FROM users WHERE id = ?').bind(id).run();
  return won.user_id;
}

export async function exchange(req: Request, env: Env): Promise<Response> {
  const b = await body(req);
  const h = typeof b.h === 'string' ? b.h : '';
  const verifier = typeof b.verifier === 'string' ? b.verifier : '';
  if (!h || !pkceRe.test(verifier)) return err(400, 'handoff');
  const db = env.DB;
  if (!(await hit(db, `exchange:ip:${ip(req)}`, 60, hour))) return err(429, 'rate');
  const now = Date.now();
  // verifier가 맞을 때만 소비(틀린 verifier로 남의 handoff를 태우지 못하게)
  const ho = await db.prepare('DELETE FROM handoffs WHERE hash = ? AND challenge = ? AND exp > ? RETURNING user_id, provider, exp')
    .bind(await sha256(h), await s256(verifier), now)
    .first<{ user_id: string; provider: string; exp: number }>();
  if (!ho) return err(410, 'expired');
  const token = randomToken();
  // 그 사이 계정이 지워졌거나, handoff 발급 뒤 동의가 철회됐으면(알림이 handoff를 지우기 직전에 꺼냈어도) 세션을 만들지 않는다
  const ins = await db
    .prepare('INSERT INTO sessions (hash, user_id, created_at, used_at) SELECT ?1, ?2, ?3, ?3 WHERE EXISTS (SELECT 1 FROM users WHERE id = ?2) AND NOT EXISTS (SELECT 1 FROM identities WHERE user_id = ?2 AND revoked_at >= ?4)')
    .bind(await sha256(token), ho.user_id, now, ho.exp - handoffTtl)
    .run();
  if (ins.meta.changes !== 1) return err(410, 'expired');
  return json({ token, userId: ho.user_id, ...(await display(env, ho.user_id)) });
}

/** 화면에 보일 이름: 최근 로그인 방식의 이메일 → 이름 → 제공자 이름 */
async function display(env: Env, userId: string): Promise<{ display: string; provider: string }> {
  const i = await env.DB.prepare('SELECT provider, email, name FROM identities WHERE user_id = ? ORDER BY used_at DESC LIMIT 1').bind(userId).first<{ provider: string; email: string | null; name: string | null }>();
  if (!i) return { display: '', provider: '' };
  const pname = providers.find((p) => p.id === i.provider)?.name ?? i.provider;
  return { display: i.email ?? i.name ?? pname, provider: i.provider };
}

export async function auth(req: Request, env: Env): Promise<Auth | null> {
  const m = /^Bearer ([A-Za-z0-9_-]{20,})$/.exec(req.headers.get('Authorization') ?? '');
  if (!m) return null;
  const hash = await sha256(m[1]);
  const s = await env.DB.prepare('SELECT user_id, used_at FROM sessions WHERE hash = ?').bind(hash).first<{ user_id: string; used_at: number }>();
  if (!s) return null;
  const now = Date.now();
  if (now - s.used_at > sessionIdle) {
    await env.DB.batch([env.DB.prepare('DELETE FROM sessions WHERE hash = ?').bind(hash), env.DB.prepare('DELETE FROM devices WHERE session = ?').bind(hash)]);
    return null;
  }
  if (now - s.used_at > day) await env.DB.prepare('UPDATE sessions SET used_at = ? WHERE hash = ?').bind(now, hash).run();
  return { userId: s.user_id, hash };
}

export async function logout(a: Auth, env: Env): Promise<Response> {
  // 이 세션으로 등록한 기기도 함께: 로그아웃이 서버에 닿은 뒤로는 알림이 가지 않는다
  await env.DB.batch([env.DB.prepare('DELETE FROM sessions WHERE hash = ?').bind(a.hash), env.DB.prepare('DELETE FROM devices WHERE session = ?').bind(a.hash)]);
  return json({ ok: true });
}

export async function me(a: Auth, env: Env): Promise<Response> {
  const u = await env.DB.prepare('SELECT (SELECT count(*) FROM maps WHERE user_id = ?1) AS maps FROM users WHERE id = ?1').bind(a.userId).first<{ maps: number }>();
  if (!u) return err(401, 'auth');
  return json({ userId: a.userId, ...(await display(env, a.userId)), maps: u.maps, limit: Number(env.FREE_MAPS), maxBytes: Number(env.MAX_MAP_BYTES) });
}

export async function deleteAccount(a: Auth, env: Env, ctx: ExecutionContext): Promise<Response> {
  if (!(await env.DB.prepare('SELECT 1 AS x FROM users WHERE id = ?').bind(a.userId).first())) return err(401, 'auth');
  await deleteUser(env, a.userId, ctx);
  return json({ ok: true });
}

/** D1에서 먼저 확정(이후 요청은 401·CAS 실패), R2는 purge가, 제공자 토큰 취소는 revokes가 정리. 취소 작업을 신원보다 먼저 적는다 */
async function deleteUser(env: Env, userId: string, ctx: ExecutionContext): Promise<void> {
  const db = env.DB;
  const now = Date.now();
  const rooms = await db.prepare('SELECT id FROM maps WHERE user_id = ?').bind(userId).all<{ id: string }>();
  await db.batch([
    db.prepare('INSERT INTO revokes (id, provider, secret, attempts, next_at) SELECT lower(hex(randomblob(16))), provider, secret, 0, ? FROM identities WHERE user_id = ? AND secret IS NOT NULL').bind(now, userId),
    db.prepare('INSERT OR IGNORE INTO purge (prefix, at) VALUES (?, ?)').bind(`maps/${userId}/`, now),
    db.prepare('DELETE FROM tickets WHERE user_id = ?').bind(userId),
    db.prepare('DELETE FROM sends WHERE map_id IN (SELECT id FROM maps WHERE user_id = ?1) OR token IN (SELECT token FROM devices WHERE user_id = ?1)').bind(userId),
    db.prepare('DELETE FROM deadlines WHERE user_id = ?').bind(userId),
    db.prepare('DELETE FROM devices WHERE user_id = ?').bind(userId),
    db.prepare('DELETE FROM maps WHERE user_id = ?').bind(userId),
    db.prepare('DELETE FROM sessions WHERE user_id = ?').bind(userId),
    db.prepare('DELETE FROM handoffs WHERE user_id = ?').bind(userId),
    db.prepare('DELETE FROM identities WHERE user_id = ?').bind(userId),
    db.prepare('DELETE FROM users WHERE id = ?').bind(userId),
  ]);
  ctx.waitUntil(purge(env));
  ctx.waitUntil(runRevokes(env));
  for (const r of rooms.results) ctx.waitUntil(destroyRoom(env, r.id));
}

/** 대기 중 취소 작업. 실패는 2^n시간 뒤 다시, 5회면 failed_at을 남기고 멈춘다(운영자가 본다). 작업마다 따로 — 하나가 실패해도 나머지는 */
export async function runRevokes(env: Env, now = Date.now(), f: Fetch = fetch): Promise<void> {
  const rows = await env.DB.prepare('SELECT id, provider, secret, attempts FROM revokes WHERE failed_at IS NULL AND next_at <= ? ORDER BY next_at LIMIT 20')
    .bind(now)
    .all<{ id: string; provider: string; secret: string; attempts: number }>();
  for (const r of rows.results) {
    try {
      const p = providerOf(r.provider, env);
      if (!p?.revoke) throw new Error(`revoke 불가: ${r.provider}`);
      await p.revoke(env, await open(env, r.secret), f);
      await env.DB.prepare('DELETE FROM revokes WHERE id = ?').bind(r.id).run();
    } catch (e) {
      const n = r.attempts + 1;
      console.error('revoke', r.provider, n, e instanceof Error ? e.message : 'error');
      await env.DB.prepare('UPDATE revokes SET attempts = ?, next_at = ?, failed_at = ? WHERE id = ?')
        .bind(n, now + 2 ** n * hour, n >= maxRevokes ? now : null, r.id)
        .run();
    }
  }
}

/** Apple 서버 알림(JWS). 서명·iss·aud 검증 전엔 아무것도 바꾸지 않는다. 같은 알림이 다시 와도 결과가 같다 */
export async function appleNotify(req: Request, env: Env, ctx: ExecutionContext, f: Fetch = fetch): Promise<Response> {
  if (!apple.enabled(env)) return err(404, 'route');
  const payload = (await body(req)).payload;
  if (typeof payload !== 'string') return err(400, 'payload');
  const c = await verifyJwt(payload, { jwksUrl: appleJwks, iss: ['https://appleid.apple.com'], aud: env.APPLE_SERVICES_ID!, fetch: f, maxAgeSec: notifyMaxAge });
  if (!c) return err(401, 'signature');
  let ev = c.events as Record<string, unknown> | string | undefined;
  if (typeof ev === 'string') {
    try {
      ev = JSON.parse(ev) as Record<string, unknown>;
    } catch {
      return err(400, 'events');
    }
  }
  const sub = typeof ev?.sub === 'string' ? ev.sub : '';
  if (!sub) return err(400, 'events');
  const db = env.DB;
  const row = await db.prepare("SELECT user_id, used_at FROM identities WHERE provider = 'apple' AND subject = ?").bind(sub).first<{ user_id: string; used_at: number }>();
  if (!row) return json({ ok: true });
  // 이벤트 뒤에 다시 로그인했으면 지난 알림(재전송 포함)은 무시 — 새 승인을 지우지 않게
  const at = (typeof ev?.event_time === 'number' ? ev.event_time : (c.iat as number)) * 1000;
  if (row.used_at > at) return json({ ok: true });
  switch (ev?.type) {
    case 'email-enabled':
    case 'email-disabled': {
      const email = clean(ev.email, 254);
      if (email) await db.prepare("UPDATE identities SET email = ? WHERE provider = 'apple' AND subject = ?").bind(email, sub).run();
      break;
    }
    case 'consent-revoked': {
      // 모든 기기에서 로그아웃. 다시 Apple로 로그인하면 같은 계정(데이터 유지).
      // 위 조회 뒤 다시 로그인했으면(used_at > 이벤트) 아무것도 지우지 않는다 — batch(한 트랜잭션) 안에서 같은 조건으로 다시 본다
      const still = "EXISTS (SELECT 1 FROM identities WHERE provider = 'apple' AND subject = ?2 AND used_at <= ?3)";
      await db.batch([
        db.prepare(`DELETE FROM devices WHERE user_id = ?1 AND ${still}`).bind(row.user_id, sub, at),
        db.prepare(`DELETE FROM sessions WHERE user_id = ?1 AND ${still}`).bind(row.user_id, sub, at),
        db.prepare(`DELETE FROM handoffs WHERE user_id = ?1 AND ${still}`).bind(row.user_id, sub, at), // 콜백은 끝났지만 아직 교환 안 한 로그인도
        db.prepare("UPDATE identities SET secret = NULL, revoked_at = ?1 WHERE provider = 'apple' AND subject = ?2 AND used_at <= ?3").bind(Date.now(), sub, at),
      ]);
      break;
    }
    case 'account-deleted': {
      // Apple 계정 영구 삭제: 다른 로그인 방식이 없으면 다시 들어올 길이 없으니 계정째 지운다
      const others = await db.prepare("SELECT count(*) AS n FROM identities WHERE user_id = ? AND NOT (provider = 'apple' AND subject = ?)").bind(row.user_id, sub).first<{ n: number }>();
      if ((others?.n ?? 0) > 0) await db.prepare("DELETE FROM identities WHERE provider = 'apple' AND subject = ?").bind(sub).run();
      else await deleteUser(env, row.user_id, ctx);
      break;
    }
    default:
      break;
  }
  return json({ ok: true });
}
