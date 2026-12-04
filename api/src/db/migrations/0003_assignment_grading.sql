-- Assignment grading (T-HW-03 作業評分, S-HW-02 查看作業成績; SDD §22.25).

-- Optional full marks; NULL keeps the assignment ungraded (平時成績 counts it as submitted / not submitted).
ALTER TABLE assignments ADD COLUMN max_score REAL CHECK (max_score IS NULL OR (max_score > 0 AND max_score <= 1000));
-- Students see their score and feedback only once staff release them (as exams' `revealed`).
ALTER TABLE assignments ADD COLUMN scores_released INTEGER NOT NULL DEFAULT 0 CHECK (scores_released IN (0, 1));

-- One grade per submission; a resubmission keeps it (graded_at < submitted_at tells staff to look again).
ALTER TABLE assignment_submissions ADD COLUMN score REAL CHECK (score IS NULL OR score >= 0);
ALTER TABLE assignment_submissions ADD COLUMN feedback TEXT NOT NULL DEFAULT '' CHECK (length(feedback) <= 2000);
ALTER TABLE assignment_submissions ADD COLUMN graded_by TEXT REFERENCES users (id);
ALTER TABLE assignment_submissions ADD COLUMN graded_at INTEGER;
