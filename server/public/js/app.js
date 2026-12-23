// Reelshelf mobile web app: UI, routing and glue. Logic lives in the other modules.
import { IdbStore } from './db.js';
import { makeApi, ApiError } from './api.js';
import { makeTmdb } from './tmdb.js';
import { buildLink, validateSource, SEARCH_STYLES, composeSource } from './links.js';
import { normalizeTitle } from './parser.js';
import * as lib from './library.js';
import * as sync from './sync.js';

const db = new IdbStore();
const $app = document.getElementById('app');
let token = null, user = null, tmdbKey = '';
let syncTimer = null;
let libTab = 'movies'; // Library tab: movies | series | anime
let animeOv = {}; // titles moved into/out of Anime by hand on this phone: key -> true/false

// Escape text before putting it in HTML (titles can come from a friend's profile or the server).
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const toast = (msg) => { const t = document.getElementById('toast'); t.textContent = msg; t.classList.add('show'); setTimeout(() => t.classList.remove('show'), 2500); };

const api = makeApi({ getToken: () => token, onUnauthorized: () => signOut(false) });
const tmdb = makeTmdb(db, () => tmdbKey);

// ---- Sign in state ----
async function loadSession() {
  token = (await db.get('meta', 'token')) ?? null;
  user = (await db.get('meta', 'user')) ?? null;
  tmdbKey = (await db.get('meta', 'tmdbKey')) ?? '';
}
async function signIn(res) {
  token = res.token; user = res.user;
  await db.put('meta', 'token', token); await db.put('meta', 'user', user);
  scheduleSync(0);
}
async function signOut(callServer = true) {
  if (callServer && token) { try { await api.logout(); } catch { /* offline: token expires by itself */ } }
  token = null; user = null;
  await sync.clearAccountData(db);
  location.hash = '#/login';
}

// ---- Sync (debounced 3 s after a change, plus on start and when back online) ----
function scheduleSync(ms = 3000) {
  if (!token) return;
  clearTimeout(syncTimer);
  syncTimer = setTimeout(async () => {
    try { await sync.syncNow(db, api); await sync.pullLibrary(db, api); render(); }
    catch (e) { if (!(e instanceof ApiError && e.status === 0)) console.warn(e.message); }
  }, ms);
}
window.addEventListener('online', () => scheduleSync(0));

// ---- Router ----
window.addEventListener('hashchange', render);
async function render() {
  const [, route = 'library', arg] = location.hash.split('/');
  if (!token && route !== 'login') { location.hash = '#/login'; return; }
  if (token && route === 'login') { location.hash = '#/library'; return; } // already signed in
  const views = { login: vLogin, library: vLibrary, title: vTitle, wishlist: vWishlist, profile: vProfile, settings: vSettings };
  const fn = views[route] ?? vLibrary;
  const body = await fn(decodeURIComponent(arg ?? ''));
  const nav = token ? `<nav>${[['library', '🎬 Library'], ['wishlist', '⭐ Wishlist'], ['profile', '🔗 Profile'], ['settings', '⚙ Settings']]
    .map(([r, l]) => `<a href="#/${r}" class="${route === r || (route === 'title' && r === 'library') ? 'on' : ''}">${l}</a>`).join('')}</nav>` : '';
  $app.innerHTML = body + nav;
  bind(route, arg);
}

