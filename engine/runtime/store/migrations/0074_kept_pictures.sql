-- ORCH-832: a picture FERB showed the owner (owner.show_image, or a question's picture) that he asked or implied to
-- keep, or kept with its Keep. Its bytes are a file of its own in FERB's data (pictures/<id>, owner-only), never in
-- this database; a row says only which picture it is, its type and size, and the turn (request) and task it came
-- from, so it goes when that turn is deleted (data.delete) or its temporary chat ends.
CREATE TABLE IF NOT EXISTS kept_pictures (
    id          TEXT PRIMARY KEY,
    request_id  TEXT NOT NULL DEFAULT '',
    task_id     TEXT NOT NULL DEFAULT '',
    approval_id TEXT,
    mime        TEXT NOT NULL,
    size        INTEGER NOT NULL,
    kept_at     TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS kept_pictures_request ON kept_pictures(request_id);
