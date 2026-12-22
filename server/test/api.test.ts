import { casWrite } from '../src/maps';
import { describe, expect, it } from 'vitest';
import type { Env } from '../src/index';
import { validName } from '../src/maps';
import { E, bytesOf, call, create, login, r2Keys, textOf } from './helpers';

describe('입력 검사', () => {
  it('맵 이름', () => {
    expect(validName(' 계획.whmind ')).toBe('계획.whmind');
    expect(validName('a/b')).toBeNull();
    expect(validName('')).toBeNull();
    expect(validName('x'.repeat(256))).toBeNull();
    expect(validName(null)).toBeNull();
  });
});

describe('인증', () => {
  it('같은 제공자·같은 subject는 같은 사용자, 로그아웃하면 401', async () => {
    const a = await login('user@ex.com');
    expect(a).toMatchObject({ display: 'user@ex.com', provider: 'dev' });
    const me = await call('GET', '/api/me', { token: a.token });
    expect(await me.json()).toMatchObject({ display: 'user@ex.com', provider: 'dev', userId: a.userId, maps: 0, limit: 3 });
    await call('POST', '/api/auth/logout', { token: a.token });
    expect((await call('GET', '/api/me', { token: a.token })).status).toBe(401);
    const b = await login('user@ex.com');
    expect(b.userId).toBe(a.userId);
    expect(b.token).not.toBe(a.token);
  });

  it('토큰 없음·이상한 토큰 401', async () => {
    expect((await call('GET', '/api/maps')).status).toBe(401);
    expect((await call('GET', '/api/maps', { token: 'x'.repeat(43) })).status).toBe(401);
  });
});