// ---- Shared data helpers ----
const posterUrls = new Map(); // object URLs for cached poster blobs
async function posterFor(g) {
  if (posterUrls.has(g.key)) return posterUrls.get(g.key);
  const rec = await db.get('posters', g.key);
  if (rec?.blob) { const u = URL.createObjectURL(rec.blob); posterUrls.set(g.key, u); return u; }
  return null;
}
async function fetchPoster(g) {
  try {
    const m = await tmdb.match(g.title, g.year, g.isTv);
    if (m?.posterPath) { await tmdb.posterBlob(g.key, m.posterPath); posterUrls.delete(g.key); }
  } catch { /* offline or no key: tile just stays plain */ }
}
// key -> status: 0 none, 1 watched, 2 to watch, 3 watching (older records only have the yes/no flag).
const watchedMap = async () => new Map((await db.all('watched')).map((w) => [w.key, w.status ?? (w.watched ? 1 : 0)]));
// One status for a whole title from the status of each file.
function groupStatus(list) {
  if (list.length && list.every((s) => s === 1)) return 1;
  if (list.some((s) => s === 1 || s === 3)) return 3;
  if (list.some((s) => s === 2)) return 2;
  return 0;
}
const STATUS_LABEL = { 1: 'Watched', 2: 'To watch', 3: 'Watching' };
const STATUS_ICON = { 1: '✓', 2: '🔖', 3: '▶' };
// Small round chip at the bottom-right of a tile, and the menu entries for changing the status.
const statusChip = (st) => (st ? `<span class="chk s${st}" title="${STATUS_LABEL[st]}">${STATUS_ICON[st]}</span>` : '');
const statusActions = (st, attr) => [3, 2, 1].map((n) => ({ label: `${STATUS_ICON[n]} ${STATUS_LABEL[n]}${st === n ? '  ●' : ''}`, attrs: `${attr} data-s="${n}"` }))
  .concat(st ? [{ label: '✕ Clear', attrs: `${attr} data-s="0"` }] : []);

// Menu entry to move a title in or out of the Anime tab.
const animeAction = (isAnime, attr) => [{ label: isAnime ? '↩ Not anime' : '🌸 Move to Anime', attrs: `${attr} data-a="${isAnime ? 0 : 1}"` }];
const tabOf = (isTv, anime) => (anime ? 'anime' : isTv ? 'series' : 'movies');

// ================= Screens =================
async function vLogin() {
  return `<div class="center"><h1>🎬 Reelshelf</h1><p class="mut">Private library, wishlist and watched list.</p>
  <form id="f"><label>Username</label><input name="u" autocomplete="username" required minlength="3">
  <label>Password</label><input name="p" type="password" autocomplete="current-password" required>
  <div id="inv" hidden><label>Invite code (or the bootstrap code for the very first account)</label><input name="c"></div>
  <p class="mut" id="hint" hidden>Use at least 12 characters. A few random words make a strong password.</p><p class="err" id="e"></p><button>Sign in</button> <button type="button" class="sec" id="tog">Create account</button></form></div>`;
}

// The small three-dot menu used on tiles and rows. [actions] is a list of {label, attrs}.
const kebab = (actions, inline = false) => `<details class="kebab${inline ? ' inline' : ''}"><summary aria-label="More">⋮</summary><div class="pop">${
  actions.map((a) => `<button ${a.attrs}>${esc(a.label)}</button>`).join('')}</div></details>`;

