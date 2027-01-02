-- Version 4.1.6: the server remembers when each row last changed, so a device only asks for what is new.
-- Run this ONCE, and only on a server that was set up before 4.1.6. New servers get these columns from schema.sql.
ALTER TABLE wishlist ADD COLUMN changed_at INTEGER NOT NULL DEFAULT 0;
ALTER TABLE watched ADD COLUMN changed_at INTEGER NOT NULL DEFAULT 0;
ALTER TABLE profiles ADD COLUMN changed_at INTEGER NOT NULL DEFAULT 0;
CREATE INDEX IF NOT EXISTS wishlist_changed ON wishlist(user_id, changed_at);
CREATE INDEX IF NOT EXISTS watched_changed ON watched(user_id, changed_at);
