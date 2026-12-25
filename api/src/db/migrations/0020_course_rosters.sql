-- The class list staff chose to keep (SDD §22.89): student number, name and group of people who may not have joined yet, so a
-- later comparison needs no file. One per course, replaced as a whole. When it stops being valid is worked out from the course
-- when it is read (services/roster/savedRoster.ts), so archiving a course or moving its end date needs no write here.
-- Expand only: a new table the previous release does not know.
CREATE TABLE course_rosters (
  course_id TEXT PRIMARY KEY REFERENCES courses (id),
  rows JSONB NOT NULL,
  saved_at TIMESTAMPTZ NOT NULL
);
