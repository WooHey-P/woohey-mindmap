import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { cloudflareTest, readD1Migrations } from '@cloudflare/vitest-plugin';
import { defineConfig } from 'vitest/config';

export default defineConfig(async () => {
  const migrations = await readD1Migrations(path.join(import.meta.dirname, 'migrations'));
  const opsDir = path.join(import.meta.dirname, 'test/fixtures/ops'); // 앱 mindmap_core와 공용 벡터
  const vectors = readdirSync(opsDir).filter((f) => f.endsWith('.json')).sort().flatMap((f) => JSON.parse(readFileSync(path.join(opsDir, f), 'utf8')));
  return {
    plugins: [
      cloudflareTest({
        wrangler: { configPath: './wrangler.jsonc' },
        miniflare: { bindings: { TEST_MIGRATIONS: migrations, MAIL_MODE: 'log', PUSH_MODE: 'log', LIVE: 'true', OPS_VECTORS: JSON.stringify(vectors), PLAN_WHMIND: readFileSync(path.join(import.meta.dirname, 'test/fixtures/plan.whmind')).toString('base64') } },
      }),
    ],
    test: { setupFiles: ['./test/apply-migrations.ts'] },
  };
});
