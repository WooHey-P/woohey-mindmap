import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { cloudflareTest, readD1Migrations } from '@cloudflare/vitest-plugin';
import { defineConfig } from 'vitest/config';

export default defineConfig(async () => {
  const migrations = await readD1Migrations(path.join(import.meta.dirname, 'migrations'));
  const opsDir = path.join(import.meta.dirname, 'test/fixtures/ops'); // 앱 mindmap_core와 공용 벡터
  const vectors = readdirSync(opsDir).filter((f) => f.endsWith('.json')).sort().flatMap((f) => JSON.parse(readFileSync(path.join(opsDir, f), 'utf8')));
  // 로컬 .dev.vars의 실제 로그인 비밀값이 테스트에 섞이지 않게 비운다(테스트는 가짜 값을 직접 준다)
  const noSecrets = Object.fromEntries(['GOOGLE_CLIENT_ID', 'GOOGLE_CLIENT_SECRET', 'APPLE_TEAM_ID', 'APPLE_SERVICES_ID', 'APPLE_KEY_ID', 'APPLE_PRIVATE_KEY', 'AUTH_ENC_KEYS', 'AUTH_ENC_KEY_ID'].map((k) => [k, '']));
  return {
    plugins: [
      cloudflareTest({
        wrangler: { configPath: './wrangler.jsonc' },
        miniflare: { bindings: { ...noSecrets, TEST_MIGRATIONS: migrations, AUTH_DEV: 'true', PUSH_MODE: 'log', LIVE: 'true', OPS_VECTORS: JSON.stringify(vectors), PLAN_WHMIND: readFileSync(path.join(import.meta.dirname, 'test/fixtures/plan.whmind')).toString('base64') } },
      }),
    ],
    test: { setupFiles: ['./test/apply-migrations.ts'] },
  };
});
