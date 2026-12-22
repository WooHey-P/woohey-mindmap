declare namespace Cloudflare {
  interface Env {
    DB: D1Database;
    MAPS: R2Bucket;
    ASSETS: Fetcher;
    FREE_MAPS: string;
    MAX_MAP_BYTES: string;
    AUTH_ORIGIN: string;
    AUTH_DEV?: string;
    PUSH_MODE?: string;
    FCM_SA?: string;
    PLAN_WHMIND: string;
    OPS_VECTORS: string;
    ROOMS: DurableObjectNamespace<import('../src/room').MapRoom>;
    LIVE?: string;
    TEST_MIGRATIONS: import('cloudflare:test').D1Migration[];
  }
}
