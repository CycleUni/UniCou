-- UniCou migration 0014 — scored exams and grading (SDD §8.3 submissions / responses, §9.2 EXAM; T-EXAM-01～06).
-- Scores, order_seed, points and explanation_file_id exist since 0003. This adds:
--  * responses.grade_rev — optimistic lock of manual grading (PATCH /responses/{rid}/grade). It is separate from
--    responses.rev, which is the DO answer revision summed by the flush verify statement (§10.3.5): a grade must
--    never change that sum, or a re-open racing a grade write could never verify.
--  * ix_resp_sub — per-submission score recomputation after grading and at settle.

ALTER TABLE responses ADD COLUMN grade_rev INTEGER NOT NULL DEFAULT 0 CHECK (grade_rev >= 0);
CREATE INDEX ix_resp_sub ON responses (submission_id);
