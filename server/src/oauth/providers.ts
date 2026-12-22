// 로그인 제공자 어댑터. 새 제공자 = 이 파일에 객체 하나 + providers 목록 한 줄 + 비밀값
import type { Env } from '../util';
import { type Claims, b64url, signEs256, unb64url, verifyJwt } from './jwt';
import { canSeal } from './seal';

type Fetch = typeof fetch;

export interface Tokens {
  idToken?: string;
  refreshToken?: string;
}

export interface Identity {
  subject: string;
  email?: string;
  name?: string;
  /** 계정 삭제 때 취소할 제공자 토큰(평문 — 저장 전에 암호화) */
  secret?: string;
}

export interface Provider {
  id: string;
  name: string;
  /** 제공자 쪽 PKCE 지원(Apple은 없음) */
  pkce: boolean;
  enabled(env: Env): boolean;
  authorizeUrl(env: Env, a: { state: string; nonce: string; challenge?: string; redirectUri: string; hint?: string }): string;
  exchange(env: Env, a: { code: string; verifier?: string; redirectUri: string }, f: Fetch): Promise<Tokens>;
  /** 토큰·콜백 본문에서 신원. 서명·nonce가 안 맞으면 null */
  identity(env: Env, t: Tokens, a: { nonce: string; callback: URLSearchParams }, f: Fetch): Promise<Identity | null>;
  revoke?(env: Env, secret: string, f: Fetch): Promise<void>;
}

const timeout = () => AbortSignal.timeout(10_000);

async function postForm(f: Fetch, url: string, form: Record<string, string>): Promise<Record<string, unknown>> {
  const r = await f(url, { method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams(form), signal: timeout() });
  if (!r.ok) throw new Error(`${new URL(url).host} ${r.status}`);
  return r.status === 200 && r.headers.get('content-type')?.includes('json') ? ((await r.json()) as Record<string, unknown>) : {};
}

const str = (v: unknown) => (typeof v === 'string' && v ? v : undefined);

/** 표시용 문자열 정리: 제어문자 제거, 길이 제한 */
export function clean(v: unknown, max = 100): string | undefined {
  const s = str(v)?.replace(/[\u0000-\u001f\u007f]/g, '').trim();
  return s ? s.slice(0, max) : undefined;
}

function nonceOk(c: Claims, nonce: string): boolean {
  return c.nonce === nonce;
}

export const google: Provider = {
  id: 'google',
  name: 'Google',
  pkce: true,
  enabled: (env) => !!env.GOOGLE_CLIENT_ID && !!env.GOOGLE_CLIENT_SECRET,
  authorizeUrl: (env, a) =>
    `https://accounts.google.com/o/oauth2/v2/auth?${new URLSearchParams({
      client_id: env.GOOGLE_CLIENT_ID!,
      redirect_uri: a.redirectUri,
      response_type: 'code',
      scope: 'openid email profile',
      state: a.state,
      nonce: a.nonce,
      code_challenge: a.challenge!,
      code_challenge_method: 'S256',
      prompt: 'select_account',
    })}`,
  async exchange(env, a, f) {
    const r = await postForm(f, 'https://oauth2.googleapis.com/token', {
      code: a.code,
      client_id: env.GOOGLE_CLIENT_ID!,
      client_secret: env.GOOGLE_CLIENT_SECRET!,
      redirect_uri: a.redirectUri,
      grant_type: 'authorization_code',
      code_verifier: a.verifier!,
    });
    return { idToken: str(r.id_token) };
  },
  async identity(env, t, a, f) {
    if (!t.idToken) return null;
    const c = await verifyJwt(t.idToken, { jwksUrl: 'https://www.googleapis.com/oauth2/v3/certs', iss: ['https://accounts.google.com', 'accounts.google.com'], aud: env.GOOGLE_CLIENT_ID!, fetch: f });
    if (!c || !nonceOk(c, a.nonce) || !str(c.sub)) return null;
    return { subject: str(c.sub)!, email: c.email_verified === true ? clean(c.email, 254) : undefined, name: clean(c.name) };
  },
};

/** client_secret은 최대 6개월까지 되지만 하루로 짧게, isolate 메모리에 */
let appleSecret: { v: string; exp: number; key: string } | null = null;

