import { DurableObject } from 'cloudflare:workers';

/**
 * Where the OAuth library keeps grants, tokens (hashes only) and pending consents, in place of the KV namespace it expects.
 * KV allows 1,000 writes a day for the WHOLE account on Workers Free, and UniAuth counts failed sign-ins there. Starting
 * a connection writes before anyone has signed in, so one address could have used that up in minutes and disturbed signing in everywhere.
 * One SQLite object also makes codes and consent handles really single use: KV is eventually consistent.
 */

/**
 * Mostly written before anyone has signed in: a redirect to CycleUni, a consent page shown, a second redirect for administrators (two or
 * three per connection), and the last good copy of a client's
 * metadata document (the library carries on when that one is refused).
 */
const ANONYMOUS_PREFIXES = ['transaction:', 'cimd:'];
/**
 * How many of those a day. The free plan's rows written are shared with UniCou's live classes, so a flood must end here: new
 * connections then wait until the next day (UTC), and existing ones go on.
 */
export const ANONYMOUS_PER_DAY = 5000;
const DAY = 86_400_000;
const SWEEP_EVERY = 3_600_000;
const LIST_MAX = 1000;

export interface ListPage {
  keys: { name: string }[];
  list_complete: boolean;
  cursor?: string;
}

export class OAuthStore extends DurableObject {
  private readonly sql = this.ctx.storage.sql;
  private alarmScheduled = false;

  constructor(ctx: DurableObjectState, env: unknown) {
    super(ctx, env as Cloudflare.Env);
    // WITHOUT ROWID and no index on expires_at: every write is one row. The hourly sweep scans, and reads are plentiful.
    this.sql.exec('CREATE TABLE IF NOT EXISTS entries (key TEXT PRIMARY KEY, value TEXT NOT NULL, expires_at INTEGER) WITHOUT ROWID');
    this.sql.exec('CREATE TABLE IF NOT EXISTS anonymous_writes (day INTEGER PRIMARY KEY, n INTEGER NOT NULL)');
  }

  get(key: string): string | null {
    const [row] = this.sql
      .exec<{ value: string }>('SELECT value FROM entries WHERE key = ? AND (expires_at IS NULL OR expires_at > ?)', key, Date.now())
      .toArray();
    return row?.value ?? null;
  }

  /** False when today's anonymous writes are used up; nothing is stored then. */
  async put(key: string, value: string, expiresAt: number | null): Promise<boolean> {
    // A refresh that was under way while its connection was ended must not write it back (connections.ts). Dropped, not refused.
    const owner = /^(?:grant|token):([^:]+:[^:]+)/.exec(key)?.[1];
    if (owner !== undefined && this.get(`ended:${owner}`) !== null) return true;
    if (ANONYMOUS_PREFIXES.some((prefix) => key.startsWith(prefix)) && !this.spendAnonymous()) return false;
    this.sql.exec(
      'INSERT INTO entries (key, value, expires_at) VALUES (?, ?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value, expires_at = excluded.expires_at',
      key,
      value,
      expiresAt,
    );
    if (expiresAt !== null && !this.alarmScheduled) {
      if ((await this.ctx.storage.getAlarm()) === null) await this.ctx.storage.setAlarm(Date.now() + SWEEP_EVERY);
      this.alarmScheduled = true;
    }
    return true;
  }

  delete(key: string): void {
    this.sql.exec('DELETE FROM entries WHERE key = ?', key);
  }

  list(prefix: string, limit: number, after: string): ListPage {
    const max = Math.min(Math.max(1, limit), LIST_MAX);
    const nowMs = Date.now();
    let names: string[];
    if (prefix.length === 0) {
      names = this.sql
        .exec<{ key: string }>(
          'SELECT key FROM entries WHERE key > ? AND (expires_at IS NULL OR expires_at > ?) ORDER BY key LIMIT ?',
          after,
          nowMs,
          max + 1,
        )
        .toArray()
        .map((r) => r.key);
    } else {
      const lastChar = prefix.charCodeAt(prefix.length - 1);
      const upper = lastChar < 0xffff ? prefix.slice(0, -1) + String.fromCharCode(lastChar + 1) : null;
      names = (
        upper !== null
          ? this.sql.exec<{ key: string }>(
              'SELECT key FROM entries WHERE key > ? AND key >= ? AND key < ? AND (expires_at IS NULL OR expires_at > ?) ORDER BY key LIMIT ?',
              after,
              prefix,
              upper,
              nowMs,
              max + 1,
            )
          : // substr, not LIKE: a key may hold % or _.
            this.sql.exec<{ key: string }>(
              'SELECT key FROM entries WHERE key > ? AND key >= ? AND substr(key, 1, ?) = ? AND (expires_at IS NULL OR expires_at > ?) ORDER BY key LIMIT ?',
              after,
              prefix,
              prefix.length,
              prefix,
              nowMs,
              max + 1,
            )
      )
        .toArray()
        .map((r) => r.key);
    }
    const keys = names.slice(0, max);
    const last = keys.at(-1);
    return {
      keys: keys.map((name) => ({ name })),
      list_complete: names.length <= max,
      ...(names.length > max && last !== undefined ? { cursor: last } : {}),
    };
  }

  override async alarm(): Promise<void> {
    this.alarmScheduled = false;
    this.sql.exec('DELETE FROM entries WHERE expires_at <= ?', Date.now());
    const [left] = this.sql.exec('SELECT 1 FROM entries WHERE expires_at IS NOT NULL LIMIT 1').toArray();
    if (left) {
      await this.ctx.storage.setAlarm(Date.now() + SWEEP_EVERY);
      this.alarmScheduled = true;
    }
  }

  private spendAnonymous(): boolean {
    const day = Math.floor(Date.now() / DAY);
    const [row] = this.sql.exec<{ n: number }>('SELECT n FROM anonymous_writes WHERE day = ?', day).toArray();
    if ((row?.n ?? 0) >= ANONYMOUS_PER_DAY) return false;
    if (!row) this.sql.exec('DELETE FROM anonymous_writes');
    this.sql.exec('INSERT INTO anonymous_writes (day, n) VALUES (?, 1) ON CONFLICT (day) DO UPDATE SET n = n + 1', day);
    return true;
  }
}

export class StoreFull extends Error {
  override name = 'StoreFull';
}

/** The part of KVNamespace the OAuth library uses, on the object above. */
export function kvOn(namespace: DurableObjectNamespace<OAuthStore>): KVNamespace {
  const store = namespace.get(namespace.idFromName('oauth'));
  const kv = {
    async get(key: string, options?: 'text' | 'json' | { type?: 'text' | 'json' }): Promise<unknown> {
      const value = await store.get(key);
      const type = typeof options === 'string' ? options : options?.type;
      return value !== null && type === 'json' ? (JSON.parse(value) as unknown) : value;
    },
    async put(key: string, value: string, options: { expiration?: number; expirationTtl?: number } = {}): Promise<void> {
      const { expiration, expirationTtl } = options;
      const expiresAt =
        expirationTtl !== undefined ? Date.now() + expirationTtl * 1000 : expiration !== undefined ? expiration * 1000 : null;
      if (!(await store.put(key, value, expiresAt))) throw new StoreFull();
    },
    async delete(key: string): Promise<void> {
      await store.delete(key);
    },
    async list(options: { prefix?: string | null; limit?: number | null; cursor?: string | null } = {}) {
      return store.list(options.prefix ?? '', options.limit ?? LIST_MAX, options.cursor ?? '');
    },
  };
  return kv as unknown as KVNamespace;
}
