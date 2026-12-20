// FCM HTTP v1 전송. iOS도 FCM이 APNs로 넘긴다. PUSH_MODE=log면 보내지 않고 토큰 해시·종류·개수만 남긴다(제목·토큰 원문은 남기지 않음)
import { type Env, sha256 } from './util';

export interface Msg {
  token: string;
  title: string;
  body: string;
  data: Record<string, string>;
  kind: string;
  count: number;
  /** APNs 만료(초, epoch) — 그날 현지 자정 */
  apnsExpiration: number;
}

/** ok · gone(토큰 없음: 기기 삭제) · bad(요청 오류: 이 알림만 포기) · retry(at 이후 다시) */
export type Sent = { kind: 'ok' } | { kind: 'gone' } | { kind: 'bad'; why: string } | { kind: 'retry'; at: number };

export type Push = (m: Msg) => Promise<Sent>;

type Fetch = typeof fetch;

interface Sa {
  client_email: string;
  private_key: string;
  project_id: string;
}

const timeoutMs = 10_000;

/** 설정이 없으면 null — cron은 발송을 건너뛴다 */
export function pusher(env: Env, f: Fetch = fetch, now = () => Date.now()): Push | null {
  if (env.PUSH_MODE === 'log') {
    return async (m) => {
      console.log(`[push] ${(await sha256(m.token)).slice(0, 8)} ${m.kind} ${m.count}`);
      return { kind: 'ok' };
    };
  }
  if (!env.FCM_SA) return null;
  const sa = JSON.parse(env.FCM_SA) as Sa;
  const tokens = oauth(sa, f, now);
  const send = async (m: Msg, token: string) =>
    f(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: 'POST',
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      body: JSON.stringify({
        message: {
          token: m.token,
          notification: { title: m.title, body: m.body },
          data: m.data,
          android: { ttl: '21600s', priority: 'high' },
          apns: { headers: { 'apns-expiration': String(m.apnsExpiration) }, payload: { aps: { sound: 'default' } } },
        },
      }),
      signal: AbortSignal.timeout(timeoutMs),
    });
  return async (m) => {
    try {
      let r = await send(m, await tokens(false));
      if (r.status === 401) r = await send(m, await tokens(true)); // 토큰이 막 만료됐거나 폐기됨: 한 번만 새로
      return await result(r, now());
    } catch (e) {
      console.error('push', e instanceof Error ? e.name : 'error');
      return { kind: 'retry', at: now() };
    }
  };
}

async function result(r: Response, now: number): Promise<Sent> {
  if (r.ok) return { kind: 'ok' };
  const text = await r.text();
  if (r.status === 404 && text.includes('UNREGISTERED')) return { kind: 'gone' };
  if (r.status === 429 || r.status >= 500 || r.status === 401) {
    return { kind: 'retry', at: retryAt(r.headers.get('retry-after'), now) };
  }
  return { kind: 'bad', why: `${r.status} ${errorCode(text)}` };
}

/** Retry-After: 초 또는 HTTP-date */
export function retryAt(v: string | null, now: number): number {
  if (!v) return now;
  const sec = Number(v);
  if (Number.isFinite(sec)) return sec > 0 ? now + sec * 1000 : now;
  const at = Date.parse(v);
  return Number.isFinite(at) && at > now ? at : now;
}

function errorCode(text: string): string {
  try {
    const e = (JSON.parse(text) as { error?: { status?: string; details?: { errorCode?: string }[] } }).error;
    return e?.details?.find((d) => d.errorCode)?.errorCode ?? e?.status ?? '';
  } catch {
    return '';
  }
}

/** 서비스 계정 JWT → access token. 만료 60초 전까지 재사용, 동시 요청은 한 요청으로 */
function oauth(sa: Sa, f: Fetch, now: () => number): (force: boolean) => Promise<string> {
  let cached: { token: string; exp: number } | null = null;
  let pending: Promise<string> | null = null;
  const fetchToken = async () => {
    const iat = Math.floor(now() / 1000);
    const jwt = await signJwt(sa, { iss: sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: 'https://oauth2.googleapis.com/token', iat, exp: iat + 3600 });
    const r = await f('https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: jwt }),
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (!r.ok) throw new Error(`oauth ${r.status}`);
    const j = (await r.json()) as { access_token: string; expires_in: number };
    cached = { token: j.access_token, exp: now() + j.expires_in * 1000 };
    return j.access_token;
  };
  return (force) => {
    if (force) cached = null;
    if (cached && cached.exp - 60_000 > now()) return Promise.resolve(cached.token);
    pending ??= fetchToken().finally(() => (pending = null));
    return pending;
  };
}

const b64url = (b: ArrayBuffer | Uint8Array) =>
  btoa(String.fromCharCode(...new Uint8Array(b)))
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/, '');

async function signJwt(sa: Sa, claims: Record<string, unknown>): Promise<string> {
  const enc = new TextEncoder();
  const head = b64url(enc.encode(JSON.stringify({ alg: 'RS256', typ: 'JWT' })));
  const body = b64url(enc.encode(JSON.stringify(claims)));
  const der = Uint8Array.from(atob(sa.private_key.replace(/-----[^-]+-----|\s/g, '')), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, enc.encode(`${head}.${body}`));
  return `${head}.${body}.${b64url(sig)}`;
}