async function vLibrary() {
  const recs = await db.all('library');
  const groups = lib.groupLibrary(recs);
  const w = await watchedMap();
  animeOv = (await db.get('meta', 'animeOv')) ?? {};
  const tiles = [];
  for (const g of groups) {
    const isAnime = animeOv[g.key] === true; // files on this phone have no anime flag, only the manual one
    if (tabOf(g.isTv, isAnime) !== libTab) continue;
    const url = await posterFor(g);
    const st = groupStatus(g.items.map((i) => w.get(i.wkey) ?? 0));
    tiles.push(`<div class="tile"><a class="tl" href="#/title/${encodeURIComponent(g.key)}"><div class="po" style="${url ? `background-image:url(${url})` : ''}">${url ? '' : '🎞'}</div>
      <div class="t">${esc(g.title)}<small>${g.year ?? (g.isTv ? 'Series' : '')}</small></div></a>
      <span class="badge">${g.isTv ? `${g.items.length} ep` : ''}</span>
      ${statusChip(st)}
      ${kebab(statusActions(st, `data-gw="${esc(g.key)}"`).concat(animeAction(isAnime, `data-ga="${esc(g.key)}"`)))}</div>`);
  }

  // Everything the desktop apps published, as ONE grid like the app: a series is a single tile.
  const devices = (await db.get('meta', 'desktopLibrary')) ?? [];
  const dg = groupDesktop(devices);
  const dtiles = [];
  const counts = { movies: 0, series: 0, anime: 0 };
  for (const g of dg) counts[tabOf(g.isTv, g.anime = animeOv[g.gk] ?? g.items.some((i) => i.anime === true))]++;
  for (const g of dg) {
    if (tabOf(g.isTv, g.anime) !== libTab) continue;
    const url = await posterFor(g);
    const st = groupStatus(g.items.map((i) => w.get(i.watchKey) ?? 0));
    const seasons = g.isTv ? new Set(g.items.map((i) => i.season ?? 0)).size : 0;
    const quality = !g.isTv ? (g.items.find((i) => i.quality)?.quality ?? '') : '';
    const cap = g.isTv ? `${g.items.length} episode${g.items.length === 1 ? '' : 's'}` : (g.year ?? '');
    dtiles.push(`<div class="tile" data-t="${esc(g.title.toLowerCase())}"><div class="tl"><div class="po" style="${url ? `background-image:url(${url})` : ''}">${url ? '' : '🎞'}</div>
      <div class="t">${esc(g.title)}<small>${esc(cap)}</small></div></div>
      <span class="badge">${g.isTv ? `S${seasons}` : esc(quality)}</span>
      ${statusChip(st)}
      ${kebab(statusActions(st, `data-dg="${esc(g.gk)}"`).concat(animeAction(g.anime, `data-da="${esc(g.gk)}"`)))}</div>`);
  }
  const tabs = `<div class="tabs">${[['movies', 'Movies'], ['series', 'Series'], ['anime', 'Anime']]
    .map(([k, l]) => `<button class="${libTab === k ? 'on' : ''}" data-tab="${k}">${l}${devices.length ? ` <small>${counts[k]}</small>` : ''}</button>`).join('')}</div>`;
  const desk = devices.length
    ? `<input id="ls" type="search" placeholder="Search your library" autocomplete="off"><div class="grid">${dtiles.join('') || '<p class="mut">Nothing here yet.</p>'}</div>`
    : `<div class="card"><b>Your computer's library</b><p class="mut">It appears here after the desktop app syncs: open Profile in the desktop app and tap Sync now, then tap Refresh here.</p></div>`;

  return `<header><h1>Library</h1><span class="sp"></span><button class="sm sec" id="rf">Refresh</button><button class="sm" id="add">+ Add videos</button></header><main>
  ${tabs}
  ${desk}
  ${tiles.length ? `<h2>Saved on this phone</h2><div class="grid">${tiles.join('')}</div>` : ''}
  <input type="file" id="files" accept="video/*" multiple hidden></main>`;
}

// Merge the lists from every computer into one set of tiles. Episodes of a series become one tile.
function groupDesktop(devices) {
  const map = new Map();
  for (const d of devices) for (const it of d.items) {
    const wk = it.watchKey || '';
    const isTv = wk.startsWith('tv:') || it.season != null;
    const key = isTv ? (wk ? wk.split(':').slice(0, 2).join(':') : `tv:${normalizeTitle(it.title)}`) : (wk || `movie:${normalizeTitle(it.title)}:${it.year ?? ''}`);
    if (!map.has(key)) map.set(key, { key: `d:${key}`, gk: key, title: it.title, year: isTv ? null : it.year, isTv, items: [], seen: new Set() });
    const g = map.get(key);
    const id = wk || `${it.title}|${it.file}`;
    if (g.seen.has(id)) continue; // the same file listed by two computers counts once
    g.seen.add(id); g.items.push(it);
  }
  return [...map.values()].sort((a, b) => a.title.localeCompare(b.title));
}

