// Reelshelf mobile web app: UI, routing and glue. Logic lives in the other modules.
import { IdbStore } from './db.js';
import { makeApi, ApiError } from './api.js';
import { makeTmdb } from './tmdb.js';
import { fetchPublicList, downloadedIds, ANI_GROUPS } from './anilist.js';
import { icon } from './icons.js';
import { buildLink, validateSource, SEARCH_STYLES, composeSource } from './links.js';
import { normalizeTitle } from './parser.js';
import * as lib from './library.js';
import * as sync from './sync.js';

const db = new IdbStore();
const $app = document.getElementById('app');
let token = null, user = null, tmdbKey = '';
let syncTimer = null;
let libSort = (() => { try { return localStorage.getItem('libSort') || 'added'; } catch { return 'added'; } })(); // added | az | za | new | old
let libTab = 'movies'; // Library tab: movies | series | anime
let aniFilter = 'watching'; // Anime tab: which part of your AniList to show
let animeOv = {}; // titles moved into/out of Anime by hand on this phone: key -> true/false

// Escape text before putting it in HTML (titles can come from a friend's profile or the server).
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const toast = (msg) => { const t = document.getElementById('toast'); t.textContent = msg; t.classList.add('show'); setTimeout(() => t.classList.remove('show'), 2500); };

// "Watch now" / "Download" buttons: open the site the person chose in Profile, with the title filled in.
// Without a site set, the button leads to the Profile page instead.
function siteButton(label, ic, template, title, year, region, cls = 'btn') {
  if (!template) return `<a class="${cls} sec" data-close href="#/profile">${icon(ic, 16)} Set up ${esc(label)}</a>`;
  return `<a class="${cls}" target="_blank" rel="noopener" href="${esc(buildLink(template, { title, year, region }))}">${icon(ic, 16)} ${esc(label)}</a>`;
}
// The linked sites are names picked from the person's Link sources; this finds the link behind a name.
const siteOptions = (p, cur) => `<option value="">Not set</option>` + p.data.sources.map((x) => `<option value="${esc(x.id)}" ${x.id === cur ? 'selected' : ''}>${esc(x.name)}</option>`).join('');
const srcUrl = (p, id) => p.data.sources.find((x) => x.id === id)?.url ?? '';
const siteFor = (p, anime) => srcUrl(p, anime ? (p.data.sites?.anime || p.data.sites?.watch) : p.data.sites?.watch);

const api = makeApi({ getToken: () => token, onUnauthorized: () => signOut(false) });
const tmdb = makeTmdb(db, () => tmdbKey, undefined, (p, q) => api.tmdbGet(p, q)); // falls back to the server's key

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
  const views = { login: vLogin, library: vLibrary, title: vTitle, wishlist: vWishlist, profile: vProfile, settings: vSettings, anilist: vAniList, friend: vFriend };
  const fn = views[route] ?? vLibrary;
  const body = await fn(decodeURIComponent(arg ?? ''));
  const nav = token ? `<nav>${[['library', 'grid', 'Library'], ['wishlist', 'bookmark', 'Wishlist'], ['settings', 'sliders', 'Settings']]
    .map(([r, ic, l]) => `<a href="#/${r}" class="${route === r || ((route === 'title' || route === 'friend') && r === 'library') || ((route === 'profile' || route === 'anilist') && r === 'settings') ? 'on' : ''}">${icon(ic, 22)}<span>${l}</span></a>`).join('')}</nav>` : '';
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
// Poster placeholder: a stable dark tint per title with a film icon (same idea as the Flutter app).
const TINTS = ['#5a4a1f', '#1f4d4a', '#2b3a67', '#5b2a3a', '#3d2b5e', '#4a2f1f'];
const tintOf = (t) => TINTS[Math.abs([...String(t)].reduce((h, c) => (h * 31 + c.charCodeAt(0)) | 0, 0)) % TINTS.length];
const posterBox = (url, title) => (url
  ? `<div class="po" style="background-image:url(${url})"></div>`
  : `<div class="po ph" style="background:${tintOf(title)}">${icon('film', 34)}</div>`);
// key -> status: 0 none, 1 watched, 2 to watch, 3 watching, 4 re-watch (older records only have the yes/no flag).
// key -> when its status last changed (used to order Continue watching)
const watchedTimes = async () => new Map((await db.all('watched')).map((w) => [w.key, w.updatedAt ?? 0]));
const watchedMap = async () => new Map((await db.all('watched')).map((w) => [w.key, w.status ?? (w.watched ? 1 : 0)]));
// One status for a whole title from the status of each file.
function groupStatus(list) {
  if (list.length && list.every((s) => s === 1)) return 1;
  if (list.some((s) => s === 4)) return 4;
  if (list.some((s) => s === 1 || s === 3)) return 3;
  if (list.some((s) => s === 2)) return 2;
  return 0;
}
const STATUS_LABEL = { 1: 'Watched', 2: 'To watch', 3: 'Watching', 4: 'Re-watch' };
const STATUS_ICON = { 1: icon('checkCircle', 16), 2: icon('bookmark', 16), 3: icon('playCircle', 16), 4: icon('repeat', 16) };
// Small round chip at the bottom-right of a tile, and the menu entries for changing the status.
const statusChip = (st) => (st ? `<span class="chk s${st}" title="${STATUS_LABEL[st]}">${STATUS_ICON[st]}</span>` : '');
const statusActions = (st, attr) => [3, 2, 1, 4].map((n) => ({ label: `${STATUS_ICON[n]}<span>${STATUS_LABEL[n]}</span>${st === n ? icon('check', 14) : ''}`, attrs: `${attr} data-s="${n}"` }))
  .concat(st ? [{ label: `${icon('x', 16)}<span>Clear</span>`, attrs: `${attr} data-s="0"` }] : []);

// Menu entry to move a title in or out of the Anime tab.
const animeAction = (isAnime, attr) => [{ label: `${icon('sparkles', 16)}<span>${isAnime ? 'Not anime' : 'Move to Anime'}</span>`, attrs: `${attr} data-a="${isAnime ? 0 : 1}"` }];
const tabOf = (isTv, anime) => (anime ? 'anime' : isTv ? 'series' : 'movies');

// ================= Screens =================
async function vLogin() {
  return `<div class="center"><h1 class="brand">${icon('film', 26)} Reelshelf</h1><p class="mut">Private library, wishlist and watched list.</p>
  <form id="f"><label>Username</label><input name="u" autocomplete="username" required minlength="3">
  <label>Password</label><input name="p" type="password" autocomplete="current-password" required>
  <div id="inv" hidden><label>Invite code (or the bootstrap code for the very first account)</label><input name="c"></div>
  <p class="mut" id="hint" hidden>Use at least 12 characters. A few random words make a strong password.</p><p class="err" id="e"></p><button>Sign in</button> <button type="button" class="sec" id="tog">Create account</button></form>
  <p class="mut" style="margin-top:18px"><a href="welcome" style="color:var(--acc)">See what Reelshelf does (demo)</a> · <a href="welcome#selfhost" style="color:var(--acc)">Host your own</a></p></div>`;
}

// The small three-dot menu used on tiles and rows. [actions] is a list of {label, attrs}.
const kebab = (actions, inline = false) => `<details class="kebab${inline ? ' inline' : ''}"><summary aria-label="More">${icon("more", 18)}</summary><div class="pop">${
  actions.map((a) => `<button ${a.attrs}>${a.label}</button>`).join('')}</div></details>`;

