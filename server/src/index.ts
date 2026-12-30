// 클라우드 API(/api/*) — 제공자 로그인(Google·Apple…), 맵 저장(R2 바이트 + D1 rev). /api 밖은 정적 자산
import { appleNotify, auth, callback, deleteAccount, exchange, listProviders, logout, me, start } from './auth';
import { cron } from './cron';
import { deleteDevice, putDevice } from './devices';
import { connect, getRes, putRes, ticket } from './live';
import { createMap, deleteMap, listMaps, putMap, readMap } from './maps';
import { type Env, err } from './util';

export type { Env } from './util';
export { MapRoom } from './room';

export default {
  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(req.url);
    if (!url.pathname.startsWith('/api/')) return moved(url, env) ?? env.ASSETS.fetch(req);
    try {
      return await route(req, url, env, ctx);
    } catch (e) {
      console.error('api', url.pathname, e);
      return err(503, 'unavailable');
    }
  },
  scheduled(_c: ScheduledController, env: Env, ctx: ExecutionContext) {
    ctx.waitUntil(cron(env));
  },
} satisfies ExportedHandler<Env>;

/** wrangler.jsonc의 run_worker_first에도 같은 목록이 있어야 한다(없으면 자산이 먼저 나간다) */
const pages = new Set(['/', '/download', '/privacy', '/app/']);

/** 옛 주소의 페이지 → 새 주소. /api와 자산은 그대로 둔다(설치된 앱·이미 열린 탭이 쓴다). ?stay=1은 옛 주소의 브라우저에 남은 백업을 꺼내는 입구 */
function moved(url: URL, env: Env): Response | null {
  if (!env.OLD_HOST || url.hostname !== env.OLD_HOST || !pages.has(url.pathname) || url.searchParams.get('stay') === '1') return null;
  return new Response(null, { status: 302, headers: { location: `${env.AUTH_ORIGIN}${url.pathname}${url.search}`, 'cache-control': 'no-store' } });
}

async function route(req: Request, url: URL, env: Env, ctx: ExecutionContext): Promise<Response> {
  const p = url.pathname;
  const m = req.method;
  // 로그인 입구는 Bearer 검사 앞(로그인 전 요청). Apple 콜백은 교차 사이트 form POST
  if (p === '/api/auth/providers' && m === 'GET') return listProviders(env);
  if (p === '/api/auth/exchange' && m === 'POST') return exchange(req, env);
  if (p === '/api/auth/apple/notify' && m === 'POST') return appleNotify(req, env, ctx);
  const ap = /^\/api\/auth\/([a-z0-9]+)\/(start|callback)$/.exec(p);
  if (ap?.[2] === 'start' && m === 'GET') return start(req, url, ap[1], env);
  if (ap?.[2] === 'callback' && (m === 'GET' || m === 'POST')) return callback(req, url, ap[1], env);
  const live = env.LIVE === 'true';
  // 실시간 연결은 Bearer 대신 입장권(브라우저 WebSocket은 헤더를 못 붙인다)
  const lv = /^\/api\/maps\/([0-9a-f-]{36})\/live$/.exec(p)?.[1];
  if (lv && m === 'GET') return live ? connect(req, url, lv, env) : err(404, 'route');

  const a = await auth(req, env);
  if (!a) return err(401, 'auth');
  if (p === '/api/auth/logout' && m === 'POST') return logout(a, env);
  if (p === '/api/me' && m === 'GET') return me(a, env);
  if (p === '/api/me' && m === 'DELETE') return deleteAccount(a, env, ctx);
  if (p === '/api/devices' && m === 'PUT') return putDevice(req, a, env, ctx);
  if (p === '/api/devices' && m === 'DELETE') return deleteDevice(req, a, env);
  if (p === '/api/maps' && m === 'GET') return listMaps(a, env);
  if (p === '/api/maps' && m === 'POST') return createMap(req, url, a, env, ctx);
  const tk = /^\/api\/maps\/([0-9a-f-]{36})\/ticket$/.exec(p)?.[1];
  if (tk && m === 'POST') return live ? ticket(tk, a, env) : err(404, 'route');
  const rs = /^\/api\/maps\/([0-9a-f-]{36})\/res\/([^/]+)$/.exec(p);
  if (rs && m === 'PUT') return putRes(req, rs[1], rs[2], a, env);
  if (rs && m === 'GET') return getRes(rs[1], rs[2], a, env);
  const id = /^\/api\/maps\/([0-9a-f-]{36})$/.exec(p)?.[1];
  if (!id) return err(404, 'route');
  return switchMap(m, req, id, a.userId, env, ctx);
}

function switchMap(m: string, req: Request, id: string, userId: string, env: Env, ctx: ExecutionContext): Promise<Response> | Response {
  switch (m) {
    case 'HEAD':
      return readMap(id, userId, env, false);
    case 'GET':
      return readMap(id, userId, env, true);
    case 'PUT':
      return putMap(req, id, userId, env);
    case 'DELETE':
      return deleteMap(id, userId, env, ctx);
    default:
      return err(405, 'method');
  }
}
