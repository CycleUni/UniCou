-- Idempotency-Key for REST create endpoints: the stored answer of a create, kept 24 h (the daily cleanup deletes expired rows).
-- `status` / `response` are NULL while the first request is still running. Expand only: a new table nothing else reads.
CREATE TABLE idempotency_keys (
  user_id TEXT NOT NULL,
  key TEXT NOT NULL,
  request_hash TEXT NOT NULL,
  status SMALLINT,
  response JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (user_id, key)
);
CREATE INDEX ix_idempotency_keys_expires ON idempotency_keys (expires_at);
