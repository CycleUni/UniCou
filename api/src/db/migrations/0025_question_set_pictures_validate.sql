-- Checks the rows from before 0024 against files_purpose_check. A file of its own: a transaction keeps its locks to the end, and
-- this scan needs only SHARE UPDATE EXCLUSIVE, so reads and writes of files go on meanwhile. Changes nothing any release reads.
ALTER TABLE files VALIDATE CONSTRAINT files_purpose_check;
