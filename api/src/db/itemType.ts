import { sql } from 'drizzle-orm';
import { activityItems } from './schema';
import type { ItemType } from '../durable-objects/live/policies/questionTypes';

/** A question's type as the API knows it: `ext_type` for the newer types, else `type` (migration 0132). */
export const itemType = sql<ItemType>`coalesce(${activityItems.extType}, ${activityItems.type})`;
