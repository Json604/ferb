-- APP-1182 (owner, 2026-12-04): History's search on the Mac, by words and meaning, newest first in batches. One row a
-- root task holds what History shows of it, redacted by code as tasks.list shows it (its name, what he asked, what came
-- back), never raw text. A row's rowid is the instant its task was asked (microseconds since 1970, one more on a tie),
-- so "newest first" is the index's own order and a batch's cursor is a rowid. Filled by code (ferb-supervisor
-- flow/history.rs): every task a write touches is marked, and the marks are read before a search and in the background.
-- The tasks table's own triggers go with it if a later migration rebuilds it (as 0064 did): that one makes them again.
CREATE VIRTUAL TABLE IF NOT EXISTS task_search USING fts5(task UNINDEXED, text,
    tokenize="unicode61 remove_diacritics 2");
INSERT INTO task_search(task_search, rank) VALUES('secure-delete', 1);
-- Which row holds which task (its rowid kept from its first index, so the order never moves).
CREATE TABLE IF NOT EXISTS task_search_docs (
    task TEXT PRIMARY KEY,
    doc  INTEGER NOT NULL UNIQUE
);
-- The root tasks whose shown words may have changed since they were indexed (a task asked or changed, its result, its
-- name), read and emptied by the index's catch-up.
-- A mark is added only where none is (never through a conflict clause: the write that fires a trigger imposes its own
-- conflict handling on the trigger's statements, so an upsert's ABORT would refuse the write itself).
CREATE TABLE IF NOT EXISTS task_search_dirty (task TEXT PRIMARY KEY);
CREATE TRIGGER IF NOT EXISTS task_search_task_added AFTER INSERT ON tasks WHEN new.parent_id IS NULL BEGIN
    INSERT INTO task_search_dirty SELECT new.id WHERE NOT EXISTS (SELECT 1 FROM task_search_dirty WHERE task = new.id);
END;
CREATE TRIGGER IF NOT EXISTS task_search_task_changed AFTER UPDATE ON tasks WHEN new.parent_id IS NULL BEGIN
    INSERT INTO task_search_dirty SELECT new.id WHERE NOT EXISTS (SELECT 1 FROM task_search_dirty WHERE task = new.id);
END;
CREATE TRIGGER IF NOT EXISTS task_search_result_added AFTER INSERT ON task_results BEGIN
    INSERT INTO task_search_dirty SELECT new.task_id WHERE NOT EXISTS (SELECT 1 FROM task_search_dirty WHERE task = new.task_id);
END;
CREATE TRIGGER IF NOT EXISTS task_search_result_changed AFTER UPDATE ON task_results BEGIN
    INSERT INTO task_search_dirty SELECT new.task_id WHERE NOT EXISTS (SELECT 1 FROM task_search_dirty WHERE task = new.task_id);
END;
CREATE TRIGGER IF NOT EXISTS task_search_name_added AFTER INSERT ON task_result_names BEGIN
    INSERT INTO task_search_dirty SELECT new.task_id WHERE NOT EXISTS (SELECT 1 FROM task_search_dirty WHERE task = new.task_id);
END;
CREATE TRIGGER IF NOT EXISTS task_search_name_changed AFTER UPDATE ON task_result_names BEGIN
    INSERT INTO task_search_dirty SELECT new.task_id WHERE NOT EXISTS (SELECT 1 FROM task_search_dirty WHERE task = new.task_id);
END;
CREATE TRIGGER IF NOT EXISTS task_search_context_added AFTER INSERT ON task_context BEGIN
    INSERT INTO task_search_dirty SELECT new.task_id WHERE NOT EXISTS (SELECT 1 FROM task_search_dirty WHERE task = new.task_id);
END;
CREATE TRIGGER IF NOT EXISTS task_search_context_changed AFTER UPDATE ON task_context BEGIN
    INSERT INTO task_search_dirty SELECT new.task_id WHERE NOT EXISTS (SELECT 1 FROM task_search_dirty WHERE task = new.task_id);
END;
-- A task that goes (a deleted turn, a temporary chat's end) takes its index copy along.
CREATE TRIGGER IF NOT EXISTS task_search_task_gone AFTER DELETE ON tasks BEGIN
    DELETE FROM task_search WHERE rowid IN (SELECT doc FROM task_search_docs WHERE task = old.id);
    DELETE FROM task_search_docs WHERE task = old.id;
    DELETE FROM task_search_dirty WHERE task = old.id;
END;
-- Every root task FERB already has is indexed once, by the catch-up.
INSERT OR IGNORE INTO task_search_dirty SELECT id FROM tasks WHERE parent_id IS NULL;
-- APP-1183 (owner, 2026-12-04): each site's own icon, fetched once by code for a host a task's result cards name, at
-- most 64 pixels a side as PNG; `png` NULL when the site had no icon FERB could use (`why`), asked again after a while.
CREATE TABLE IF NOT EXISTS site_icons (
    host TEXT PRIMARY KEY,
    png  BLOB,
    at   TEXT NOT NULL,
    why  TEXT NOT NULL DEFAULT ''
);
