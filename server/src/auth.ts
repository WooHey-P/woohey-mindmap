// 이메일 6자리 코드 로그인. 코드는 해시만 저장, 10분·5회. 발송 제한은 이메일·IP·전체로
import { destroyRoom } from './maps';
import { type Env, err, hit, json, purge, randomToken, sha256 } from './util';

const minute = 60_000;
const hour = 60 * minute;
const day = 24 * hour;
const codeTtl = 10 * minute;
const maxAttempts = 5;
export const sessionIdle = 180 * day;

export interface Auth {
  userId: string;
  hash: string;
}

export function normEmail(v: unknown): string | null {
  if (typeof v !== 'string') return null;
  const e = v.trim().toLowerCase();
  if (e.length > 254 || e.length < 3) return null;
  const at = e.indexOf('@');
  if (at < 1 || at !== e.lastIndexOf('@') || at === e.length - 1 || /\s/.test(e)) return null;
  return e;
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

function sixDigits(): string {
  // 2^32 - (2^32 % 1e6) 이상은 버려 치우침 없이
  const cap = 4_294_000_000;
  for (;;) {
    const n = crypto.getRandomValues(new Uint32Array(1))[0];
    if (n < cap) return String(n % 1_000_000).padStart(6, '0');
  }
}

export async function requestCode(req: Request, env: Env): Promise<Response> {
  const email = normEmail((await body(req)).email);
  if (!email) return err(400, 'email');
  const db = env.DB;
  const ok =
    (await hit(db, `send:e1:${email}`, 1, minute)) &&
    (await hit(db, `send:eh:${email}`, 5, hour)) &&
    (await hit(db, `send:ip:${ip(req)}`, 20, hour)) &&
    (await hit(db, 'send:all', 1000, day));
  if (!ok) return err(429, 'rate');
  const code = sixDigits();
  await db
    .prepare('INSERT INTO codes (email, hash, expires_at, attempts) VALUES (?1, ?2, ?3, 0) ON CONFLICT(email) DO UPDATE SET hash = ?2, expires_at = ?3, attempts = 0')
    .bind(email, await sha256(`${email}:${code}`), Date.now() + codeTtl)
    .run();
  await sendCode(env, email, code);
  return json({ ok: true });
}

async function sendCode(env: Env, to: string, code: string): Promise<void> {
  if (env.MAIL_MODE === 'log') {
    console.log(`[mail] ${to} code ${code}`);
    return;
  }
  if (!env.MAIL) throw new Error('MAIL binding missing');
  await env.MAIL.send({
    to,
    from: env.MAIL_FROM,
    subject: `woohey-mindmap 로그인 코드 ${code}`,
    text: `로그인 코드: ${code}\n10분 안에 앱에 입력하세요. 요청하지 않았다면 이 메일을 무시하세요.\n\nSign-in code: ${code} (valid for 10 minutes).`,
  });
}

export async function verifyCode(req: Request, env: Env): Promise<Response> {
  const b = await body(req);
  const email = normEmail(b.email);
  const code = typeof b.code === 'string' ? b.code.trim() : '';
  if (!email || !/^\d{6}$/.test(code)) return err(400, 'code');
  const db = env.DB;
  if (!(await hit(db, `verify:ip:${ip(req)}`, 50, hour))) return err(429, 'rate');
  const now = Date.now();
  // 시도 소비가 먼저(원자적): 5번째를 넘기거나 만료면 행이 안 나온다
  const row = await db
    .prepare('UPDATE codes SET attempts = attempts + 1 WHERE email = ? AND attempts < ? AND expires_at > ? RETURNING hash')
    .bind(email, maxAttempts, now)
    .first<{ hash: string }>();
  if (!row) return err(410, 'expired');
  if (row.hash !== (await sha256(`${email}:${code}`))) return err(401, 'wrong');
  // 1회 소비: 동시 검증 중 지운 쪽만 세션을 받는다
  const del = await db.prepare('DELETE FROM codes WHERE email = ? AND hash = ?').bind(email, row.hash).run();
  if (del.meta.changes !== 1) return err(410, 'expired');
  await db.prepare('INSERT OR IGNORE INTO users (id, email, created_at) VALUES (?, ?, ?)').bind(crypto.randomUUID(), email, now).run();
  const user = await db.prepare('SELECT id FROM users WHERE email = ?').bind(email).first<{ id: string }>();
  if (!user) return err(503, 'unavailable');
  const token = randomToken();
  await db.prepare('INSERT INTO sessions (hash, user_id, created_at, used_at) VALUES (?, ?, ?, ?)').bind(await sha256(token), user.id, now, now).run();
  return json({ token, email, userId: user.id });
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
  const u = await env.DB.prepare('SELECT email, (SELECT count(*) FROM maps WHERE user_id = ?1) AS maps FROM users WHERE id = ?1').bind(a.userId).first<{ email: string; maps: number }>();
  if (!u) return err(401, 'auth');
  return json({ email: u.email, userId: a.userId, maps: u.maps, limit: Number(env.FREE_MAPS), maxBytes: Number(env.MAX_MAP_BYTES) });
}

/** D1에서 먼저 확정(이후 요청은 401·CAS 실패), R2는 purge가 정리 */
export async function deleteAccount(a: Auth, env: Env, ctx: ExecutionContext): Promise<Response> {
  const u = await env.DB.prepare('SELECT email FROM users WHERE id = ?').bind(a.userId).first<{ email: string }>();
  if (!u) return err(401, 'auth');
  const db = env.DB;
  const rooms = await db.prepare('SELECT id FROM maps WHERE user_id = ?').bind(a.userId).all<{ id: string }>();
  await db.batch([
    db.prepare('INSERT OR IGNORE INTO purge (prefix, at) VALUES (?, ?)').bind(`maps/${a.userId}/`, Date.now()),
    db.prepare('DELETE FROM tickets WHERE user_id = ?').bind(a.userId),
    db.prepare('DELETE FROM sends WHERE map_id IN (SELECT id FROM maps WHERE user_id = ?1) OR token IN (SELECT token FROM devices WHERE user_id = ?1)').bind(a.userId),
    db.prepare('DELETE FROM deadlines WHERE user_id = ?').bind(a.userId),
    db.prepare('DELETE FROM devices WHERE user_id = ?').bind(a.userId),
    db.prepare('DELETE FROM maps WHERE user_id = ?').bind(a.userId),
    db.prepare('DELETE FROM sessions WHERE user_id = ?').bind(a.userId),
    db.prepare('DELETE FROM codes WHERE email = ?').bind(u.email),
    db.prepare('DELETE FROM users WHERE id = ?').bind(a.userId),
  ]);
  ctx.waitUntil(purge(env));
  for (const r of rooms.results) ctx.waitUntil(destroyRoom(env, r.id));
  return json({ ok: true });
}