// Films of one movie series (a TMDB "collection") shown as ONE tile when two or more are in the library.
// Only cached lookups are used here so drawing stays fast; missing ones are fetched in the background.
const seriesData = new Map(); // "L:<id>" / "D:<id>" -> { name, id, groups } for the popup
async function tilesWithSeries(gs, side, buildTile) {
  const colOf = new Map(), count = new Map();
  for (const g of gs) {
    if (g.isTv) continue;
    const m = await tmdb.cachedMatch(g.title, g.year, false);
    const c = m ? await tmdb.cachedCollection(m.id) : null;
    if (c) { colOf.set(g, c); count.set(c.id, (count.get(c.id) ?? 0) + 1); }
  }
  const out = [], done = new Set();
  for (const g of gs) {
    const c = colOf.get(g);
    if (!c || count.get(c.id) < 2) { out.push(await buildTile(g)); continue; }
    if (done.has(c.id)) continue;
    done.add(c.id);
    const members = gs.filter((x) => colOf.get(x)?.id === c.id);
    const ref = `${side}:${c.id}`;
    seriesData.set(ref, { id: c.id, name: c.name, groups: members });
    const url = await posterFor(members[0]);
    out.push(`<div class="tile"><div class="tl" data-series="${ref}" role="button" tabindex="0">${posterBox(url, c.name)}
      <div class="t">${esc(c.name)}<small>${members.length} films</small></div></div><span class="badge">${icon('layers', 12)} ${members.length}</span></div>`);
  }
  return out;
}

// Popup for a movie series: every film in release order, marking which ones are in the library.
async function openSeries(ref) {
  const sd = seriesData.get(ref);
  if (!sd) return;
  const dlg = document.createElement('dialog');
  dlg.className = 'info';
  dlg.innerHTML = `<div class="ihead"><div class="sp"><h2 style="margin:0">${esc(sd.name)}</h2><span class="mut">Release order</span></div><button class="iconbtn" id="ix" aria-label="Close">${icon('x', 18)}</button></div><div id="sl"><p class="mut">Loading...</p></div>`;
  document.body.appendChild(dlg);
  const close = () => { dlg.close(); dlg.remove(); };
  dlg.querySelector('#ix').onclick = close;
  dlg.addEventListener('cancel', () => setTimeout(() => dlg.remove(), 0));
  dlg.addEventListener('click', (e) => { if (e.target === dlg) close(); });
  dlg.showModal();
  const owned = new Map(); // tmdb id -> group
  for (const g of sd.groups) { const m = await tmdb.cachedMatch(g.title, g.year, false); if (m) owned.set(m.id, g); }
  let parts = null;
  try { parts = (await tmdb.collectionParts(sd.id)).parts; } catch { /* offline: show what we own */ }
  const rows = parts ?? sd.groups.slice().sort((a, b) => (a.year ?? 9999) - (b.year ?? 9999)).map((g) => ({ title: g.title, year: g.year, g }));
  const box = dlg.querySelector('#sl');
  box.innerHTML = rows.map((r, i) => {
    const g = r.g ?? owned.get(r.id);
    return `<div class="row"><div class="sp"><b>${esc(r.title)}</b><small>${r.year ?? ''}${g ? ' · In your library' : ''}</small></div>
      ${g ? `<button class="sm" data-o="${i}">Open</button>` : `<button class="sm sec" data-w="${i}">${icon('bookmark', 14)} Wishlist</button>`}</div>`;
  }).join('');
  box.onclick = async (ev) => {
    const b = ev.target.closest('button'); if (!b) return;
    if (b.dataset.o != null) { const r = rows[+b.dataset.o]; const g = r.g ?? owned.get(r.id); close(); openInfo(`${ref[0]}:${ref[0] === 'L' ? g.key : g.gk}`); }
    if (b.dataset.w != null) { const r = rows[+b.dataset.w]; await sync.addWish(db, r.title, r.year); scheduleSync(); b.textContent = 'Added'; b.disabled = true; }
  };
}

// ---- AniList (public profile, read only) ----
const ANI_ICON = { watching: 'playCircle', planning: 'plusCircle', watched: 'check' };
let aniCache = null; // { user, entries, at } as last read, kept in IndexedDB under meta.anilistList

// Your AniList list shown under the anime you have files for. A download icon marks the ones you already have.
async function aniSection(localDesktopAnime, localPhoneAnime) {
  aniCache = (await db.get('meta', 'anilistList')) ?? null;
  // The AniList name is kept in the profile, so a device that never connected picks it up from the others.
  if (!aniCache) {
    const known = (await sync.getProfile(db)).data.anilistUser;
    if (known && navigator.onLine) { try { await loadAniList(known); } catch { /* shown as not connected */ } }
  }
  if (!aniCache) return `<div class="card"><b>AniList</b><p class="mut">Connect your public AniList profile to see what you are watching, plan to watch and have watched.</p><a class="btn" href="#/anilist">Connect AniList</a></div>`;
  const titles = [...localDesktopAnime.map((g) => g.title), ...localPhoneAnime.map((g) => g.title)];
  const have = downloadedIds(aniCache.entries, titles);
  const grp = ANI_GROUPS.find((x) => x.key === aniFilter) ?? ANI_GROUPS[0];
  const counts = Object.fromEntries(ANI_GROUPS.map((x) => [x.key, aniCache.entries.filter((e) => x.statuses.includes(e.status)).length]));
  const rows = aniCache.entries.filter((e) => grp.statuses.includes(e.status));
  const chips = `<button class="sec" id="anr">${icon('refresh', 14)} Refresh</button>` + ANI_GROUPS.map((x) => `<button class="${x.key === grp.key ? 'on' : ''}" data-af="${x.key}">${icon(ANI_ICON[x.key], 14)} ${x.label} <small>${counts[x.key]}</small></button>`).join('');
  const tilesHtml = rows.map((e) => `<div class="tile"><div class="tl" data-ani="${e.id}" role="button" tabindex="0">
      ${e.media.cover ? `<div class="po" style="background-image:url(${esc(e.media.cover)})"></div>` : `<div class="po ph" style="background:${tintOf(e.media.title)}">${icon('film', 30)}</div>`}
      <div class="t">${esc(e.media.title)}<small>${e.status === 'PLANNING' ? 'Plan to watch' : `${e.progress}${e.media.episodes ? ` / ${e.media.episodes}` : ''} ep`}</small></div></div>
      ${have.has(e.id) ? `<span class="badge dl" title="Downloaded">${icon('download', 12)}</span>` : ''}</div>`).join('');
  return `<h2>On AniList <small class="mut">${esc(aniCache.user.name)}</small></h2>
    <div class="tabs aft">${chips}</div>
    <div class="grid">${tilesHtml || '<p class="mut">Nothing here yet.</p>'}</div>`;
}

