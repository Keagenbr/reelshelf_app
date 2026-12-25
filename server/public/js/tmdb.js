// Minimal TMDB client for the browser: match a title, get a poster, find where it streams.
// The API key is stored on this device only (fine for a private app). Results are cached for offline use.
import { normalizeTitle } from './parser.js';

const BASE = 'https://api.themoviedb.org/3';
// TMDB poster paths look like "/abc123.jpg". Anything else is dropped before it can reach a URL or the page.
export const safePath = (p) => (typeof p === 'string' && /^\/[A-Za-z0-9._-]{1,80}$/.test(p) ? p : null);
export const IMG = 'https://image.tmdb.org/t/p/w342';

// [proxyGet] asks our own server instead (it holds a TMDB key), used when this device has no key of its own.
export function makeTmdb(db, getKey, fetchImpl = (...a) => fetch(...a), proxyGet = null) {
  async function get(path, params) {
    const key = getKey();
    if (!key && proxyGet) return proxyGet(path, params);
    if (!key) throw new Error('Add your TMDB key in Settings');
    const qs = new URLSearchParams({ api_key: key, ...params });
    const res = await fetchImpl(`${BASE}${path}?${qs}`);
    if (res.status === 401) throw new Error('TMDB rejected the API key');
    if (!res.ok) throw new Error(`TMDB error ${res.status}`);
    return res.json();
  }

  // Pick the best of the first hits: same title first, then the closest year, then TMDB's own order.
  // Below 0.75 confidence means "needs review".
  function pick(json, titleKey, dateKey, wantTitle, wantYear) {
    const list = (json.results ?? []).slice(0, 10);
    if (!list.length) return null;
    const want = normalizeTitle(wantTitle);
    let r = list[0], best = -1;
    list.forEach((x, n) => {
      const y = parseInt((x[dateKey] ?? '').slice(0, 4), 10);
      let sc = normalizeTitle(x[titleKey] ?? '') === want ? 10 : 0;
      if (wantYear && y) { const d = Math.abs(y - wantYear); sc += d === 0 ? 3 : d === 1 ? 1.5 : 0; }
      sc -= n * 0.1;
      if (sc > best) { best = sc; r = x; }
    });
    let conf = normalizeTitle(r[titleKey] ?? '') === want ? 1.0 : 0.6;
    const y = parseInt((r[dateKey] ?? '').slice(0, 4), 10);
    if (wantYear && y && Math.abs(y - wantYear) > 1) conf *= 0.7;
    return { id: r.id, title: r[titleKey], year: y || null, posterPath: safePath(r.poster_path), confidence: conf, needsReview: conf < 0.75 };
  }

  const matchKey = (title, year, isTv) => `v2:${isTv ? 'tv' : 'movie'}:${normalizeTitle(title)}:${year ?? ''}`;
  // Cached answers only (no network), so the library can group quickly while drawing.
  const cachedMatch = async (title, year, isTv) => (await db.get('tmdb', matchKey(title, year, isTv)))?.value;
  const cachedCollection = async (movieId) => (await db.get('tmdb', `col:${movieId}`))?.value; // undefined = not looked up yet

  // Which movie series (TMDB "collection") does a film belong to? null when it stands alone.
  async function collectionOf(movieId) {
    const ck = `col:${movieId}`;
    const cached = await db.get('tmdb', ck);
    if (cached) return cached.value;
    const d = await get(`/movie/${movieId}`, {});
    const c = d.belongs_to_collection;
    const value = c ? { id: c.id, name: c.name } : null;
    await db.put('tmdb', ck, { value, at: Date.now() });
    return value;
  }

  // Every film of a series, oldest release first (films without a date go last).
  async function collectionParts(collectionId) {
    const ck = `colp:${collectionId}`;
    const cached = await db.get('tmdb', ck);
    if (cached) return cached.value;
    const d = await get(`/collection/${collectionId}`, {});
    const parts = (d.parts ?? []).map((r) => ({
      id: r.id, isTv: false, title: r.title ?? '', date: r.release_date ?? '',
      year: parseInt((r.release_date ?? '').slice(0, 4), 10) || null, posterPath: safePath(r.poster_path),
    })).filter((x) => x.title).sort((a, b) => (a.date || '9999').localeCompare(b.date || '9999'));
    const value = { name: d.name ?? '', parts };
    await db.put('tmdb', ck, { value, at: Date.now() });
    return value;
  }

  // For search results: if one of the top movie hits belongs to a series, return that series in release order.
  async function franchise(list) {
    for (const r of list.filter((x) => !x.isTv).slice(0, 3)) {
      try {
        const c = await collectionOf(r.id);
        if (c) return { ...(await collectionParts(c.id)), id: c.id };
      } catch { /* try the next hit */ }
    }
    return null;
  }

  // Match a library/wishlist title. Cached by type:title:year so repeat views work offline.
  async function match(title, year, isTv) {
    const ck = matchKey(title, year, isTv);
    const cached = await db.get('tmdb', ck);
    if (cached) return cached.value;
    let value;
    if (isTv) {
      value = pick(await get('/search/tv', { query: title }), 'name', 'first_air_date', title, year);
    } else {
      value = pick(await get('/search/movie', { query: title, ...(year ? { year } : {}) }), 'title', 'release_date', title, year);
      // A wrong year in a file name (e.g. "The Boss Baby (2021)") can hide the right film: search again without it.
      if (year && (!value || normalizeTitle(value.title) !== normalizeTitle(title))) {
        const alt = pick(await get('/search/movie', { query: title }), 'title', 'release_date', title, year);
        if (alt && (!value || normalizeTitle(alt.title) === normalizeTitle(title))) value = alt;
      }
    }
    await db.put('tmdb', ck, { value, at: Date.now() });
    return value;
  }

  // Where can it be streamed/rented/bought in [region]? Movies first, then series.
  async function availability(title, year, region) {
    for (const isTv of [false, true]) {
      const m = await match(title, year, isTv);
      if (!m) continue;
      const json = await get(`/${isTv ? 'tv' : 'movie'}/${m.id}/watch/providers`, {});
      const r = (json.results ?? {})[String(region).toUpperCase()] ?? {};
      const names = (k) => (r[k] ?? []).map((p) => p.provider_name);
      return { matchedTitle: m.title, stream: names('flatrate'), rent: names('rent'), buy: names('buy'), link: r.link ?? null };
    }
    return null;
  }

  // Download a poster once and keep the image blob, so posters show offline.
  async function posterBlob(groupKey, posterPath) {
    if (!posterPath) return null;
    const have = await db.get('posters', groupKey);
    if (have && have.path === posterPath) return have.blob;
    const res = await fetchImpl(IMG + posterPath);
    if (!res.ok) return null;
    const blob = await res.blob();
    await db.put('posters', groupKey, { path: posterPath, blob });
    return blob;
  }

  // Live wishlist search: movies and series matching what has been typed.
  function suggestions(json) {
    return (json.results ?? []).filter((r) => r.media_type !== 'person').slice(0, 8).map((r) => {
      const isTv = r.media_type === 'tv' || (!r.media_type && !!r.name);
      const date = (isTv ? r.first_air_date : r.release_date) ?? '';
      return { id: r.id, isTv, title: (isTv ? r.name : r.title) ?? '', year: parseInt(date.slice(0, 4), 10) || null, posterPath: safePath(r.poster_path) };
    }).filter((x) => x.title);
  }
  const searchMulti = async (q) => suggestions(await get('/search/multi', { query: q }));
  const trending = async () => suggestions(await get('/trending/all/week', {}));

  // Overview plus the best YouTube trailer for a matched title. Cached so the popup also opens offline.
  async function info(id, isTv) {
    const t = isTv ? 'tv' : 'movie';
    const ck = `info:${t}:${id}`;
    const cached = await db.get('tmdb', ck);
    if (cached) return cached.value;
    const [d, v] = await Promise.all([get(`/${t}/${id}`, {}), get(`/${t}/${id}/videos`, {})]);
    const vids = (v.results ?? []).filter((x) => x.site === 'YouTube');
    // Prefer an official Trailer, then any Trailer, then a Teaser.
    const best = vids.find((x) => x.type === 'Trailer' && x.official) ?? vids.find((x) => x.type === 'Trailer') ?? vids.find((x) => x.type === 'Teaser') ?? null;
    const value = {
      overview: d.overview ?? '', tagline: d.tagline ?? '', rating: d.vote_average ? Math.round(d.vote_average * 10) / 10 : null,
      genres: (d.genres ?? []).map((g) => g.name), trailerKey: best?.key ?? null,
    };
    await db.put('tmdb', ck, { value, at: Date.now() });
    return value;
  }

  return { match, cachedMatch, cachedCollection, collectionOf, collectionParts, franchise, availability, posterBlob, searchMulti, trending, info };
}
