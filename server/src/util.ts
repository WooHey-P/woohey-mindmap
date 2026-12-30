export interface Env {
  DB: D1Database;
  MAPS: R2Bucket;
  ASSETS: Fetcher;
  FREE_MAPS: string;
  MAX_MAP_BYTES: string;
  /** 제공자 redirect_uri의 앞부분(https://도메인, 로컬은 http://localhost:8787) */
  AUTH_ORIGIN: string;
  /** 페이지를 AUTH_ORIGIN으로 옮긴 옛 호스트. 없으면 이동 안 함 */
  OLD_HOST?: string;
  /** "true"이고 AUTH_ORIGIN이 로컬일 때만 개발용 로그인(제공자 없이) */
  AUTH_DEV?: string;
  GOOGLE_CLIENT_ID?: string;
  GOOGLE_CLIENT_SECRET?: string;
  APPLE_TEAM_ID?: string;
  APPLE_SERVICES_ID?: string;
  APPLE_KEY_ID?: string;
  /** Sign in with Apple 키(.p8 PEM). APNs 키와 별개 */
  APPLE_PRIVATE_KEY?: string;
  /** 제공자 토큰 암호화 키 {"id":"base64 32B"}와 지금 쓰는 id */
  AUTH_ENC_KEYS?: string;
  AUTH_ENC_KEY_ID?: string;
  /** "log" = 알림을 보내지 않고 토큰 해시·종류·개수만 콘솔에(로컬 개발) */
  PUSH_MODE?: string;
  /** FCM 서비스 계정 JSON(secret). 없고 PUSH_MODE도 없으면 발송을 건너뛴다 */
  FCM_SA?: string;
  /** 맵별 실시간 방(Durable Object) */
  ROOMS: DurableObjectNamespace<import('./room').MapRoom>;
  /** "true"일 때만 입장권·실시간 연결 라우트를 연다(롤백 게이트). HTTP 쓰기·삭제는 게이트와 무관하게 방을 거친다 */
  LIVE?: string;
}

export const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });

export const err = (status: number, code: string, extra: Record<string, unknown> = {}) => json({ error: code, ...extra }, status);

export async function sha256(s: string): Promise<string> {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export function randomToken(): string {
  const b = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...b)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/** 고정 창 제한: 창 안 n번째 요청이 limit 이하면 true. UPSERT 한 문장이라 동시 요청에도 원자적 */
export async function hit(db: D1Database, key: string, limit: number, windowMs: number, now = Date.now()): Promise<boolean> {
  const r = await db
    .prepare(
      `INSERT INTO limits (key, window_start, n) VALUES (?1, ?2, 1)
       ON CONFLICT(key) DO UPDATE SET
         n = CASE WHEN window_start <= ?2 - ?3 THEN 1 ELSE n + 1 END,
         window_start = CASE WHEN window_start <= ?2 - ?3 THEN ?2 ELSE window_start END
       RETURNING n`,
    )
    .bind(key, now, windowMs)
    .first<{ n: number }>();
  return (r?.n ?? Infinity) <= limit;
}

/** 지울 접두사를 정리한다. 실패한 접두사는 행이 남아 다음 호출에서 다시 */
export async function purge(env: Env): Promise<void> {
  const rows = await env.DB.prepare('SELECT prefix FROM purge ORDER BY at LIMIT 20').all<{ prefix: string }>();
  for (const { prefix } of rows.results) {
    try {
      let cursor: string | undefined;
      do {
        const page = await env.MAPS.list({ prefix, cursor });
        if (page.objects.length) await env.MAPS.delete(page.objects.map((o) => o.key));
        cursor = page.truncated ? page.cursor : undefined;
      } while (cursor);
      await env.DB.prepare('DELETE FROM purge WHERE prefix = ?').bind(prefix).run();
    } catch (e) {
      console.error('purge', prefix, e);
    }
  }
}
