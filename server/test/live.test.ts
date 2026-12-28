// 3단계 실시간 방: 입장권·연결·묶음 순서·중복·거절·저장(R2·D1·색인)·HTTP 쓰기 경유·삭제·세션·그림·크기.
import { runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { MapRoom } from '../src/room';
import { FRAME } from '../src/room';
import { indexWhmind, readPackage, writePackage } from '../src/whmind';
import { E, bytesOf, call, login } from './helpers';

const json = (v: unknown) => JSON.stringify(v);
const node = (id: string, children: unknown[] = [], extra: Record<string, unknown> = {}) => ({ id, title: id, note: '', checked: null, folded: false, children, ...extra });
const content = (kids: unknown[], extra: Record<string, unknown> = {}) => ({ documentId: 'd_t', root: node('R', kids), summaries: [], boundaries: [], relationships: [], floating: [], layout: {}, ...extra });
const pkg = (c: unknown, files = new Map<string, Uint8Array>(), manifest: Record<string, unknown> = {}) =>
  writePackage({ format: 'whmind', formatVersion: 1, minReaderVersion: 1, generator: 't', ...manifest }, json(c), files);

async function newMap(token: string, c: unknown = content([node('a'), node('b')]), files?: Map<string, Uint8Array>, manifest?: Record<string, unknown>) {
  const r = await call('POST', `/api/maps?name=m${Math.random()}.whmind`, { token, body: await pkg(c, files, manifest) });
  expect(r.status).toBe(201);
  return ((await r.json()) as { id: string }).id;
}

const room = (id: string) => E.ROOMS.get(E.ROOMS.idFromName(id)) as DurableObjectStub<MapRoom>;

type Msg = Record<string, unknown> & { t: string };
class Peer {
  inbox: Msg[] = [];
  waiters: (() => void)[] = [];
  constructor(readonly ws: WebSocket) {
    ws.addEventListener('message', (e) => {
      this.inbox.push(JSON.parse(e.data as string));
      for (const w of this.waiters.splice(0)) w();
    });
    ws.addEventListener('close', () => {
      this.inbox.push({ t: 'closed' });
      for (const w of this.waiters.splice(0)) w();
    });
  }
  send(m: unknown) {
    this.ws.send(json(m));
  }
  /** 조건에 맞는 메시지까지 기다려 꺼낸다(앞 메시지는 버림) */
  async next(t: string, pred: (m: Msg) => boolean = () => true): Promise<Msg> {
    for (let i = 0; i < 200; i++) {
      const k = this.inbox.findIndex((m) => m.t === t && pred(m));
      if (k >= 0) return this.inbox.splice(0, k + 1).pop()!;
      await new Promise<void>((r) => {
        this.waiters.push(r);
        setTimeout(r, 20);
      });
    }
    throw new Error(`no ${t}: ${json(this.inbox)}`);
  }
  async hello(client: string, epoch = 0, have = -1) {
    this.send({ t: 'hello', client, epoch, have, lastBatch: 0 });
    return this.next('ready');
  }
}

async function ticketOf(token: string, id: string) {
  const r = await call('POST', `/api/maps/${id}/ticket`, { token });
  expect(r.status).toBe(200);
  return ((await r.json()) as { ticket: string }).ticket;
}

async function join(token: string, id: string, device = 'iPhone') {
  const t = await ticketOf(token, id);
  const r = await call('GET', `/api/maps/${id}/live?ticket=${t}&device=${device}`, { headers: { Upgrade: 'websocket' } });
  expect(r.status).toBe(101);
  r.webSocket!.accept();
  return new Peer(r.webSocket!);
}

/** snapshot 조각을 모아 문서로 */
async function snapshotOf(p: Peer) {
  const first = await p.next('snapshot');
  const parts = [first];
  while (parts.length < (first.parts as number)) parts.push(await p.next('snapshot'));
  return JSON.parse(parts.map((x) => x.chunk).join(''));
}

const set = (id: string, key: string, value: unknown) => ({ op: 'set', id, key, value });

describe('입장권·연결', () => {
  it('입장권 없이·다른 맵·재사용·로그아웃 뒤는 401, 남의 맵은 404', async () => {
    const { token } = await login('live1@ex.com');
    const id = await newMap(token), other = await newMap(token);
    const up = { headers: { Upgrade: 'websocket' } };
    expect((await call('GET', `/api/maps/${id}/live`, up)).status).toBe(401);
    const t = await ticketOf(token, id);
    expect((await call('GET', `/api/maps/${other}/live?ticket=${t}`, up)).status).toBe(401); // 다른 맵에 쓰면 소비도 안 됨
    expect((await call('GET', `/api/maps/${id}/live?ticket=${t}`, up)).status).toBe(101);
    expect((await call('GET', `/api/maps/${id}/live?ticket=${t}`, up)).status).toBe(401); // 1회용
    const t2 = await ticketOf(token, id);
    await call('POST', '/api/auth/logout', { token });
    expect((await call('GET', `/api/maps/${id}/live?ticket=${t2}`, up)).status).toBe(401);
    const b = await login('live1b@ex.com');
    expect((await call('POST', `/api/maps/${id}/ticket`, { token: b.token })).status).toBe(404);
  });

  it('LIVE 게이트를 끄면 입장권·연결 라우트가 없다', async () => {
    const { token } = await login('live2@ex.com');
    const id = await newMap(token);
    expect((await call('POST', `/api/maps/${id}/ticket`, { token, env: { ...E, LIVE: undefined } })).status).toBe(404);
  });

  it('hello → acked·snapshot·ready, 로그 안이면 ops로 따라잡기', async () => {
    const { token } = await login('live3@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    a.send({ t: 'hello', client: 'client-aaaa', epoch: 0, have: -1, lastBatch: 0 });
    expect((await a.next('acked')).lastBatch).toBe(0);
    const doc = await snapshotOf(a);
    expect(doc.root.children.map((c: { id: string }) => c.id)).toEqual(['a', 'b']);
    const ready = await a.next('ready');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', 'A')] });
    await a.next('ops');
    const b = await join(token, id);
    b.send({ t: 'hello', client: 'client-bbbb', epoch: ready.epoch, have: ready.seq, lastBatch: 0 });
    const caught = await b.next('ops');
    expect(caught).toMatchObject({ seq: 1, client: 'client-aaaa', batch: 1 });
    expect(b.inbox.some((m) => m.t === 'snapshot')).toBe(false);
  });
});

describe('묶음', () => {
  it('두 기기: 서버 순서로 모두에게 방송, 같은 칸은 나중 것', async () => {
    const { token } = await login('live4@ex.com');
    const id = await newMap(token);
    const a = await join(token, id), b = await join(token, id, '웹');
    await a.hello('client-aaaa');
    await b.hello('client-bbbb');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', '가')] });
    b.send({ t: 'push', client: 'client-bbbb', batch: 1, ops: [set('a', 'title', '나'), set('b', 'note', '메모')] });
    for (const p of [a, b]) {
      expect((await p.next('ops', (m) => m.seq === 1)).client).toBe('client-aaaa');
      expect((await p.next('ops', (m) => m.seq === 2)).client).toBe('client-bbbb');
    }
    const c = await join(token, id);
    c.send({ t: 'hello', client: 'client-cccc', epoch: 0, have: -1, lastBatch: 0 });
    const doc = await snapshotOf(c);
    expect(doc.root.children[0].title).toBe('나');
    expect(doc.root.children[1].note).toBe('메모');
  });

  it('같은 묶음 재전송은 처음 결과 그대로, 건너뛴 번호는 gap, 거절도 처리 번호를 올린다', async () => {
    const { token } = await login('live5@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', 'A')] });
    await a.next('ops');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', '다시')] });
    expect(await a.next('ops')).toMatchObject({ seq: 1, batch: 1 }); // 다시 적용하지 않음
    a.send({ t: 'push', client: 'client-aaaa', batch: 3, ops: [] });
    expect(await a.next('reject')).toMatchObject({ batch: 3, why: 'gap', lastBatch: 1 });
    a.send({ t: 'push', client: 'client-aaaa', batch: 2, ops: [{ op: 'put', list: 'summaries', item: { id: 's1', parent: 'R' } }, { op: 'put', list: 'summaries', item: { id: 's2', parent: 'R' } }] });
    expect(await a.next('reject')).toMatchObject({ batch: 2, why: 'invariant' });
    a.send({ t: 'push', client: 'client-aaaa', batch: 2, ops: [] });
    expect(await a.next('reject')).toMatchObject({ batch: 2, why: 'invariant' }); // 같은 답
    a.send({ t: 'push', client: 'client-aaaa', batch: 3, ops: [set('a', 'title', 'x'.repeat(10_001))] });
    expect(await a.next('reject')).toMatchObject({ batch: 3, why: 'too-big' });
    // 다시 연결: acked로 마지막 처리 번호
    const b = await join(token, id);
    b.send({ t: 'hello', client: 'client-aaaa', epoch: 0, have: -1, lastBatch: 0 });
    expect((await b.next('acked')).lastBatch).toBe(3);
  });

  it('결과 보관이 지난 오래된 재전송은 acked만(다시 적용하지 않음)', async () => {
    const { token } = await login('live6@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', 'A')] });
    await a.next('ops');
    await runInDurableObject(room(id), (_i, s) => {
      s.storage.sql.exec('DELETE FROM results');
      s.storage.sql.exec('DELETE FROM ops');
    });
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', 'B')] });
    expect(await a.next('acked')).toMatchObject({ lastBatch: 1 });
  });

  it('잠들었다 깨도 접기 묶음을 로그에서 다시 적용한다', async () => {
    const { token } = await login('live-fold@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'folded', true), set('a', 'folded', true), set('gone', 'folded', true)] });
    expect(await a.next('ops')).toMatchObject({ skipped: 1 });
    await runInDurableObject(room(id), (i) => {
      (i as unknown as { doc: unknown }).doc = null; // 메모리를 비운 것 = 다시 깨어남
    });
    const b = await join(token, id);
    b.send({ t: 'hello', client: 'client-bbbb', epoch: 0, have: -1, lastBatch: 0 });
    expect(JSON.parse((await b.next('snapshot')).chunk as string).root.children[0]).toMatchObject({ id: 'a', folded: true });
  });

  it('hello 전 push는 끊는다', async () => {
    const { token } = await login('live7@ex.com');
    const a = await join(token, await newMap(token));
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [] });
    expect(await a.next('bye')).toMatchObject({ reason: 'hello' });
  });

  it('선택: peers에 기기 이름과 고른 id', async () => {
    const { token } = await login('live8@ex.com');
    const id = await newMap(token);
    const a = await join(token, id, 'iPhone'), b = await join(token, id, '웹');
    await a.hello('client-aaaa');
    await b.hello('client-bbbb');
    a.send({ t: 'sel', ids: ['a', 7, 'b'] });
    const p = await b.next('peers', (m) => (m.list as { ids: string[] }[]).some((x) => x.ids.length));
    expect(p.list).toEqual(expect.arrayContaining([expect.objectContaining({ device: 'iPhone', ids: ['a', 'b'] }), expect.objectContaining({ device: '웹', ids: [] })]));
    a.ws.close();
    await b.next('peers', (m) => (m.list as unknown[]).length === 1);
  });
});

