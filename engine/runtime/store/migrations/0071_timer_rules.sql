-- ORCH-795 (the owner, 2026-12-02: "repeats only remind"): a reminder that repeats keeps its rule (a schedule rule's
-- JSON: repeat, at, weekday, every_minutes, tz, when_active) beside its timer. When it fires, code books the next one
-- and moves the rule to it, in one transaction; no model runs for it. A cancelled reminder keeps its row and is never
-- booked again. The row goes with its timer (STORE-404's retention deletes timers; the rows cascade).
CREATE TABLE IF NOT EXISTS timer_rules (
    timer_id  TEXT PRIMARY KEY REFERENCES timers(id) ON DELETE CASCADE,
    rule_json TEXT NOT NULL
);
