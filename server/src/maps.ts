// 맵 저장: R2 객체는 쓰기마다 새 키, D1 행(rev, obj)을 조건부로 바꿔 확정한다. 진 쪽은 자기 객체만 지운다
import type { Auth } from './auth';
import { type Env, err, json, purge } from './util';
import { type Index, indexWhmind } from './whmind';

interface Row {
  id: string;
  name: string;
  rev: number;
  obj: string;
  size: number;
  updated_at: number;
}

export const newKey = (userId: string, id: string) => `maps/${userId}/${id}/${crypto.randomUUID()}`;

export function validName(v: string | null): string | null {
  if (v == null) return null;
  const n = v.trim();
  // 파일 이름 규칙은 앱(fileNameFrom)이 정한다. 서버는 길이·제어 문자·경로 구분자만
  if (!n || n.length > 255 || /[\u0000-\u001f\u007f/\\]/.test(n)) return null;
  return n;
}

/** 크기 한도 안에서 본문을 읽는다. 넘으면 null */
async function bytes(req: Request, env: Env): Promise<ArrayBuffer | null> {
  const max = Number(env.MAX_MAP_BYTES);
  const declared = Number(req.headers.get('content-length') ?? '0');
  if (declared > max) return null;
  const b = await req.arrayBuffer();
  return b.byteLength > max ? null : b;
}

export async function listMaps(a: Auth, env: Env): Promise<Response> {
  const r = await env.DB.prepare('SELECT id, name, rev, size, updated_at, idx FROM maps WHERE user_id = ? ORDER BY updated_at DESC').bind(a.userId).all<Row & { idx: string | null }>();
  return json(r.results.map((m) => ({ id: m.id, name: m.name, rev: m.rev, size: m.size, updatedAt: m.updated_at, idx: m.idx })));
}

/** 커밋 여부를 모르는 쓰기 뒤: 행이 이 객체를 가리키지 않으면 지운다(맵이 그 사이 지워졌어도 고아가 남지 않게) */
export async function settle(env: Env, id: string, userId: string, key: string): Promise<void> {
  try {
    const row = await env.DB.prepare('SELECT obj FROM maps WHERE id = ? AND user_id = ?').bind(id, userId).first<{ obj: string }>();
    if (row?.obj !== key) await env.MAPS.delete(key);
  } catch (e) {
    // shortcut: D1이 계속 실패하면 객체가 남는다 — 맵·계정 삭제의 접두사 정리가 거둔다. 남는 게 보이면 주기 정리(cron)로
    console.error('settle', id, e);
  }
}

