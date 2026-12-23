-- Reelshelf private server schema (Cloudflare D1 / SQLite).
-- Apply with: npx wrangler d1 execute reelshelf --remote --file=schema.sql

-- One row per account.
CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  pw_hash TEXT NOT NULL,            -- PBKDF2 output, hex
  pw_salt TEXT NOT NULL,            -- random salt, hex
  is_admin INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);

-- Login sessions. Only a hash of the token is stored, so a database leak cannot be replayed.
CREATE TABLE IF NOT EXISTS sessions (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  device TEXT
);

-- Single-use invite codes. Only a hash of the code is stored.
CREATE TABLE IF NOT EXISTS invites (
  code_hash TEXT PRIMARY KEY,
  created_by TEXT,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  used_by TEXT,
  used_at INTEGER,
  make_admin INTEGER NOT NULL DEFAULT 0
);

-- Failed login counter used to slow down password guessing.
CREATE TABLE IF NOT EXISTS login_attempts (
  key TEXT PRIMARY KEY,
  fails INTEGER NOT NULL,
  locked_until INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL
);

-- Profile settings (display name, region, link sources) stored as JSON.
CREATE TABLE IF NOT EXISTS profiles (
  user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  data TEXT NOT NULL DEFAULT '{}',
  share_sources INTEGER NOT NULL DEFAULT 0,   -- 1 = friends may copy my link sources
  updated_at INTEGER NOT NULL DEFAULT 0
);

-- Wishlist. Deleted rows stay as tombstones so other devices learn about the delete.
CREATE TABLE IF NOT EXISTS wishlist (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  uid TEXT NOT NULL,
  title TEXT NOT NULL,
  year INTEGER,
  status TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, uid)
);

-- Watched flags, keyed by title (not by file) so they follow the user to other devices.
CREATE TABLE IF NOT EXISTS watched (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  key TEXT NOT NULL,
  watched INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, key)
);

-- What is on each desktop, as a list the web app can show (replaced whole by the desktop app).
CREATE TABLE IF NOT EXISTS library_snapshots (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  device_id TEXT NOT NULL,
  device_name TEXT NOT NULL,
  data TEXT NOT NULL,
  item_count INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, device_id)
);

-- AniList link (one per user). The token lets the server read and update that user's anime list.
CREATE TABLE IF NOT EXISTS anilist(
  user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  anilist_user_id INTEGER NOT NULL,
  name TEXT NOT NULL,
  token TEXT NOT NULL,
  connected_at INTEGER NOT NULL
);
