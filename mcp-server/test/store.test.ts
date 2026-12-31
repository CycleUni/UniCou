import { runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it, vi } from 'vitest';
import { ANONYMOUS_PER_DAY, kvOn, type OAuthStore } from '../src/store';
import { authorizeUrl, client, env, pkcePair, REDIRECT, RESOURCE, send } from './helpers/flow';

const kv = kvOn(env.OAUTH_STORE);
const stub = () => env.OAUTH_STORE.get(env.OAUTH_STORE.idFromName('oauth'));
const inStore = <T>(fn: (sql: SqlStorage) => T) => runInDurableObject<OAuthStore, T>(stub(), (_, state) => fn(state.storage.sql));
const spend = (n: number) =>
  inStore((sql) => {
    sql.exec('INSERT OR REPLACE INTO anonymous_writes (day, n) VALUES (?, ?)', Math.floor(Date.now() / 86_400_000), n);
  });

describe('the store behind the OAuth library', () => {
  it('reads back text and JSON, replaces, and deletes', async () => {
    expect(await kv.get('a')).toBeNull();
    await kv.put('a', '{"x":1}');
    expect(await kv.get('a')).toBe('{"x":1}');
    expect(await kv.get('a', { type: 'json' })).toEqual({ x: 1 });
    await kv.put('a', '2');
    expect(await kv.get('a')).toBe('2');
    await kv.delete('a');
    expect(await kv.get('a')).toBeNull();
  });

  it('writes nothing back for a connection that was ended', async () => {
    await kv.put('ended:u1:g1', '1', { expirationTtl: 60 });
    for (const key of ['grant:u1:g1', 'token:u1:g1:t']) {
      await kv.put(key, '{}');
      expect(await kv.get(key)).toBeNull();
    }
    await kv.put('grant:u1:g2', '{}');
    expect(await kv.get('grant:u1:g2')).toBe('{}');
  });

  it('forgets what has expired, and the sweep removes it', async () => {
    await kv.put('ttl', 'v', { expirationTtl: 60 });
    await kv.put('at', 'v', { expiration: Math.floor(Date.now() / 1000) + 60 });
    await kv.put('stays', 'v');
    expect(await kv.get('ttl')).toBe('v');
    await inStore((sql) => {
      sql.exec("UPDATE entries SET expires_at = 1 WHERE key IN ('ttl', 'at')");
    });
    expect(await kv.get('ttl')).toBeNull();
    expect((await kv.list({ prefix: 'at' })).keys).toEqual([]);
    expect(await runDurableObjectAlarm(stub())).toBe(true);
    expect(await inStore((sql) => sql.exec("SELECT key FROM entries WHERE key IN ('ttl', 'at', 'stays')").toArray())).toEqual([
      { key: 'stays' },
    ]);
  });

  it('lists by prefix, page by page, and takes % and _ literally', async () => {
    for (const key of ['p_1', 'p_2', 'p_3', 'px1', 'q']) await kv.put(key, 'v');
    const first = await kv.list({ prefix: 'p_', limit: 2 });
    expect(first.keys.map((k) => k.name)).toEqual(['p_1', 'p_2']);
    expect(first.list_complete).toBe(false);
    const rest = await kv.list({ prefix: 'p_', limit: 2, cursor: first.list_complete ? '' : first.cursor });
    expect(rest.keys.map((k) => k.name)).toEqual(['p_3']);
    expect(rest.list_complete).toBe(true);
  });

  it('stops new connections, and only those, when the anonymous writes of the day are used up', async () => {
    vi.spyOn(console, 'log').mockImplementation(() => undefined);
    const clientId = await client();
    const { challenge } = await pkcePair();
    const url = authorizeUrl({
      response_type: 'code',
      client_id: clientId,
      redirect_uri: REDIRECT,
      state: 's',
      code_challenge: challenge,
      code_challenge_method: 'S256',
      resource: RESOURCE,
      scope: 'student:read',
    });
    await spend(ANONYMOUS_PER_DAY - 1);
    expect((await send(url)).status).toBe(303);
    expect((await send(url)).status).toBe(503);
    await expect(kv.put('cimd:v2:x', 'v', { expirationTtl: 60 })).rejects.toThrow();
    // Tokens and grants of people who have signed in are not held up.
    await kv.put('token:u:g:t', 'v', { expirationTtl: 60 });
    expect(await kv.get('token:u:g:t')).toBe('v');
    // Yesterday's count does not matter today.
    await inStore((sql) => {
      sql.exec('UPDATE anonymous_writes SET day = day - 1');
    });
    expect((await send(url)).status).toBe(303);
  });
});
