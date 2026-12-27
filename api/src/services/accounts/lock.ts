/**
 * One deletion or merge of an account at a time. Both write most tables that name the account, each in an order of its own, so without
 * this one of the two could fail. A lock of their own and not the account's row: a teacher application, an expired invitation and a
 * join by code write other rows before that one, and taking it first would turn their order around.
 */
import { sql, type SQL } from 'drizzle-orm';

/** First statement of the batch that deletes the account. */
export const lockAccount = (id: string): SQL => sql`SELECT pg_advisory_xact_lock(hashtextextended(${`account:${id}`}::text, 0))`;

/** First statements of the batch that merges the two, in one order for every merge. */
export const lockAccounts = (a: string, b: string): SQL[] => [a, b].sort().map(lockAccount);