/** 마감 색인 문장: 맵 행이 이번 객체(key)를 가리킬 때만 실행된다 — 같은 batch에서 CAS·생성이 0행이면 색인도 그대로 */
export function indexStmts(db: D1Database, mapId: string, userId: string, key: string, idx: Index): D1PreparedStatement[] {
  const cond = 'EXISTS (SELECT 1 FROM maps WHERE id = ? AND obj = ?)';
  const out = [db.prepare(`DELETE FROM deadlines WHERE map_id = ? AND ${cond}`).bind(mapId, mapId, key)];
  for (let i = 0; i < idx.rows.length; i += 15) {
    const rows = idx.rows.slice(i, i + 15); // 15행 × 5 + 2 = 바인딩 100 이하
    out.push(
      db
        .prepare(
          `INSERT INTO deadlines (map_id, node_id, user_id, title, due)
           SELECT column1, column2, column3, column4, column5 FROM (VALUES ${rows.map(() => '(?, ?, ?, ?, ?)').join(', ')}) WHERE ${cond}`,
        )
        .bind(...rows.flatMap((r) => [mapId, r.nodeId, userId, r.title, r.due]), mapId, key),
    );
  }
  return out;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** 생성. 앱이 만든 id(?id=)로 다시 보내면 이미 만든 맵을 돌려준다 — 응답을 잃은 재시도가 409·한도로 막히지 않게 */
export async function createMap(req: Request, url: URL, a: Auth, env: Env, ctx: ExecutionContext): Promise<Response> {
  const name = validName(url.searchParams.get('name'));
  if (!name) return err(400, 'name');
  const want = url.searchParams.get('id');
  if (want != null && !UUID.test(want)) return err(400, 'id');
  const id = want ?? crypto.randomUUID();
  const made = () => env.DB.prepare('SELECT name, rev FROM maps WHERE id = ? AND user_id = ?').bind(id, a.userId).first<{ name: string; rev: number }>();
  const before = await made();
  if (before) return json({ id, name: before.name, rev: before.rev, existed: true });
  const b = await bytes(req, env);
  if (!b) return err(413, 'size');
  const key = newKey(a.userId, id);
  const idx = await indexWhmind(b);
  await env.MAPS.put(key, b);
  let changes: number;
  try {
    // 사용자 행 조건: 업로드 중 계정이 지워졌으면 만들지 않는다
    const db = env.DB;
    const [r] = await db.batch([
      db
        .prepare(
          `INSERT INTO maps (id, user_id, name, rev, obj, size, updated_at, idx)
           SELECT ?1, ?2, ?3, 1, ?4, ?5, ?6, ?8
           WHERE EXISTS (SELECT 1 FROM users WHERE id = ?2) AND (SELECT count(*) FROM maps WHERE user_id = ?2) < ?7`,
        )
        .bind(id, a.userId, name, key, b.byteLength, Date.now(), Number(env.FREE_MAPS), idx.state),
      ...indexStmts(db, id, a.userId, key, idx),
    ]);
    changes = r.meta.changes;
  } catch (e) {
    if (!String(e).includes('UNIQUE')) {
      ctx.waitUntil(settle(env, id, a.userId, key));
      throw e;
    }
    await env.MAPS.delete(key);
    const raced = await made(); // 같은 id 재시도가 동시에 들어온 경우
    return raced ? json({ id, name: raced.name, rev: raced.rev, existed: true }) : err(409, 'name');
  }
  if (changes !== 1) {
    await env.MAPS.delete(key);
    const user = await env.DB.prepare('SELECT 1 AS ok FROM users WHERE id = ?').bind(a.userId).first();
    return user ? err(403, 'quota', { limit: Number(env.FREE_MAPS) }) : err(401, 'auth');
  }
  return json({ id, name, rev: 1 }, 201);
}

export async function readMap(id: string, userId: string, env: Env, withBody: boolean): Promise<Response> {
  // 그 사이 새 rev가 옛 객체를 지웠으면 행부터 다시 읽는다
  for (let i = 0; i < 3; i++) {
    const row = await env.DB.prepare('SELECT rev, obj FROM maps WHERE id = ? AND user_id = ?').bind(id, userId).first<Row>();
    if (!row) return err(404, 'map');
    const headers = { 'x-rev': String(row.rev), 'cache-control': 'no-store' };
    if (!withBody) {
      return new Response(null, { headers });
    }
    const o = await env.MAPS.get(row.obj);
    if (o) return new Response(o.body, { headers: { ...headers, 'content-type': 'application/octet-stream' } });
  }
  return err(503, 'unavailable');
}

export async function putMap(req: Request, id: string, userId: string, env: Env): Promise<Response> {
  const expect = Number(req.headers.get('if-match'));
  if (!Number.isInteger(expect) || expect < 1) return err(428, 'rev');
  const b = await bytes(req, env);
  if (!b) return err(413, 'size');
  // 실시간 방을 거친다: 방이 미저장 편집을 먼저 저장하고 rev를 비교, 바꾸면 연결된 기기에 reset(3단계 §4)
  const r = await env.ROOMS.get(env.ROOMS.idFromName(id)).put(id, userId, b, expect);
  return json(r.body, r.status);
}

export type Written = { status: number; body: { error?: string; rev?: number }; obj?: string };

/** 1단계 CAS 쓰기(방 안에서 부른다). 진 쪽은 자기 객체만 지운다 */
export async function casWrite(env: Env, id: string, userId: string, b: ArrayBuffer | Uint8Array, expect: number, live: string | null = null): Promise<Written> {
  const db = env.DB;
  const cur = await db.prepare('SELECT rev, obj FROM maps WHERE id = ? AND user_id = ?').bind(id, userId).first<Row>();
  if (!cur) return { status: 404, body: { error: 'map' } };
  if (cur.rev !== expect) return { status: 412, body: { error: 'rev', rev: cur.rev } };
  const key = newKey(userId, id);
  const buf = b instanceof Uint8Array ? b.slice().buffer : b;
  const idx = await indexWhmind(buf);
  await env.MAPS.put(key, buf);
  let next: { rev: number } | undefined;
  try {
    const [r] = await db.batch([
      db
        .prepare('UPDATE maps SET rev = rev + 1, obj = ?, size = ?, updated_at = ?, idx = ?, live = ? WHERE id = ? AND user_id = ? AND rev = ? RETURNING rev')
        .bind(key, buf.byteLength, Date.now(), idx.state, live, id, userId, expect),
      ...indexStmts(db, id, userId, key, idx),
    ]);
    next = (r.results as { rev: number }[])[0];
  } catch (e) {
    console.error('put cas', id, e); // 커밋 여부를 모른다: 바로 지우지 않고 행을 다시 보고 정한다
    const row = await db.prepare('SELECT rev, obj FROM maps WHERE id = ? AND user_id = ?').bind(id, userId).first<Row>().catch(() => null);
    if (row?.obj !== key) {
      await settle(env, id, userId, key);
      return { status: 503, body: { error: 'unavailable' } };
    }
    next = { rev: row.rev }; // 커밋됐는데 응답만 잃음 → 성공으로(방이 reset하도록)
  }
  if (!next) {
    await env.MAPS.delete(key);
    const now = await db.prepare('SELECT rev FROM maps WHERE id = ? AND user_id = ?').bind(id, userId).first<{ rev: number }>();
    return now ? { status: 412, body: { error: 'rev', rev: now.rev } } : { status: 404, body: { error: 'map' } };
  }
  // cur.obj는 expect rev의 객체 — CAS가 같은 rev에서 성공했으니 이제 아무 행도 가리키지 않는다.
  // 쓰기는 이미 확정: 정리 실패로 실패를 돌려주면 방이 reset하지 않아 D1과 갈라진다
  try {
    await env.MAPS.delete(cur.obj);
  } catch (e) {
    console.error('put cleanup', id, e); // shortcut: 남은 옛 객체는 맵·계정 삭제의 접두사 정리가 거둔다. 쌓이면 주기 정리(cron)로
  }
  return { status: 200, body: { rev: next.rev }, obj: key };
}

export async function destroyRoom(env: Env, id: string): Promise<void> {
  try {
    await env.ROOMS.get(env.ROOMS.idFromName(id)).destroy();
  } catch (e) {
    console.error('destroy room', id, e);
  }
}

export async function deleteMap(id: string, userId: string, env: Env, ctx: ExecutionContext): Promise<Response> {
  const db = env.DB;
  const [, del] = await db.batch([
    db.prepare('INSERT OR IGNORE INTO purge (prefix, at) VALUES (?, ?)').bind(`maps/${userId}/${id}/`, Date.now()),
    db.prepare('DELETE FROM maps WHERE id = ? AND user_id = ?').bind(id, userId),
    db.prepare('DELETE FROM deadlines WHERE map_id = ? AND user_id = ?').bind(id, userId),
    db.prepare('DELETE FROM sends WHERE map_id = ?1 AND NOT EXISTS (SELECT 1 FROM maps WHERE id = ?1)').bind(id),
  ]);
  ctx.waitUntil(purge(env));
  if (del.meta.changes !== 1) return err(404, 'map'); // 남의 맵·없는 맵: 방은 건드리지 않는다
  ctx.waitUntil(destroyRoom(env, id)); // 열린 기기에 bye, 방 저장소 정리. 실패해도 입장권·늦은 저장이 맵 행을 다시 본다(§6)
  return json({ ok: true });
}