describe('맵', () => {
  it('만들기·목록·읽기·쓰기(rev)·HEAD', async () => {
    const { token } = await login('maps@ex.com');
    const c = await create(token, '계획.whmind', 'one');
    expect(c.status).toBe(201);
    const { id, rev } = (await c.json()) as { id: string; rev: number };
    expect(rev).toBe(1);
    const list = (await (await call('GET', '/api/maps', { token })).json()) as { id: string; size: number }[];
    expect(list).toMatchObject([{ id, name: '계획.whmind', rev: 1, size: 3 }]);
    const g = await call('GET', `/api/maps/${id}`, { token });
    expect(g.headers.get('x-rev')).toBe('1');
    expect(await textOf(g)).toBe('one');
    const p = await call('PUT', `/api/maps/${id}`, { token, body: bytesOf('two'), headers: { 'If-Match': '1' } });
    expect(await p.json()).toEqual({ rev: 2 });
    const h = await call('HEAD', `/api/maps/${id}`, { token });
    expect(h.headers.get('x-rev')).toBe('2');
    expect(await textOf(await call('GET', `/api/maps/${id}`, { token }))).toBe('two');
    // 옛 객체는 지워지고 하나만 남는다
    expect(await r2Keys(`maps/`)).toHaveLength(1);
  });

  it('옛 rev로 쓰면 412와 지금 rev, If-Match 없으면 428', async () => {
    const { token } = await login('stale@ex.com');
    const { id } = (await (await create(token, 'a.whmind')).json()) as { id: string };
    await call('PUT', `/api/maps/${id}`, { token, body: bytesOf('b'), headers: { 'If-Match': '1' } });
    const r = await call('PUT', `/api/maps/${id}`, { token, body: bytesOf('c'), headers: { 'If-Match': '1' } });
    expect(r.status).toBe(412);
    expect(await r.json()).toMatchObject({ rev: 2 });
    expect((await call('PUT', `/api/maps/${id}`, { token, body: bytesOf('c') })).status).toBe(428);
    expect(await textOf(await call('GET', `/api/maps/${id}`, { token }))).toBe('b');
  });

  it('같은 rev 동시 쓰기: 하나만 이기고 이긴 내용이 남는다, 고아 객체 없음', async () => {
    const { token, userId } = await login('cas@ex.com');
    const { id } = (await (await create(token, 'c.whmind')).json()) as { id: string };
    const rs = await Promise.all(['x', 'y', 'z'].map((s) => call('PUT', `/api/maps/${id}`, { token, body: bytesOf(s), headers: { 'If-Match': '1' } })));
    const winners = rs.filter((r) => r.status === 200);
    expect(winners).toHaveLength(1);
    expect(rs.filter((r) => r.status === 412)).toHaveLength(2);
    const winnerIdx = rs.findIndex((r) => r.status === 200);
    expect(await textOf(await call('GET', `/api/maps/${id}`, { token }))).toBe(['x', 'y', 'z'][winnerIdx]);
    expect(await r2Keys(`maps/${userId}/${id}/`)).toHaveLength(1);
  });

  it('한도 3개, 같은 이름 409, 실패해도 객체 안 남음', async () => {
    const { token, userId } = await login('quota@ex.com');
    expect((await create(token, '1.whmind')).status).toBe(201);
    expect((await create(token, '1.whmind')).status).toBe(409);
    for (const n of ['2', '3']) expect((await create(token, `${n}.whmind`)).status).toBe(201);
    const q = await create(token, '4.whmind');
    expect(q.status).toBe(403);
    expect(await q.json()).toMatchObject({ error: 'quota', limit: 3 });
    expect(await r2Keys(`maps/${userId}/`)).toHaveLength(3);
  });

  it('동시 생성도 한도를 넘지 않는다', async () => {
    const { token } = await login('quota2@ex.com');
    const rs = await Promise.all([1, 2, 3, 4, 5].map((n) => create(token, `${n}.whmind`)));
    expect(rs.filter((r) => r.status === 201).length).toBeLessThanOrEqual(3);
    const list = (await (await call('GET', '/api/maps', { token })).json()) as unknown[];
    expect(list.length).toBeLessThanOrEqual(3);
  });

  it('크기 한도 413', async () => {
    const small = { ...E, MAX_MAP_BYTES: '4' } as Env;
    const { token } = await login('size@ex.com');
    const r = await call('POST', '/api/maps?name=big.whmind', { token, body: bytesOf('12345'), env: small });
    expect(r.status).toBe(413);
    expect((await call('POST', '/api/maps?name=ok.whmind', { token, body: bytesOf('1234'), env: small })).status).toBe(201);
  });

  it('남의 맵은 404(읽기·쓰기·삭제)', async () => {
    const a = await login('owner@ex.com');
    const b = await login('other@ex.com');
    const { id } = (await (await create(a.token, 'mine.whmind')).json()) as { id: string };
    expect((await call('GET', `/api/maps/${id}`, { token: b.token })).status).toBe(404);
    expect((await call('PUT', `/api/maps/${id}`, { token: b.token, body: bytesOf('x'), headers: { 'If-Match': '1' } })).status).toBe(404);
    expect((await call('DELETE', `/api/maps/${id}`, { token: b.token })).status).toBe(404);
    expect(await textOf(await call('GET', `/api/maps/${id}`, { token: a.token }))).toBe('v1');
  });

  it('삭제하면 404, R2 정리, 삭제 뒤 쓰기는 404이고 객체를 남기지 않는다', async () => {
    const { token, userId } = await login('del@ex.com');
    const { id } = (await (await create(token, 'd.whmind')).json()) as { id: string };
    expect((await call('DELETE', `/api/maps/${id}`, { token })).status).toBe(200);
    expect((await call('GET', `/api/maps/${id}`, { token })).status).toBe(404);
    expect((await call('PUT', `/api/maps/${id}`, { token, body: bytesOf('late'), headers: { 'If-Match': '1' } })).status).toBe(404);
    expect(await r2Keys(`maps/${userId}/`)).toHaveLength(0);
    expect((await E.DB.prepare('SELECT count(*) AS n FROM purge').first<{ n: number }>())?.n).toBe(0);
  });

  it('계정 삭제: 맵·세션·객체·신원이 사라지고 같은 제공자로 다시 들어오면 새 빈 계정', async () => {
    const a = await login('gone@ex.com');
    await create(a.token, '1.whmind');
    await create(a.token, '2.whmind');
    expect((await call('DELETE', '/api/me', { token: a.token })).status).toBe(200);
    expect((await call('GET', '/api/maps', { token: a.token })).status).toBe(401);
    expect(await r2Keys(`maps/${a.userId}/`)).toHaveLength(0);
    expect((await E.DB.prepare('SELECT count(*) AS n FROM identities WHERE user_id = ?').bind(a.userId).first<{ n: number }>())?.n).toBe(0);
    const b = await login('gone@ex.com');
    expect(b.userId).not.toBe(a.userId);
    expect(await (await call('GET', '/api/maps', { token: b.token })).json()).toEqual([]);
  });

  it('업로드 중 계정이 지워지면 맵을 만들지 않고 401, 객체 안 남음', async () => {
    const a = await login('mid@ex.com');
    const maps = new Proxy(E.MAPS, {
      get(t, p) {
        if (p !== 'put') return Reflect.get(t, p).bind(t);
        return async (...args: Parameters<R2Bucket['put']>) => {
          const r = await t.put(...args);
          await E.DB.prepare('DELETE FROM users WHERE id = ?').bind(a.userId).run(); // 세션 확인은 이미 지남
          return r;
        };
      },
    });
    const r = await call('POST', '/api/maps?name=m.whmind', { token: a.token, body: bytesOf('x'), env: { ...E, MAPS: maps } as Env });
    expect(r.status).toBe(401);
    expect((await E.DB.prepare('SELECT count(*) AS n FROM maps WHERE user_id = ?').bind(a.userId).first<{ n: number }>())?.n).toBe(0);
    expect(await r2Keys(`maps/${a.userId}/`)).toHaveLength(0);
  });

  it('앱이 만든 id로 다시 보낸 생성은 이미 만든 맵을 돌려준다(한도가 차도)', async () => {
    const { token } = await login('idem@ex.com');
    const id = crypto.randomUUID();
    const first = await call('POST', `/api/maps?name=a.whmind&id=${id}`, { token, body: bytesOf('v1') });
    expect(first.status).toBe(201);
    await create(token, 'b.whmind');
    await create(token, 'c.whmind');
    const again = await call('POST', `/api/maps?name=a.whmind&id=${id}`, { token, body: bytesOf('v1') });
    expect(again.status).toBe(200);
    expect(await again.json()).toEqual({ id, name: 'a.whmind', rev: 1, existed: true });
    expect(((await (await call('GET', '/api/maps', { token })).json()) as unknown[]).length).toBe(3);
    expect((await call('POST', '/api/maps?name=z.whmind&id=bad', { token, body: bytesOf('v1') })).status).toBe(400);
  });

  it('쓰기 확정 결과를 모르면(D1 예외) 행을 다시 보고, 맵이 지워졌으면 새 객체를 지운다', async () => {
    const { token, userId } = await login('unk@ex.com');
    const { id } = (await (await create(token, 'u.whmind')).json()) as { id: string };
    const db = new Proxy(E.DB, {
      get(t, p) {
        if (p !== 'batch') return Reflect.get(t, p).bind(t);
        return async () => {
          await E.DB.prepare('DELETE FROM maps WHERE id = ?').bind(id).run(); // 그 사이 다른 기기가 삭제·정리 끝냄
          await E.DB.prepare('DELETE FROM purge').run();
          throw new Error('D1 timeout');
        };
      },
    });
    for (const k of await r2Keys(`maps/${userId}/`)) await E.MAPS.delete(k);
    // 쓰기는 실시간 방 안에서 casWrite로 — 방의 env는 바꿀 수 없으니 같은 함수를 직접
    const r = await casWrite({ ...E, DB: db } as Env, id, userId, bytesOf('late'), 1);
    expect(r.status).toBe(503);
    void token;
    expect(await r2Keys(`maps/${userId}/`)).toHaveLength(0);
  });

  it('D1이 커밋하고 응답만 잃으면(예외) 행을 다시 보고 성공으로 — 옛 객체 정리, 새 rev', async () => {
    const { token, userId } = await login('unk2@ex.com');
    const { id } = (await (await create(token, 'u2.whmind')).json()) as { id: string };
    const old = await r2Keys(`maps/${userId}/`);
    const db = new Proxy(E.DB, {
      get(t, p) {
        if (p !== 'batch') return Reflect.get(t, p).bind(t);
        return async (stmts: D1PreparedStatement[]) => {
          await E.DB.batch(stmts);
          throw new Error('D1 timeout after commit');
        };
      },
    });
    const r = await casWrite({ ...E, DB: db } as Env, id, userId, bytesOf('committed'), 1);
    expect(r).toMatchObject({ status: 200, body: { rev: 2 } });
    expect(await r2Keys(`maps/${userId}/`)).toEqual([r.obj]);
    expect(old).not.toContain(r.obj);
  });

  it('D1 커밋 뒤 옛 객체 삭제만 실패해도 성공(쓰기는 확정)', async () => {
    const { token, userId } = await login('unk3@ex.com');
    const { id } = (await (await create(token, 'u3.whmind')).json()) as { id: string };
    const maps = new Proxy(E.MAPS, {
      get(t, p) {
        if (p === 'delete') return async () => { throw new Error('R2 delete unavailable'); };
        return Reflect.get(t, p).bind(t);
      },
    });
    const r = await casWrite({ ...E, MAPS: maps } as Env, id, userId, bytesOf('v2'), 1);
    expect(r).toMatchObject({ status: 200, body: { rev: 2 } });
  });

  it('/api 밖 경로는 정적 자산으로', async () => {
    const fake = { ...E, ASSETS: { fetch: async () => new Response('asset') } } as unknown as Env;
    const r = await call('GET', '/app/', { env: fake });
    expect(await r.text()).toBe('asset');
  });
});
