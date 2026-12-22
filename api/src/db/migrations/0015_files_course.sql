-- Every upload ticket sums the course's files for the quota (services/files/uploads.ts assertUploadQuota), and deleting a course
-- lists them; no index led with course_id, so both read the whole table. status is in the key because the quota filters on it.
CREATE INDEX ix_files_course ON files (course_id, status);
