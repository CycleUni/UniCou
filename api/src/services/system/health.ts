/** GET /health probes (SDD §9.2 系統). Routes must not touch db directly (SDD §5.1). */
import { sql } from 'drizzle-orm';
import { createDb } from '../../db';
import type { Env } from '../../env';

/** One round trip to D1; rejects when D1 is unreachable. */
export async function pingD1(env: Env): Promise<void> {
  await createDb(env.UNICOU_DB).get(sql`SELECT 1`);
}