// Info popup for an AniList entry: cover, your progress, description and the trailer.
async function openAnime(id) {
  const e = aniCache?.entries.find((x) => x.id === +id);
  if (!e) return;
  const m = e.media;
  const devices = (await db.get('meta', 'desktopLibrary')) ?? [];
  const have = downloadedIds([e], [...groupDesktop(devices).filter((g) => g.anime).map((g) => g.title)]).has(e.id);
  const prof = await sync.getProfile(db);
  const label = { CURRENT: 'Watching', REPEATING: 'Rewatching', PLANNING: 'Plan to watch', COMPLETED: 'Watched', PAUSED: 'Paused', DROPPED: 'Dropped' }[e.status] ?? e.status;
  const dlg = document.createElement('dialog');
  dlg.className = 'info';
  dlg.innerHTML = `<div class="ihead">${m.cover ? `<div class="ipo" style="background-image:url(${esc(m.cover)})"></div>` : `<div class="ipo ph" style="background:${tintOf(m.title)}">${icon('film', 30)}</div>`}
    <div class="sp"><h2 style="margin:0">${esc(m.title)}</h2>
      <span class="mut">${[m.format, m.year, m.episodes ? `${m.episodes} episodes` : ''].filter(Boolean).map(esc).join(' · ')}</span>
      <div class="mut">${esc(label)}${e.status === 'PLANNING' ? '' : ` · ${e.progress}${m.episodes ? ` / ${m.episodes}` : ''} watched`}${e.score ? ` · you rated ${e.score}/10` : ''}</div>
      ${have ? `<span class="chip">${icon('download', 12)} Downloaded</span>` : ''}</div>
    <button class="iconbtn" id="ix" aria-label="Close">${icon('x', 18)}</button></div>
    ${m.trailer ? `<div class="trailer"><iframe src="https://www.youtube-nocookie.com/embed/${encodeURIComponent(m.trailer)}?rel=0" title="Trailer" allow="encrypted-media; picture-in-picture; fullscreen" referrerpolicy="strict-origin-when-cross-origin"></iframe></div>` : '<p class="mut">No trailer listed on AniList.</p>'}
    <p class="mut" id="iover"></p>
    <div class="sw end">${siteButton('Watch now', 'play', siteFor(prof, true), m.title, m.year, prof.data.region)}<a class="btn sec" target="_blank" rel="noopener" href="https://anilist.co/anime/${encodeURIComponent(m.id)}">Open on AniList</a></div>`;
  dlg.querySelector('#iover').textContent = [m.genres.join(', '), m.description].filter(Boolean).join('\n\n'); // plain text, never HTML
  dlg.querySelector('#iover').style.whiteSpace = 'pre-wrap';
  document.body.appendChild(dlg);
  const close = () => { dlg.close(); dlg.remove(); }; // removing the dialog also stops the video
  dlg.querySelector('#ix').onclick = close;
  dlg.addEventListener('cancel', () => setTimeout(() => dlg.remove(), 0));
  dlg.addEventListener('click', (ev) => { if (ev.target === dlg) close(); });
  dlg.showModal();
}

// Reads the public list and keeps it on this device. Used by the Connect page and the background refresh.
async function setProfileAniUser(name) {
  const p = await sync.getProfile(db);
  if ((p.data.anilistUser ?? '') === name) return;
  p.data.anilistUser = name;
  await sync.saveProfile(db, p); scheduleSync();
}

async function loadAniList(name) {
  const r = await fetchPublicList(name);
  const saved = { user: r.user, entries: r.entries, at: Date.now() };
  await db.put('meta', 'anilistUser', r.user.name);
  await setProfileAniUser(r.user.name); // shared with every device through the profile
  await db.put('meta', 'anilistList', saved);
  aniCache = saved;
  return saved;
}

async function vAniList() {
  const name = await db.get('meta', 'anilistUser');
  const data = await db.get('meta', 'anilistList');
  const counts = data ? ANI_GROUPS.map((x) => `<li>${esc(x.label)}: <b>${data.entries.filter((e) => x.statuses.includes(e.status)).length}</b></li>`).join('') : '';
  return `<header><a class="iconbtn" href="#/settings" aria-label="Back">${icon('chevronLeft', 20)}</a><h1>Connect AniList</h1></header><main>
  <div class="card" id="alc">
  ${name ? `<p>Showing the public list of <b>${esc(name)}</b>.</p><ul class="mut">${counts}</ul><p class="mut">Updated ${data ? new Date(data.at).toLocaleString() : ''}</p><p class="ok" id="am"></p>
    <button id="ar">Refresh</button> <button class="sec" id="ad">Disconnect</button>`
    : `<p class="mut">Enter your AniList user name. Your list must be public (AniList Settings &gt; Anime &amp; Manga: "Private" off). No password or login is needed, and nothing is changed on AniList.</p>
    <input id="au" placeholder="AniList user name" autocomplete="off" autocapitalize="off"><button id="ab">Connect</button><p class="err" id="ae"></p>`}
  </div>
  <p class="mut">Watching, plan to watch and watched anime appear in Library &gt; Anime. A download icon marks the ones you already have as files.</p></main>`;
}

function bindAniListPage() {
  const $$ = (id) => document.getElementById(id);
  if ($$('ab')) {
    const go = async () => {
      $$('ae').textContent = 'Reading your list...';
      try { await loadAniList($$('au').value.trim()); libTab = 'anime'; render(); } catch (e) { $$('ae').textContent = e.message; }
    };
    $$('ab').onclick = go;
    $$('au').onkeydown = (e) => { if (e.key === 'Enter') go(); };
  }
  if ($$('ar')) $$('ar').onclick = async () => {
    $$('am').textContent = 'Reading your list...';
    try { await loadAniList(await db.get('meta', 'anilistUser')); render(); } catch (e) { $$('am').textContent = e.message; }
  };
  if ($$('ad')) $$('ad').onclick = async () => { await db.del('meta', 'anilistUser'); await db.del('meta', 'anilistList'); await setProfileAniUser(''); aniCache = null; render(); };
}

