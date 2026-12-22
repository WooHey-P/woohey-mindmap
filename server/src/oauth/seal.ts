// 제공자 토큰(Apple refresh_token) 저장용 AES-GCM. 형식 v1.<keyId>.<iv>.<ciphertext+tag>
// AUTH_ENC_KEYS = {"<keyId>":"<base64 32B>"}, AUTH_ENC_KEY_ID = 지금 쓰는 키. 교체는 새 키 추가 + ID 변경(이전 키는 남은 암호문이 없어질 때까지 둔다)
import { b64url, unb64url } from './jwt';

export interface SealEnv {
  AUTH_ENC_KEYS?: string;
  AUTH_ENC_KEY_ID?: string;
}

function keys(env: SealEnv): Record<string, string> {
  try {
    return JSON.parse(env.AUTH_ENC_KEYS ?? '{}') as Record<string, string>;
  } catch {
    return {};
  }
}

async function aes(raw: string): Promise<CryptoKey> {
  const bytes = Uint8Array.from(atob(raw), (c) => c.charCodeAt(0));
  if (bytes.length !== 32) throw new Error('AUTH_ENC_KEYS: 32바이트 키가 아님');
  return crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt']);
}

export function canSeal(env: SealEnv): boolean {
  return !!env.AUTH_ENC_KEY_ID && !!keys(env)[env.AUTH_ENC_KEY_ID];
}

export async function seal(env: SealEnv, plain: string): Promise<string> {
  const id = env.AUTH_ENC_KEY_ID ?? '';
  const raw = keys(env)[id];
  if (!raw || !/^[A-Za-z0-9_-]+$/.test(id)) throw new Error('AUTH_ENC_KEY_ID 없음');
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, await aes(raw), new TextEncoder().encode(plain));
  return `v1.${id}.${b64url(iv)}.${b64url(new Uint8Array(ct))}`;
}

export async function open(env: SealEnv, sealed: string): Promise<string> {
  const [v, id, iv, ct] = sealed.split('.');
  const raw = keys(env)[id ?? ''];
  if (v !== 'v1' || !raw || !iv || !ct) throw new Error('seal: 모르는 형식이나 키');
  const pt = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: unb64url(iv) }, await aes(raw), unb64url(ct));
  return new TextDecoder().decode(pt);
}
