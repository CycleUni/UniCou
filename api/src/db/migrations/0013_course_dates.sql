-- How a course's dates are set (SDD §22.71): 'term' (a school term of its region, as before), 'range' (start and end
-- picked by hand, kept in term_starts_at / term_ends_at) or 'open' (no end; archived after a year without activity).
-- Expand only: a constant default, no rewrite; the previous release ignores the column and reads the same bounds.
ALTER TABLE courses ADD COLUMN date_mode TEXT NOT NULL DEFAULT 'term' CHECK (date_mode IN ('term', 'range', 'open'));
-- The daily run's candidates (lifecycle.archiveInactiveCourses): only courses in use without an end are in it.
CREATE INDEX ix_courses_open_idle ON courses (updated_at) WHERE date_mode = 'open' AND archived_at IS NULL AND deleted_at IS NULL;