async function vLibrary() {
  const recs = await db.all('library');
  const groups = lib.groupLibrary(recs);
  const w = await watchedMap();
  const wUpdated = await watchedTimes();
  animeOv = (await db.get('meta', 'animeOv')) ?? {};
  const tiles = [];
  const mine = sortGroups(groups.filter((g) => tabOf(g.isTv, animeOv[g.key] === true) === libTab));
  tiles.push(...await tilesWithSeries(mine, 'L', async (g) => {
    const isAnime = animeOv[g.key] === true; // files on this phone have no anime flag, only the manual one
    const url = await posterFor(g);
    const st = groupStatus(g.items.map((i) => w.get(i.wkey) ?? 0));
    return `<div class="tile"><div class="tl" data-info="L:${esc(g.key)}" role="button" tabindex="0">${posterBox(url, g.title)}
      <div class="t">${esc(g.title)}<small>${g.year ?? (g.isTv ? 'Series' : '')}</small></div></div>
      <span class="badge">${g.isTv ? `${g.items.length} ep` : ''}</span>
      ${statusChip(st)}
      ${kebab(statusActions(st, `data-gw="${esc(g.key)}"`).concat(animeAction(isAnime, `data-ga="${esc(g.key)}"`)))}</div>`;
  }));

  // Everything the desktop apps published, as ONE grid like the app: a series is a single tile.
  const devices = (await db.get('meta', 'desktopLibrary')) ?? [];
  const dg = groupDesktop(devices);
  const dtiles = [];
  const hiddenSet = new Set((await sync.getProfile(db)).data.hidden ?? []);
  const counts = { movies: 0, series: 0, anime: 0 };
  for (const g of dg) counts[tabOf(g.isTv, g.anime = animeOv[g.gk] ?? g.items.some((i) => i.anime === true))]++;
  const dmine = sortGroups(dg.filter((g) => tabOf(g.isTv, g.anime) === libTab));
  dtiles.push(...await tilesWithSeries(dmine, 'D', async (g) => {
    const url = await posterFor(g);
    const st = groupStatus(g.items.map((i) => w.get(i.watchKey) ?? 0));
    const seasons = g.isTv ? new Set(g.items.map((i) => i.season ?? 0)).size : 0;
    const quality = !g.isTv ? (g.items.find((i) => i.quality)?.quality ?? '') : '';
    const cap = g.isTv ? `${g.items.length} episode${g.items.length === 1 ? '' : 's'}` : (g.year ?? '');
    return `<div class="tile" data-t="${esc(g.title.toLowerCase())}"><div class="tl" data-info="D:${esc(g.gk)}" role="button" tabindex="0">${posterBox(url, g.title)}
      <div class="t">${esc(g.title)}<small>${esc(cap)}</small></div></div>
      <span class="badge">${g.isTv ? `S${seasons}` : esc(quality)}</span>
      ${statusChip(st)}
      ${kebab(statusActions(st, `data-dg="${esc(g.gk)}"`).concat(animeAction(g.anime, `data-da="${esc(g.gk)}"`)).concat([{ label: `${icon(hiddenSet.has(g.gk) ? 'check' : 'x', 16)}<span>${hiddenSet.has(g.gk) ? 'Show to friends' : 'Hide from friends'}</span>`, attrs: `data-dh="${esc(g.gk)}"` }]))}</div>`;
  }));
  // Tabs and sort menu in one bar that stays on screen: it hides while scrolling down and returns on scroll up.
  const sorts = [['added', 'Recently added'], ['download', 'Download date'], ['release', 'Release date, newest'], ['releaseOld', 'Release date, oldest'], ['az', 'Title A-Z'], ['za', 'Title Z-A']];
  const tabs = `<div class="bar"><div class="tabs">${[['movies', 'Movies'], ['series', 'Series'], ['anime', 'Anime']]
    .map(([k, l]) => `<button class="${libTab === k ? 'on' : ''}" data-tab="${k}">${l}${devices.length ? ` <small>${counts[k]}</small>` : ''}</button>`).join('')}</div>
    <select id="sortsel" aria-label="Sort">${sorts.map(([k, l]) => `<option value="${k}"${libSort === k ? ' selected' : ''}>${l}</option>`).join('')}</select></div>`;
  const desk = devices.length
    ? `<input id="ls" type="search" placeholder="Search your library" autocomplete="off"><div class="grid">${dtiles.join('') || '<p class="mut">Nothing here yet.</p>'}</div>`
    : `<div class="card"><b>Your computer's library</b><p class="mut">It appears here after the desktop app syncs: open Profile in the desktop app and tap Sync now, then tap Refresh here.</p></div>`;

  const ani = libTab === 'anime' ? await aniSection(dmine, mine) : '';

  // Continue Watching: anything marked Watching or Re-watch (here or on another device) that is not finished.
  // Status is synced, so a film started on the computer appears here too. Tap opens the info popup.
  const started = [
    ...dg.map((g) => ({ g, ref: `D:${g.gk}`, st: g.items.map((i) => w.get(i.watchKey) ?? 0), at: Math.max(0, ...g.items.map((i) => wUpdated.get(i.watchKey) ?? 0)) })),
    ...groups.map((g) => ({ g, ref: `L:${g.key}`, st: g.items.map((i) => w.get(i.wkey) ?? 0), at: Math.max(0, ...g.items.map((i) => wUpdated.get(i.wkey) ?? 0)) })),
  ].filter((x) => x.st.some((s) => s === 3 || s === 4) || (x.g.isTv && x.st.some((s) => s === 1))).filter((x) => !x.st.every((s) => s === 1))
    .sort((a, b) => b.at - a.at);
  let cont = '';
  if (started.length) {
    const cards = [];
    for (const x of started) {
      const url = await posterFor(x.g);
      const done = x.st.filter((s) => s === 1).length;
      cards.push(`<div class="tile"><div class="tl" data-info="${esc(x.ref)}" role="button" tabindex="0">${posterBox(url, x.g.title)}
        <div class="t">${esc(x.g.title)}<small>${x.g.isTv ? `${done} / ${x.st.length} ep` : (x.g.year ?? 'Film')}</small></div></div>${statusChip(x.st.includes(4) ? 4 : 3)}</div>`);
    }
    cont = `<h2>Continue watching</h2><div class="grid">${cards.join('')}</div>`;
  }

  return `<header><h1>Library</h1><span class="sp"></span><button class="sm sec" id="fr">Friends</button><button class="sm sec" id="rf">Refresh</button><button class="sm" id="add">+ Add videos</button></header><main>
  ${cont}
  ${tabs}
  ${desk}
  ${ani}
  ${tiles.length ? `<h2>Saved on this phone</h2><div class="grid">${tiles.join('')}</div>` : ''}
  <input type="file" id="files" accept="video/*" multiple hidden></main>`;
}

// ----- Seasons and extras (same organisation as the apps) -----
// Seasons become dropdowns; only the one holding the earliest unwatched episode starts open (the first season
// when everything is watched). Extras are a separate dropdown, closed, and are never counted as episodes.
const seasonLabel = (n) => (n === 0 ? 'Specials' : `Season ${n}`);
const epSort = (a, b) => (a.season ?? 0) - (b.season ?? 0) || (a.episode ?? 0) - (b.episode ?? 0) || String(a.file ?? a.name ?? '').localeCompare(String(b.file ?? b.name ?? ''));

// [eps] are episode records, [isDone(ep)] says if one is watched, [row(ep, isFocus)] returns its HTML.
function seasonsHtml(eps, isDone, row) {
  const sorted = [...eps].sort(epSort);
  if (!sorted.length) return '';
  const focus = sorted.find((e) => !isDone(e)) ?? sorted[0];
  const nums = [...new Set(sorted.map((e) => e.season ?? 0))].sort((a, b) => a - b);
  return nums.map((n) => {
    const list = sorted.filter((e) => (e.season ?? 0) === n);
    const done = list.filter(isDone).length;
    return `<details class="sea"${(focus.season ?? 0) === n ? ' open' : ''}><summary><b>${seasonLabel(n)}</b><small>${done} / ${list.length} watched</small></summary>
      ${list.map((e) => row(e, e === focus)).join('')}</details>`;
  }).join('');
}

// [names] are extra file names. The dropdown is closed by default.
function extrasHtml(names) {
  const list = [...new Set(names)].sort((a, b) => a.localeCompare(b));
  if (!list.length) return '';
  return `<details class="sea"><summary><b>Extras</b><small>${list.length} video${list.length === 1 ? '' : 's'}</small></summary>
    ${list.map((n) => `<div class="row"><div class="sp"><b>${esc(n.replace(/\.[^.]+$/, ''))}</b></div></div>`).join('')}</details>`;
}

// Merge the lists from every computer into one set of tiles. Episodes of a series become one tile.
function groupDesktop(devices) {
  const map = new Map();
  const extras = new Map(); // host title key -> extra file names
  for (const d of devices) for (const it of d.items) {
    // An extra (featurette ...) belongs to a title; it is attached below and never gets a tile of its own.
    if (it.extraOf) {
      if (!extras.has(it.extraOf)) extras.set(it.extraOf, []);
      extras.get(it.extraOf).push(it.file || it.title);
      continue;
    }
    const wk = it.watchKey || '';
    const isTv = wk.startsWith('tv:') || it.season != null;
    const key = isTv ? (wk ? wk.split(':').slice(0, 2).join(':') : `tv:${normalizeTitle(it.title)}`) : (wk || `movie:${normalizeTitle(it.title)}:${it.year ?? ''}`);
    if (!map.has(key)) map.set(key, { ord: map.size, key: `d:${key}`, gk: key, title: it.title, year: isTv ? null : it.year, isTv, items: [], seen: new Set(), extras: [] });
    const g = map.get(key);
    const id = wk || `${it.title}|${it.file}`;
    if (g.seen.has(id)) continue; // the same file listed by two computers counts once
    g.seen.add(id); g.items.push(it);
  }
  for (const [k, names] of extras) if (map.has(k)) map.get(k).extras = names;
  return [...map.values()].sort((a, b) => a.title.localeCompare(b.title));
}

// Orders tiles by the chosen sort. Newest additions come first by default.
function sortGroups(list) {
  const added = (g) => g.ord ?? Math.max(0, ...g.items.map((i) => i.addedAt ?? i.added ?? 0));
  const y = (g) => g.year ?? 0;
  const cmp = {
    az: (a, b) => a.title.localeCompare(b.title),
    za: (a, b) => b.title.localeCompare(a.title),
    release: (a, b) => y(b) - y(a),
    releaseOld: (a, b) => (a.year ?? 9999) - (b.year ?? 9999),
    download: (a, b) => added(b) - added(a), // the order the computer listed the files in
    added: (a, b) => added(b) - added(a),
  }[libSort] ?? (() => 0);
  return [...list].sort(cmp);
}

