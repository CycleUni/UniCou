/**
 * Every test file starts from the migrated seed. Clients opened outside a request (tests calling services directly) are closed after
 * each test: each test is its own I/O context. The database itself is created by test/global-setup.ts.
 */
import { afterEach } from 'vitest';
import { closeUnscoped } from '../../src/db';
import { d1 } from '../pg';
import { resetAuthBreaker } from '../../src/lib/uniauthCall';

await d1.exec(`SELECT test_support.restore('test_seed')`);

// No test may reach the network: outbound calls (Turnstile, FCM) must be mocked explicitly.
import { setOutboundFetch } from '../../src/lib/http';
setOutboundFetch((input) =>
  Promise.reject(new Error(`unmocked outbound fetch in test: ${String(input instanceof Request ? input.url : input)}`)),
);

afterEach(async () => {
  resetAuthBreaker();
  await closeUnscoped();
});

// drizzle wraps a driver error ("Failed query: …") and keeps the real reason in `cause`: show it wherever an error is logged as text.
// eslint-disable-next-line @typescript-eslint/unbound-method -- called with .call(this) below
const errorToString = Error.prototype.toString;
Error.prototype.toString = function (this: Error) {
  const cause = this.cause;
  const query = (this as { query?: unknown }).query;
  const text = typeof query === 'string' ? ` [query: ${query.replace(/\s+/g, ' ').slice(0, 1500)}]` : '';
  return (cause instanceof Error ? `${errorToString.call(this)} [cause: ${cause.message}]` : errorToString.call(this)) + text;
};
