-- Ordering questions (SDD §22.59). 0132's ext_type CHECK only allows 'hotspot' and 'numeric', and SQLite cannot widen a
-- CHECK without rebuilding the table (which would cascade into item_options). Types added from here on are named in
-- ext_kind instead (still type = 'text', definition in spec_json); the API checks the value.
-- Additive only: safe to apply before the new Worker is deployed.
ALTER TABLE activity_items ADD COLUMN ext_kind TEXT CHECK (ext_kind IS NULL OR length(ext_kind) BETWEEN 1 AND 32);