// A friend's library: titles only, opened from Library > Friends. Their hidden titles never reach this page.
const friendTiles = new Map(); // "F:<n>" -> item, for the popup
async function vFriend(name) {
  let data;
  try { data = await api.friendLibrary(name); } catch (e) {
    return `<header><a class="iconbtn" href="#/library" aria-label="Back">${icon('back', 22)}</a><h1>${esc(name)}</h1></header><main><p class="err">${esc(e.message)}</p></main>`;
  }
  friendTiles.clear();
  const tiles = [];
  for (const [n, it] of data.items.entries()) {
    const g = { key: `f:${name}:${n}`, title: it.title, year: it.year, isTv: it.isTv };
    friendTiles.set(`F:${n}`, { ...g, anime: it.anime });
    const url = await posterFor(g);
    tiles.push(`<div class="tile" data-t="${esc(it.title.toLowerCase())}"><div class="tl" data-info="F:${n}" role="button" tabindex="0">${posterBox(url, it.title)}
      <div class="t">${esc(it.title)}<small>${it.isTv ? `${it.count} episode${it.count === 1 ? '' : 's'}` : (it.year ?? '')}</small></div></div></div>`);
  }
  return `<header><a class="iconbtn" href="#/library" aria-label="Back">${icon('back', 22)}</a><h1>${esc(name)}'s library</h1></header><main>
    <input id="ls" type="search" placeholder="Search" autocomplete="off"><div class="grid">${tiles.join('') || '<p class="mut">Nothing shared yet.</p>'}</div></main>`;
}

async function vTitle(key) {
  const groups = lib.groupLibrary(await db.all('library'));
  const g = groups.find((x) => x.key === key);
  if (!g) return `<header><a href="#/library">‹</a><h1>Not found</h1></header>`;
  const w = await watchedMap();
  const url = await posterFor(g);
  const fileRow = (i, n, f) => `<div class="row${f ? ' focus' : ''}"><div class="sp"><b>${esc(i.episodeKind ? `S${String(i.season).padStart(2, '0')}E${String(i.episode).padStart(2, '0')}` : i.name)}</b>
    <small>${esc(i.name)} · ${(i.size / 1e9).toFixed(2)} GB${lib.isAvailable(i) ? '' : ' · needs re-select'}${f ? ' · Up next' : ''}</small></div>
    <button class="sm" data-play="${n}">${lib.isAvailable(i) || i.handle ? '▶ Play' : 'Re-select'}</button>
    <button class="sm sec" data-w="${n}">${w.get(i.wkey) === 1 ? '✓ Watched' : 'Mark watched'}</button></div>`;
  // Series: one dropdown per season (the buttons keep their index into g.items, which the click handlers use).
  const files = g.isTv
    ? seasonsHtml(g.items.map((i, n) => Object.assign({}, i, { _n: n, file: i.name })), (e) => w.get(e.wkey) === 1, (e, f) => fileRow(e, e._n, f))
    : g.items.map((i, n) => fileRow(i, n, false)).join('');
  return `<header><a href="#/library" style="color:var(--acc);font-size:24px;text-decoration:none">‹</a><h1>${esc(g.title)}</h1></header><main>
    <div class="card" style="overflow:hidden">${url ? `<img class="poster" src="${url}" alt="">` : ''}<span class="chip">${g.isTv ? 'Series' : 'Movie'}</span>${g.year ? `<span class="chip">${g.year}</span>` : ''}
    <p class="mut">${g.items.length} file(s). <button class="sm sec" id="rp">Refresh poster</button></p></div>
    <video id="v" controls playsinline hidden></video><p class="err" id="ve"></p>${files}
    <input type="file" id="reselect" accept="video/*" hidden></main>`;
}

async function vWishlist() {
  const wishes = (await db.all('wishlist')).filter((x) => !x.deleted).sort((a, b) => b.updatedAt - a.updatedAt);
  const have = new Set(lib.groupLibrary(await db.all('library')).map((g) => normalizeTitle(g.title)));
  const desk = new Set(((await db.get('meta', 'desktopLibrary')) ?? []).flatMap((d) => d.items.map((i) => normalizeTitle(i.title))));
  const isHave = (x) => have.has(normalizeTitle(x.title)) || desk.has(normalizeTitle(x.title));
  const nHave = wishes.filter(isHave).length;
  // Same three counters as the desktop and Android apps (downloading only happens on the computer).
  const counters = `<div class="counters">${[[wishes.length - nHave, 'Want to download'], [0, 'Downloading'], [nHave, 'Downloaded']]
    .map(([n, l]) => `<div class="card"><b>${n}</b><small>${l}</small></div>`).join('')}</div>`;
  const rows = wishes.map((x) => `<div class="card wrow"><div class="wp" data-wp="${esc(x.uid)}" style="background:${tintOf(x.title)}">${icon('film', 22)}</div>
    <div class="sp"><b>${esc(x.title)}</b> <span class="mut">${x.year ?? ''}</span><br>
    <span class="chip ${isHave(x) ? 'good' : ''}">${isHave(x) ? icon('checkCircle', 14) + ' Downloaded' : icon('bookmark', 14) + ' Want to download'}</span></div>
    <button class="sm" data-find="${esc(x.uid)}">Find online</button><button class="iconbtn" data-del="${esc(x.uid)}" aria-label="Remove">${icon('x', 18)}</button>
    <div id="r-${esc(x.uid)}" class="wres"></div></div>`).join('');
  return `<header><h1>Wishlist</h1><span class="sp"></span><button class="sm" id="wadd">${icon('plus', 16)} Add title</button></header><main>
  <p class="mut">Tap Find online for streaming options and your own sites.</p>${counters}
  ${rows || '<p class="mut">Nothing on your wishlist yet. Tap "Add title" to start tracking something.</p>'}
  <dialog id="wd"><form method="dialog" id="wf"><h2 style="margin-top:0">Add to wishlist</h2>
  <div class="searchbox">${icon('search', 18)}<input name="t" id="wt" placeholder="Title" autocomplete="off" required></div>
  <div id="wsug"></div><div class="sw end"><button type="button" class="sec" id="wc">Cancel</button><button>Add</button></div></form></dialog></main>`;
}

