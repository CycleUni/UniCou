-- Slides with live questions, the PDF minimal version (SDD §22.51.3). Own tables: a deck is page images the
-- teacher's browser rendered (never the PDF itself), in R2 under slides/<course>/<deck>/<page>.
--   bytes     the sizes declared when the deck was created: what the course quota counts
--   ready_at  set when the last page arrived; a deck that never got there is removed after a day
CREATE TABLE slide_decks (
  id                  TEXT PRIMARY KEY NOT NULL,
  course_id           TEXT NOT NULL REFERENCES courses (id),
  title               TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  page_count          INTEGER NOT NULL CHECK (page_count >= 1),
  bytes               INTEGER NOT NULL CHECK (bytes >= 1),
  rights_confirmed_at INTEGER NOT NULL,
  created_at          INTEGER NOT NULL,
  ready_at            INTEGER
);
CREATE INDEX ix_slide_decks_course ON slide_decks (course_id, created_at);

CREATE TABLE slide_pages (
  deck_id      TEXT NOT NULL REFERENCES slide_decks (id),
  page_no      INTEGER NOT NULL CHECK (page_no >= 1),
  content_type TEXT NOT NULL CHECK (content_type IN ('image/webp', 'image/jpeg')),
  size_bytes   INTEGER NOT NULL CHECK (size_bytes >= 1),
  uploaded     INTEGER NOT NULL DEFAULT 0 CHECK (uploaded IN (0, 1)),
  PRIMARY KEY (deck_id, page_no)
);

-- Which page a question was asked on. The question itself is an ordinary activity in the question bank.
CREATE TABLE slide_questions (
  activity_id TEXT PRIMARY KEY NOT NULL,
  deck_id     TEXT NOT NULL REFERENCES slide_decks (id),
  page_no     INTEGER NOT NULL,
  created_at  INTEGER NOT NULL
);
CREATE INDEX ix_slide_questions_deck ON slide_questions (deck_id, page_no);
