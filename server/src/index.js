// Reelshelf private server: a Cloudflare Worker backed by a D1 (SQLite) database.
// It handles invite-only sign-up, login, and per-user sync of profile, wishlist and watched flags.
// No third-party packages are used, only what Workers provide (WebCrypto, fetch, D1).

// ---------- Settings ----------
const PBKDF2_ITERATIONS = 100000; // the most Workers allows; a long password matters more
const SESSION_DAYS = 60;
const MAX_BODY_CHARS = 262144;
const LOCK_MINUTES = 15;
const USER_FAIL_LIMIT = 5; // failed logins per username before a lock
const IP_FAIL_LIMIT = 20; // failed attempts per address before a lock
const MAX_WISHLIST_PER_SYNC = 100; // D1 allows few queries per request, so the app syncs in chunks
const MAX_WATCHED_PER_SYNC = 400;
const MAX_SOURCES = 50;
const PASSWORD_MIN = 12; // length beats complexity rules; no "must contain a symbol" nonsense
const PASSWORD_MAX = 200;
const MAX_LIBRARY_ITEMS = 5000; // titles one device may publish for the web app's list
const MAX_LIBRARY_DEVICES = 10;
const MAX_DOWNLOADS = 100; // downloads one phone may report
const DOWNLOAD_STATUSES = ['fetchingInfo', 'downloading', 'queued', 'waiting', 'paused', 'seeding', 'completed', 'error'];
const MAX_LIBRARY_JSON = 900000; // stays well under D1's 2 MB row limit
const STATUSES = ['wanted', 'downloading', 'downloaded'];
// Invite codes skip look-alike characters (0/O, 1/I/L).
const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

// ---------- Small helpers ----------
const now = () => Date.now();
const enc = new TextEncoder();

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}

// Throwing an ApiError anywhere in a handler turns into a JSON error response.
class ApiError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}
const fail = (status, message) => {
  throw new ApiError(status, message);
};

const toHex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');
const fromHex = (hex) => new Uint8Array(hex.match(/../g).map((h) => parseInt(h, 16)));

async function sha256Hex(text) {
  return toHex(await crypto.subtle.digest('SHA-256', enc.encode(text)));
}

