// 알림 받을 기기(FCM 토큰). 등록한 세션이 살아 있을 때만 — 로그아웃·만료·계정 삭제와 함께 사라진다
import { type Auth, body, sessionIdle } from './auth';
import { backfill } from './cron';
import { type Env, err, json } from './util';

const maxDevices = 10;

export function validTz(v: unknown): string | null {
  if (typeof v !== 'string' || !v || v.length > 64) return null;
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: v });
    return v;
  } catch {
    return null;
  }
}

const validToken = (v: unknown) => (typeof v === 'string' && /^[A-Za-z0-9_:.-]{20,4096}$/.test(v) ? v : null);

export async function putDevice(req: Request, a: Auth, env: Env, ctx: ExecutionContext): Promise<Response> {
  const b = await body(req);
  const token = validToken(b.token);
  const tz = validTz(b.tz);
  const platform = b.platform === 'ios' || b.platform === 'android' ? b.platform : null;
  if (!token || !tz || !platform) return err(400, 'device');
  const now = Date.now();
  const db = env.DB;
  // 세션 조건: 등록 요청과 로그아웃이 엇갈려도 지운 세션의 기기는 남지 않는다
  const [r] = await db.batch([
    db
      .prepare(
        `INSERT INTO devices (token, user_id, session, platform, tz, created_at, seen_at)
         SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?6 WHERE EXISTS (SELECT 1 FROM sessions WHERE hash = ?3 AND used_at > ?7)
         ON CONFLICT(token) DO UPDATE SET user_id = excluded.user_id, session = excluded.session, platform = excluded.platform, tz = excluded.tz, seen_at = excluded.seen_at`,
      )
      .bind(token, a.userId, a.hash, platform, tz, now, now - sessionIdle),
    // 앱을 다시 깔면 토큰이 바뀐다: 오래된 것부터 밀어낸다
    db
      .prepare('DELETE FROM devices WHERE user_id = ?1 AND token NOT IN (SELECT token FROM devices WHERE user_id = ?1 ORDER BY seen_at DESC, token LIMIT ?2)')
      .bind(a.userId, maxDevices),
  ]);
  if (r.meta.changes !== 1) return err(401, 'auth');
  ctx.waitUntil(backfill(env, a.userId));
  return json({ ok: true });
}

export async function deleteDevice(req: Request, a: Auth, env: Env): Promise<Response> {
  const token = validToken((await body(req)).token);
  if (!token) return err(400, 'device');
  const db = env.DB;
  await db.batch([
    db.prepare('DELETE FROM sends WHERE token = ?1 AND EXISTS (SELECT 1 FROM devices WHERE token = ?1 AND user_id = ?2)').bind(token, a.userId),
    db.prepare('DELETE FROM devices WHERE token = ? AND user_id = ?').bind(token, a.userId),
  ]);
  return json({ ok: true });
}
