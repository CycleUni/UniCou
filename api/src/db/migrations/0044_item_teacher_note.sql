SET LOCAL lock_timeout = '5s';
-- A question's marking reference (SDD 22.56.1): what the file it was imported from said about the answer and UniCou has no field
-- for. Course staff only. NULL in every row that is there already, and in those the previous Worker writes. NOT VALID as in 0039:
-- there is nothing to check.
ALTER TABLE activity_items
  ADD COLUMN teacher_note TEXT,
  ADD CONSTRAINT activity_items_teacher_note_check CHECK (length(teacher_note) BETWEEN 1 AND 2000) NOT VALID;
