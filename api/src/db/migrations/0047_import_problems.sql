SET LOCAL lock_timeout = '5s';
-- The rows of an import that have a problem, in order: the console reads them page by page for its CSV (SDD §22.117).
-- Expand only: one index.

CREATE INDEX ix_import_rows_errors ON import_rows (run_id, n) WHERE action = 'error';