async function vTitle(key) {
  const groups = lib.groupLibrary(await db.all('library'));
  const g = groups.find((x) => x.key === key);
  if (!g) return `<header><a href="#/library">‹</a><h1>Not found</h1></header>`;
  const w = await watchedMap();
  const url = await posterFor(g);
  const files = g.items.map((i, n) => `<div class="row"><div class="sp"><b>${esc(i.episodeKind ? `S${String(i.season).padStart(2, '0')}E${String(i.episode).padStart(2, '0')}` : i.name)}</b>
    <small>${esc(i.name)} · ${(i.size / 1e9).toFixed(2)} GB${lib.isAvailable(i) ? '' : ' · needs re-select'}</small></div>
    <button class="sm" data-play="${n}">${lib.isAvailable(i) || i.handle ? '▶ Play' : 'Re-select'}</button>
    <button class="sm sec" data-w="${n}">${w.get(i.wkey) === 1 ? '✓ Watched' : 'Mark watched'}</button></div>`).join('');
  return `<header><a href="#/library" style="color:var(--acc);font-size:24px;text-decoration:none">‹</a><h1>${esc(g.title)}</h1></header><main>
    <div class="card" style="overflow:hidden">${url ? `<img class="poster" src="${url}" alt="">` : ''}<span class="chip">${g.isTv ? 'Series' : 'Movie'}</span>${g.year ? `<span class="chip">${g.year}</span>` : ''}
    <p class="mut">${g.items.length} file(s). <button class="sm sec" id="rp">Refresh poster</button></p></div>
    <video id="v" controls playsinline hidden></video><p class="err" id="ve"></p>${files}
    <input type="file" id="reselect" accept="video/*" hidden></main>`;
}

async function vWishlist() {
  const wishes = (await db.all('wishlist')).filter((x) => !x.deleted).sort((a, b) => b.updatedAt - a.updatedAt);
  const have = new Set(lib.groupLibrary(await db.all('library')).map((g) => normalizeTitle(g.title)));
  const rows = wishes.map((x) => `<div class="card"><div class="sw"><div style="flex:1"><b>${esc(x.title)}</b> <span class="mut">${x.year ?? ''}</span><br>
    <span class="chip">${have.has(normalizeTitle(x.title)) ? '✅ Downloaded (on this device)' : '⬇ Want to download'}</span></div>
    <button class="sm" data-find="${esc(x.uid)}">Find online</button><button class="sm sec" data-del="${esc(x.uid)}">✕</button></div>
    <div id="r-${esc(x.uid)}"></div></div>`).join('');
  return `<header><h1>Wishlist</h1></header><main><form id="wf" class="sw"><input name="t" placeholder="Title" required style="flex:1"><input name="y" placeholder="Year" inputmode="numeric" style="width:84px"><button>Add</button></form>${rows || '<p class="mut">Nothing on your wishlist yet.</p>'}</main>`;
}

async function vProfile() {
  const p = await sync.getProfile(db);
  const src = p.data.sources.map((s, i) => `<div class="row"><div class="sp"><b>${esc(s.name)}</b><small>${esc(s.url)}</small></div><button class="sm sec" data-rs="${i}">Remove</button></div>`).join('');
  return `<header><h1>Profile</h1></header><main><div class="card"><p>Signed in as <b>${esc(user?.username)}</b>${user?.isAdmin ? ' (admin)' : ''}</p>
  <label>Display name</label><input id="dn" value="${esc(p.data.displayName)}"><label>Region (2 letters, for streaming availability)</label><input id="rg" value="${esc(p.data.region)}" maxlength="2">
  <div class="sw"><input type="checkbox" id="sh" ${p.shareSources ? 'checked' : ''}><label for="sh">Let friends copy my link sources</label></div><br><button id="sp">Save</button></div>
  <h2>Link sources</h2><p class="mut">Use {title}, {title_plus}, {year}, {region} in the link.</p>${src}
  <div class="card"><label>Name</label><input id="sn" placeholder="Any name you like">
  <label>Website</label><input id="su" placeholder="example.com" autocapitalize="off" autocorrect="off" inputmode="url">
  <label>How does the site search?</label><select id="ss">${SEARCH_STYLES.map((x, i) => `<option value="${i}">${esc(x.label)}</option>`).join('')}<option value="${SEARCH_STYLES.length}">Custom...</option></select>
  <div id="sc" hidden><label>Search path (use {title} where the name goes)</label><input id="sp2" placeholder="/search?q={title}" autocapitalize="off"></div>
  <p class="mut" id="sx"></p><p class="err" id="se"></p><button id="sa" class="sec">Add site</button></div>
  <h2>Change password</h2><form class="card" id="pf">
  <label>Current password</label><input name="cur" type="password" autocomplete="current-password" required>
  <label>New password (12 or more characters)</label><input name="nw" type="password" autocomplete="new-password" minlength="12" required>
  <label>Repeat new password</label><input name="nw2" type="password" autocomplete="new-password" minlength="12" required>
  <p class="mut">You will stay signed in here. Every other device is signed out.</p><p class="err" id="pe"></p><button>Change password</button></form>
  <h2>AniList</h2><div class="card" id="al"><p class="mut">Checking...</p></div>
  <h2>Use a friend's sources</h2><div class="card"><input id="fu" placeholder="Friend's username"><button id="fi" class="sec">Import</button></div>
  ${user?.isAdmin ? `<h2>Invite someone</h2><div class="card"><button id="iv">Create 7-day invite code</button><p id="ic" class="ok"></p></div>` : ''}
  <button class="bad" id="so">Sign out</button></main>`;
}

