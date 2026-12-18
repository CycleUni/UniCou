import { sql } from 'drizzle-orm';
import { activityItems } from './schema';
import type { ItemType } from '../durable-objects/live/policies/questionTypes';

/** A question's type as the API knows it: `ext_kind` / `ext_type` for the newer types, else `type` (migrations 0001_init.sql). */
export const itemType = sql<ItemType>`coalesce(${activityItems.extKind}, ${activityItems.extType}, ${activityItems.type})`;
