/**
 * The CourseLive storage schema version: a hash of every DDL string and added column, so it changes by itself
 * whenever one of them does. The constructor runs the (idempotent but not free) DDL and the column pragmas only when
 * `meta.schema_v` differs; a woken object whose schema is current starts with one read.
 */
import { SCHEMA } from './store';
import { EXAM_DRAFT_SCHEMA } from './units/examDraft';
import { PEER_SCHEMA } from './units/peerStore';
import { FEEDBACK_SCHEMA } from './units/feedback';
import { SCHEMA as PULSE_SCHEMA } from './units/pulse';
import { QA_SCHEMA } from './units/qa';
import { EXAM_COLUMNS_SIGNATURE } from './units/examStore';

function fnv1a(text: string): string {
  let h = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h.toString(36);
}

export const SCHEMA_VERSION = fnv1a(
  [SCHEMA, PEER_SCHEMA, EXAM_DRAFT_SCHEMA, FEEDBACK_SCHEMA, PULSE_SCHEMA, QA_SCHEMA, EXAM_COLUMNS_SIGNATURE].join('\u0000'),
);

/** True when this object's storage was last migrated by the current code. A brand-new object has no meta table yet: false. */
export function schemaIsCurrent(sql: SqlStorage): boolean {
  try {
    return sql.exec<{ v: string }>(`SELECT v FROM meta WHERE k = 'schema_v'`).toArray()[0]?.v === SCHEMA_VERSION;
  } catch {
    return false;
  }
}
