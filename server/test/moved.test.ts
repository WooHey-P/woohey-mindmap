import { createExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import worker, { type Env } from '../src/index';
import { E } from './helpers';

const env = { ...E, AUTH_ORIGIN: 'https://new.example', OLD_HOST: 'old.example', ASSETS: { fetch: async () => new Response('asset') } } as unknown as Env;
const get = (u: string, e = env) => worker.fetch(new Request(u), e, createExecutionContext());

describe('옛 주소', () => {
  it('페이지는 경로·쿼리를 지키며 새 주소로', async () => {
    for (const p of ['/', '/download', '/privacy', '/app/', '/app/?a=1&stay=0']) {
      const r = await get(`https://old.example${p}`);
      expect([r.status, r.headers.get('location')]).toEqual([302, `https://new.example${p}`]);
    }
  });

  it('API·자산·로그인 창·백업 꺼내기(stay=1)·새 주소·설정 없음은 그대로', async () => {
    expect((await get('https://old.example/api/auth/providers')).status).toBe(200);
    for (const u of ['https://old.example/app/main.dart.js', 'https://old.example/app/auth.html?h=1', 'https://old.example/app/?stay=1', 'https://new.example/', 'https://new.example/app/']) expect(await (await get(u)).text()).toBe('asset');
    expect(await (await get('https://old.example/', { ...env, OLD_HOST: undefined })).text()).toBe('asset');
  });
});
