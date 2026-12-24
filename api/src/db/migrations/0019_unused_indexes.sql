-- Indexes no statement in src/ can use (nothing filters on them): each only costs a write per row and room in the free plan's 0.5 GB.
DROP INDEX IF EXISTS ix_ar_flag;
DROP INDEX IF EXISTS ix_exam_windows_starts;
