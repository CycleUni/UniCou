-- Links handed in for an assignment, alone or beside files (SDD §22.101): a JSON array of https URLs, in order.
-- A submission of links only has no file: file_id is NULL then (it references files, so it cannot be empty). The previous release reads such
-- a row as "not handed in" and may still write over it; it never writes NULL itself.
ALTER TABLE assignment_submissions ADD COLUMN links_json TEXT NOT NULL DEFAULT '[]';
ALTER TABLE assignment_submissions ALTER COLUMN file_id DROP NOT NULL;
