-- Until when the person may have a Home live socket open (SDD §22.10): set when one connects, at most once per half a
-- connection lifetime. CourseLive nudges only these members' UserLive, instead of a Durable Object call per member
-- for every attendance sheet or activity that opens or closes. NULL = never. Additive only.
ALTER TABLE users ADD COLUMN home_live_until INTEGER;
