-- Course terms by region and the automatic archive of ended terms (SDD §22.62). Additive only: plain columns, no
-- SQLite-only syntax, so the same statements work on Postgres.
-- A region is a preset term calendar (services/courses/terms.ts): tw, hk, cn, jp, kr, us, au, uk. NULL = not set.
ALTER TABLE schools ADD COLUMN term_region TEXT;
-- The teacher's last pick, used for their next course before the school's.
ALTER TABLE users ADD COLUMN term_region TEXT;
-- The course's own copy: its region and its term's bounds (ms), set whenever its term is. NULL bounds = a term string
-- that names no term (a school's own spelling the region doesn't read): never hidden from timetables, never archived.
ALTER TABLE courses ADD COLUMN term_region TEXT;
ALTER TABLE courses ADD COLUMN term_starts_at INTEGER;
ALTER TABLE courses ADD COLUMN term_ends_at INTEGER;
-- 0 once the teacher took the course out of the archive after its term ended; back to 1 when it moves to a new term.
ALTER TABLE courses ADD COLUMN auto_archive INTEGER NOT NULL DEFAULT 1;
