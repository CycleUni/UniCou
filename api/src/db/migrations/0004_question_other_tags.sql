-- Single-choice "Other" with a free answer (T-QST-13) and question tags (T-QST-14 import, groundwork for T-QST-16; SDD §22.27).

-- Single-choice items may offer an "Other" choice the student fills in (answer_json `{options: [], other}`).
ALTER TABLE activity_items ADD COLUMN allow_other INTEGER NOT NULL DEFAULT 0 CHECK (allow_other IN (0, 1));

-- Free tags of a question as a JSON array of strings (NULL = none); set by the editor and the question import.
ALTER TABLE activities ADD COLUMN tags_json TEXT CHECK (tags_json IS NULL OR length(tags_json) <= 1000);