async function vSettings() {
  return `<header><h1>Settings</h1></header><main>
  <div class="card"><h2 style="margin-top:0">TMDB key</h2><p class="mut">Free at themoviedb.org → Settings → API. Used for posters and availability. Stored on this device only.</p>
  <input id="tk" value="${esc(tmdbKey)}" placeholder="API key (v3)"><button id="tks">Save key</button> <button class="sec" id="rpa">Fetch all posters</button></div>
  <div class="card"><h2 style="margin-top:0">Add videos</h2>${lib.hasFolderPicker() ? '<button id="pf">Pick a folder</button> ' : ''}<button class="sec" id="pv">Pick files</button>
  <p class="mut">${lib.hasFolderPicker() ? 'This browser can remember files between visits (you re-confirm access once per visit).' : 'This browser cannot remember files after you close the page; you will be asked to re-select them. Use Chrome or Edge to avoid that.'}</p>
  <input type="file" id="files" accept="video/*" multiple hidden></div>
  <div class="card"><h2 style="margin-top:0">Install</h2><p class="mut">iPhone: Share → Add to Home Screen. Android: menu → Install app. It then opens offline.</p></div>
  <div class="card"><h2 style="margin-top:0">Notes</h2><p class="mut">Streaming availability data is from JustWatch via TMDB. This app does not download anything; use the desktop app for downloads. Browsers play MP4/WebM; MKV and some HEVC files may not play.</p></div></main>`;
}

// ================= Event wiring per screen =================
function bind(route, arg) {
  const $ = (id) => document.getElementById(id);
  if (route === 'login') {
    let signup = false;
    $('tog').onclick = () => {
      signup = !signup;
      $('inv').hidden = !signup;
      $('tog').textContent = signup ? 'Back to sign in' : 'Create account';
      // New passwords: at least 12 characters and offered to the password manager as new.
      // Signing in must still accept older, shorter passwords, so the rule applies to sign-up only.
      const pw = $('f').elements.p;
      pw.autocomplete = signup ? 'new-password' : 'current-password';
      pw.minLength = signup ? 12 : 0;
      $('hint').hidden = !signup;
    };
    $('f').onsubmit = async (ev) => {
      ev.preventDefault();
      const f = new FormData(ev.target);
      try {
        const res = signup ? await api.signup(f.get('u'), f.get('p'), f.get('c')) : await api.login(f.get('u'), f.get('p'));
        await signIn(res); location.hash = '#/library';
      } catch (e) { $('e').textContent = e.message; }
    };
  }
  if (route === 'library') bindLibraryList();
  if (route === 'library' || route === 'settings') {
    const input = $('files');
    const addBtn = $('add') || $('pv');
    if (addBtn) addBtn.onclick = async () => {
      // Prefer a handle-keeping picker where it exists; fall back to the plain file input
      if (lib.hasPicker()) { try { toast(`${await lib.pickFilesWithHandles(db)} added`); render(); return; } catch (e) { if (e.name === 'AbortError') return; } }
      input.click();
    };
    if (input) input.onchange = async () => { toast(`${await lib.addFiles(db, input.files)} added`); render(); };
    if ($('pf')) $('pf').onclick = async () => { try { toast(`${await lib.pickFolderWithHandles(db)} added`); } catch (e) { if (e.name !== 'AbortError') toast(e.message); } };
  }
  if (route === 'settings') {
    $('tks').onclick = async () => { tmdbKey = $('tk').value.trim(); await db.put('meta', 'tmdbKey', tmdbKey); toast('Saved'); };
    $('rpa').onclick = async () => { for (const g of lib.groupLibrary(await db.all('library'))) await fetchPoster(g); toast('Posters updated'); };
  }
  if (route === 'title') bindTitle(decodeURIComponent(arg));
  if (route === 'wishlist') bindWishlist();
  if (route === 'profile') bindProfile();
}

