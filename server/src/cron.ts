// 15분마다: 정리 → 옛 맵 색인 → 기기별로 현지 9~15시면 마감 하루 전(d1)·당일(d0) 알림.
// 기기별 발송 기록(sends)을 먼저 선점하고 보낸다 — 최소 한 번(드물게 두 번), 동시 실행에도 한 번 선점
import { runRevokes, sessionIdle } from './auth';
import { indexStmts } from './maps';
import { type Msg, type Push, pusher } from './push';
import { type Env, purge } from './util';
import { indexWhmind } from './whmind';

const minute = 60_000;
const day = 24 * 60 * minute;
const lease = 15 * minute;
const maxAttempts = 5;
const page = 500;
const budgetMs = 60_000;
// shortcut: D1 문장 수를 어림으로 센다(실행당 문장 한도 아래로). 기기가 많아 한 바퀴에 15분이 넘으면 Queue로 나눈다
const queryBudget = 500;
const windowStart = 9;
const windowEnd = 15;

type Kind = 'd0' | 'd1';

interface Device {
  token: string;
  user_id: string;
  tz: string;
}

interface Due {
  map_id: string;
  node_id: string;
  title: string;
  due: string;
  name: string;
}

export async function cron(env: Env, now = Date.now(), push: Push | null = pusher(env)): Promise<void> {
  await purge(env);
  await backfill(env, null);
  const db = env.DB;
  await db.batch([
    db.prepare('DELETE FROM sends WHERE at < ?').bind(now - 30 * day),
    // 요청이 없어 만료 정리가 안 돈 세션의 기기
    db.prepare('DELETE FROM devices WHERE NOT EXISTS (SELECT 1 FROM sessions WHERE hash = devices.session AND used_at > ?)').bind(now - sessionIdle),
    // 지난 기록 — 요청 제한 키에 IP가 남는다(개인정보 처리방침의 보관 기간)
    db.prepare('DELETE FROM sessions WHERE used_at <= ?').bind(now - sessionIdle),
    db.prepare('DELETE FROM limits WHERE window_start < ?').bind(now - day),
    db.prepare('DELETE FROM auth_states WHERE exp < ?').bind(now),
    db.prepare('DELETE FROM handoffs WHERE exp < ?').bind(now),
    db.prepare('DELETE FROM tickets WHERE exp < ?').bind(now),
  ]);
  // 제공자 토큰 취소는 푸시 설정과 무관하게
  try {
    await runRevokes(env, now);
  } catch (e) {
    console.error('revokes', e instanceof Error ? e.message : 'error');
  }
  if (!push) {
    console.error('push: FCM_SA 없음 — 발송 건너뜀');
    return;
  }
  const started = Date.now();
  let cursor = (await db.prepare("SELECT value FROM cron_state WHERE key = 'devices'").first<{ value: string }>())?.value ?? '';
  let used = 0;
  pages: for (;;) {
    const r = await db.prepare('SELECT token, user_id, tz FROM devices WHERE token > ? ORDER BY token LIMIT ?').bind(cursor, page).all<Device>();
    used++;
    for (const d of r.results) {
      try {
        used += await device(env, d, now, push);
      } catch (e) {
        used += 10;
        console.error('push device', e instanceof Error ? e.message : 'error');
      }
      cursor = d.token;
      if (used > queryBudget || Date.now() - started > budgetMs) break pages;
    }
    if (r.results.length < page) {
      cursor = '';
      break;
    }
  }
  // 예산을 넘겼으면 다음 실행이 그 뒤 기기부터
  await db.prepare("INSERT INTO cron_state (key, value) VALUES ('devices', ?1) ON CONFLICT(key) DO UPDATE SET value = ?1").bind(cursor).run();
}

