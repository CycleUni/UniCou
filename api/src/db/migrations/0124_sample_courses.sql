-- SDD §22.44: a sample course a teacher made with one tap. It holds no students and can be deleted with one tap.
ALTER TABLE courses ADD COLUMN is_sample INTEGER NOT NULL DEFAULT 0 CHECK (is_sample IN (0, 1));
