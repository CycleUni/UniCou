import { applyD1Migrations, type D1Migration } from 'cloudflare:test';
import { env } from 'cloudflare:workers';

declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Cloudflare {
    interface Env {
      TEST_MIGRATIONS: D1Migration[];
    }
  }
}

// Idempotent: applyD1Migrations skips migrations already recorded in d1_migrations.
await applyD1Migrations(env.UNICOU_DB, env.TEST_MIGRATIONS);

// No test may reach the network: outbound calls (Turnstile, Mailjet, FCM) must be mocked explicitly.
import { setOutboundFetch } from '../../src/lib/http';
setOutboundFetch((input) =>
  Promise.reject(new Error(`unmocked outbound fetch in test: ${String(input instanceof Request ? input.url : input)}`)),
);
