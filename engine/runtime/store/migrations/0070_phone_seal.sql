-- Security audit 2026-11-29, A3 (the owner: "AGREE TO ALL"): a paired phone's row is sealed. The daemon keeps, per row,
-- a keyed hash of what makes the pairing (its row id, link identity, keys, account, app-lock mark, pairing time and
-- removal) under a key held in FERB's Keychain item for the phone link, which only FERB's own signed programs can read.
-- A row whose seal is missing or doesn't match is no paired phone: any program running as the owner can write this
-- database, but not the key. Rows paired before this migration are sealed once, when the daemon first reads the key.
ALTER TABLE phone_devices ADD COLUMN seal TEXT;