describe('저장', () => {
  it('alarm이 잡은 seq로 R2·D1·마감 색인을 갱신(live 표식)', async () => {
    const { token, userId } = await login('live9@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'style.schedule', { end: '2027-01-02' }), set('b', 'title', '새 제목')] });
    await a.next('ops');
    expect(await runDurableObjectAlarm(room(id))).toBe(true);
    const row = await E.DB.prepare('SELECT rev, obj, idx, live FROM maps WHERE id = ?').bind(id).first<{ rev: number; obj: string; idx: string; live: string }>();
    expect(row).toMatchObject({ rev: 2, idx: 'ok', live: '1:1' });
    const bytes = await (await E.MAPS.get(row!.obj))!.arrayBuffer();
    const p = await readPackage(bytes);
    expect(JSON.parse(p!.content).root.children[1].title).toBe('새 제목');
    expect((await indexWhmind(bytes)).rows).toEqual([{ nodeId: 'a', title: 'a', due: '2027-01-02' }]);
    expect((await E.DB.prepare('SELECT due FROM deadlines WHERE map_id = ?').bind(id).first<{ due: string }>())?.due).toBe('2027-01-02');
    expect((await E.MAPS.list({ prefix: `maps/${userId}/${id}/` })).objects.filter((o) => !o.key.includes('/res/') && !o.key.includes('/extra/'))).toHaveLength(1); // 옛 객체 지움
    // HTTP 읽기도 새 판
    const g = await call('GET', `/api/maps/${id}`, { token });
    expect(g.headers.get('x-rev')).toBe('2');
  });

  it('D1은 됐는데 방 기록 전에 끊겼으면 live 표식으로 이어 간다', async () => {
    const { token } = await login('live10@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', 'A')] });
    await a.next('ops');
    await runDurableObjectAlarm(room(id));
    await runInDurableObject(room(id), (_i, s) => {
      s.storage.sql.exec("UPDATE meta SET v = '1' WHERE k = 'pRev'"); // 기록 전에 끊긴 것처럼
      s.storage.sql.exec("UPDATE meta SET v = '0' WHERE k = 'pSeq'");
    });
    a.send({ t: 'push', client: 'client-aaaa', batch: 2, ops: [set('b', 'title', 'B')] });
    await a.next('ops');
    await runDurableObjectAlarm(room(id)); // CAS 0행 → live 1:1 받아들임
    await runDurableObjectAlarm(room(id)); // 남은 seq 2 저장
    const row = await E.DB.prepare('SELECT rev, live FROM maps WHERE id = ?').bind(id).first();
    expect(row).toMatchObject({ rev: 3, live: '1:2' });
    expect(a.inbox.some((m) => m.t === 'reset')).toBe(false);
  });

  it('늦은 저장: 맵 행이 없으면 새 객체를 지우고 방을 비운다', async () => {
    const { token, userId } = await login('live11@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', 'A')] });
    await a.next('ops');
    await E.DB.prepare('DELETE FROM maps WHERE id = ?').bind(id).run();
    for (const k of (await E.MAPS.list({ prefix: `maps/${userId}/` })).objects) await E.MAPS.delete(k.key);
    await runDurableObjectAlarm(room(id));
    expect(await a.next('bye')).toMatchObject({ reason: 'deleted' });
    expect((await E.MAPS.list({ prefix: `maps/${userId}/` })).objects).toHaveLength(0);
  });

  it('HTTP PUT은 방을 거친다: 미저장 편집을 먼저 저장해 옛 rev는 412, 맞는 rev면 reset', async () => {
    const { token } = await login('live12@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', '실시간')] });
    await a.next('ops');
    const old = await call('PUT', `/api/maps/${id}`, { token, body: await pkg(content([node('x')])), headers: { 'If-Match': '1' } });
    expect(old.status).toBe(412);
    expect(await old.json()).toMatchObject({ rev: 2 });
    const ok = await call('PUT', `/api/maps/${id}`, { token, body: await pkg(content([node('x')])), headers: { 'If-Match': '2' } });
    expect(ok.status).toBe(200);
    expect(await a.next('reset')).toMatchObject({ epoch: 2 });
    a.send({ t: 'hello', client: 'client-aaaa', epoch: 1, have: 1, lastBatch: 1 });
    expect((await snapshotOf(a)).root.children.map((c: { id: string }) => c.id)).toEqual(['x']);
    expect(await a.next('ready')).toMatchObject({ epoch: 2, seq: 0 });
  });

  it('방이 없던 맵의 HTTP PUT은 1단계 그대로(방을 만들지 않음)', async () => {
    const { token } = await login('live13@ex.com');
    const id = await newMap(token);
    const r = await call('PUT', `/api/maps/${id}`, { token, body: bytesOf('md 맵'), headers: { 'If-Match': '1' } });
    expect(r.status).toBe(200);
    await runInDurableObject(room(id), (_i, s) => expect(s.storage.sql.exec("SELECT v FROM meta WHERE k = 'ready'").toArray()).toHaveLength(0));
  });

  it('.whmind가 아닌 맵은 실시간으로 열지 않는다(409)', async () => {
    const { token } = await login('live14@ex.com');
    const r = await call('POST', `/api/maps?name=t.md`, { token, body: bytesOf('# md') });
    const { id } = (await r.json()) as { id: string };
    const t = await ticketOf(token, id);
    expect((await call('GET', `/api/maps/${id}/live?ticket=${t}`, { headers: { Upgrade: 'websocket' } })).status).toBe(409);
  });

  it('옛 floating은 서버가 한 번 노드로 바꾸고 저장, 모르는 항목·manifest 키는 보존', async () => {
    const { token } = await login('live15@ex.com');
    const files = new Map([['notes/x.bin', bytesOf('모르는 항목')]]);
    const id = await newMap(token, content([node('a')], { floating: [{ id: 'f1', title: '뜬', x: 3, y: 4, color: 'red' }] }), files, { custom: { k: 1 } });
    const a = await join(token, id);
    a.send({ t: 'hello', client: 'client-aaaa', epoch: 0, have: -1, lastBatch: 0 });
    const doc = await snapshotOf(a);
    expect(doc.floating).toEqual([]);
    expect(doc.root.children[1]).toMatchObject({ id: 'f1', style: { float: { x: 3, y: 4 } }, floating: { color: 'red' } });
    await runDurableObjectAlarm(room(id)); // 정규화한 문서를 바로 저장
    const row = await E.DB.prepare('SELECT obj, rev FROM maps WHERE id = ?').bind(id).first<{ obj: string; rev: number }>();
    expect(row!.rev).toBe(2);
    const p = await readPackage(await (await E.MAPS.get(row!.obj))!.arrayBuffer());
    expect(new TextDecoder().decode(p!.files.get('notes/x.bin'))).toBe('모르는 항목');
    expect(p!.manifest).toMatchObject({ format: 'whmind', custom: { k: 1 } });
  });
});

