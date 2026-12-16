-- Versions of the read-through cache (SDD §12.1): one row per namespace (`course:<cid>`, `user-courses:<uid>`,
-- `school-periods`). A bump is one upsert for any number of namespaces, so a roster import of 1000 students is one
-- statement, not 1000 KV writes. No row = version 0. Additive only.
CREATE TABLE cache_versions (
  ns      TEXT PRIMARY KEY NOT NULL,
  version INTEGER NOT NULL DEFAULT 0
);