async function appleClientSecret(env: Env): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const key = `${env.APPLE_TEAM_ID}/${env.APPLE_KEY_ID}/${env.APPLE_SERVICES_ID}`;
  if (appleSecret && appleSecret.key === key && appleSecret.exp - 3600 > now) return appleSecret.v;
  const exp = now + 86_400;
  const v = await signEs256(env.APPLE_PRIVATE_KEY!, { kid: env.APPLE_KEY_ID }, { iss: env.APPLE_TEAM_ID, iat: now, exp, aud: 'https://appleid.apple.com', sub: env.APPLE_SERVICES_ID });
  appleSecret = { v, exp, key };
  return v;
}

export const appleJwks = 'https://appleid.apple.com/auth/keys';

export const apple: Provider = {
  id: 'apple',
  name: 'Apple',
  pkce: false,
  // 계정 삭제 때 토큰 취소가 필요해서 암호화 키가 없으면 켜지 않는다
  enabled: (env) => !!env.APPLE_TEAM_ID && !!env.APPLE_SERVICES_ID && !!env.APPLE_KEY_ID && !!env.APPLE_PRIVATE_KEY && canSeal(env),
  authorizeUrl: (env, a) =>
    `https://appleid.apple.com/auth/authorize?${new URLSearchParams({
      client_id: env.APPLE_SERVICES_ID!,
      redirect_uri: a.redirectUri,
      response_type: 'code',
      response_mode: 'form_post',
      scope: 'name email',
      state: a.state,
      nonce: a.nonce,
    })}`,
  async exchange(env, a, f) {
    const r = await postForm(f, 'https://appleid.apple.com/auth/token', {
      client_id: env.APPLE_SERVICES_ID!,
      client_secret: await appleClientSecret(env),
      code: a.code,
      grant_type: 'authorization_code',
      redirect_uri: a.redirectUri,
    });
    return { idToken: str(r.id_token), refreshToken: str(r.refresh_token) };
  },
  async identity(env, t, a, f) {
    if (!t.idToken) return null;
    const c = await verifyJwt(t.idToken, { jwksUrl: appleJwks, iss: ['https://appleid.apple.com'], aud: env.APPLE_SERVICES_ID!, fetch: f });
    if (!c || !nonceOk(c, a.nonce) || !str(c.sub)) return null;
    // 이름은 첫 승인 때만, 브라우저가 보낸 값(서명 없음) — 표시용으로만
    let name: string | undefined;
    try {
      const u = JSON.parse(a.callback.get('user') ?? 'null') as { name?: { firstName?: unknown; lastName?: unknown } } | null;
      name = clean([clean(u?.name?.firstName, 50), clean(u?.name?.lastName, 50)].filter(Boolean).join(' '));
    } catch {
      name = undefined;
    }
    return { subject: str(c.sub)!, email: clean(c.email, 254), name, secret: t.refreshToken };
  },
  async revoke(env, secret, f) {
    await postForm(f, 'https://appleid.apple.com/auth/revoke', {
      client_id: env.APPLE_SERVICES_ID!,
      client_secret: await appleClientSecret(env),
      token: secret,
      token_type_hint: 'refresh_token',
    });
  },
};

/** 로컬 개발 전용: 제공자 없이 바로 콜백. AUTH_DEV=true이고 AUTH_ORIGIN이 로컬 주소일 때만 켜진다 */
export const dev: Provider = {
  id: 'dev',
  name: '개발용',
  pkce: false,
  enabled: (env) => env.AUTH_DEV === 'true' && /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(env.AUTH_ORIGIN ?? ''),
  // 상대 경로: 에뮬레이터(10.0.2.2)·LAN 주소로 시작해도 같은 호스트로 돌아온다
  authorizeUrl: (_env, a) => `/api/auth/dev/callback?${new URLSearchParams({ code: b64url(a.hint || 'dev'), state: a.state })}`,
  exchange: async (_env, a) => ({ idToken: a.code }),
  async identity(_env, t) {
    if (!t.idToken) return null;
    const who = clean(new TextDecoder().decode(unb64url(t.idToken)), 40);
    return who ? { subject: who, email: who.includes("@") ? who : `${who}@dev.local`, name: who } : null;
  },
};

/** 버튼 순서 = 이 순서 */
export const providers: Provider[] = [apple, google, dev];

export function providerOf(id: string, env: Env): Provider | null {
  return providers.find((p) => p.id === id && p.enabled(env)) ?? null;
}
