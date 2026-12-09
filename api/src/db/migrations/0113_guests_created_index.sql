-- Cleanup (jobs/cleanup.ts) deletes public-play guests that never answered after GUEST_RETENTION; it scans by join time.
-- Additive only: safe to apply before the new Worker is deployed.
CREATE INDEX ix_guests_created ON guests (created_at);
