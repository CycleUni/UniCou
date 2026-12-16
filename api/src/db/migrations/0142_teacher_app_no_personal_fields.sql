-- Teacher applications collect nothing the applicant types in any more (SDD §22.33): the owner asked to stop
-- collecting personal details. The reviewer sees the account's own name and email and the chosen school; the unit /
-- title and the free-text note go, and the values already stored are erased with the columns.
-- Not additive: a Worker older than this migration still reads these columns (GET /me, the application endpoints), so
-- deploy with `npm run deploy` (migrate, then deploy at once) and do not roll the Worker back past it.
ALTER TABLE teacher_applications DROP COLUMN unit_title;
ALTER TABLE teacher_applications DROP COLUMN note;
