-- Parts of an exam or a question set (SDD §22.96): the heading of the part a question belongs to. A part is a run of consecutive
-- questions with the same heading; NULL = the question stands outside any part.
-- Expand only: a nullable column, which the previous release neither reads nor writes.
ALTER TABLE activity_items ADD COLUMN section TEXT CHECK (section IS NULL OR length(section) BETWEEN 1 AND 100);
