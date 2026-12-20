// 맵 하나 = 실시간 방 하나(Durable Object, SQLite). 이 맵의 모든 편집을 한 줄로 세워 적용(ops.ts)·기록·방송한다.
// 순서: 묶음 적용 → SQLite 트랜잭션(seq·로그·처리 번호·결과) 커밋 → 방송. R2·D1은 alarm이 잡은 (seq, 문서)로 저장(3단계 설계 §2·§3).
import { DurableObject } from 'cloudflare:workers';
import { sessionIdle } from './auth';
import { casWrite, indexStmts, newKey } from './maps';
import { applyBatch, decodeDoc, type Doc, type Obj } from './ops';
import type { Env } from './util';
import { indexDoc, readPackage, writePackage } from './whmind';

type Att = { map: string; user: string; session: string; conn: string; device: string; client: string | null; sel: string[]; checked: number };
type Res = { status: number; body: { error?: string; rev?: number } };

export const FRAME = 1 << 20; // 보내는 프레임 상한(인코딩한 글자 기준)
const LOG_MAX = 2000, LOG_BYTES = 8 << 20, CK_EVERY = 200;
const MAX_PACKAGE = 16 << 20; // 2단계 파서 상한과 같음
const MAX_TITLE = 10_000, MAX_NOTE = 1 << 20;
const PERSIST_MS = 5_000, SWEEP_MS = 60_000, RES_KEEP_MS = 7 * 86_400_000, RESULT_KEEP_MS = 30 * 86_400_000;
const RES_FULL = /^resources\/([0-9a-f]{16}|[0-9a-f]{64})\.(png|jpg|gif|webp)$/;
const RES_REF = /resources\/[0-9a-f]{16,64}\.(?:png|jpg|gif|webp)/g; // 앱 referencedResources와 같은 규칙
const MANIFEST_KNOWN = ['format', 'formatVersion', 'minReaderVersion', 'generator'];

class RoomError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
  ) {
    super(code);
  }
}

const enc = new TextEncoder();
const bytesOf = (s: string) => enc.encode(s).length;

