-- 0229: a publication rhythm "every working day" (Founder ruling 19 Dec 2026: "set it to daily (working days)", for the
-- UAE's bulletin, which MoET has published daily since 7 Dec 2026). The value alone: a new enum value cannot be used in
-- the transaction that adds it, so the rhythm itself is set in 0230.
ALTER TYPE watch.frequency ADD VALUE IF NOT EXISTS 'working_days';
