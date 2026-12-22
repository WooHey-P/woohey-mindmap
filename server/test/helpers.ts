import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { env } from 'cloudflare:workers';
import { afterEach, beforeEach, expect, vi } from 'vitest';
import worker, { type Env } from '../src/index';

export const E = env as unknown as Env;
let ipSeq = 0;

beforeEach(() => {
  vi.spyOn(console, 'log').mockImplementation(() => {});
});
afterEach(() => vi.restoreAllMocks());

export async function call(method: string, path: string, opts: { token?: string; body?: BodyInit; json?: unknown; headers?: Record<string, string>; ip?: string; env?: Env } = {}) {
  const headers: Record<string, string> = { 'CF-Connecting-IP': opts.ip ?? `10.0.0.${++ipSeq % 250}`, ...opts.headers };
  if (opts.token) headers.Authorization = `Bearer ${opts.token}`;
  let body = opts.body;
  if (opts.json !== undefined) {
    body = JSON.stringify(opts.json);
    headers['content-type'] = 'application/json';
  }
  const ctx = createExecutionContext();
  const res = await worker.fetch(new Request(`https://x${path}`, { method, headers, body }), opts.env ?? E, ctx);
  await waitOnExecutionContext(ctx);
  return res;
}

export const verifierOf = (who: string) => `v-${who}-`.padEnd(43, 'x').replace(/[^A-Za-z0-9._~-]/g, '_');

export async function challengeOf(verifier: string): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier)));
  return btoa(String.fromCharCode(...d)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/** 시작 → (제공자) → 콜백까지 따라가 앱이 받는 주소를 돌려준다 */
export async function startFlow(provider: string, opts: { client?: string; challenge: string; hint?: string; ip?: string }): Promise<Response> {
  const q = new URLSearchParams({ client: opts.client ?? 'app', challenge: opts.challenge, ...(opts.hint ? { hint: opts.hint } : {}) });
  return call('GET', `/api/auth/${provider}/start?${q}`, { ip: opts.ip });
}

/** 개발용 제공자로 로그인(같은 who = 같은 계정) */
export async function login(who: string): Promise<{ token: string; userId: string; display: string; provider: string }> {
  const verifier = verifierOf(who);
  const s = await startFlow('dev', { challenge: await challengeOf(verifier), hint: who });
  expect(s.status).toBe(302);
  const cb = await call('GET', s.headers.get('location')!);
  expect(cb.status).toBe(302);
  const h = new URL(cb.headers.get('location')!).searchParams.get('h');
  const r = await call('POST', '/api/auth/exchange', { json: { h, verifier } });
  expect(r.status).toBe(200);
  return r.json();
}

export const bytesOf = (s: string) => new TextEncoder().encode(s);
export const textOf = async (r: Response) => new TextDecoder().decode(await r.arrayBuffer());

export async function create(token: string, name: string, content = 'v1') {
  return call('POST', `/api/maps?name=${encodeURIComponent(name)}`, { token, body: bytesOf(content) });
}

export async function r2Keys(prefix: string) {
  return (await E.MAPS.list({ prefix })).objects.map((o) => o.key);
}

