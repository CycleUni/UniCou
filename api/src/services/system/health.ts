/** GET /health probes (SDD §9.2 系統). Routes must not touch db directly (SDD §5.1). */
import { sql } from 'drizzle-orm';
import { createDb } from '../../db';
import type { Env } from '../../env';

/** One round trip to the database; rejects when it is unreachable. */
export async function pingD1(env: Env): Promise<void> {
  await createDb(env.UNICOU_DB).execute(sql`SELECT 1`);
}
