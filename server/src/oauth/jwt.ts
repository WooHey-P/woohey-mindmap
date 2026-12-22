// JWT: 제공자 id_token·Apple 알림 서명 검증(JWKS), Apple client_secret 서명(ES256)
const enc = new TextEncoder();

export function b64url(b: Uint8Array | string): string {
  const bytes = typeof b === 'string' ? enc.encode(b) : b;
  let s = '';
  for (const x of bytes) s += String.fromCharCode(x);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function unb64url(s: string): Uint8Array {
  const p = s.replace(/-/g, '+').replace(/_/g, '/');
  const bin = atob(p + '='.repeat((4 - (p.length % 4)) % 4));
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

export type Claims = Record<string, unknown>;

interface Jwk extends JsonWebKey {
  kid?: string;
}

type Fetch = typeof fetch;

/** JWKS URL별 키 묶음. isolate 메모리 캐시 — 모르는 kid가 오면 한 번 다시 받는다 */
const jwks = new Map<string, { keys: Jwk[]; at: number }>();
const jwksTtl = 6 * 3600_000;

async function keyFor(url: string, kid: string, f: Fetch): Promise<Jwk | null> {
  const now = Date.now();
  const cached = jwks.get(url);
  const hit = cached && now - cached.at < jwksTtl ? cached.keys.find((k) => k.kid === kid) : undefined;
  if (hit) return hit;
  const r = await f(url, { signal: AbortSignal.timeout(10_000) });
  if (!r.ok) throw new Error(`jwks ${r.status}`);
  const keys = ((await r.json()) as { keys?: Jwk[] }).keys ?? [];
  jwks.set(url, { keys, at: now });
  return keys.find((k) => k.kid === kid) ?? null;
}

export function clearJwksCache(): void {
  jwks.clear();
}

export function decode(token: string): { header: Claims; claims: Claims; signed: Uint8Array; sig: Uint8Array } | null {
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  try {
    const dec = (s: string) => JSON.parse(new TextDecoder().decode(unb64url(s))) as Claims;
    return { header: dec(parts[0]), claims: dec(parts[1]), signed: enc.encode(`${parts[0]}.${parts[1]}`), sig: unb64url(parts[2]) };
  } catch {
    return null;
  }
}

/** 서명(RS256·ES256)·iss·aud와 시간 검증. 실패면 null.
 * 기본은 exp 필수(id_token). [maxAgeSec]를 주면 exp 대신 iat가 그 안이어야 한다(만료 없는 Apple 알림) */
export async function verifyJwt(token: string, o: { jwksUrl: string; iss: string[]; aud: string; now?: number; fetch?: Fetch; maxAgeSec?: number }): Promise<Claims | null> {
  const d = decode(token);
  if (!d) return null;
  const { header, claims } = d;
  const kid = typeof header.kid === 'string' ? header.kid : '';
  const alg = header.alg;
  if (alg !== 'RS256' && alg !== 'ES256') return null;
  const jwk = await keyFor(o.jwksUrl, kid, o.fetch ?? fetch);
  if (!jwk) return null;
  const ok =
    alg === 'RS256'
      ? await crypto.subtle.verify('RSASSA-PKCS1-v1_5', await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']), d.sig, d.signed)
      : await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, await crypto.subtle.importKey('jwk', jwk, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']), d.sig, d.signed);
  if (!ok) return null;
  const now = Math.floor((o.now ?? Date.now()) / 1000);
  if (typeof claims.iss !== 'string' || !o.iss.includes(claims.iss)) return null;
  const aud = claims.aud;
  if (!(aud === o.aud || (Array.isArray(aud) && aud.includes(o.aud)))) return null;
  if (o.maxAgeSec === undefined) {
    if (typeof claims.exp !== 'number' || claims.exp + 60 < now) return null;
  } else if (typeof claims.iat !== 'number' || claims.iat > now + 300 || claims.iat < now - o.maxAgeSec) return null;
  return claims;
}

/** PKCS#8 PEM(.p8) → ES256 JWT */
export async function signEs256(pem: string, header: Claims, claims: Claims): Promise<string> {
  const der = unb64url(pem.replace(/-----[^-]+-----/g, '').replace(/\s+/g, '').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const input = `${b64url(JSON.stringify({ ...header, alg: 'ES256' }))}.${b64url(JSON.stringify(claims))}`;
  const sig = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, enc.encode(input));
  return `${input}.${b64url(new Uint8Array(sig))}`;
}

export async function s256(verifier: string): Promise<string> {
  return b64url(new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(verifier))));
}