const posterTried = new Set(); // titles already looked up this session, so a miss is not retried in a loop
function bindLibraryList() {
  // Tile menu: set To watch / Watching / Watched for every file of a title.
  document.querySelectorAll('[data-gw]').forEach((b) => b.onclick = async () => {
    const g = lib.groupLibrary(await db.all('library')).find((x) => x.key === b.dataset.gw);
    for (const it of g.items) await sync.setStatus(db, it.wkey, +b.dataset.s);
    scheduleSync(); render();
  });
  // Tabs.
  document.querySelectorAll('[data-tab]').forEach((b) => b.onclick = () => { libTab = b.dataset.tab; render(); });
  // Move a title in or out of Anime (kept on this phone; the desktop app has its own switch).
  document.querySelectorAll('[data-ga],[data-da]').forEach((b) => b.onclick = async () => {
    const k = b.dataset.ga ?? b.dataset.da;
    animeOv = { ...((await db.get('meta', 'animeOv')) ?? {}), [k]: b.dataset.a === '1' };
    await db.put('meta', 'animeOv', animeOv);
    render();
  });
  // Tile menu on the computer's library: every file of the title.
  document.querySelectorAll('[data-dg]').forEach((b) => b.onclick = async () => {
    const g = groupDesktop((await db.get('meta', 'desktopLibrary')) ?? []).find((x) => x.gk === b.dataset.dg);
    for (const it of g.items) if (it.watchKey) await sync.setStatus(db, it.watchKey, +b.dataset.s);
    scheduleSync(); render();
  });
  // Fetch missing posters for the computer's titles in the background (needs the TMDB key), then redraw once.
  if (tmdbKey && navigator.onLine) (async () => {
    let got = 0;
    for (const g of groupDesktop((await db.get('meta', 'desktopLibrary')) ?? [])) {
      if (posterTried.has(g.key) || await posterFor(g)) continue;
      posterTried.add(g.key);
      await fetchPoster(g);
      if (await posterFor(g)) got++;
    }
    if (got && location.hash.startsWith('#/library')) render();
  })();
  const ls = document.getElementById('ls');
  if (ls) ls.oninput = () => {
    const q = ls.value.trim().toLowerCase();
    document.querySelectorAll('.tile[data-t]').forEach((r) => { r.hidden = q !== '' && !r.dataset.t.includes(q); });
  };
  const rf = document.getElementById('rf');
  if (rf) rf.onclick = async () => {
    try { await sync.syncNow(db, api); await sync.pullLibrary(db, api); toast('Updated'); render(); } catch (e) { toast(e.message); }
  };
}

