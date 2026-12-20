// 3단계 실시간 라우트: 입장권(브라우저 WebSocket은 헤더를 못 붙이므로 1회용 30초), 연결(방으로 넘김), 그림(R2 res/).
import { type Auth, sessionIdle } from './auth';
import { type Env, err, json, randomToken, sha256 } from './util';

const TICKET_MS = 30_000;
const MAX_RES = 20 * 1024 * 1024; // 앱 maxResourceBytes
const RES_NAME = /^([0-9a-f]{16}|[0-9a-f]{64})\.(png|jpg|gif|webp)$/;

const owned = (env: Env, id: string, userId: string) => env.DB.prepare('SELECT 1 AS ok FROM maps WHERE id = ? AND user_id = ?').bind(id, userId).first();

export async function ticket(id: string, a: Auth, env: Env): Promise<Response> {
  if (!(await owned(env, id, a.userId))) return err(404, 'map');
  const t = randomToken();
  const now = Date.now();
  await env.DB.batch([
    env.DB.prepare('DELETE FROM tickets WHERE user_id = ? AND exp < ?').bind(a.userId, now),
    env.DB.prepare('INSERT INTO tickets (hash, map_id, user_id, session, exp) VALUES (?, ?, ?, ?, ?)').bind(await sha256(t), id, a.userId, a.hash, now + TICKET_MS),
  ]);
  return json({ ticket: t });
}

/** 입장권 소비 → 맵·사용자·세션이 모두 맞을 때만 방으로(설계 §5) */
export async function connect(req: Request, url: URL, id: string, env: Env): Promise<Response> {
  if (req.headers.get('Upgrade')?.toLowerCase() !== 'websocket') return err(426, 'upgrade');
  const t = url.searchParams.get('ticket') ?? '';
  if (!/^[A-Za-z0-9_-]{20,}$/.test(t)) return err(401, 'ticket');
  const now = Date.now();
  const r = await env.DB.prepare('DELETE FROM tickets WHERE hash = ? AND map_id = ? RETURNING user_id, session, exp').bind(await sha256(t), id).first<{ user_id: string; session: string; exp: number }>();
  if (!r || r.exp < now) return err(401, 'ticket');
  const ok = await env.DB.prepare('SELECT 1 AS ok FROM sessions s JOIN maps m ON m.id = ?2 AND m.user_id = s.user_id WHERE s.hash = ?1 AND s.user_id = ?3 AND s.used_at > ?4')
    .bind(r.session, id, r.user_id, now - sessionIdle)
    .first();
  if (!ok) return err(401, 'auth');
  const headers = new Headers(req.headers);
  headers.set('x-map', id);
  headers.set('x-user', r.user_id);
  headers.set('x-session', r.session);
  headers.set('x-device', encodeURIComponent((url.searchParams.get('device') ?? '').replace(/[^\p{L}\p{N} ._-]/gu, '').slice(0, 20))); // 헤더는 ASCII만
  return env.ROOMS.get(env.ROOMS.idFromName(id)).fetch(new Request(req.url, { headers }));
}

/** 그림 올리기: 이름 = 내용 sha256 접두 + 확장자(서버가 검증). 쓴 뒤 맵 행을 다시 보고 없으면 지운다(§6, 재검토 10) */
export async function putRes(req: Request, id: string, name: string, a: Auth, env: Env): Promise<Response> {
  const m = RES_NAME.exec(name);
  if (!m) return err(400, 'name');
  if (Number(req.headers.get('content-length') ?? '0') > MAX_RES) return err(413, 'size');
  if (!(await owned(env, id, a.userId))) return err(404, 'map');
  const b = new Uint8Array(await req.arrayBuffer());
  if (b.length > MAX_RES || !b.length) return err(413, 'size');
  if (!(await sha256Bytes(b)).startsWith(m[1]) || !sniff(b, m[2])) return err(400, 'content');
  const key = `maps/${a.userId}/${id}/res/${name}`;
  await env.MAPS.put(key, b);
  if (!(await owned(env, id, a.userId))) {
    await env.MAPS.delete(key);
    return err(404, 'map');
  }
  return json({ ok: true });
}

export async function getRes(id: string, name: string, a: Auth, env: Env): Promise<Response> {
  if (!RES_NAME.test(name)) return err(400, 'name');
  if (!(await owned(env, id, a.userId))) return err(404, 'map');
  const o = await env.MAPS.get(`maps/${a.userId}/${id}/res/${name}`);
  return o ? new Response(o.body, { headers: { 'content-type': 'application/octet-stream', 'cache-control': 'private, max-age=31536000, immutable' } }) : err(404, 'res');
}

async function sha256Bytes(b: Uint8Array): Promise<string> {
  const d = await crypto.subtle.digest('SHA-256', b);
  return [...new Uint8Array(d)].map((x) => x.toString(16).padStart(2, '0')).join('');
}

/** 확장자와 같은 그림 머리인가(앱 sniffImage와 같은 판별) */
function sniff(b: Uint8Array, ext: string): boolean {
  const at = (sig: number[], o = 0) => sig.every((x, i) => b[o + i] === x);
  switch (ext) {
    case 'png':
      return at([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    case 'jpg':
      return at([0xff, 0xd8, 0xff]);
    case 'gif':
      return at([0x47, 0x49, 0x46, 0x38]);
    case 'webp':
      return at([0x52, 0x49, 0x46, 0x46]) && at([0x57, 0x45, 0x42, 0x50], 8);
  }
  return false;
}
