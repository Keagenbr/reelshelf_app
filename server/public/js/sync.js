// Offline-first sync, mirroring the Flutter app: last-write-wins per item, wishlist tombstones,
// only changes since lastSync are sent, in chunks the server accepts.
import { DEFAULT_SOURCES } from './links.js';

const WISH_CHUNK = 100;
const WATCH_CHUNK = 400;

export const defaultProfile = () => ({
  data: { displayName: '', region: 'US', sources: DEFAULT_SOURCES.map((s) => ({ ...s })) },
  shareSources: false,
  updatedAt: 0,
});

// ---- Small local data helpers (all changes stamp updatedAt so sync can find them) ----
export async function getProfile(db) { return (await db.get('meta', 'profile')) ?? defaultProfile(); }
export async function saveProfile(db, profile) { await db.put('meta', 'profile', { ...profile, updatedAt: Date.now() }); }

export async function addWish(db, title, year) {
  const uid = crypto.randomUUID();
  const w = { uid, title: title.trim(), year: year || null, status: 'wanted', updatedAt: Date.now(), deleted: false };
  await db.put('wishlist', uid, w);
  return w;
}
export async function removeWish(db, uid) {
  const w = await db.get('wishlist', uid);
  if (w) await db.put('wishlist', uid, { ...w, deleted: true, updatedAt: Date.now() }); // tombstone, so other devices delete too
}
// status: 0 none, 1 watched, 2 to watch, 3 watching, 4 re-watch. `watched` stays as the yes/no form.
export async function setStatus(db, key, status) {
  await db.put('watched', key, { key, watched: status === 1, status, updatedAt: Date.now() });
}
export async function setWatched(db, key, watched) {
  await setStatus(db, key, watched ? 1 : 0);
}

const slice = (a, i, n) => a.slice(i, i + n);

// Push local changes, then merge what the server holds. Throws ApiError when offline.
export async function syncNow(db, api) {
  const started = Date.now();
  const since = (await db.get('meta', 'lastSync')) ?? 0;
  const wl = (await db.all('wishlist')).filter((w) => w.updatedAt > since);
  const wa = (await db.all('watched')).filter((f) => f.updatedAt > since);
  const profile = await getProfile(db);
  const sendProfile = profile.updatedAt > since ? profile : null;

  let last;
  let w = 0, a = 0;
  do {
    last = await api.sync({
      ...(w === 0 && sendProfile ? { profile: sendProfile } : {}),
      wishlist: slice(wl, w, WISH_CHUNK).map(({ uid, title, year, status, updatedAt, deleted }) => ({ uid, title, year, status, updatedAt, deleted })),
      watched: slice(wa, a, WATCH_CHUNK).map(({ key, watched, status, updatedAt }) => ({ key, watched, status: status ?? (watched ? 1 : 0), updatedAt })),
    });
    w += WISH_CHUNK;
    a += WATCH_CHUNK;
  } while (w < wl.length || a < wa.length);

  await merge(db, last);
  await db.put('meta', 'lastSync', started);
}

// Fetch the lists the desktop apps published, so the web app can show what is on the computer.
// Kept in IndexedDB so the list is still there offline.
export async function pullLibrary(db, api) {
  const r = await api.library();
  await db.put('meta', 'desktopLibrary', r.devices ?? []);
}

// Newest change wins, item by item.
export async function merge(db, r) {
  for (const s of r.wishlist ?? []) {
    const mine = await db.get('wishlist', s.uid);
    if (!mine || s.updatedAt > mine.updatedAt) await db.put('wishlist', s.uid, { ...s, deleted: !!s.deleted });
  }
  for (const f of r.watched ?? []) {
    const mine = await db.get('watched', f.key);
    if (!mine || f.updatedAt > mine.updatedAt) await db.put('watched', f.key, { key: f.key, watched: !!f.watched, status: Number.isInteger(f.status) ? f.status : (f.watched ? 1 : 0), updatedAt: f.updatedAt });
  }
  const mineP = await getProfile(db);
  if (r.profile && r.profile.updatedAt > mineP.updatedAt) await db.put('meta', 'profile', r.profile);
}

// Sign-out: wipe account data from this browser (library files stay, they are not account data).
export async function clearAccountData(db) {
  for (const s of ['wishlist', 'watched']) await db.clear(s);
  for (const k of ['profile', 'lastSync', 'token', 'user', 'desktopLibrary']) await db.del('meta', k);
}
