/** Drizzle tables of migration 0022_ai_changes.sql (docs/11-mcp-server.md §8), kept out of schema.ts like the other independent modules. */
import { sql } from 'drizzle-orm';
import { index, jsonb, pgTable, primaryKey, text, timestamp } from 'drizzle-orm/pg-core';
import type { ChangeCheck, ChangeRequest, McpTarget } from '../mcp/rules/types';
import { courses, users } from './schema';

type Fields = Record<string, unknown>;

export const aiChanges = pgTable(
  'ai_changes',
  {
    id: text('id').primaryKey(),
    actorId: text('actor_id')
      .notNull()
      .references(() => users.id, { onDelete: 'cascade' }),
    courseId: text('course_id').references(() => courses.id, { onDelete: 'cascade' }),
    target: text('target').$type<McpTarget>().notNull(),
    targetId: text('target_id'),
    parentId: text('parent_id'),
    action: text('action', { enum: ['create', 'edit', 'delete'] }).notNull(),
    title: text('title').notNull().default(''),
    before: jsonb('before_json').$type<Fields>(),
    after: jsonb('after_json').$type<Fields>(),
    undo: jsonb('undo_json').$type<ChangeRequest>(),
    check: jsonb('check_json').$type<ChangeCheck>(),
    undoneAt: timestamp('undone_at', { withTimezone: true, mode: 'date' }),
    undoneBy: text('undone_by'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }).notNull(),
  },
  (t) => [
    index('ix_ai_changes_course')
      .on(t.courseId, t.createdAt.desc())
      .where(sql`${t.courseId} IS NOT NULL`),
    index('ix_ai_changes_actor').on(t.actorId, t.createdAt.desc()),
    index('ix_ai_changes_created').on(t.createdAt),
  ],
);

export const aiChangeDismissals = pgTable(
  'ai_change_dismissals',
  {
    userId: text('user_id')
      .notNull()
      .references(() => users.id, { onDelete: 'cascade' }),
    courseId: text('course_id').notNull().default(''),
    target: text('target').$type<McpTarget>().notNull(),
    dismissedUntil: timestamp('dismissed_until', { withTimezone: true, mode: 'date' }).notNull(),
  },
  (t) => [primaryKey({ columns: [t.userId, t.courseId, t.target] })],
);
