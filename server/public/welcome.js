// The interactive demo on welcome.html. Everything is fake sample data held in memory:
// nothing is stored, no network calls are made, and no account is needed.

// Made-up titles (no real films), each with a poster colour. kind: movie | series | anime.
const TITLES = [
  { id: 1, name: 'Neon Harbor', year: 2023, kind: 'movie', color: ['#1f4d4a', '#0f2a35'] },
  { id: 2, name: 'The Last Lantern', year: 2021, kind: 'movie', color: ['#5a4a1f', '#2a2010'] },
  { id: 3, name: 'Paper Moons', year: 2019, kind: 'movie', color: ['#2b3a67', '#141b36'] },
  { id: 4, name: 'Iron Orchard', year: 2024, kind: 'movie', color: ['#5b2a3a', '#2a1019'] },
  { id: 5, name: 'Salt & Static', year: 2018, kind: 'movie', color: ['#3d2b5e', '#1a1030'] },
  { id: 6, name: 'Glass Kingdom', year: 2022, kind: 'movie', color: ['#4a2f1f', '#22140b'] },
  { id: 7, name: 'Harbor Lights', year: 2022, kind: 'series', color: ['#1f4d4a', '#102a2a'], eps: '3 seasons' },
  { id: 8, name: 'Quiet Signal', year: 2020, kind: 'series', color: ['#5b2a3a', '#2a1019'], eps: '2 seasons' },
  { id: 9, name: 'Northbound', year: 2024, kind: 'series', color: ['#2b3a67', '#141b36'], eps: '1 season' },
  { id: 10, name: 'Moonlit Blade', year: 2021, kind: 'anime', color: ['#3d2b5e', '#1a1030'], eps: '24 episodes' },
  { id: 11, name: 'Sky Courier Mio', year: 2023, kind: 'anime', color: ['#1f4d4a', '#0f2a35'], eps: '12 episodes' },
  { id: 12, name: 'Ember Academy', year: 2019, kind: 'anime', color: ['#5a4a1f', '#2a2010'], eps: '26 episodes' },
];
const status = { 1: 3, 3: 2, 7: 3, 5: 1, 10: 2 }; // id -> 0 none, 1 watched, 2 to watch, 3 watching
const LABEL = { 1: 'Watched', 2: 'To watch', 3: 'Watching' };
const wishlist = [
  { name: 'Midnight Cartographer', year: 2026, state: 'Wanted' },
  { name: 'Riverstone', year: 2025, state: 'Wanted' },
  { name: 'The Quiet Fleet', year: 2024, state: 'Downloading' },
];

let tab = 'library';
let kind = 'movie';
let sheet = null; // the title whose sheet is open

const phone = document.getElementById('phone');
// Escape text before putting it in HTML (the titles are fixed here, but this keeps the habit safe).
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

function tile(t) {
  const st = status[t.id] || 0;
  return `<button class="tile" data-open="${t.id}">
    <div class="po" style="background:linear-gradient(160deg,${t.color[0]},${t.color[1]})">${esc(t.name)}</div>
    ${st ? `<span class="dot s${st}">${LABEL[st]}</span>` : ''}
    <div class="tl">${t.year}${t.eps ? ' · ' + esc(t.eps) : ''}</div></button>`;
}

function libraryView() {
  const list = TITLES.filter((t) => t.kind === kind);
  const watching = TITLES.filter((t) => status[t.id] === 3);
  return `<div class="ph-head"><h3>Library</h3></div><div class="ph-body">
    <div class="chips">${['movie', 'series', 'anime'].map((k) => `<button class="chip ${kind === k ? 'on' : ''}" data-kind="${k}">${k === 'movie' ? 'Movies' : k === 'series' ? 'Series' : 'Anime'}</button>`).join('')}</div>
    ${watching.length ? `<div class="row-title">Continue watching</div><div class="grid">${watching.slice(0, 3).map(tile).join('')}</div>` : ''}
    <div class="row-title">All ${kind === 'movie' ? 'movies' : kind}</div><div class="grid">${list.map(tile).join('')}</div></div>`;
}

