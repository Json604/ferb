-- DMN-626 (APP-1192, AV-G13): when a reminder or a timer was cancelled, beside its row, so its card can say
-- "Cancelled at 10:39 AM" after a restart too. Written by the store's one cancel; a row cancelled before this
-- migration has none. The row goes with its timer (STORE-404's retention deletes timers; the rows cascade).
CREATE TABLE IF NOT EXISTS timer_cancels (
    timer_id     TEXT PRIMARY KEY REFERENCES timers(id) ON DELETE CASCADE,
    cancelled_at TEXT NOT NULL
);