export class MapRoom extends DurableObject<Env> {
  private sql: SqlStorage;
  private doc?: Doc;
  private chain: Promise<unknown> = Promise.resolve();

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.schema();
  }

  private schema() {
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS ck (i INTEGER PRIMARY KEY, s TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS ops (seq INTEGER PRIMARY KEY, client TEXT NOT NULL, batch INTEGER NOT NULL, skipped INTEGER NOT NULL, json TEXT NOT NULL, bytes INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS clients (client TEXT PRIMARY KEY, last_batch INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS results (client TEXT NOT NULL, batch INTEGER NOT NULL, seq INTEGER, why TEXT, at INTEGER NOT NULL, PRIMARY KEY (client, batch));
      CREATE TABLE IF NOT EXISTS res (name TEXT PRIMARY KEY, size INTEGER NOT NULL, last_ref INTEGER NOT NULL);`);
  }

  /** 한 줄로: 묶음·저장·reset·destroy가 서로 끼어들지 않게(R2·D1 대기 중에도) */
  private serial<T>(f: () => Promise<T>): Promise<T> {
    const r = this.chain.then(f);
    this.chain = r.catch(() => {});
    return r;
  }

  // ---------- meta ----------
  private get(k: string): string | null {
    return this.sql.exec<{ v: string }>('SELECT v FROM meta WHERE k = ?', k).toArray()[0]?.v ?? null;
  }
  private num(k: string): number {
    return Number(this.get(k) ?? 0);
  }
  private set(k: string, v: string | number) {
    this.sql.exec('INSERT INTO meta (k, v) VALUES (?, ?) ON CONFLICT(k) DO UPDATE SET v = excluded.v', k, String(v));
  }
  private get prefix() {
    return `maps/${this.get('user')}/${this.get('map')}/`;
  }

  // ---------- 문서 적재·초기화 ----------
  private async ensure(map: string, user: string): Promise<Doc> {
    if (this.get('ready') === '1') {
      if (this.get('map') !== map || this.get('user') !== user) throw new RoomError(404, 'map');
      return (this.doc ??= this.load());
    }
    return this.init(map, user, 1);
  }

  /** 체크포인트 + 그 뒤 로그 다시 적용(잠들었다 깬 뒤) */
  private load(): Doc {
    let doc = JSON.parse(this.sql.exec<{ s: string }>('SELECT s FROM ck ORDER BY i').toArray().map((r) => r.s).join('')) as Doc;
    for (const r of this.sql.exec<{ json: string }>('SELECT json FROM ops WHERE seq > ? ORDER BY seq', this.num('ckSeq'))) {
      const next = applyBatch(doc, JSON.parse(r.json));
      if (!next) throw new Error('log replay'); // 확정된 묶음은 다시 적용해도 같아야 한다
      doc = next.doc;
    }
    return doc;
  }

  /** R2 패키지에서 시작: 문서 정규화(옛 floating → 노드, 서버에서 한 번), 그림·모르는 항목을 R2 res/·extra/로 */
  private async init(map: string, user: string, epoch: number): Promise<Doc> {
    const row = await this.env.DB.prepare('SELECT rev, obj FROM maps WHERE id = ? AND user_id = ?').bind(map, user).first<{ rev: number; obj: string }>();
    if (!row) throw new RoomError(404, 'map');
    const obj = await this.env.MAPS.get(row.obj);
    if (!obj) throw new RoomError(503, 'unavailable');
    const pkg = await readPackage(await obj.arrayBuffer());
    const doc = pkg && decodeDoc(pkg.content);
    if (!pkg || !doc) throw new RoomError(409, 'not-live');
    const prefix = `maps/${user}/${map}/`;
    const now = Date.now();
    const res: [string, number][] = [], extras: string[] = [];
    let extraBytes = 0;
    for (const [name, b] of pkg.files) {
      if (RES_FULL.test(name)) {
        const key = `${prefix}res/${name.slice('resources/'.length)}`;
        if (!(await this.env.MAPS.head(key))) await this.env.MAPS.put(key, b); // 내용 주소: 있으면 같은 바이트
        res.push([name, b.length]);
      } else {
        await this.env.MAPS.put(`${prefix}extra/${encodeURIComponent(name)}`, b);
        extras.push(name);
        extraBytes += b.length;
      }
    }
    const manifest: Obj = {};
    for (const [k, v] of Object.entries(pkg.manifest)) if (!MANIFEST_KNOWN.includes(k)) manifest[k] = v as Obj[string];
    const migrated = JSON.parse(pkg.content)?.floating?.length > 0;
    this.ctx.storage.transactionSync(() => {
      for (const t of ['meta', 'ck', 'ops', 'res']) this.sql.exec(`DELETE FROM ${t}`);
      this.set('map', map);
      this.set('user', user);
      this.set('epoch', epoch);
      this.set('seq', 0);
      this.set('pSeq', migrated ? -1 : 0); // 옛 floating을 바꿨으면 정규화한 문서를 바로 저장
      this.set('pRev', row.rev);
      this.set('manifest', JSON.stringify(manifest));
      this.set('extras', JSON.stringify(extras));
      this.set('extraBytes', extraBytes);
      for (const [name, size] of res) this.sql.exec('INSERT OR REPLACE INTO res (name, size, last_ref) VALUES (?, ?, ?)', name, size, now);
      this.writeCk(doc, 0);
      this.set('ready', '1');
    });
    this.doc = doc;
    if (migrated) await this.ctx.storage.setAlarm(now + 1000);
    return doc;
  }

  private writeCk(doc: Doc, seq: number) {
    const s = JSON.stringify(doc);
    this.sql.exec('DELETE FROM ck');
    for (let i = 0, p = 0; p < s.length; i++, p += 1 << 20) this.sql.exec('INSERT INTO ck (i, s) VALUES (?, ?)', i, s.slice(p, p + (1 << 20)));
    this.set('ckSeq', seq);
  }

  // ---------- 연결 ----------
  async fetch(req: Request): Promise<Response> {
    const h = req.headers;
    const att: Att = { map: h.get('x-map')!, user: h.get('x-user')!, session: h.get('x-session')!, device: decodeURIComponent(h.get('x-device') ?? '').slice(0, 20), conn: crypto.randomUUID(), client: null, sel: [], checked: Date.now() };
    try {
      await this.serial(() => this.ensure(att.map, att.user));
    } catch (e) {
      if (e instanceof RoomError) return Response.json({ error: e.code }, { status: e.status });
      throw e;
    }
    const pair = new WebSocketPair();
    this.ctx.acceptWebSocket(pair[1]);
    pair[1].serializeAttachment(att);
    await this.armSweep();
    return new Response(null, { status: 101, webSocket: pair[0] });
  }

  async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer): Promise<void> {
    await this.serial(async () => {
      if (typeof raw !== 'string') return;
      let m: Obj;
      try {
        m = JSON.parse(raw);
      } catch {
        return;
      }
      const att = ws.deserializeAttachment() as Att;
      try {
        await this.ensure(att.map, att.user);
        switch (m.t) {
          case 'hello':
            return this.hello(ws, att, m);
          case 'push':
            return await this.push(ws, att, m, bytesOf(raw));
          case 'sel':
            return this.selected(ws, att, m);
        }
      } catch (e) {
        if (e instanceof RoomError) return this.close(ws, e.code === 'map' ? 'deleted' : e.code);
        throw e;
      }
    });
  }

  async webSocketClose(ws: WebSocket): Promise<void> {
    ws.close();
    this.peers();
    if (this.others(ws).length === 0) await this.ctx.storage.setAlarm(Date.now()); // 마지막 연결이 끊기면 바로 저장
  }

  private others(ws: WebSocket): WebSocket[] {
    return this.ctx.getWebSockets().filter((x) => x !== ws && x.readyState === WebSocket.OPEN);
  }

  private send(ws: WebSocket, m: unknown) {
    try {
      ws.send(typeof m === 'string' ? m : JSON.stringify(m));
    } catch {
      // 닫히는 중
    }
  }

  private close(ws: WebSocket, reason: string) {
    this.send(ws, { t: 'bye', reason });
    try {
      ws.close(4000, reason);
    } catch {
      // 이미 닫힘
    }
  }

  private broadcast(m: string) {
    for (const ws of this.ctx.getWebSockets()) this.send(ws, m);
  }

  private peers() {
    const list = this.ctx.getWebSockets().flatMap((ws) => {
      const a = ws.deserializeAttachment() as Att | null;
      return a?.client && ws.readyState === WebSocket.OPEN ? [{ conn: a.conn, device: a.device, ids: a.sel }] : [];
    });
    this.broadcast(JSON.stringify({ t: 'peers', list }));
  }

  private hello(ws: WebSocket, att: Att, m: Obj) {
    if (typeof m.client !== 'string' || !/^[A-Za-z0-9_-]{8,64}$/.test(m.client)) return this.close(ws, 'bad');
    att.client = m.client;
    ws.serializeAttachment(att);
    const last = this.lastBatch(m.client);
    this.send(ws, { t: 'acked', lastBatch: last });
    const epoch = this.num('epoch'), seq = this.num('seq');
    const have = m.have;
    const min = this.sql.exec<{ m: number | null }>('SELECT MIN(seq) AS m FROM ops').one().m;
    const inLog = m.epoch === epoch && typeof have === 'number' && Number.isInteger(have) && have <= seq && (have === seq || (min != null && min <= have + 1));
    if (inLog) {
      for (const r of this.sql.exec<{ seq: number }>('SELECT seq FROM ops WHERE seq > ? ORDER BY seq', have as number).toArray()) this.send(ws, this.opsFrame(r.seq)!);
    } else {
      this.snapshot(ws, epoch, seq);
    }
    this.send(ws, { t: 'ready', epoch, seq, conn: att.conn });
    this.peers();
  }

  /** 문서를 인코딩한 프레임이 FRAME 이하가 되게 잘라 보낸다(이스케이프·필드 포함, 재검토 13) */
  private snapshot(ws: WebSocket, epoch: number, seq: number) {
    const s = JSON.stringify(this.doc);
    const frames: string[] = [];
    let size = 512 * 1024;
    for (let p = 0; p < s.length; ) {
      const f = JSON.stringify({ t: 'snapshot', epoch, seq, part: frames.length, chunk: s.slice(p, p + size) });
      if (bytesOf(f) > FRAME && size > 1024) { // UTF-8 바이트 기준(한글 1자 = 3바이트)
        size >>= 1;
        continue;
      }
      frames.push(f);
      p += size;
    }
    if (!frames.length) frames.push(JSON.stringify({ t: 'snapshot', epoch, seq, part: 0, chunk: '' }));
    for (const f of frames) this.send(ws, f.slice(0, -1) + `,"parts":${frames.length}}`);
  }

  private opsFrame(seq: number): string | null {
    const r = this.sql.exec<{ client: string; batch: number; skipped: number; json: string }>('SELECT client, batch, skipped, json FROM ops WHERE seq = ?', seq).toArray()[0];
    return r ? `{"t":"ops","seq":${seq},"client":${JSON.stringify(r.client)},"batch":${r.batch},"skipped":${r.skipped},"ops":${r.json}}` : null;
  }

  private lastBatch(client: string): number {
    return this.sql.exec<{ last_batch: number }>('SELECT last_batch FROM clients WHERE client = ?', client).toArray()[0]?.last_batch ?? 0;
  }

  private selected(ws: WebSocket, att: Att, m: Obj) {
    const ids = m.ids;
    if (!att.client || !Array.isArray(ids)) return;
    att.sel = ids.filter((x): x is string => typeof x === 'string' && x.length <= 64).slice(0, 50);
    ws.serializeAttachment(att);
    this.peers();
  }

  /** 세션·맵이 아직 살아 있나(60초에 한 번, 재검토 9) */
  private async alive(att: Att): Promise<boolean> {
    const r = await this.env.DB.prepare('SELECT 1 AS ok FROM sessions s JOIN maps m ON m.id = ?2 AND m.user_id = s.user_id WHERE s.hash = ?1 AND s.used_at > ?3')
      .bind(att.session, att.map, Date.now() - sessionIdle)
      .first();
    return !!r;
  }

  // ---------- 묶음 ----------
  private async push(ws: WebSocket, att: Att, m: Obj, size: number) {
    const client = m.client, batch = m.batch;
    if (!att.client || client !== att.client) return this.close(ws, 'hello');
    if (Date.now() - att.checked > SWEEP_MS) {
      if (!(await this.alive(att))) return this.close(ws, 'signed-out');
      att.checked = Date.now();
      ws.serializeAttachment(att);
    }
    if (typeof batch !== 'number' || !Number.isInteger(batch) || batch < 1) return this.close(ws, 'bad');
    const last = this.lastBatch(client);
    if (batch <= last) return this.duplicate(ws, client, batch, last);
    if (batch > last + 1) return this.send(ws, { t: 'reject', batch, why: 'gap', lastBatch: last });
    const ops = m.ops;
    // 방송 프레임(머리 포함)도 FRAME 안에
    if (size > FRAME - 4096 || !Array.isArray(ops) || tooLong(ops)) return this.refuse(ws, client, batch, 'too-big');
    const opsJson = JSON.stringify(ops);
    const missing = await this.missingRes(opsJson);
    if (missing) return this.send(ws, { t: 'reject', batch, why: 'res-missing', name: missing }); // 처리 번호를 올리지 않음 — 올린 뒤 같은 번호로 다시
    const next = applyBatch(this.doc!, ops);
    if (!next) return this.refuse(ws, client, batch, 'invariant');
    const content = JSON.stringify(next.doc);
    if (this.estimate(content) > MAX_PACKAGE) return this.refuse(ws, client, batch, 'doc-too-big');
    const seq = this.num('seq') + 1;
    this.ctx.storage.transactionSync(() => {
      this.sql.exec('INSERT INTO ops (seq, client, batch, skipped, json, bytes) VALUES (?, ?, ?, ?, ?, ?)', seq, client, batch, next.skipped, opsJson, opsJson.length);
      this.mark(client, batch, seq, null);
      this.set('seq', seq);
      if (seq - this.num('ckSeq') >= CK_EVERY) this.writeCk(next.doc, seq);
      this.trimLog();
    });
    this.doc = next.doc;
    this.broadcast(this.opsFrame(seq)!);
    const alarm = await this.ctx.storage.getAlarm();
    if (alarm == null || alarm > Date.now() + PERSIST_MS) await this.ctx.storage.setAlarm(Date.now() + PERSIST_MS);
  }

  private mark(client: string, batch: number, seq: number | null, why: string | null) {
    this.sql.exec('INSERT INTO clients (client, last_batch) VALUES (?, ?) ON CONFLICT(client) DO UPDATE SET last_batch = excluded.last_batch', client, batch);
    this.sql.exec('INSERT OR REPLACE INTO results (client, batch, seq, why, at) VALUES (?, ?, ?, ?, ?)', client, batch, seq, why, Date.now());
  }

  /** 받을 수 없는 묶음: 처리한 것으로 기록(같은 번호가 다시 와도 같은 답) */
  private refuse(ws: WebSocket, client: string, batch: number, why: string) {
    this.ctx.storage.transactionSync(() => this.mark(client, batch, null, why));
    this.send(ws, { t: 'reject', batch, why });
  }

  /** 이미 처리한 번호: 결과가 남아 있으면 그대로, 아니면 acked만(앱은 따라잡기로 결과를 본다, 재검토 5) */
  private duplicate(ws: WebSocket, client: string, batch: number, last: number) {
    const r = this.sql.exec<{ seq: number | null; why: string | null }>('SELECT seq, why FROM results WHERE client = ? AND batch = ?', client, batch).toArray()[0];
    const frame = r?.seq != null ? this.opsFrame(r.seq) : null;
    if (frame) return this.send(ws, frame);
    if (r?.why) return this.send(ws, { t: 'reject', batch, why: r.why });
    this.send(ws, { t: 'acked', lastBatch: last });
  }

  private trimLog() {
    const keepFrom = Math.min(this.num('ckSeq'), this.num('seq') - LOG_MAX) + 1; // 체크포인트 뒤는 지우지 않는다(다시 적재에 필요)
    this.sql.exec('DELETE FROM ops WHERE seq < ?', keepFrom);
    let total = this.sql.exec<{ b: number | null }>('SELECT SUM(bytes) AS b FROM ops').one().b ?? 0;
    if (total <= LOG_BYTES) return;
    const ck = this.num('ckSeq');
    for (const r of this.sql.exec<{ seq: number; bytes: number }>('SELECT seq, bytes FROM ops WHERE seq <= ? ORDER BY seq', ck).toArray()) {
      if (total <= LOG_BYTES) break;
      this.sql.exec('DELETE FROM ops WHERE seq = ?', r.seq);
      total -= r.bytes;
    }
  }

  /** 묶음이 새로 참조하는 그림이 R2에 있나. 없으면 그 이름 */
  private async missingRes(opsJson: string): Promise<string | null> {
    for (const name of new Set(opsJson.match(RES_REF) ?? [])) {
      if (this.sql.exec('SELECT 1 FROM res WHERE name = ?', name).toArray().length) continue;
      const h = RES_FULL.test(name) ? await this.env.MAPS.head(`${this.prefix}res/${name.slice('resources/'.length)}`) : null;
      if (!h) return name;
      this.sql.exec('INSERT OR REPLACE INTO res (name, size, last_ref) VALUES (?, ?, ?)', name, h.size, Date.now());
    }
    return null;
  }

  /** 패키지 크기 추정(압축 전 — 보수적): 문서 + 참조 그림 + 모르는 항목 + manifest + 여유 64KiB(재검토 16) */
  private estimate(content: string): number {
    let n = bytesOf(content) + this.num('extraBytes') + (this.get('manifest')?.length ?? 0) + 64 * 1024;
    for (const name of new Set(content.match(RES_REF) ?? [])) n += this.sql.exec<{ size: number }>('SELECT size FROM res WHERE name = ?', name).toArray()[0]?.size ?? 0;
    return n;
  }

  // ---------- 저장 ----------
  async alarm(): Promise<void> {
    await this.serial(async () => {
      if (this.get('ready') !== '1') return;
      if (this.num('pSeq') < this.num('seq')) await this.persist().catch((e) => console.error('persist', this.get('map'), e));
      if (this.get('ready') !== '1') return; // 저장 중 맵이 지워짐
      await this.sweep();
      this.sql.exec('DELETE FROM results WHERE at < ?', Date.now() - RESULT_KEEP_MS);
      const open = this.ctx.getWebSockets().length > 0;
      const dirty = this.num('pSeq') < this.num('seq');
      if (dirty || open) await this.ctx.storage.setAlarm(Date.now() + (dirty ? 30_000 : SWEEP_MS));
    });
  }

  private async armSweep() {
    if ((await this.ctx.storage.getAlarm()) == null) await this.ctx.storage.setAlarm(Date.now() + SWEEP_MS);
  }

  /** 받기만 하는 연결도: 세션이 끝났거나 맵이 지워졌으면 닫는다. 최근 확인한 연결도 건너뛰지 않는다 — 건너뛰면 닫힘이 SWEEP_MS 두 번(~119초)까지 늦어짐(최종 검토 11) */
  private async sweep() {
    for (const ws of this.ctx.getWebSockets()) {
      const att = ws.deserializeAttachment() as Att | null;
      if (!att) continue;
      if (!(await this.alive(att))) {
        this.close(ws, 'signed-out');
        continue;
      }
      att.checked = Date.now();
      ws.serializeAttachment(att);
    }
  }

  /** 잡은 (seq, 문서)로 패키지 → R2 새 키 → D1 조건부 갱신(+ 마감 색인, live 표식). 성공하면 그 seq까지 저장됨 */
  private async persist(): Promise<void> {
    const seq = this.num('seq'), epoch = this.num('epoch'), rev = this.num('pRev');
    const map = this.get('map')!, user = this.get('user')!, prefix = this.prefix;
    const doc = this.doc ?? (this.doc = this.load());
    const content = JSON.stringify(doc);
    const v2 = [...doc.summaries, ...doc.boundaries].some((e) => 'from' in e);
    const manifest = { format: 'whmind', formatVersion: v2 ? 2 : 1, minReaderVersion: v2 ? 2 : 1, generator: 'woohey-mindmap', ...JSON.parse(this.get('manifest') ?? '{}') };
    const files = new Map<string, Uint8Array>();
    const refs = new Set(content.match(RES_REF) ?? []);
    for (const name of refs) {
      const o = RES_FULL.test(name) ? await this.env.MAPS.get(`${prefix}res/${name.slice('resources/'.length)}`) : null;
      if (o) files.set(name, new Uint8Array(await o.arrayBuffer()));
    }
    for (const name of JSON.parse(this.get('extras') ?? '[]') as string[]) {
      const o = await this.env.MAPS.get(`${prefix}extra/${encodeURIComponent(name)}`);
      if (o) files.set(name, new Uint8Array(await o.arrayBuffer()));
    }
    const pkg = await writePackage(manifest, content, files);
    const idx = indexDoc(doc);
    const key = newKey(user, map);
    const live = `${epoch}:${seq}`;
    await this.env.MAPS.put(key, pkg);
    const db = this.env.DB;
    const cur = await db.prepare('SELECT obj FROM maps WHERE id = ? AND user_id = ?').bind(map, user).first<{ obj: string }>();
    let next: { rev: number } | undefined;
    try {
      const [r] = await db.batch([
        db
          .prepare('UPDATE maps SET rev = rev + 1, obj = ?, size = ?, updated_at = ?, idx = ?, live = ? WHERE id = ? AND user_id = ? AND rev = ? RETURNING rev')
          .bind(key, pkg.length, Date.now(), idx.state, live, map, user, rev),
        ...indexStmts(db, map, user, key, idx),
      ]);
      next = (r.results as { rev: number }[])[0];
    } catch (e) {
      // 커밋 여부를 모른다: 행이 이 객체를 가리키면 된 것
      const row = await db.prepare('SELECT rev, obj FROM maps WHERE id = ? AND user_id = ?').bind(map, user).first<{ rev: number; obj: string }>();
      if (row?.obj !== key) {
        await this.env.MAPS.delete(key);
        throw e;
      }
      next = { rev: row.rev };
    }
    if (next) {
      this.set('pSeq', seq);
      this.set('pRev', next.rev);
      if (cur && cur.obj !== key) await this.env.MAPS.delete(cur.obj);
      await this.gcRes(refs);
      return;
    }
    await this.env.MAPS.delete(key);
    const row = await db.prepare('SELECT rev, live FROM maps WHERE id = ? AND user_id = ?').bind(map, user).first<{ rev: number; live: string | null }>();
    if (!row) return this.wipe('deleted'); // 늦은 저장: 맵이 지워졌다(§6)
    const [e, s] = (row.live ?? '').split(':').map(Number);
    if (e === epoch && s <= seq) {
      // D1은 됐는데 방 기록 전에 끊겼던 경우(재검토 7): 그 판을 받아들이고 남은 것은 다음 저장
      this.set('pSeq', s);
      this.set('pRev', row.rev);
      return;
    }
    await this.reset(); // 방을 거치지 않은 쓰기(옛 서버 등): 그 판으로 다시 시작
  }

  /** 참조된 그림은 시각 갱신, 7일 넘게 참조 안 된 것만 지운다(오프라인 기기의 되돌리기 대비) */
  private async gcRes(refs: Set<string>) {
    const now = Date.now();
    for (const name of refs) this.sql.exec('UPDATE res SET last_ref = ? WHERE name = ?', now, name);
    for (const r of this.sql.exec<{ name: string }>('SELECT name FROM res WHERE last_ref < ?', now - RES_KEEP_MS).toArray()) {
      await this.env.MAPS.delete(`${this.prefix}res/${r.name.slice('resources/'.length)}`);
      this.sql.exec('DELETE FROM res WHERE name = ?', r.name);
    }
  }

  /** R2의 지금 판으로 epoch+1 다시 시작, 연결된 기기에 reset(기기는 hello를 다시 → snapshot 위에 재적용) */
  private async reset() {
    const map = this.get('map')!, user = this.get('user')!, epoch = this.num('epoch') + 1;
    this.doc = undefined;
    await this.init(map, user, epoch);
    this.broadcast(JSON.stringify({ t: 'reset', epoch }));
  }

  private async wipe(reason: string) {
    for (const ws of this.ctx.getWebSockets()) this.close(ws, reason);
    this.doc = undefined;
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
    this.schema(); // 같은 객체로 뒤따르는 호출(늦은 PUT 등)이 표 없이 실패하지 않게
  }

  // ---------- RPC(Worker에서) ----------
  /** HTTP 쓰기(1단계 PUT): 방이 미저장 편집을 먼저 저장 → rev 비교 → 쓰면 epoch+1 reset(§4) */
  put(map: string, user: string, bytes: ArrayBuffer, expect: number): Promise<Res> {
    return this.serial(async () => {
      if (this.get('ready') !== '1') return casWrite(this.env, map, user, bytes, expect);
      if (this.get('map') !== map || this.get('user') !== user) return { status: 404, body: { error: 'map' } };
      if (this.num('pSeq') < this.num('seq')) await this.persist().catch((e) => console.error('persist before put', map, e));
      if (this.get('ready') !== '1') return { status: 404, body: { error: 'map' } };
      if (this.num('pSeq') < this.num('seq')) return { status: 503, body: { error: 'unavailable' } };
      const w = await casWrite(this.env, map, user, bytes, expect);
      if (w.status === 200) await this.reset().catch(async (e) => {
        // 새 판이 실시간으로 열 수 없는 형식이면 방을 비운다 — 다음 연결이 다시 시작
        console.error('reset after put', map, e);
        await this.wipe('reset');
      });
      return { status: w.status, body: w.body };
    });
  }

  /** 맵·계정 삭제 */
  destroy(): Promise<void> {
    return this.serial(() => this.wipe('deleted'));
  }
}

/** 한 칸 크기 상한(제목 10,000자, 메모 1MiB) */
function tooLong(ops: unknown[]): boolean {
  for (const o of ops) {
    if (!o || typeof o !== 'object') continue;
    const op = o as Obj;
    const n = (op.node ?? {}) as Obj;
    const title = op.key === 'title' ? op.value : n.title, note = op.key === 'note' ? op.value : n.note;
    if ((typeof title === 'string' && title.length > MAX_TITLE) || (typeof note === 'string' && note.length > MAX_NOTE)) return true;
  }
  return false;
}