function wishlistView() {
  return `<div class="ph-head"><h3>Wishlist</h3></div><div class="ph-body">
    ${wishlist.map((w, i) => `<div class="wrow"><div class="sp"><b>${esc(w.name)}</b> (${w.year})<small>${esc(w.state)}</small></div>
      <button data-wish="${i}">${w.state === 'Wanted' ? 'Mark downloading' : w.state === 'Downloading' ? 'Mark downloaded' : 'Remove'}</button></div>`).join('') || '<p class="mut">Your wishlist is empty.</p>'}
    <div class="wrow"><div class="sp"><small>In the real app, tapping a title shows where to watch it legally in your country and opens the sites you chose.</small></div></div></div>`;
}

function settingsView() {
  return `<div class="ph-head"><h3>Settings</h3></div><div class="ph-body">
    <div class="setrow">Video folders<small>Choose the folders Reelshelf scans for movies and series</small></div>
    <div class="setrow">Downloads (Android)<small>Speed limits, schedule, Wi-Fi only, seeding rules</small></div>
    <div class="setrow">Friends<small>Share your library with people you trust, view theirs</small></div>
    <div class="setrow">Crash reports<small>Optional: send problems to your own server</small></div>
    <div class="setrow"><a href="./#/login">Sign in</a> or <a href="./#/login/signup">create an account</a> to use it for real.</div></div>`;
}

function sheetView() {
  if (!sheet) return '';
  const st = status[sheet.id] || 0;
  return `<div class="sheet"><button class="close" data-close aria-label="Close">&times;</button>
    <h3>${esc(sheet.name)} (${sheet.year})</h3>
    <div class="mut" style="font-size:13px">${sheet.kind === 'movie' ? 'Movie' : sheet.kind === 'series' ? 'Series' : 'Anime'}${sheet.eps ? ' · ' + esc(sheet.eps) : ''}</div>
    <div class="chips" style="margin-top:12px">${[3, 2, 1].map((n) => `<button class="chip ${st === n ? 'on' : ''}" data-status="${n}">${LABEL[n]}</button>`).join('')}
      ${st ? '<button class="chip" data-status="0">Clear</button>' : ''}</div>
    <div class="btns"><button class="btn" disabled>Watch now</button><button class="btn sec" disabled>Download</button></div>
    <div class="mut" style="font-size:12px;margin-top:8px">Watch and Download are switched off in the demo.</div></div>`;
}

function draw() {
  const body = tab === 'library' ? libraryView() : tab === 'wishlist' ? wishlistView() : settingsView();
  const nav = [['library', 'Library'], ['wishlist', 'Wishlist'], ['settings', 'Settings']]
    .map(([k, l]) => `<button class="${tab === k ? 'on' : ''}" data-tab="${k}">${l}</button>`).join('');
  phone.innerHTML = `${body}<div class="ph-nav">${nav}</div>${sheetView()}`;
}

// One click handler for the whole demo (clicks are matched by their data- attributes).
phone.addEventListener('click', (e) => {
  const el = e.target.closest('[data-tab],[data-kind],[data-open],[data-status],[data-close],[data-wish]');
  if (!el) return;
  if (el.dataset.tab) { tab = el.dataset.tab; sheet = null; }
  else if (el.dataset.kind) kind = el.dataset.kind;
  else if (el.dataset.open) sheet = TITLES.find((t) => t.id === Number(el.dataset.open));
  else if (el.dataset.status !== undefined) {
    const n = Number(el.dataset.status);
    if (n) status[sheet.id] = n; else delete status[sheet.id];
  } else if (el.dataset.close !== undefined) sheet = null;
  else if (el.dataset.wish !== undefined) {
    const w = wishlist[Number(el.dataset.wish)];
    if (w.state === 'Wanted') w.state = 'Downloading';
    else if (w.state === 'Downloading') w.state = 'Downloaded';
    else wishlist.splice(Number(el.dataset.wish), 1);
  }
  draw();
});

draw();