describe('그림', () => {
  const png = Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3]);
  const nameOf = async (b: Uint8Array) => `${[...new Uint8Array(await crypto.subtle.digest('SHA-256', b))].map((x) => x.toString(16).padStart(2, '0')).join('').slice(0, 16)}.png`;

  it('이름·내용 검증, 올리기 전 참조는 res-missing(번호 안 올림), 올린 뒤 같은 번호로 받고 저장 패키지에 들어감', async () => {
    const { token } = await login('live16@ex.com');
    const id = await newMap(token);
    const name = await nameOf(png);
    expect((await call('PUT', `/api/maps/${id}/res/0000000000000000.png`, { token, body: png })).status).toBe(400);
    expect((await call('PUT', `/api/maps/${id}/res/${name.replace('png', 'gif')}`, { token, body: png })).status).toBe(400);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    const op = set('a', 'note', `![](resources/${name})`);
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [op] });
    expect(await a.next('reject')).toMatchObject({ batch: 1, why: 'res-missing' });
    expect((await call('PUT', `/api/maps/${id}/res/${name}`, { token, body: png })).status).toBe(200);
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [op] });
    await a.next('ops');
    await runDurableObjectAlarm(room(id));
    const row = await E.DB.prepare('SELECT obj FROM maps WHERE id = ?').bind(id).first<{ obj: string }>();
    const p = await readPackage(await (await E.MAPS.get(row!.obj))!.arrayBuffer());
    expect([...p!.files.get(`resources/${name}`)!]).toEqual([...png]);
    const g = await call('GET', `/api/maps/${id}/res/${name}`, { token });
    expect(new Uint8Array(await g.arrayBuffer())).toEqual(png);
  });

  it('패키지에 있던 그림은 초기화 때 res/로 풀린다', async () => {
    const { token } = await login('live17@ex.com');
    const name = await nameOf(png);
    const id = await newMap(token, content([node('a', [], { image: { src: `resources/${name}` } })]), new Map([[`resources/${name}`, png]]));
    const a = await join(token, id);
    await a.hello('client-aaaa');
    expect((await call('GET', `/api/maps/${id}/res/${name}`, { token })).status).toBe(200);
  });
});

