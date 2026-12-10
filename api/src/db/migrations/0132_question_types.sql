-- New question types (SDD §22.53.2, §22.53.3). activity_items.type keeps its CHECK (single / multi / text / image):
-- rebuilding the table would cascade into item_options. A newer type is stored as type = 'text' with the real one in
-- ext_type, and its definition (including the answer key, never sent to students before reveal) in spec_json.
-- Additive only: safe to apply before the new Worker is deployed.
ALTER TABLE activity_items ADD COLUMN ext_type TEXT CHECK (ext_type IS NULL OR ext_type IN ('hotspot', 'numeric'));
ALTER TABLE activity_items ADD COLUMN spec_json TEXT CHECK (spec_json IS NULL OR length(spec_json) <= 8000);
