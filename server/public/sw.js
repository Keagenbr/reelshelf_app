// Service worker: caches the app shell so Reelshelf opens offline.
// Static files: cache first, refreshed in the background. API calls are never cached.
const CACHE = 'reelshelf-shell-v9';
const SHELL = ['./', 'index.html', 'style.css', 'manifest.webmanifest', 'icon.svg',
  'js/app.js', 'js/api.js', 'js/db.js', 'js/sync.js', 'js/parser.js', 'js/links.js', 'js/tmdb.js', 'js/library.js', 'js/anilist-cb.js', 'js/icons.js', 'anilist.html'];

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(CACHE).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting()));
});
self.addEventListener('activate', (e) => {
  // Remove old shell versions
  e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== CACHE).map((k) => caches.delete(k)))).then(() => self.clients.claim()));
});
self.addEventListener('fetch', (e) => {
  const url = new URL(e.request.url);
  if (e.request.method !== 'GET' || url.origin !== location.origin) return; // TMDB, posters, etc. go straight to the network
  if (/^\/(auth|me|sync|library|admin|users|health|anilist|tmdb)(\/|$)/.test(url.pathname)) return; // API: never cached
  e.respondWith(caches.open(CACHE).then(async (c) => {
    const hit = await c.match(e.request, { ignoreSearch: true });
    const net = fetch(e.request).then((r) => { if (r.ok) c.put(e.request, r.clone()); return r; }).catch(() => hit);
    return hit || net;
  }));
});
