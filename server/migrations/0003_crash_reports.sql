-- Add crash reports to an existing Reelshelf D1 database.
CREATE TABLE IF NOT EXISTS crash_reports (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  occurred_at INTEGER NOT NULL,
  app_version TEXT NOT NULL DEFAULT '',
  platform TEXT NOT NULL DEFAULT '',
  device TEXT NOT NULL DEFAULT '',
  kind TEXT NOT NULL DEFAULT '',
  message TEXT NOT NULL DEFAULT '',
  stack TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS crash_reports_user ON crash_reports(user_id, created_at);