/** 그 시간대의 현지 날짜(YYYY-MM-DD)·시각(0~23)·UTC와의 차(ms) */
export function local(tz: string, now: number): { date: string; hour: number; offset: number } {
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat('en-US', { timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23' })
      .formatToParts(new Date(now))
      .map((p) => [p.type, p.value]),
  );
  const date = `${parts.year}-${parts.month}-${parts.day}`;
  const wall = Date.UTC(Number(parts.year), Number(parts.month) - 1, Number(parts.day), Number(parts.hour), Number(parts.minute), Number(parts.second));
  return { date, hour: Number(parts.hour), offset: wall - Math.floor(now / 1000) * 1000 };
}

export const addDays = (date: string, n: number) => new Date(Date.parse(`${date}T00:00:00Z`) + n * day).toISOString().slice(0, 10);

/** 쓴 D1 문장 수(어림)를 돌려준다 */
async function device(env: Env, d: Device, now: number, push: Push): Promise<number> {
  const { date, hour } = local(d.tz, now);
  if (hour < windowStart || hour >= windowEnd) return 0;
  const due: Record<Kind, string> = { d0: date, d1: addDays(date, 1) };
  const db = env.DB;
  // 선점 한 문장: 지금 살아 있는 마감·기기·세션만 새로 넣거나 리스가 끝난 claimed를 다시 잡는다(동시 실행에도 행마다 하나만).
  // 조건부 INSERT…SELECT라 계정 삭제·로그아웃이 끝난 뒤 실행돼도 행을 다시 만들지 않는다
  const claimed = await db
    .prepare(
      `INSERT INTO sends (token, map_id, node_id, due, kind, state, next_at, attempts, at)
       SELECT ?1, d.map_id, d.node_id, d.due, CASE d.due WHEN ?3 THEN 'd0' ELSE 'd1' END, 'claimed', ?5, 1, ?6
       FROM deadlines d
       JOIN devices v ON v.token = ?1 AND v.user_id = d.user_id
       JOIN sessions s ON s.hash = v.session AND s.used_at > ?7
       WHERE d.user_id = ?2 AND d.due IN (?3, ?4)
       ON CONFLICT DO UPDATE SET next_at = excluded.next_at, attempts = sends.attempts + 1, at = excluded.at
         WHERE sends.state = 'claimed' AND sends.next_at <= ?6
       RETURNING map_id, node_id, due, kind, attempts`,
    )
    .bind(d.token, d.user_id, due.d0, due.d1, now + lease, now, now - sessionIdle)
    .all<SendKey & { attempts: number }>();
  const mine = claimed.results;
  let used = 1;
  if (!mine.length) return used;
  const give = mine.filter((m) => m.attempts > maxAttempts);
  used += await mark(env, d.token, give, 'dead', now);
  const keep = mine.filter((m) => m.attempts <= maxAttempts);
  const key = (m: { map_id: string; node_id: string; due: string }) => `${m.map_id}\n${m.node_id}\n${m.due}`;
  const apnsExpiration = Math.floor(localMidnight(d.tz, addDays(date, 1), now) / 1000);
  for (const kind of ['d1', 'd0'] as const) {
    const rows = keep.filter((m) => m.kind === kind);
    if (!rows.length) continue;
    // 보내기 직전 재검증(종류마다 — 앞 전송을 기다리는 사이 로그아웃·완료·삭제가 끝났을 수 있다)
    const live = await db
      .prepare(
        `SELECT d.map_id, d.node_id, d.title, d.due, m.name FROM deadlines d
         JOIN maps m ON m.id = d.map_id AND m.user_id = d.user_id
         JOIN devices v ON v.token = ?1 AND v.user_id = d.user_id
         JOIN sessions s ON s.hash = v.session AND s.used_at > ?4
         WHERE d.user_id = ?2 AND d.due = ?3
         ORDER BY m.name, d.title, d.node_id`,
      )
      .bind(d.token, d.user_id, due[kind], now - sessionIdle)
      .all<Due>();
    used++;
    const mineKeys = new Set(rows.map(key));
    const items = live.results.filter((l) => mineKeys.has(key(l)));
    const liveKeys = new Set(items.map(key));
    used += await mark(env, d.token, rows.filter((r) => !liveKeys.has(key(r))), 'dead', now);
    const send = rows.filter((r) => liveKeys.has(key(r)));
    if (!send.length) continue;
    const sent = await push(message(d, kind, items, apnsExpiration));
    switch (sent.kind) {
      case 'ok':
        used += await mark(env, d.token, send, 'sent', now);
        break;
      case 'bad':
        console.error('push bad', sent.why);
        used += await mark(env, d.token, send, 'dead', now);
        break;
      case 'retry':
        used += await mark(env, d.token, send, 'claimed', Math.max(sent.at, now + lease));
        break;
      case 'gone':
        await db.batch([db.prepare('DELETE FROM sends WHERE token = ?').bind(d.token), db.prepare('DELETE FROM devices WHERE token = ?').bind(d.token)]);
        return used + 2;
    }
  }
  return used;
}

/** 그 시간대에서 date(YYYY-MM-DD)가 시작되는 순간(ms). DST로 오프셋이 바뀌는 날도 맞게 — 지금 오프셋으로 어림한 뒤 그 시각의 오프셋으로 고친다 */
export function localMidnight(tz: string, date: string, now: number): number {
  const wall = Date.parse(`${date}T00:00:00Z`);
  let t = wall - local(tz, now).offset;
  for (let i = 0; i < 2; i++) t = wall - local(tz, t).offset;
  return t;
}

export function message(d: Device, kind: Kind, items: Due[], apnsExpiration: number): Msg {
  const when = kind === 'd1' ? '내일 마감' : '오늘 마감';
  if (items.length === 1) {
    const [it] = items;
    return { token: d.token, title: `${when}: ${it.title}`, body: it.name, data: { kind, userId: d.user_id, mapId: it.map_id, nodeId: it.node_id }, kind, count: 1, apnsExpiration };
  }
  const shown = items.slice(0, 2).map((i) => i.title);
  const rest = items.length - shown.length;
  return { token: d.token, title: `${when} ${items.length}개`, body: rest ? `${shown.join(', ')} 외 ${rest}개` : shown.join(', '), data: { kind, userId: d.user_id }, kind, count: items.length, apnsExpiration };
}

type SendKey = { map_id: string; node_id: string; due: string; kind: Kind };

/** 이 실행이 선점한 행들의 상태를 바꾼다(24행씩 한 문장 — 24×4+3 = 바인딩 99). claimed면 [at]이 다음 선점 가능 시각. 쓴 문장 수 */
async function mark(env: Env, token: string, rows: SendKey[], state: 'sent' | 'dead' | 'claimed', at: number): Promise<number> {
  if (!rows.length) return 0;
  const db = env.DB;
  const stmts: D1PreparedStatement[] = [];
  for (let i = 0; i < rows.length; i += 24) {
    const part = rows.slice(i, i + 24);
    const set = state === 'claimed' ? 'next_at = ?3' : 'state = ?2, at = ?3';
    stmts.push(
      db
        .prepare(`UPDATE sends SET ${set} WHERE token = ?1 AND state = 'claimed' AND (map_id, node_id, due, kind) IN (VALUES ${part.map(() => '(?, ?, ?, ?)').join(', ')})`)
        .bind(token, state, at, ...part.flatMap((r) => [r.map_id, r.node_id, r.due, r.kind])),
    );
  }
  await db.batch(stmts);
  return stmts.length;
}

/** 색인 전(idx IS NULL) 맵을 R2에서 읽어 색인한다. 그 사이 새로 저장됐으면(obj가 바뀜) 아무것도 바꾸지 않는다 */
export async function backfill(env: Env, userId: string | null, limit = 5): Promise<void> {
  const db = env.DB;
  const q = userId
    ? db.prepare('SELECT id, user_id, obj FROM maps WHERE idx IS NULL AND user_id = ? LIMIT ?').bind(userId, limit)
    : db.prepare('SELECT id, user_id, obj FROM maps WHERE idx IS NULL LIMIT ?').bind(limit);
  for (const m of (await q.all<{ id: string; user_id: string; obj: string }>()).results) {
    try {
      const o = await env.MAPS.get(m.obj);
      if (!o) continue; // 그 사이 새 rev가 옛 객체를 지웠다 — 새 저장이 이미 색인했다
      const idx = await indexWhmind(await o.arrayBuffer());
      await db.batch([db.prepare('UPDATE maps SET idx = ? WHERE id = ? AND obj = ?').bind(idx.state, m.id, m.obj), ...indexStmts(db, m.id, m.user_id, m.obj, idx)]);
    } catch (e) {
      console.error('backfill', m.id, e instanceof Error ? e.message : 'error');
    }
  }
}