async function vProfile() {
  const p = await sync.getProfile(db);
  const src = p.data.sources.map((s, i) => `<div class="row"><div class="sp"><b>${esc(s.name)}</b><small>${esc(s.url)}</small></div><button class="sm sec" data-rs="${i}">Remove</button></div>`).join('');
  return `<header><a class="iconbtn" href="#/settings" aria-label="Back">${icon('back', 22)}</a><h1>Profile</h1></header><main><div class="card"><p>Signed in as <b>${esc(user?.username)}</b>${user?.isAdmin ? ' (admin)' : ''}</p>
  <label>Display name</label><input id="dn" value="${esc(p.data.displayName)}"><label>Region (2 letters, for streaming availability)</label><input id="rg" value="${esc(p.data.region)}" maxlength="2">
  <div class="sw"><input type="checkbox" id="sh" ${p.shareSources ? 'checked' : ''}><label for="sh">Let friends copy my link sources</label></div><br><button id="sp">Save</button></div>
  <h2>Linked sites</h2><div class="card"><p class="mut">Pick which of your Link sources (below) the Watch now and Download buttons open. Add the sites under Link sources first.</p>
  <label>Download</label><select id="sd">${siteOptions(p, p.data.sites?.download)}</select>
  <label>Watch Movie/Series</label><select id="sw">${siteOptions(p, p.data.sites?.watch)}</select>
  <label>Watch Anime</label><select id="sa2">${siteOptions(p, p.data.sites?.anime)}</select>
  <div class="sw"><input type="checkbox" id="shl" ${p.data.shareLibrary ? 'checked' : ''}><label for="shl">Let friends view my library (titles only)</label></div>
  <p class="err" id="sie"></p><button id="ssv">Save sites and sharing</button></div>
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
  <a class="row nav-row" href="#/anilist">${icon('sparkles', 22)}<div class="sp"><b>Connect AniList</b><small>Show your anime list in the Anime tab</small></div>${icon('chevron', 20)}</a>
  <h2>Use a friend's sources</h2><div class="card"><input id="fu" placeholder="Friend's username"><button id="fi" class="sec">Import</button></div>
  ${user?.isAdmin ? `<h2>Invite someone</h2><div class="card"><button id="iv">Create 7-day invite code</button><p id="ic" class="ok"></p></div>
  <h2>Crash reports</h2><div class="card"><p class="mut">Sent by apps whose owners turned on "Send crash reports".</p><button id="cr" class="sec">Show reports</button> <button id="crx" class="sec" hidden>Clear all</button><div id="crl"></div></div>` : ''}
  <h2>Your account data</h2><div class="card"><p class="mut">Download a copy of everything the server holds about your account, or delete the account for good.</p>
  <input id="ap" type="password" placeholder="Your password" autocomplete="current-password"><p class="err" id="ae"></p>
  <button class="sec" id="adl">Download my info</button> <button class="bad" id="adel">Delete account</button></div>
  <button class="bad" id="so">Sign out</button></main>`;
}

// Where the desktop and Android apps are published (GitHub Releases).
const RELEASES = 'https://github.com/Keagenbr/reelshelf_app/releases';