async function bindTitle(key) {
  const g = lib.groupLibrary(await db.all('library')).find((x) => x.key === key);
  if (!g) return;
  const v = document.getElementById('v');
  document.getElementById('rp').onclick = async () => { await fetchPoster(g); render(); };
  document.querySelectorAll('[data-w]').forEach((b) => b.onclick = async () => {
    const it = g.items[b.dataset.w];
    const cur = (await db.get('watched', it.wkey))?.watched;
    await sync.setWatched(db, it.wkey, !cur); scheduleSync(); render();
  });
  document.querySelectorAll('[data-play]').forEach((b) => b.onclick = async () => {
    const it = g.items[b.dataset.play];
    const file = await lib.openFile(it);
    if (!file) { // not on this page session: ask the person to pick it again
      const inp = document.getElementById('reselect');
      inp.onchange = () => { if (inp.files[0]) { lib.attachFile(it, inp.files[0]); render(); } };
      inp.click(); return;
    }
    document.getElementById('ve').textContent = lib.playSupport(it.name, v) ? '' : 'This browser may not play this format (try MP4). The desktop app plays everything via VLC.';
    v.src = URL.createObjectURL(file); v.hidden = false; v.play().catch(() => {}); v.scrollIntoView({ behavior: 'smooth' });
  });
}

function bindWishlist() {
  document.getElementById('wf').onsubmit = async (ev) => {
    ev.preventDefault();
    const f = new FormData(ev.target);
    const y = parseInt(f.get('y'), 10);
    await sync.addWish(db, f.get('t'), Number.isFinite(y) ? y : null); scheduleSync(); render();
  };
  document.querySelectorAll('[data-del]').forEach((b) => b.onclick = async () => { await sync.removeWish(db, b.dataset.del); scheduleSync(); render(); });
  document.querySelectorAll('[data-find]').forEach((b) => b.onclick = async () => {
    const w = await db.get('wishlist', b.dataset.find);
    const p = await sync.getProfile(db);
    const out = document.getElementById(`r-${w.uid}`);
    // 1) the person's own link templates (open in the browser, nothing is fetched or scraped)
    let html = p.data.sources.map((s) => `<a class="btn sec sm" target="_blank" rel="noopener" href="${esc(buildLink(s.url, { title: w.title, year: w.year, region: p.data.region }))}">${esc(s.name)}</a> `).join('');
    out.innerHTML = html + '<p class="mut">Checking legal availability…</p>';
    // 2) legal availability from TMDB / JustWatch
    try {
      const a = await tmdb.availability(w.title, w.year, p.data.region);
      const line = (l, arr) => (arr.length ? `<div><b>${l}:</b> ${esc(arr.join(', '))}</div>` : '');
      let extra = '<p class="mut">TMDB does not know this title.</p>';
      if (a) {
        const none = a.stream.length + a.rent.length + a.buy.length === 0;
        extra = line('Stream', a.stream) + line('Rent', a.rent) + line('Buy', a.buy) +
          (none ? '<p class="mut">Not available in your region.</p>' : '') + '<p class="mut">Data by JustWatch</p>';
      }
      out.innerHTML = html + extra;
    } catch (e) { out.innerHTML = html + `<p class="mut">${esc(e.message)}</p>`; }
  });
}

// AniList card: status, connect (opens AniList's login), sync now, disconnect.
async function bindAniList() {
  const box = document.getElementById('al');
  if (!box) return;
  let st = { connected: false };
  try { st = await api.anilist(); } catch (e) { box.innerHTML = `<p class="err">${esc(e.message)}</p>`; return; }
  const clientId = (await db.get('meta', 'anilistClientId')) ?? '';
  const redirect = `${location.origin}/anilist.html`;
  box.innerHTML = st.connected
    ? `<p>Linked as <b>${esc(st.name)}</b>. Anime watch history syncs both ways.</p><p class="ok" id="am"></p>
       <button id="as">Sync now</button> <button class="sec" id="ad">Disconnect</button>`
    : `<p class="mut">1. On anilist.co go to Settings → Developer → Create new client. Set its Redirect URL to:</p>
       <input readonly value="${esc(redirect)}" onclick="this.select()">
       <p class="mut">2. Paste the Client ID it gives you, then connect.</p>
       <input id="ac" inputmode="numeric" placeholder="Client ID" value="${esc(clientId)}"><button id="ab">Connect AniList</button><p class="err" id="ae"></p>`;
  const $$ = (id) => document.getElementById(id);
  if (st.connected) {
    $$('as').onclick = async () => {
      $$('am').textContent = 'Syncing...';
      try {
        const r = await api.anilistSync();
        $$('am').textContent = r.note ?? `Pulled ${r.pulled}, pushed ${r.pushed}${r.unmatchedCount ? `, ${r.unmatchedCount} not matched on AniList` : ''}.`;
        scheduleSync(0);
      } catch (e) { $$('am').textContent = e.message; }
    };
    $$('ad').onclick = async () => { await api.anilistDisconnect(); bindAniList(); };
  } else {
    $$('ab').onclick = async () => {
      const id = $$('ac').value.trim();
      if (!/^\d{1,10}$/.test(id)) { $$('ae').textContent = 'The Client ID is a number.'; return; }
      await db.put('meta', 'anilistClientId', id);
      location.href = `https://anilist.co/api/v2/oauth/authorize?client_id=${id}&response_type=token`;
    };
  }
}

