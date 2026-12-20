import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { env } from 'cloudflare:workers';
import { afterEach, beforeEach, expect, vi } from 'vitest';
import worker, { type Env } from '../src/index';

export const E = env as unknown as Env;
let codes: Record<string, string> = {};
export const codeOf = (email: string) => codes[email];
let ipSeq = 0;

beforeEach(() => {
  codes = {};
  vi.spyOn(console, 'log').mockImplementation((s: unknown) => {
    const m = /^\[mail\] (\S+) code (\d{6})$/.exec(String(s));
    if (m) codes[m[1]] = m[2];
  });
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

export async function login(email: string): Promise<{ token: string; userId: string }> {
  expect((await call('POST', '/api/auth/code', { json: { email } })).status).toBe(200);
  const r = await call('POST', '/api/auth/verify', { json: { email, code: codes[email.toLowerCase()] } });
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