async function vSettings() {
  return `<header><h1>Settings</h1></header><main>
  <a class="row nav-row" href="#/profile">${icon('user', 22)}<div class="sp"><b>Profile and link sources</b><small>Account, region, your sites, AniList, password</small></div>${icon('chevron', 20)}</a>
  <div class="card"><h2 style="margin-top:0">Get the apps</h2><p class="mut">Same library and wishlist, with downloads on the desktop.</p>
  <div class="dl">
    <a class="btn" href="${RELEASES}/latest/download/Reelshelf-setup.exe" rel="noopener">${icon('download', 16)} Windows</a>
    <a class="btn" href="${RELEASES}/latest/download/Reelshelf-linux.tar.gz" rel="noopener">${icon('download', 16)} Linux</a>
    <a class="btn" href="${RELEASES}/latest/download/Reelshelf-android.apk" rel="noopener">${icon('download', 16)} Android</a>
  </div><p class="mut"><a href="${RELEASES}" rel="noopener">All versions</a></p></div>
  <div class="card"><h2 style="margin-top:0">Add videos</h2><p class="mut">${(await db.all('library')).length} video(s) on this device. Pick files or a folder and they are matched to posters automatically.</p>
  ${lib.hasFolderPicker() ? '<button id="pf">Pick a folder</button> ' : ''}<button class="sec" id="pv">Pick files</button>
  <p class="mut">${lib.hasFolderPicker() ? 'This browser can remember files between visits (you re-confirm access once per visit).' : 'This browser cannot remember files after you close the page; you will be asked to re-select them. Use Chrome or Edge to avoid that.'}</p>
  <input type="file" id="files" accept="video/*" multiple hidden></div>
  <div class="card"><h2 style="margin-top:0">TMDB key</h2><p class="mut">Optional. The server already provides posters and search. Add your own free key (themoviedb.org → Settings → API) only to use it instead. Stored on this device only.</p>
  <input id="tk" value="${esc(tmdbKey)}" placeholder="API key (v3)"><button id="tks">Save key</button> <button class="sec" id="rpa">Fetch all posters</button></div>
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
    if (arg === 'signup') $('tog').click(); // the welcome page's "Create account" button opens this form directly
    $('f').onsubmit = async (ev) => {
      ev.preventDefault();
      const f = new FormData(ev.target);
      try {
        const res = signup ? await api.signup(f.get('u'), f.get('p'), f.get('c')) : await api.login(f.get('u'), f.get('p'));
        await signIn(res); location.hash = '#/library';
      } catch (e) { $('e').textContent = e.message; }
    };
  }
  if (route === 'library' || route === 'friend') bindLibraryList();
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
  if (route === 'anilist') bindAniListPage();
}

// Info popup for a library tile: poster, overview and an inlaid YouTube trailer.
// [ref] is "L:<key>" for videos on this phone or "D:<key>" for titles the desktop app published.
// Season dropdowns and Extras for a title that lives on the computer. The web app cannot play those files.
function deskParts(g, w) {
  const eps = g.isTv ? seasonsHtml(g.items, (e) => w.get(e.watchKey) === 1, (e, f) => `<div class="row${f ? ' focus' : ''}"><div class="sp"><b>Episode ${e.episode ?? ''}</b>${f ? `<small>${w.get(e.watchKey) === 1 ? 'First episode' : 'Up next'}</small>` : ''}</div><span>${w.get(e.watchKey) === 1 ? '✓' : ''}</span></div>`) : '';
  return eps + extrasHtml(g.extras ?? []);
}

async function openInfo(ref) {
  const [kind, key] = [ref.slice(0, 1), ref.slice(2)];
  const g = kind === 'F' ? friendTiles.get(ref)
    : kind === 'L'
    ? lib.groupLibrary(await db.all('library')).find((x) => x.key === key)
    : groupDesktop((await db.get('meta', 'desktopLibrary')) ?? []).find((x) => x.gk === key);
  if (!g) return;
  const prof = await sync.getProfile(db);
  const url = await posterFor(g);
  const dlg = document.createElement('dialog');
  dlg.className = 'info';
  dlg.innerHTML = `<div class="ihead">${url ? `<div class="ipo" style="background-image:url(${url})"></div>` : `<div class="ipo ph" style="background:${tintOf(g.title)}">${icon('film', 30)}</div>`}
    <div class="sp"><h2 style="margin:0">${esc(g.title)}</h2><span class="mut">${g.year ?? ''}${g.isTv ? ' Series' : ''}</span><div id="imeta" class="mut"></div></div>
    <button class="iconbtn" id="ix" aria-label="Close">${icon('x', 18)}</button></div>
    <div id="itrailer" class="trailer"><p class="mut">Loading trailer...</p></div><p id="iover" class="mut"></p>
    ${kind === 'D' ? deskParts(g, await watchedMap()) : ''}
    <div class="sw end">${kind === 'L' ? `<a class="btn" href="#/title/${encodeURIComponent(g.key)}">${icon('play', 16)} Play files</a>`
      : siteButton('Watch now', 'play', siteFor(prof, g.anime), g.title, g.year, prof.data.region)}</div>`;
  document.body.appendChild(dlg);
  const close = () => { dlg.close(); dlg.remove(); }; // removing the dialog also stops the video
  dlg.querySelector('#ix').onclick = close;
  dlg.addEventListener('cancel', () => setTimeout(() => dlg.remove(), 0));
  dlg.addEventListener('click', (e) => { if (e.target === dlg) close(); });
  dlg.querySelectorAll('[data-close], .btn[href^="#"]').forEach((a) => a.addEventListener('click', close));
  dlg.showModal();
  const box = dlg.querySelector('#itrailer');
  try {
    const m = await tmdb.match(g.title, g.year, g.isTv);
    if (!m) throw new Error('No match found on TMDB');
    const inf = await tmdb.info(m.id, g.isTv);
    dlg.querySelector('#imeta').textContent = [inf.rating ? `★ ${inf.rating}` : '', inf.genres.slice(0, 3).join(', ')].filter(Boolean).join(' · ');
    dlg.querySelector('#iover').textContent = inf.overview || '';
    box.innerHTML = inf.trailerKey
      ? `<iframe src="https://www.youtube-nocookie.com/embed/${encodeURIComponent(inf.trailerKey)}?rel=0" title="Trailer" allow="encrypted-media; picture-in-picture; fullscreen" referrerpolicy="strict-origin-when-cross-origin"></iframe>`
      : '<p class="mut">No trailer found for this title.</p>';
  } catch (e) {
    box.innerHTML = `<p class="mut">${esc(e.message)}</p>`;
  }
}

const posterTried = new Set(); // titles already looked up this session, so a miss is not retried in a loop
function bindLibraryList() {
  // Tile menu: set To watch / Watching / Watched for every file of a title.
  document.querySelectorAll('[data-gw]').forEach((b) => b.onclick = async () => {
    const g = lib.groupLibrary(await db.all('library')).find((x) => x.key === b.dataset.gw);
    for (const it of g.items) await sync.setStatus(db, it.wkey, +b.dataset.s);
    scheduleSync(); render();
  });
  // Tap a tile: info popup with the trailer.
  document.querySelectorAll('[data-info]').forEach((el) => {
    const open = () => openInfo(el.dataset.info);
    el.onclick = open;
    el.onkeydown = (e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); open(); } };
  });
  document.querySelectorAll('[data-series]').forEach((el) => {
    const open = () => openSeries(el.dataset.series);
    el.onclick = open;
    el.onkeydown = (e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); open(); } };
  });
  document.querySelectorAll('[data-ani]').forEach((el) => {
    const open = () => openAnime(el.dataset.ani);
    el.onclick = open;
    el.onkeydown = (e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); open(); } };
  });
  const anr = document.getElementById('anr');
  if (anr) anr.onclick = async () => {
    anr.disabled = true;
    try { await loadAniList(await db.get('meta', 'anilistUser')); toast('Anime list updated'); } catch (e) { toast(e.message); }
    render();
  };
  document.querySelectorAll('[data-af]').forEach((b) => b.onclick = () => { aniFilter = b.dataset.af; render(); });
  // Tabs.
  document.querySelectorAll('[data-tab]').forEach((b) => b.onclick = () => { libTab = b.dataset.tab; render(); });
  // Sort order (remembered on this device).
  const ss = document.getElementById('sortsel');
  if (ss) ss.onchange = () => { libSort = ss.value; try { localStorage.setItem('libSort', libSort); } catch { /* storage blocked: keep it for this visit */ } render(); };
  // Move a title in or out of Anime (kept on this phone; the desktop app has its own switch).
  document.querySelectorAll('[data-ga],[data-da]').forEach((b) => b.onclick = async () => {
    const k = b.dataset.ga ?? b.dataset.da;
    animeOv = { ...((await db.get('meta', 'animeOv')) ?? {}), [k]: b.dataset.a === '1' };
    await db.put('meta', 'animeOv', animeOv);
    render();
  });
  // Hide a title from friends (or show it again). The server leaves hidden titles out of a friend's view.
  document.querySelectorAll('[data-dh]').forEach((b) => b.onclick = async () => {
    const p = await sync.getProfile(db);
    const set = new Set(p.data.hidden ?? []);
    if (set.has(b.dataset.dh)) set.delete(b.dataset.dh); else set.add(b.dataset.dh);
    p.data.hidden = [...set].slice(0, 1000);
    await sync.saveProfile(db, p); scheduleSync(); render();
    toast(set.has(b.dataset.dh) ? 'Hidden from friends' : 'Visible to friends');
  });
  // Tile menu on the computer's library: every file of the title.
  document.querySelectorAll('[data-dg]').forEach((b) => b.onclick = async () => {
    const g = groupDesktop((await db.get('meta', 'desktopLibrary')) ?? []).find((x) => x.gk === b.dataset.dg);
    for (const it of g.items) if (it.watchKey) await sync.setStatus(db, it.watchKey, +b.dataset.s);
    scheduleSync(); render();
  });
  // Fetch missing posters for the computer's titles in the background (needs the TMDB key), then redraw once.
  if ((tmdbKey || token) && navigator.onLine) (async () => {
    let got = 0;
    const all = [...groupDesktop((await db.get('meta', 'desktopLibrary')) ?? []), ...lib.groupLibrary(await db.all('library')), ...friendTiles.values()];
    for (const g of all) {
      if (posterTried.has(g.key) || await posterFor(g)) continue;
      posterTried.add(g.key);
      await fetchPoster(g);
      if (await posterFor(g)) got++;
    }
    // Find which movie series each film belongs to (one small lookup each, remembered), so series can be grouped.
    for (const g of all) {
      if (g.isTv) continue;
      try {
        const m = await tmdb.cachedMatch(g.title, g.year, false);
        if (m && (await tmdb.cachedCollection(m.id)) === undefined) { await tmdb.collectionOf(m.id); got++; }
      } catch { /* offline: try again next time */ }
    }
    if (got && (location.hash.startsWith('#/library') || location.hash.startsWith('#/friend'))) render();
  })();
  const ls = document.getElementById('ls');
  if (ls) ls.oninput = () => {
    const q = ls.value.trim().toLowerCase();
    document.querySelectorAll('.tile[data-t]').forEach((r) => { r.hidden = q !== '' && !r.dataset.t.includes(q); });
  };
  // Friends: type a friend's username to view their library (only works when they chose to share it).
  const fr = document.getElementById('fr');
  if (fr) fr.onclick = () => {
    const name = (prompt("Friend's username") ?? '').trim();
    if (/^[A-Za-z0-9_.-]{3,32}$/.test(name)) location.hash = `#/friend/${encodeURIComponent(name)}`;
    else if (name) toast('That is not a valid username');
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
  const dlg = document.getElementById('wd');
  const sug = document.getElementById('wsug');
  let timer = null, seq = 0;
  let picked = null; // the suggestion the person tapped (keeps its year without a year box)
  const wt = document.getElementById('wt');
  const row = (r, i, cls = '') => `<button type="button" class="sug ${cls}" data-i="${i}">
    ${r.posterPath ? `<img src="https://image.tmdb.org/t/p/w92${esc(r.posterPath)}" alt="" loading="lazy">` : `<span class="ph" style="background:${tintOf(r.title)}">${icon('film', 16)}</span>`}
    <span><b>${esc(r.title)}</b><small>${r.isTv ? 'Series' : 'Movie'}${r.year ? ` · ${r.year}` : ''}</small></span></button>`;
  // Draws the result list. [fr] is the movie series (release order) found for the search, if any.
  function draw(q, list, fr) {
    const shown = []; // every clickable row, in order, so a tap can find its item
    const add = (r, cls) => { shown.push(r); return row(r, shown.length - 1, cls); };
    let html = '';
    if (fr && fr.parts.length > 1) {
      html += `<p class="mut">${esc(fr.name)} · release order <button type="button" class="sm" id="wall">Add all ${fr.parts.length}</button></p>`
        + fr.parts.map((r) => add(r)).join('');
      const ids = new Set(fr.parts.map((r) => r.id));
      list = list.filter((r) => r.isTv || !ids.has(r.id));
      if (list.length) html += '<p class="mut">More results</p>';
    } else if (list.length) html += `<p class="mut">${q.length < 2 ? 'Recommended' : 'Results'}</p>`;
    html += list.map((r) => add(r)).join('');
    sug.innerHTML = html || (q.length >= 2 ? '<p class="mut">No matches.</p>' : '');
    sug.onclick = (ev) => {
      if (ev.target.closest('#wall')) { // one tap adds the whole series
        (async () => { for (const r of fr.parts) await sync.addWish(db, r.title, r.year); scheduleSync(); render(); })();
        return;
      }
      const b = ev.target.closest('.sug'); if (!b) return;
      picked = shown[+b.dataset.i]; wt.value = picked.title;
    };
  }
  // Suggestions: trending when empty, live results while typing. Only the newest search may draw.
  async function suggest(q) {
    const my = ++seq;
    sug.setAttribute('aria-busy', 'true');
    try {
      const list = q.length < 2 ? await tmdb.trending() : await tmdb.searchMulti(q);
      if (my !== seq) return; // a newer search replaced this one
      draw(q, list, null);
      if (q.length >= 2) { // sequels come in a moment later, so the first results are not delayed
        const fr = await tmdb.franchise(list);
        if (my === seq && fr) draw(q, list, fr);
      }
    } catch (e) {
      if (my === seq) sug.innerHTML = `<p class="mut">Search unavailable (${esc(e.message)}). You can still type a title and press Add.</p>`;
    } finally { if (my === seq) sug.removeAttribute('aria-busy'); }
  }
  document.getElementById('wadd').onclick = () => { picked = null; dlg.showModal(); wt.focus(); suggest(''); };
  document.getElementById('wc').onclick = () => dlg.close();
  wt.oninput = (e) => { picked = null; clearTimeout(timer); timer = setTimeout(() => suggest(e.target.value.trim()), 200); };
  document.getElementById('wf').onsubmit = async (ev) => {
    const f = new FormData(ev.target);
    const t = String(f.get('t')).trim();
    // The year comes from the tapped suggestion when the title is still the same.
    await sync.addWish(db, t, picked && picked.title === t ? picked.year : null); scheduleSync(); render();
  };
  // Thumbnails for the rows, filled in one by one (cached for offline).
  (async () => {
    for (const el of document.querySelectorAll('[data-wp]')) {
      const w = await db.get('wishlist', el.dataset.wp);
      if (!w) continue;
      try {
        const g = { key: `wish:${normalizeTitle(w.title)}:${w.year ?? ''}`, title: w.title, year: w.year, isTv: false };
        let url = await posterFor(g);
        if (!url) {
          const m = (await tmdb.match(w.title, w.year, false)) ?? (await tmdb.match(w.title, w.year, true));
          if (m?.posterPath) { await tmdb.posterBlob(g.key, m.posterPath); posterUrls.delete(g.key); url = await posterFor(g); }
        }
        if (url) { el.style.backgroundImage = `url(${url})`; el.innerHTML = ''; }
      } catch { /* offline: keeps the tinted placeholder */ }
    }
  })();
  document.querySelectorAll('[data-del]').forEach((b) => b.onclick = async () => { await sync.removeWish(db, b.dataset.del); scheduleSync(); render(); });
  document.querySelectorAll('[data-find]').forEach((b) => b.onclick = async () => {
    const w = await db.get('wishlist', b.dataset.find);
    const p = await sync.getProfile(db);
    const out = document.getElementById(`r-${w.uid}`);
    // 1) the person's own link templates (open in the browser, nothing is fetched or scraped)
    let html = (srcUrl(p, p.data.sites?.download) ? siteButton('Download', 'download', srcUrl(p, p.data.sites.download), w.title, w.year, p.data.region, 'btn sm') + ' ' : '') + p.data.sources.map((s) => `<a class="btn sec sm" target="_blank" rel="noopener" href="${esc(buildLink(s.url, { title: w.title, year: w.year, region: p.data.region }))}">${esc(s.name)}</a> `).join('');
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

function bindProfile() {
  const $ = (id) => document.getElementById(id);
  $('so').onclick = () => signOut(true);
  $('sp').onclick = async () => {
    const p = await sync.getProfile(db);
    p.data.displayName = $('dn').value.trim(); p.data.region = ($('rg').value.trim() || 'US').toUpperCase(); p.shareSources = $('sh').checked;
    await sync.saveProfile(db, p); scheduleSync(); toast('Saved');
  };
  // Linked sites + library sharing.
  $('ssv').onclick = async () => {
    const sites = { download: $('sd').value, watch: $('sw').value, anime: $('sa2').value };
    $('sie').textContent = '';
    const p = await sync.getProfile(db);
    p.data.sites = sites; p.data.shareLibrary = $('shl').checked;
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
  // Download info: saves the account data as a .json file.
  $('adl').onclick = async () => {
    $('ae').textContent = '';
    try {
      const data = await api.exportAccount($('ap').value);
      const url = URL.createObjectURL(new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' }));
      const link = document.createElement('a'); link.href = url; link.download = 'reelshelf-my-info.json'; link.click();
      setTimeout(() => URL.revokeObjectURL(url), 5000); $('ap').value = '';
    } catch (e) { $('ae').textContent = e.message; }
  };
  // Delete account: needs the password and a final yes.
  $('adel').onclick = async () => {
    $('ae').textContent = '';
    if (!$('ap').value) { $('ae').textContent = 'Type your password first'; return; }
    if (!confirm('Delete your account and everything stored for it? This cannot be undone.')) return;
    try { await api.deleteAccount($('ap').value); await signOut(false); toast('Account deleted'); }
    catch (e) { $('ae').textContent = e.message; }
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
  // Admin: read the crash reports apps have sent (text is escaped, it comes from other devices).
  if ($('cr')) {
    const showReports = async () => {
      try {
        const { reports } = await api.reports();
        $('crx').hidden = reports.length === 0;
        $('crl').innerHTML = reports.length ? reports.map((r) => `<details class="card"><summary>${esc(r.kind)} · ${esc(r.username)} · v${esc(r.appVersion)} · ${esc(new Date(r.occurredAt).toLocaleString())}</summary>
          <p class="mut">${esc(r.device)} (${esc(r.platform)})</p><p>${esc(r.message)}</p><pre style="white-space:pre-wrap;font-size:11px;max-height:240px;overflow:auto">${esc(r.stack)}</pre></details>`).join('') : '<p class="mut">No reports.</p>';
      } catch (e) { toast(e.message); }
    };
    $('cr').onclick = showReports;
    $('crx').onclick = async () => { try { await api.clearReports(); await showReports(); } catch (e) { toast(e.message); } };
  }
  if ($('iv')) $('iv').onclick = async () => { try { $('ic').textContent = (await api.invite(false)).code; } catch (e) { toast(e.message); } };
}

// ---- Start ----
(async () => {
  await loadSession();
  // One-time repair: an older service worker cached TMDB searches wrongly, so many titles were matched to the
  // same movie and its poster. Clear those matches once; they are looked up again correctly.
  try {
    if (((await db.get('meta', 'dataFix')) ?? 0) < 2) {
      await db.clear('tmdb'); await db.clear('posters');
      await db.put('meta', 'dataFix', 2);
    }
  } catch { /* storage unavailable: nothing to repair */ }
  if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js').catch(() => {});
  if (!location.hash) location.hash = token ? '#/library' : '#/login';
  await render();
  scheduleSync(500);
})();


// Sticky category bar: slide it away when scrolling down, bring it back as soon as the page scrolls up.
(() => {
  let last = window.scrollY;
  window.addEventListener('scroll', () => {
    const bar = document.querySelector('.bar');
    const y = window.scrollY;
    if (bar) {
      // Sit right under the page header, whatever its height is on this phone.
      const h = document.querySelector('header');
      if (h) bar.style.top = `${h.offsetHeight}px`;
      if (y > last + 6 && y > 80) bar.classList.add('hide');
      else if (y < last - 6 || y <= 80) bar.classList.remove('hide');
    }
    last = y;
  }, { passive: true });
})();