function bindProfile() {
  bindAniList();
  const $ = (id) => document.getElementById(id);
  $('so').onclick = () => signOut(true);
  $('sp').onclick = async () => {
    const p = await sync.getProfile(db);
    p.data.displayName = $('dn').value.trim(); p.data.region = ($('rg').value.trim() || 'US').toUpperCase(); p.shareSources = $('sh').checked;
    await sync.saveProfile(db, p); scheduleSync(); toast('Saved');
  };
  // Live example of the address that will be opened.
  const compose = () => composeSource($('su').value, +$('ss').value, $('sp2').value);
  const refreshExample = () => {
    $('sc').hidden = +$('ss').value !== SEARCH_STYLES.length;
    const r = compose();
    $('sx').textContent = r.template ? `Example: ${buildLink(r.template, { title: 'The Matrix', year: 1999, region: 'za' })}` : '';
    $('se').textContent = '';
  };
  ['su', 'ss', 'sp2'].forEach((id) => $(id).addEventListener('input', refreshExample));
  $('ss').addEventListener('change', refreshExample);
  $('pf').onsubmit = async (ev) => {
    ev.preventDefault();
    const f = new FormData(ev.target);
    if (f.get('nw') !== f.get('nw2')) { $('pe').textContent = 'The new passwords do not match'; return; }
    try {
      const res = await api.changePassword(f.get('cur'), f.get('nw'));
      token = res.token; await db.put('meta', 'token', token); // the old token no longer works
      ev.target.reset(); $('pe').textContent = ''; toast('Password changed. Other devices were signed out.');
    } catch (e) { $('pe').textContent = e.message; }
  };
  $('sa').onclick = async () => {
    const r = compose();
    if (!$('sn').value.trim()) { $('se').textContent = 'Give the site a name'; return; }
    if (r.error) { $('se').textContent = r.error; return; }
    const s = { id: crypto.randomUUID(), name: $('sn').value.trim(), url: r.template };
    const err = validateSource(s);
    if (err) { $('se').textContent = err; return; }
    const p = await sync.getProfile(db); p.data.sources.push(s); await sync.saveProfile(db, p); scheduleSync(); render();
  };
  document.querySelectorAll('[data-rs]').forEach((b) => b.onclick = async () => {
    const p = await sync.getProfile(db); p.data.sources.splice(+b.dataset.rs, 1); await sync.saveProfile(db, p); scheduleSync(); render();
  });
  $('fi').onclick = async () => {
    try {
      const r = await api.friendSources($('fu').value.trim());
      const p = await sync.getProfile(db);
      for (const s of r.sources) if (!validateSource(s) && !p.data.sources.some((x) => x.url === s.url)) p.data.sources.push({ id: crypto.randomUUID(), name: s.name, url: s.url });
      await sync.saveProfile(db, p); scheduleSync(); render();
    } catch (e) { toast(e.message); }
  };
  if ($('iv')) $('iv').onclick = async () => { try { $('ic').textContent = (await api.invite(false)).code; } catch (e) { toast(e.message); } };
}

// ---- Start ----
(async () => {
  await loadSession();
  if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(() => {});
  if (!location.hash) location.hash = token ? '#/library' : '#/login';
  await render();
  scheduleSync(500);
})();