describe('삭제·세션', () => {
  it('맵 삭제 → 열린 기기에 bye, 새 입장권은 404', async () => {
    const { token } = await login('live18@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    expect((await call('DELETE', `/api/maps/${id}`, { token })).status).toBe(200);
    expect(await a.next('bye')).toMatchObject({ reason: 'deleted' });
    expect((await call('POST', `/api/maps/${id}/ticket`, { token })).status).toBe(404);
  });

  it('남의 맵 DELETE는 404, 방은 그대로(연결·미저장 편집 유지)', async () => {
    const { token } = await login('live18b@ex.com');
    const other = await login('live18c@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    a.send({ t: 'push', client: 'client-aaaa', batch: 1, ops: [set('a', 'title', '저장 전')] });
    await a.next('ops');
    expect((await call('DELETE', `/api/maps/${id}`, { token: other.token })).status).toBe(404);
    a.send({ t: 'push', client: 'client-aaaa', batch: 2, ops: [set('b', 'title', '그 뒤')] });
    expect(await a.next('ops', (m) => m.batch === 2)).toMatchObject({ seq: 2 });
    expect(a.inbox.some((m) => m.t === 'bye' || m.t === 'closed')).toBe(false);
  });

  it('계정 삭제 → bye', async () => {
    const { token } = await login('live19@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    expect((await call('DELETE', '/api/me', { token })).status).toBe(200);
    expect(await a.next('bye')).toMatchObject({ reason: 'deleted' });
  });

  it('로그아웃 뒤 받기만 하는 연결도 주기 확인에서 닫힌다', async () => {
    const { token } = await login('live20@ex.com');
    const id = await newMap(token);
    const a = await join(token, id);
    await a.hello('client-aaaa');
    await call('POST', '/api/auth/logout', { token });
    // 방금 확인한 연결이어도 다음 주기에서 닫힌다(최종 검토 11 — 예전엔 한 주기를 건너뜀)
    await runInDurableObject(room(id), (_i, s) => {
      for (const ws of s.getWebSockets()) ws.serializeAttachment({ ...ws.deserializeAttachment(), checked: Date.now() });
    });
    await runDurableObjectAlarm(room(id));
    expect(await a.next('bye')).toMatchObject({ reason: 'signed-out' });
  });
});

describe('크기', () => {
  it('큰 문서 snapshot은 프레임 상한 안으로 나눠 보낸다', async () => {
    const { token } = await login('live21@ex.com');
    const kids = Array.from({ length: 40 }, (_, i) => node(`n${i}`, [], { note: '"가'.repeat(20_000) })); // 이스케이프·한글(3바이트)로 프레임이 글자 수보다 커짐
    const id = await newMap(token, content(kids));
    const a = await join(token, id);
    a.send({ t: 'hello', client: 'client-aaaa', epoch: 0, have: -1, lastBatch: 0 });
    const first = await a.next('snapshot');
    expect(first.parts as number).toBeGreaterThan(1);
    const frames = [first];
    while (frames.length < (first.parts as number)) frames.push(await a.next('snapshot'));
    for (const f of frames) expect(bytesOf(json(f)).length).toBeLessThanOrEqual(FRAME);
    expect(JSON.parse(frames.map((f) => f.chunk).join('')).root.children).toHaveLength(40);
  });
});
