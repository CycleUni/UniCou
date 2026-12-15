/** SEB test helpers: what a student's SEB gets from their own launch link (docs/05-seb-api.md §2.5). */
import { expect } from 'vitest';
import { call } from './app';
import { readSebFile } from '../../src/services/seb/file';
import { configKeyOf } from '../../src/services/seb/keys';

/** The settings file behind a student's launch link: its Config Key (the only one the gate takes from them) and start URL. */
export async function launchKey(aid: string, headers: Record<string, string>): Promise<{ key: string; start: string }> {
  const res = await call('POST', `/activities/${aid}/seb/launch`, { headers });
  expect(res.status).toBe(200);
  const l = await res.json<{ download_url: string }>();
  const file = await call('GET', `/seb/config/${l.download_url.split('/').pop() as string}`, { browser: false });
  const { settings } = await readSebFile(new Uint8Array(await file.arrayBuffer()));
  return { key: await configKeyOf(settings), start: settings.startURL as string };
}