// Compare two strings without stopping at the first difference.
function safeEqual(a, b) {
  const x = enc.encode(String(a));
  const y = enc.encode(String(b));
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

async function hashPassword(password, saltHex) {
  const key = await crypto.subtle.importKey('raw', enc.encode(password), 'PBKDF2', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits(
    { name: 'PBKDF2', hash: 'SHA-256', salt: fromHex(saltHex), iterations: PBKDF2_ITERATIONS },
    key,
    256,
  );
  return toHex(bits);
}

function randomHex(bytes) {
  return toHex(crypto.getRandomValues(new Uint8Array(bytes)));
}

// Session tokens: 32 random bytes as URL-safe text.
function newToken() {
  const b = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...b)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

// Invite code like "K7QM-2XPA-9TDW-HC4E".
function newInviteCode() {
  let out = '';
  while (out.length < 16) {
    const b = crypto.getRandomValues(new Uint8Array(32));
    for (const v of b) {
      if (v < 248 && out.length < 16) out += CODE_ALPHABET[v % 31]; // 248 = 31 * 8, so no modulo bias
    }
  }
  return out.match(/.{4}/g).join('-');
}
const normalizeCode = (code) => String(code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');

// Friend codes only create connections; they never grant account access.
function newFriendCode() {
  let out = '';
  while (out.length < 12) {
    const bytes = crypto.getRandomValues(new Uint8Array(24));
    for (const value of bytes) {
      if (value < 248 && out.length < 12) out += CODE_ALPHABET[value % 31];
    }
  }
  return out.match(/.{4}/g).join('-');
}

async function readJson(request) {
  const text = await request.text();
  if (text.length > MAX_BODY_CHARS) fail(413, 'Request is too large');
  try {
    const value = JSON.parse(text || '{}');
    if (value === null || typeof value !== 'object' || Array.isArray(value)) fail(400, 'Expected a JSON object');
    return value;
  } catch (e) {
    if (e instanceof ApiError) throw e;
    return fail(400, 'Body is not valid JSON');
  }
}

const isInt = (v) => Number.isInteger(v);

// ---------- Validation ----------
function cleanUsername(v) {
  const name = String(v ?? '').trim();
  if (!/^[A-Za-z0-9_.-]{3,32}$/.test(name)) fail(400, 'Username must be 3 to 32 letters, digits, dot, dash or underscore');
  return name;
}

// Passwords seen in almost every leaked list that are long enough to pass the length rule.
const COMMON_PASSWORDS = new Set([
  'passwordpassword', 'password1234', 'password12345', 'password123456', 'passw0rd1234', 'qwertyuiop12', 'qwertyuiopas',
  'qwertyuiop123', 'qwertyuiopasdfghjkl', '123456789012', '1234567890123', '12345678901234', '123456789abc',
  'abcdefghijkl', 'abcdefghijklmnop', 'iloveyou1234', 'iloveyouiloveyou', 'letmeinletmein', 'welcome12345', 'welcome123456',
  'administrator', 'administrator1', 'changemechangeme', 'trustno1trustno1', 'footballfootball', 'monkeymonkey12',
]);

// Rules follow NIST SP 800-63B / OWASP: a minimum length, a generous maximum, no composition rules,
// no common or username-based passwords. Breached passwords are checked separately (see isBreached).
function cleanPassword(v, username = '') {
  const pw = String(v ?? '');
  if (pw.length < PASSWORD_MIN || pw.length > PASSWORD_MAX) fail(400, `Password must be ${PASSWORD_MIN} to ${PASSWORD_MAX} characters`);
  const lower = pw.toLowerCase();
  if (username.length >= 4 && lower.includes(username.toLowerCase())) fail(400, 'Password must not contain your username');
  if (new Set(lower).size < 5) fail(400, 'Password is too repetitive');
  if (COMMON_PASSWORDS.has(lower.replace(/[^a-z0-9]/g, ''))) fail(400, 'That password is too common. Choose another');
  return pw;
}

// Asks Have I Been Pwned whether the password is in known breaches. Only the first 5 characters of the
// password's SHA-1 leave the server (k-anonymity), never the password. If the service cannot be reached
// the check is skipped rather than blocking sign-up. Set PWNED_CHECK = "off" to disable it.
async function isBreached(env, password) {
  if (String(env.PWNED_CHECK ?? '').toLowerCase() === 'off') return false;
  try {
    const sha1 = toHex(await crypto.subtle.digest('SHA-1', enc.encode(password))).toUpperCase();
    const res = await fetch(`https://api.pwnedpasswords.com/range/${sha1.slice(0, 5)}`, {
      headers: { 'Add-Padding': 'true' },
      signal: AbortSignal.timeout(2500),
    });
    if (!res.ok) return false;
    const suffix = sha1.slice(5);
    for (const line of (await res.text()).split('\n')) {
      const [hash, count] = line.trim().split(':');
      if (hash === suffix && Number(count) > 0) return true; // padded decoys have a count of 0
    }
  } catch {
    // network trouble: fail open
  }
  return false;
}

async function checkNewPassword(env, v, username) {
  const pw = cleanPassword(v, username);
  if (await isBreached(env, pw)) fail(400, 'That password has appeared in a data breach. Choose another');
  return pw;
}

// A link source is a site search URL with {title} where the movie name goes.
function cleanSource(s) {
  if (!s || typeof s !== 'object') return null;
  const name = String(s.name ?? '').trim().slice(0, 60);
  const url = String(s.url ?? '').trim();
  const id = String(s.id ?? '').slice(0, 64);
  if (!name || !id || url.length > 500 || !(url.includes('{title}') || url.includes('{title_plus}'))) return null;
  let parsed;
  try {
    parsed = new URL(
      url.replaceAll('{title}', 'x').replaceAll('{title_plus}', 'x').replaceAll('{year}', '2000').replaceAll('{region}', 'us'),
    );
  } catch {
    return null;
  }
  // Only web links: never javascript:, file:, magnet: and so on.
  if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') return null;
  return { id, name, url };
}

// A linked site (Download, Watch Movie/Series, Watch Anime) is the id of one of the person's Link sources.
// An id that is not in the list of sources is dropped.
function cleanSite(id, sources) {
  const v = String(id ?? '').slice(0, 64);
  return sources.some((s) => s.id === v) ? v : '';
}

// Group keys of titles the user hides from friends, same shape the apps use ("movie:the matrix:1999", "tv:lucifer").
const MAX_HIDDEN = 1000;

function cleanProfileData(d) {
  const data = d && typeof d === 'object' ? d : {};
  const sites = data.sites && typeof data.sites === 'object' ? data.sites : {};
  const hidden = (Array.isArray(data.hidden) ? data.hidden : []).slice(0, MAX_HIDDEN)
    .map((k) => String(k).slice(0, 200)).filter((k) => /^(movie|tv):/.test(k));
  const sources = (Array.isArray(data.sources) ? data.sources : []).slice(0, MAX_SOURCES).map(cleanSource).filter(Boolean);
  const region = /^[A-Za-z]{2}$/.test(String(data.region ?? '')) ? String(data.region).toUpperCase() : 'US';
  return {
    displayName: String(data.displayName ?? '').trim().slice(0, 40), region, sources,
    sites: { download: cleanSite(sites.download, sources), watch: cleanSite(sites.watch, sources), anime: cleanSite(sites.anime, sources) },
    anilistUser: /^[A-Za-z0-9_]{2,20}$/.test(String(data.anilistUser ?? '')) ? String(data.anilistUser) : '', // public AniList name, shared by all devices
    shareLibrary: data.shareLibrary === true, // friends on this server may view my library (titles only)
    hidden,
  };
}

// ---------- Login throttle ----------
async function isLocked(env, keys) {
  for (const key of keys) {
    const row = await env.DB.prepare('SELECT locked_until FROM login_attempts WHERE key = ?').bind(key).first();
    if (row && row.locked_until > now()) return true;
  }
  return false;
}

async function recordFailure(env, key, limit) {
  const t = now();
  const stale = t - LOCK_MINUTES * 60000;
  await env.DB.prepare(
    `INSERT INTO login_attempts(key, fails, locked_until, updated_at) VALUES(?, 1, 0, ?)
     ON CONFLICT(key) DO UPDATE SET
       fails = CASE WHEN updated_at < ? THEN 1 ELSE fails + 1 END,
       updated_at = ?`,
  ).bind(key, t, stale, t).run();
  const row = await env.DB.prepare('SELECT fails FROM login_attempts WHERE key = ?').bind(key).first();
  if (row && row.fails >= limit) {
    await env.DB.prepare('UPDATE login_attempts SET fails = 0, locked_until = ? WHERE key = ?')
      .bind(t + LOCK_MINUTES * 60000, key).run();
  }
}

const clearFailures = (env, key) => env.DB.prepare('DELETE FROM login_attempts WHERE key = ?').bind(key).run();

// ---------- Sessions ----------
async function createSession(env, userId, device) {
  const token = newToken();
  const t = now();
  await env.DB.prepare('DELETE FROM sessions WHERE expires_at < ?').bind(t).run(); // tidy old rows
  await env.DB.prepare('INSERT INTO sessions(token_hash, user_id, created_at, expires_at, device) VALUES(?,?,?,?,?)')
    .bind(await sha256Hex(token), userId, t, t + SESSION_DAYS * 86400000, String(device ?? '').slice(0, 60)).run();
  return token;
}

async function authenticate(request, env) {
  const header = request.headers.get('Authorization') || '';
  if (!header.startsWith('Bearer ')) fail(401, 'Please sign in');
  const tokenHash = await sha256Hex(header.slice(7).trim());
  const row = await env.DB.prepare(
    `SELECT u.id, u.username, u.is_admin FROM sessions s JOIN users u ON u.id = s.user_id
     WHERE s.token_hash = ? AND s.expires_at > ?`,
  ).bind(tokenHash, now()).first();
  if (!row) fail(401, 'Please sign in');
  return { id: row.id, username: row.username, isAdmin: !!row.is_admin, tokenHash };
}

// ---------- Handlers ----------
async function signup(request, env) {
  const body = await readJson(request);
  const username = cleanUsername(body.username);
  const password = await checkNewPassword(env, body.password, username);
  const code = normalizeCode(body.inviteCode);
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const ipKey = `signup-ip:${ip}`;

  if (await isLocked(env, [ipKey])) fail(429, 'Too many attempts. Try again later.');

  const userCount = (await env.DB.prepare('SELECT COUNT(*) AS n FROM users').first()).n;
  let makeAdmin = 0;
  let codeHash = null;
  let invitedBy = null; // who made the invite; they become the new account's friend

  if (userCount === 0) {
    // Nobody exists yet: the secret BOOTSTRAP_CODE creates the first (admin) account.
    const bootstrap = normalizeCode(env.BOOTSTRAP_CODE);
    if (!bootstrap || !safeEqual(code, bootstrap)) {
      await recordFailure(env, ipKey, IP_FAIL_LIMIT);
      fail(403, 'Invalid or expired invite code');
    }
    makeAdmin = 1;
  } else {
    codeHash = await sha256Hex(code);
    const invite = await env.DB.prepare('SELECT make_admin, created_by FROM invites WHERE code_hash = ? AND used_by IS NULL AND expires_at > ?')
      .bind(codeHash, now()).first();
    if (!invite) {
      await recordFailure(env, ipKey, IP_FAIL_LIMIT);
      fail(403, 'Invalid or expired invite code');
    }
    makeAdmin = invite.make_admin;
    invitedBy = invite.created_by;
  }

  if (await env.DB.prepare('SELECT 1 AS x FROM users WHERE username = ?').bind(username).first()) {
    fail(409, 'That username is not available');
  }

  const id = crypto.randomUUID();
  const t = now();

  // Claim the invite first. If two people race for one code, only one UPDATE changes a row.
  if (codeHash) {
    const claim = await env.DB.prepare('UPDATE invites SET used_by = ?, used_at = ? WHERE code_hash = ? AND used_by IS NULL AND expires_at > ?')
      .bind(id, t, codeHash, t).run();
    if (claim.meta.changes !== 1) fail(403, 'Invalid or expired invite code');
  }

  const salt = randomHex(16);
  try {
    const statements = [
      env.DB.prepare('INSERT INTO users(id, username, pw_hash, pw_salt, is_admin, created_at) VALUES(?,?,?,?,?,?)')
        .bind(id, username, await hashPassword(password, salt), salt, makeAdmin, t),
      env.DB.prepare('INSERT INTO profiles(user_id, data, share_sources, updated_at) VALUES(?, ?, 0, 0)').bind(id, '{}'),
    ];
    if (invitedBy) {
      // The inviter and the new account are friends straight away, in both directions (one row
      // covers both). Selecting from users skips this if the inviter has since deleted their account.
      const [a, b] = [invitedBy, id].sort();
      statements.push(env.DB.prepare(
        'INSERT OR IGNORE INTO friendships(user_a, user_b, created_at) SELECT ?, ?, ? FROM users WHERE id = ?',
      ).bind(a, b, t, invitedBy));
    }
    await env.DB.batch(statements);
  } catch (e) {
    // Release the invite so the code is not wasted, then report the clash.
    if (codeHash) await env.DB.prepare('UPDATE invites SET used_by = NULL, used_at = NULL WHERE code_hash = ?').bind(codeHash).run();
    fail(409, 'That username is not available');
  }

  const token = await createSession(env, id, body.device);
  return json({ token, user: { id, username, isAdmin: !!makeAdmin } }, 201);
}

async function login(request, env) {
  const body = await readJson(request);
  const username = String(body.username ?? '').trim();
  const password = String(body.password ?? '');
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const userKey = `user:${username.toLowerCase()}`;
  const ipKey = `login-ip:${ip}`;

  if (await isLocked(env, [userKey, ipKey])) fail(429, 'Too many attempts. Try again in 15 minutes.');

  const user = username.length <= 32
    ? await env.DB.prepare('SELECT id, username, pw_hash, pw_salt, is_admin FROM users WHERE username = ?').bind(username).first()
    : null;

  // Always do one password hash, even for unknown names, so timing does not reveal who exists.
  const candidate = await hashPassword(password.slice(0, 200), user ? user.pw_salt : '00'.repeat(16));
  if (!user || !safeEqual(candidate, user.pw_hash)) {
    await recordFailure(env, userKey, USER_FAIL_LIMIT);
    await recordFailure(env, ipKey, IP_FAIL_LIMIT);
    fail(401, 'Wrong username or password');
  }

  await clearFailures(env, userKey);
  const token = await createSession(env, user.id, body.device);
  return json({ token, user: { id: user.id, username: user.username, isAdmin: !!user.is_admin } });
}

async function logout(request, env) {
  const me = await authenticate(request, env);
  await env.DB.prepare('DELETE FROM sessions WHERE token_hash = ?').bind(me.tokenHash).run();
  return json({ ok: true });
}

// Change the password. Needs the current password (so a stolen session alone cannot take over the account),
// counts wrong guesses toward the same lockout as login, ends every session on every device, and
// returns a fresh token for the device that made the change.
async function changePassword(request, env) {
  const me = await authenticate(request, env);
  const body = await readJson(request);
  const current = String(body.currentPassword ?? '').slice(0, PASSWORD_MAX);
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const userKey = `user:${me.username.toLowerCase()}`;
  const ipKey = `login-ip:${ip}`;
  if (await isLocked(env, [userKey, ipKey])) fail(429, 'Too many attempts. Try again in 15 minutes.');

  const user = await env.DB.prepare('SELECT pw_hash, pw_salt FROM users WHERE id = ?').bind(me.id).first();
  const candidate = await hashPassword(current, user.pw_salt);
  if (!safeEqual(candidate, user.pw_hash)) {
    await recordFailure(env, userKey, USER_FAIL_LIMIT);
    await recordFailure(env, ipKey, IP_FAIL_LIMIT);
    fail(403, 'The current password is wrong'); // 403, not 401: the app must not sign the user out for a typo
  }
  const next = await checkNewPassword(env, body.newPassword, me.username);
  if (next === current) fail(400, 'Choose a password different from the current one');

  const salt = randomHex(16); // a new salt with every password
  await env.DB.batch([
    env.DB.prepare('UPDATE users SET pw_hash = ?, pw_salt = ? WHERE id = ?').bind(await hashPassword(next, salt), salt, me.id),
    env.DB.prepare('DELETE FROM sessions WHERE user_id = ?').bind(me.id),
  ]);
  await clearFailures(env, userKey);
  const token = await createSession(env, me.id, body.device);
  return json({ token });
}

// Checks the signed-in user's password (with the same lock-out rules as sign-in). Throws 403 when it is wrong.
async function confirmPassword(request, env, me, password) {
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const userKey = `user:${me.username.toLowerCase()}`;
  const ipKey = `login-ip:${ip}`;
  if (await isLocked(env, [userKey, ipKey])) fail(429, 'Too many attempts. Try again in 15 minutes.');
  const user = await env.DB.prepare('SELECT pw_hash, pw_salt FROM users WHERE id = ?').bind(me.id).first();
  const candidate = await hashPassword(String(password ?? '').slice(0, PASSWORD_MAX), user.pw_salt);
  if (!safeEqual(candidate, user.pw_hash)) {
    await recordFailure(env, userKey, USER_FAIL_LIMIT);
    await recordFailure(env, ipKey, IP_FAIL_LIMIT);
    fail(403, 'The password is wrong'); // 403, not 401: the app must not sign the user out for a typo
  }
  await clearFailures(env, userKey);
}

// "Download info": everything the server holds about this account, as one JSON document.
async function exportAccount(request, env) {
  const me = await authenticate(request, env);
  await confirmPassword(request, env, me, (await readJson(request)).password);
  const user = await env.DB.prepare('SELECT username, is_admin, created_at FROM users WHERE id = ?').bind(me.id).first();
  const profile = await env.DB.prepare('SELECT data, share_sources, updated_at FROM profiles WHERE user_id = ?').bind(me.id).first();
  const wishlist = await env.DB.prepare('SELECT uid, title, year, status, updated_at, deleted FROM wishlist WHERE user_id = ?').bind(me.id).all();
  const watched = await env.DB.prepare('SELECT key, watched, updated_at FROM watched WHERE user_id = ?').bind(me.id).all();
  const snaps = await env.DB.prepare('SELECT device_id, device_name, data, item_count, updated_at FROM library_snapshots WHERE user_id = ?').bind(me.id).all();
  const dls = await env.DB.prepare('SELECT device_id, device_name, data, updated_at FROM download_snapshots WHERE user_id = ?').bind(me.id).all();
  const friends = await env.DB.prepare(
    `SELECT u.username, f.created_at FROM friendships f JOIN users u ON u.id = CASE WHEN f.user_a = ? THEN f.user_b ELSE f.user_a END
     WHERE f.user_a = ? OR f.user_b = ?`,
  ).bind(me.id, me.id, me.id).all();
  const sessions = await env.DB.prepare('SELECT device, created_at, expires_at FROM sessions WHERE user_id = ?').bind(me.id).all();
  let profileData = {};
  try { profileData = JSON.parse(profile?.data ?? '{}'); } catch { /* keep empty */ }
  return json({
    exportedAt: now(),
    account: { username: user.username, isAdmin: !!user.is_admin, createdAt: user.created_at }, // never the password or its hash
    profile: { ...profileData, shareSources: !!profile?.share_sources },
    wishlist: wishlist.results,
    watched: watched.results,
    libraryDevices: snaps.results.map((s) => ({ deviceId: s.device_id, deviceName: s.device_name, itemCount: s.item_count, updatedAt: s.updated_at, items: JSON.parse(s.data || '[]') })),
    downloadStatus: dls.results.map((d) => ({ deviceId: d.device_id, deviceName: d.device_name, updatedAt: d.updated_at, items: JSON.parse(d.data || '[]') })),
    friends: friends.results,
    signedInDevices: sessions.results,
  });
}

// "Delete account": removes the account and everything stored for it. Needs the password.
async function deleteAccount(request, env) {
  const me = await authenticate(request, env);
  const body = await readJson(request);
  await confirmPassword(request, env, me, body.password);
  if (me.isAdmin) {
    // Do not leave the server with users but no admin (nobody could create invites any more).
    const others = await env.DB.prepare('SELECT COUNT(*) AS n FROM users WHERE id != ?').bind(me.id).first();
    const admins = await env.DB.prepare('SELECT COUNT(*) AS n FROM users WHERE id != ? AND is_admin = 1').bind(me.id).first();
    if (others.n > 0 && admins.n === 0) fail(409, 'You are the only admin. Make another account an admin first.');
  }
  // Listed one by one, so it does not depend on foreign keys cascading.
  await env.DB.batch([
    env.DB.prepare('DELETE FROM friendships WHERE user_a = ? OR user_b = ?').bind(me.id, me.id),
    env.DB.prepare('DELETE FROM friend_codes WHERE user_id = ?').bind(me.id),
    env.DB.prepare('DELETE FROM library_snapshots WHERE user_id = ?').bind(me.id),
    env.DB.prepare('DELETE FROM crash_reports WHERE user_id = ?').bind(me.id),
    env.DB.prepare('DELETE FROM download_snapshots WHERE user_id = ?').bind(me.id),
    env.DB.prepare('DELETE FROM watched WHERE user_id = ?').bind(me.id),
    env.DB.prepare('DELETE FROM wishlist WHERE user_id = ?').bind(me.id),
    env.DB.prepare('DELETE FROM profiles WHERE user_id = ?').bind(me.id),
    env.DB.prepare('DELETE FROM sessions WHERE user_id = ?').bind(me.id),
    env.DB.prepare('DELETE FROM users WHERE id = ?').bind(me.id),
  ]);
  return json({ ok: true });
}

async function createInvite(request, env) {
  const me = await authenticate(request, env);
  if (!me.isAdmin) fail(403, 'Only an admin can create invites');
  const body = await readJson(request);
  const days = isInt(body.days) ? Math.min(Math.max(body.days, 1), 30) : 7;
  const code = newInviteCode();
  const expiresAt = now() + days * 86400000;
  await env.DB.prepare('INSERT INTO invites(code_hash, created_by, created_at, expires_at, make_admin) VALUES(?,?,?,?,?)')
    .bind(await sha256Hex(normalizeCode(code)), me.id, now(), expiresAt, body.makeAdmin === true ? 1 : 0).run();
  return json({ code, expiresAt }, 201);
}

// ---------- Crash reports ----------
// Signed-in apps may send a crash report (only when the person turned that on or tapped Send).
// Reports hold technical details only: app version, device model, error text. Admins can read them.
const MAX_REPORTS_PER_USER = 200; // oldest ones are dropped
const MAX_REPORTS_PER_HOUR = 60;
const clip = (v, n) => String(v ?? '').slice(0, n);

async function postReport(request, env) {
  const me = await authenticate(request, env);
  const body = await readJson(request);
  const recent = await env.DB.prepare('SELECT COUNT(*) AS n FROM crash_reports WHERE user_id = ? AND created_at > ?')
    .bind(me.id, now() - 3600000).first();
  if (recent.n >= MAX_REPORTS_PER_HOUR) fail(429, 'Too many reports. Try again later.');
  const id = randomHex(8);
  await env.DB.prepare(
    'INSERT INTO crash_reports(id, user_id, created_at, occurred_at, app_version, platform, device, kind, message, stack) VALUES(?,?,?,?,?,?,?,?,?,?)',
  ).bind(
    id, me.id, now(), isInt(body.occurredAt) ? body.occurredAt : now(),
    clip(body.appVersion, 40), clip(body.platform, 80), clip(body.device, 120),
    clip(body.kind, 80), clip(body.message, 4000), clip(body.stack, 16000),
  ).run();
  // Keep only the newest reports for this person.
  await env.DB.prepare(
    'DELETE FROM crash_reports WHERE user_id = ? AND id NOT IN (SELECT id FROM crash_reports WHERE user_id = ? ORDER BY created_at DESC LIMIT ?)',
  ).bind(me.id, me.id, MAX_REPORTS_PER_USER).run();
  return json({ ok: true, id }, 201);
}

async function listReports(request, env) {
  const me = await authenticate(request, env);
  if (!me.isAdmin) fail(403, 'Only an admin can read crash reports');
  const { results } = await env.DB.prepare(
    `SELECT r.id, r.created_at, r.occurred_at, r.app_version, r.platform, r.device, r.kind, r.message, r.stack, u.username
     FROM crash_reports r JOIN users u ON u.id = r.user_id ORDER BY r.created_at DESC LIMIT 100`,
  ).all();
  return json({
    reports: results.map((r) => ({
      id: r.id, username: r.username, createdAt: r.created_at, occurredAt: r.occurred_at,
      appVersion: r.app_version, platform: r.platform, device: r.device, kind: r.kind, message: r.message, stack: r.stack,
    })),
  });
}

async function clearReports(request, env) {
  const me = await authenticate(request, env);
  if (!me.isAdmin) fail(403, 'Only an admin can clear crash reports');
  await env.DB.prepare('DELETE FROM crash_reports').run();
  return json({ ok: true });
}

// Insert rows in multi-row statements: D1 allows only 100 bound values per statement.
async function upsertRows(env, table, columns, rows, conflictCols, updatedCol) {
  if (rows.length === 0) return;
  const perStatement = Math.floor(100 / columns.length);
  const setList = columns.filter((c) => !conflictCols.includes(c)).map((c) => `${c} = excluded.${c}`).join(', ');
  const statements = [];
  for (let i = 0; i < rows.length; i += perStatement) {
    const chunk = rows.slice(i, i + perStatement);
    const placeholders = chunk.map(() => `(${columns.map(() => '?').join(',')})`).join(',');
    // The WHERE keeps the newest version: an older change from a slow device never wins.
    const sql = `INSERT INTO ${table}(${columns.join(',')}) VALUES ${placeholders}
                 ON CONFLICT(${conflictCols.join(',')}) DO UPDATE SET ${setList}
                 WHERE excluded.${updatedCol} > ${table}.${updatedCol}`;
    statements.push(env.DB.prepare(sql).bind(...chunk.flat()));
  }
  await env.DB.batch(statements);
}

async function sync(request, env) {
  const me = await authenticate(request, env);
  const body = await readJson(request);
  // Only rows that changed after `since` (the server's own clock, sent back by the last reply) are returned.
  // `pull: false` is used by all but the last call of a long upload, so the same changes are not sent twice.
  const since = isInt(body.since) ? body.since : 0;
  const pull = body.pull !== false;
  const t = now(); // every row written by this call is stamped with this server time
  const wishlistIn = Array.isArray(body.wishlist) ? body.wishlist : [];
  const watchedIn = Array.isArray(body.watched) ? body.watched : [];
  if (wishlistIn.length > MAX_WISHLIST_PER_SYNC || watchedIn.length > MAX_WATCHED_PER_SYNC) {
    fail(413, 'Send fewer items per sync');
  }

  // Check every incoming item first, so one bad item rejects the whole request cleanly.
  const wishRows = wishlistIn.map((w) => {
    const ok = w && /^[A-Za-z0-9-]{1,64}$/.test(String(w.uid)) && typeof w.title === 'string' &&
      w.title.trim().length > 0 && w.title.length <= 200 && STATUSES.includes(w.status) && isInt(w.updatedAt) &&
      (w.year === null || w.year === undefined || (isInt(w.year) && w.year >= 1888 && w.year <= 2100));
    if (!ok) fail(400, 'A wishlist item is not valid');
    return [me.id, String(w.uid), w.title.trim(), w.year ?? null, w.status, w.updatedAt, w.deleted ? 1 : 0, t];
  });
  const watchedRows = watchedIn.map((x) => {
    const ok = x && typeof x.key === 'string' && x.key.length > 0 && x.key.length <= 300 && isInt(x.updatedAt);
    if (!ok) fail(400, 'A watched item is not valid');
    // status: 0 none, 1 watched, 2 to watch, 3 watching, 4 re-watch. Older clients send only the yes/no `watched`.
    const status = Number.isInteger(x.status) && x.status >= 0 && x.status <= 4 ? x.status : (x.watched ? 1 : 0);
    return [me.id, x.key, status, x.updatedAt, t];
  });

  await upsertRows(env, 'wishlist', ['user_id', 'uid', 'title', 'year', 'status', 'updated_at', 'deleted', 'changed_at'],
    wishRows, ['user_id', 'uid'], 'updated_at');
  await upsertRows(env, 'watched', ['user_id', 'key', 'watched', 'updated_at', 'changed_at'],
    watchedRows, ['user_id', 'key'], 'updated_at');

  if (body.profile && typeof body.profile === 'object' && isInt(body.profile.updatedAt)) {
    const data = JSON.stringify(cleanProfileData(body.profile.data));
    if (data.length > 20000) fail(413, 'Profile is too large');
    await env.DB.prepare(
      `UPDATE profiles SET data = ?, share_sources = ?, updated_at = ?, changed_at = ? WHERE user_id = ? AND updated_at < ?`,
    ).bind(data, body.profile.shareSources === true ? 1 : 0, body.profile.updatedAt, t, me.id, body.profile.updatedAt).run();
  }

  // Reply with what changed since `since` (nothing at all for an upload call that does not pull).
  if (!pull) return json({ serverTime: t, profile: null, wishlist: [], watched: [] });
  const profile = await env.DB.prepare('SELECT data, share_sources, updated_at FROM profiles WHERE user_id = ?').bind(me.id).first();
  const wishlist = await env.DB.prepare('SELECT uid, title, year, status, updated_at, deleted FROM wishlist WHERE user_id = ? AND changed_at > ?').bind(me.id, since).all();
  const watched = await env.DB.prepare('SELECT key, watched, updated_at FROM watched WHERE user_id = ? AND changed_at > ?').bind(me.id, since).all();
  return json({
    profile: { data: JSON.parse(profile.data), shareSources: !!profile.share_sources, updatedAt: profile.updated_at },
    wishlist: wishlist.results.map((r) => ({ uid: r.uid, title: r.title, year: r.year, status: r.status, updatedAt: r.updated_at, deleted: !!r.deleted })),
    watched: watched.results.map((r) => ({ key: r.key, watched: r.watched === 1, status: r.watched, updatedAt: r.updated_at })),
    serverTime: t,
  });
}

// A friend's link sources, only when that friend turned sharing on.
async function friendSources(request, env, username) {
  await authenticate(request, env);
  const row = await env.DB.prepare(
    `SELECT u.username, p.data FROM users u JOIN profiles p ON p.user_id = u.id
     WHERE u.username = ? AND p.share_sources = 1`,
  ).bind(username).first();
  // Same answer for "no such user" and "not sharing", so names cannot be probed.
  if (!row) fail(404, 'This user is not sharing their sources');
  const data = JSON.parse(row.data);
  return json({ username: row.username, displayName: data.displayName ?? '', sources: data.sources ?? [] });
}

// ---------- Library snapshot (so the web app can list what is on the desktop) ----------
const toInt = (v) => (Number.isInteger(v) ? v : null);

function cleanLibraryItem(i) {
  if (!i || typeof i !== 'object') return null;
  const title = String(i.title ?? '').trim().slice(0, 150);
  if (!title) return null;
  return {
    title,
    year: toInt(i.year),
    season: toInt(i.season),
    episode: toInt(i.episode),
    quality: i.quality ? String(i.quality).slice(0, 12) : null,
    watchKey: String(i.watchKey ?? '').slice(0, 200),
    anime: i.anime === true, // counted as anime (used for the Anime tab and the AniList sync)
    tmdbId: toInt(i.tmdbId), // lets other devices show the poster and group films of one series
    poster: /^\/[A-Za-z0-9_-]{1,60}\.(jpg|png)$/.test(String(i.poster ?? '')) ? String(i.poster) : null, // TMDB poster path only
    collId: toInt(i.collId), // TMDB movie series (collection) id
    collName: i.collName ? String(i.collName).trim().slice(0, 100) : null,
    file: String(i.file ?? '').slice(0, 200),
    extraOf: i.extraOf ? String(i.extraOf).slice(0, 200) : null, // set when this file is an extra (featurette ...) of that title
  };
}

// The desktop app replaces its whole list each time it changes.
async function putLibrary(request, env) {
  const me = await authenticate(request, env);
  const body = await readJson(request);
  const deviceId = String(body.deviceId ?? '');
  if (!/^[A-Za-z0-9_-]{8,64}$/.test(deviceId)) fail(400, 'Bad device id');
  const deviceName = String(body.deviceName ?? 'Computer').trim().slice(0, 60) || 'Computer';
  if (!Array.isArray(body.items)) fail(400, 'Expected a list of items');
  const items = body.items.slice(0, MAX_LIBRARY_ITEMS).map(cleanLibraryItem).filter(Boolean);
  const data = JSON.stringify(items);
  if (data.length > MAX_LIBRARY_JSON) fail(413, 'Library list is too large');

  const existing = await env.DB.prepare('SELECT 1 AS x FROM library_snapshots WHERE user_id = ? AND device_id = ?').bind(me.id, deviceId).first();
  if (!existing) {
    const n = (await env.DB.prepare('SELECT COUNT(*) AS n FROM library_snapshots WHERE user_id = ?').bind(me.id).first()).n;
    if (n >= MAX_LIBRARY_DEVICES) fail(400, 'Too many devices have published a library');
  }
  await env.DB.prepare(
    `INSERT INTO library_snapshots(user_id, device_id, device_name, data, item_count, updated_at) VALUES(?,?,?,?,?,?)
     ON CONFLICT(user_id, device_id) DO UPDATE SET device_name = excluded.device_name, data = excluded.data,
       item_count = excluded.item_count, updated_at = excluded.updated_at`,
  ).bind(me.id, deviceId, deviceName, data, items.length, now()).run();
  return json({ ok: true, count: items.length });
}

async function getLibrary(request, env) {
  const me = await authenticate(request, env);
  // ?since=<server time from the last answer>: only the lists that changed after it are sent.
  const since = Number(new URL(request.url).searchParams.get('since')) || 0;
  const serverTime = now(); // read before the query, so nothing written during it is missed
  const rows = await env.DB.prepare('SELECT device_id, device_name, data, updated_at FROM library_snapshots WHERE user_id = ? AND updated_at > ? ORDER BY updated_at DESC')
    .bind(me.id, since).all();
  return json({
    serverTime,
    devices: (rows.results ?? []).map((r) => ({
      deviceId: r.device_id, deviceName: r.device_name, updatedAt: r.updated_at, items: JSON.parse(r.data),
    })),
  });
}

// ---------- Download status (the phone reports, your other devices read) ----------
// Only what is needed to draw a progress list. Magnet links and folder paths are never stored.
function cleanDownload(d) {
  if (!d || typeof d !== 'object' || typeof d.title !== 'string' || !d.title.trim()) return null;
  if (!DOWNLOAD_STATUSES.includes(d.status)) return null;
  const count = (v) => (Number.isFinite(v) && v > 0 ? Math.round(v) : 0);
  return {
    id: count(d.id),
    title: d.title.trim().slice(0, 300),
    status: d.status,
    progress: Number.isFinite(d.progress) ? Math.min(1, Math.max(0, d.progress)) : 0,
    totalBytes: count(d.totalBytes),
    doneBytes: count(d.doneBytes),
    downRate: count(d.downRate),
    upRate: count(d.upRate),
    peers: count(d.peers),
  };
}

async function putDownloads(request, env) {
  const me = await authenticate(request, env);
  const body = await readJson(request);
  const deviceId = String(body.deviceId ?? '');
  if (!/^[A-Za-z0-9_-]{8,64}$/.test(deviceId)) fail(400, 'Bad device id');
  const deviceName = String(body.deviceName ?? 'Phone').trim().slice(0, 60) || 'Phone';
  if (!Array.isArray(body.items)) fail(400, 'Expected a list of downloads');
  const items = body.items.slice(0, MAX_DOWNLOADS).map(cleanDownload).filter(Boolean);
  const existing = await env.DB.prepare('SELECT 1 AS x FROM download_snapshots WHERE user_id = ? AND device_id = ?').bind(me.id, deviceId).first();
  if (!existing) {
    const n = (await env.DB.prepare('SELECT COUNT(*) AS n FROM download_snapshots WHERE user_id = ?').bind(me.id).first()).n;
    if (n >= MAX_LIBRARY_DEVICES) fail(400, 'Too many devices have reported downloads');
  }
  await env.DB.prepare(
    `INSERT INTO download_snapshots(user_id, device_id, device_name, data, updated_at) VALUES(?,?,?,?,?)
     ON CONFLICT(user_id, device_id) DO UPDATE SET device_name = excluded.device_name, data = excluded.data,
       updated_at = excluded.updated_at`,
  ).bind(me.id, deviceId, deviceName, JSON.stringify(items), now()).run();
  return json({ ok: true, count: items.length });
}

async function getDownloads(request, env) {
  const me = await authenticate(request, env);
  const rows = await env.DB.prepare('SELECT device_id, device_name, data, updated_at FROM download_snapshots WHERE user_id = ? ORDER BY updated_at DESC')
    .bind(me.id).all();
  return json({
    serverTime: now(), // lets the reader work out the age without trusting its own clock
    devices: (rows.results ?? []).map((r) => ({
      deviceId: r.device_id, deviceName: r.device_name, updatedAt: r.updated_at, items: JSON.parse(r.data),
    })),
  });
}

// ---------- Friends and friend codes ----------
// Only a SHA-256 hash is stored. Generating another code invalidates the previous one.
async function myFriendCode(request, env) {
  const me = await authenticate(request, env);
  for (let attempt = 0; attempt < 5; attempt++) {
    const code = newFriendCode();
    const hash = await sha256Hex(normalizeCode(code));
    const existing = await env.DB.prepare('SELECT user_id FROM friend_codes WHERE user_id = ?').bind(me.id).first();
    if (existing) {
      const result = await env.DB.prepare('UPDATE friend_codes SET code_hash = ?, created_at = ? WHERE user_id = ?')
        .bind(hash, now(), me.id).run();
      if (result.meta.changes === 1) return json({ code });
    } else {
      const result = await env.DB.prepare('INSERT OR IGNORE INTO friend_codes(code_hash, user_id, created_at) VALUES(?,?,?)')
        .bind(hash, me.id, now()).run();
      if (result.meta.changes === 1) return json({ code });
    }
  }
  fail(503, 'Could not create a friend code. Please try again.');
}

async function friendList(request, env) {
  const me = await authenticate(request, env);
  const rows = await env.DB.prepare(
    `SELECT u.username, p.data FROM friendships f
     JOIN users u ON u.id = CASE WHEN f.user_a = ? THEN f.user_b ELSE f.user_a END
     LEFT JOIN profiles p ON p.user_id = u.id
     WHERE f.user_a = ? OR f.user_b = ? ORDER BY u.username COLLATE NOCASE`,
  ).bind(me.id, me.id, me.id).all();
  return json({ friends: (rows.results ?? []).map((r) => {
    let data = {}; try { data = JSON.parse(r.data ?? '{}'); } catch { /* use defaults */ }
    return { username: r.username, displayName: data.displayName ?? '', sharingLibrary: data.shareLibrary === true };
  }) });
}

async function connectFriend(request, env) {
  const me = await authenticate(request, env);
  const body = await readJson(request);
  const code = normalizeCode(body.code);
  if (!/^[A-Z2-9]{12}$/.test(code)) fail(400, 'Enter a valid friend code');
  const hash = await sha256Hex(code);
  const target = await env.DB.prepare('SELECT user_id FROM friend_codes WHERE code_hash = ?').bind(hash).first();
  if (!target) fail(404, 'That friend code was not found');
  if (target.user_id === me.id) fail(400, 'You cannot connect to your own account');
  const [a, b] = [me.id, target.user_id].sort();
  await env.DB.prepare('INSERT OR IGNORE INTO friendships(user_a, user_b, created_at) VALUES(?,?,?)').bind(a, b, now()).run();
  const friend = await env.DB.prepare('SELECT username FROM users WHERE id = ?').bind(target.user_id).first();
  return json({ ok: true, username: friend.username });
}

async function disconnectFriend(request, env, username) {
  const me = await authenticate(request, env);
  const target = await env.DB.prepare('SELECT id FROM users WHERE username = ?').bind(username).first();
  if (!target) return json({ ok: true });
  const [a, b] = [me.id, target.id].sort();
  await env.DB.prepare('DELETE FROM friendships WHERE user_a = ? AND user_b = ?').bind(a, b).run();
  return json({ ok: true });
}

// ---------- Friend library ----------
// Same title key the apps use, so a hidden title is matched the same way everywhere.
const normTitle = (t) => String(t ?? '').toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
const groupKeyOfItem = (i) => (i.season != null ? `tv:${normTitle(i.title)}` : `movie:${normTitle(i.title)}:${i.year ?? ''}`);

// A friend's library: titles only (never file names or paths), and only when they opted in.
// Titles they hid are left out here on the server, so a hidden title never leaves it.
async function friendLibrary(request, env, username) {
  const me = await authenticate(request, env);
  const row = await env.DB.prepare('SELECT u.id, p.data FROM users u JOIN profiles p ON p.user_id = u.id WHERE u.username = ?').bind(username).first();
  let data = {};
  try { data = JSON.parse(row?.data ?? '{}'); } catch { /* treated as not sharing */ }
  // Not sharing, no such user, and not connected all get the same answer, so nothing about other users leaks.
  const notSharing = 'This user is not sharing their library';
  if (!row || data.shareLibrary !== true) fail(404, notSharing);
  const [friendA, friendB] = [me.id, row.id].sort();
  const connected = await env.DB.prepare('SELECT 1 AS connected FROM friendships WHERE user_a = ? AND user_b = ?')
    .bind(friendA, friendB).first();
  if (!connected) fail(404, notSharing);
  const hidden = new Set(Array.isArray(data.hidden) ? data.hidden : []);
  const rows = await env.DB.prepare('SELECT data FROM library_snapshots WHERE user_id = ?').bind(row.id).all();
  const seen = new Map();
  for (const r of rows.results ?? []) {
    for (const i of JSON.parse(r.data)) {
      if (i.extraOf) continue; // extras belong to their title and are never listed as titles
      const key = groupKeyOfItem(i);
      if (hidden.has(key)) continue;
      const cur = seen.get(key);
      if (!cur) seen.set(key, { title: i.title, year: i.season != null ? null : i.year, isTv: i.season != null, anime: i.anime === true, poster: i.poster ?? null, count: 1 });
      else { if (!cur.poster && i.poster) cur.poster = i.poster; if (cur.isTv) cur.count += 1; } // keep an available thumbnail and count TV episodes
    }
  }
  return json({ username, items: [...seen.values()].sort((a, b) => a.title.localeCompare(b.title)).slice(0, 3000) });
}

// ---------- TMDB proxy ----------
// The server owner sets one TMDB key as a secret (wrangler secret put TMDB_KEY). Signed-in users
// call GET /tmdb/<path> and the server adds the key, so no phone or friend needs a key of their own.
// Only the few read-only paths the apps use are allowed, so this cannot be used as a general proxy.
const TMDB_ALLOWED = [
  /^search\/(movie|tv|multi)$/,
  /^trending\/all\/week$/,
  /^(movie|tv)\/\d{1,9}$/,
  /^(movie|tv)\/\d{1,9}\/(images|videos|watch\/providers)$/,
  /^tv\/\d{1,9}\/season\/\d{1,3}$/,
  /^collection\/\d{1,9}$/, // a movie series (all its films), for sequels in release order
];
async function tmdbProxy(request, env, url) {
  await authenticate(request, env);
  if (!env.TMDB_KEY) fail(503, 'The server has no TMDB key. Ask the owner to set TMDB_KEY.');
  const path = url.pathname.replace(/^\/tmdb\//, '');
  if (!TMDB_ALLOWED.some((re) => re.test(path))) fail(404, 'Not allowed');
  const params = new URLSearchParams();
  for (const [k, v] of url.searchParams) {
    if (k === 'api_key' || v.length > 200) continue; // the key is never taken from the caller
    params.set(k, v);
  }
  params.set('api_key', env.TMDB_KEY);
  // cacheTtl lets Cloudflare keep answers for a day, which keeps TMDB traffic low.
  const res = await fetch(`https://api.themoviedb.org/3/${path}?${params}`, { cf: { cacheTtl: 86400, cacheEverything: true } });
  if (!res.ok) fail(res.status === 404 ? 404 : 502, `TMDB error ${res.status}`);
  return new Response(res.body, { status: 200, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'private, max-age=3600' } });
}

// ---------- Routing ----------
export default {
  async fetch(request, env) {
    try {
      const url = new URL(request.url);
      const path = url.pathname.replace(/\/+$/, '') || '/';
      const method = request.method;

      if (path === '/health' && method === 'GET') return json({ ok: true });
      if (path === '/auth/signup' && method === 'POST') return await signup(request, env);
      if (path === '/auth/login' && method === 'POST') return await login(request, env);
      if (path === '/auth/logout' && method === 'POST') return await logout(request, env);
      if (path === '/auth/password' && method === 'POST') return await changePassword(request, env);
      if (path === '/account/export' && method === 'POST') return await exportAccount(request, env);
      if (path === '/account/delete' && method === 'POST') return await deleteAccount(request, env);
      if (path === '/friends/code' && method === 'POST') return await myFriendCode(request, env);
      if (path === '/friends' && method === 'GET') return await friendList(request, env);
      if (path === '/friends/connect' && method === 'POST') return await connectFriend(request, env);
      const disconnect = path.match(/^\/friends\/([A-Za-z0-9_.-]{3,32})$/);
      if (disconnect && method === 'DELETE') return await disconnectFriend(request, env, disconnect[1]);
      if (path === '/library' && method === 'PUT') return await putLibrary(request, env);
      if (path === '/library' && method === 'GET') return await getLibrary(request, env);
      if (path === '/downloads' && method === 'PUT') return await putDownloads(request, env);
      if (path === '/downloads' && method === 'GET') return await getDownloads(request, env);
      if (path.startsWith('/tmdb/') && method === 'GET') return await tmdbProxy(request, env, url);
      if (path === '/me' && method === 'GET') {
        const me = await authenticate(request, env);
        return json({ id: me.id, username: me.username, isAdmin: me.isAdmin });
      }
      if (path === '/sync' && method === 'POST') return await sync(request, env);
      if (path === '/admin/invites' && method === 'POST') return await createInvite(request, env);
      if (path === '/reports' && method === 'POST') return await postReport(request, env);
      if (path === '/admin/reports' && method === 'GET') return await listReports(request, env);
      if (path === '/admin/reports/clear' && method === 'POST') return await clearReports(request, env);
      const friend = path.match(/^\/users\/([A-Za-z0-9_.-]{3,32})\/sources$/);
      if (friend && method === 'GET') return await friendSources(request, env, friend[1]);
      const friendLib = path.match(/^\/users\/([A-Za-z0-9_.-]{3,32})\/library$/);
      if (friendLib && method === 'GET') return await friendLibrary(request, env, friendLib[1]);

      return json({ error: 'Not found' }, 404);
    } catch (e) {
      if (e instanceof ApiError) return json({ error: e.message }, e.status);
      console.error(e); // visible in `wrangler tail`
      return json({ error: 'Server error' }, 500);
    }
  },
};
