-- UniCou migration 0011 — optional Idempotency-Key for POST /courses/{cid}/quick (SDD §9.2, T-QST-07).
-- The key and the request body hash live in activities.settings_json ({"idem_key","idem_hash"}); this
-- partial unique index makes a retried one-tap create resolve to the same activity, even under a race.

CREATE UNIQUE INDEX ux_act_quick_idem ON activities (created_by, json_extract(settings_json, '$.idem_key'))
  WHERE kind = 'quick' AND json_extract(settings_json, '$.idem_key') IS NOT NULL;
