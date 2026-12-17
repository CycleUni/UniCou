import { d1 } from '../pg';
/** SECRET_KEY rotation (SDD §22.46): secrets sealed under the old key stay readable and move to the new one. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { openSealed, openSecret, sealSecret } from '../../src/lib/crypto';
import { ROSTER_TOKEN_INFO } from '../../src/services/schools/rosterSource';
import { SSO_SECRET_INFO } from '../../src/services/schools/sso';
import { PROCTOR_PASSWORD_INFO } from '../../src/services/seb/settings';

const OLD = 'old-secret-key-0123456789abcdef-0123456789abcdef';
const db = d1;

describe('SECRET_KEY rotation', () => {
  it('opens secrets sealed under SECRET_KEY_PREVIOUS and re-seals them under SECRET_KEY', async () => {
    const school = crypto.randomUUID();
    const t = Date.now();
    await db.batch([
      db.prepare(`INSERT INTO schools (id, name, created_at, updated_at) VALUES (?, ?, ?, ?)`).bind(school, school, t, t),
      db
        .prepare(
          `INSERT INTO school_sso (school_id, enabled, authorization_endpoint, token_endpoint, client_id, client_secret_sealed, updated_at)
           VALUES (?, 1, 'https://id.example.edu/a', 'https://id.example.edu/t', 'c', ?, ?)`,
        )
        .bind(school, await sealSecret(OLD, SSO_SECRET_INFO, 'sso-secret'), t),
      db
        .prepare(
          `INSERT INTO school_roster_sources (school_id, enabled, url, token_sealed, term, updated_at) VALUES (?, 0, 'https://sis.example.edu', ?, '115-1', ?)`,
        )
        .bind(school, await sealSecret(OLD, ROSTER_TOKEN_INFO, 'api-token'), t),
    ]);
    const sealed = async () =>
      (await db
        .prepare(
          `SELECT s.client_secret_sealed AS sso, r.token_sealed AS token FROM school_sso s JOIN school_roster_sources r USING (school_id) WHERE school_id = ?`,
        )
        .bind(school)
        .first<{ sso: string; token: string }>()) ?? { sso: '', token: '' };
    const rotating = { ...env, SECRET_KEY_PREVIOUS: OLD };

    // Before any re-sealing: readable only with the old key at hand.
    const before = await sealed();
    expect(await openSealed(env, SSO_SECRET_INFO, before.sso)).toBeNull();
    expect(await openSealed(rotating, SSO_SECRET_INFO, before.sso)).toEqual({ plaintext: 'sso-secret', previous: true });
    // Without SECRET_KEY_PREVIOUS the job leaves them alone.
    expect((await cleanup(env)).secretsResealed).toBe(0);
    expect(await sealed()).toEqual(before);

    expect((await cleanup(rotating)).secretsResealed).toBe(2);
    const after = await sealed();
    expect(await openSecret(env.SECRET_KEY ?? '', SSO_SECRET_INFO, after.sso)).toBe('sso-secret');
    expect(await openSecret(env.SECRET_KEY ?? '', ROSTER_TOKEN_INFO, after.token)).toBe('api-token');
    expect((await cleanup(rotating)).secretsResealed).toBe(0);
  });
});

describe('SECRET_KEY rotation: SEB proctor passwords', () => {
  it('re-seals an exam’s proctor password under the new key', async () => {
    const aid = crypto.randomUUID();
    await db
      .prepare(
        `INSERT INTO seb_settings (activity_id, mode, verify, proctor_password_sealed, updated_by, updated_at) VALUES (?, 'required', 'config_key', ?, 'u', 1)`,
      )
      .bind(aid, await sealSecret(OLD, PROCTOR_PASSWORD_INFO, 'Room-204!'))
      .run();
    expect((await cleanup({ ...env, SECRET_KEY_PREVIOUS: OLD })).secretsResealed).toBe(1);
    const row = await db
      .prepare(`SELECT proctor_password_sealed AS s FROM seb_settings WHERE activity_id = ?`)
      .bind(aid)
      .first<{ s: string }>();
    expect(await openSecret(env.SECRET_KEY ?? '', PROCTOR_PASSWORD_INFO, row?.s ?? '')).toBe('Room-204!');
  });
});
