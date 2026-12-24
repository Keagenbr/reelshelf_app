// Two-way sync between the Reelshelf watch list and the user's AniList anime list.
// Runs in YOUR browser (and, ported to Dart, in the desktop/Android app), never on the server:
// AniList blocks the shared Cloudflare Workers addresses, and this way the token stays on your device.
//
// How titles are matched: AniList lists every season as its own entry ("Show", "Show Season 2").
// Reelshelf has one title with seasons. Both sides are reduced to a base title (season words
// removed). Seasons are then paired by the season number in the AniList title, or by start date.

const GQL = 'https://graphql.anilist.co';
const TV_FORMATS = ['TV', 'TV_SHORT', 'ONA'];
const MAX_PUSHES = 25;   // AniList allows about 90 requests a minute
const MAX_SEARCHES = 10;

// Run a GraphQL request against AniList. Throws an Error with a readable message on failure.
export async function gql(token, query, variables = {}) {
  const res = await globalThis.fetch(GQL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Accept: 'application/json', Authorization: `Bearer ${token}` },
    body: JSON.stringify({ query, variables }),
  });
  let data = null;
  try { data = await res.json(); } catch { /* not JSON */ }
  if (res.status === 401 || res.status === 400 && data?.errors?.some((e) => /invalid token/i.test(e.message))) {
    throw new Error('AniList rejected the login. Connect AniList again.');
  }
  if (res.status === 429) throw new Error('AniList is busy. Try again in a minute.');
  if (!res.ok || data?.errors?.length) throw new Error(data?.errors?.[0]?.message || `AniList error ${res.status}`);
  return data.data;
}

export const VIEWER_QUERY = 'query { Viewer { id name } }';

const LIST_QUERY = `query($userId:Int){ MediaListCollection(userId:$userId,type:ANIME){ lists{ entries{
  mediaId status progress updatedAt
  media{ id format episodes seasonYear startDate{year month} title{romaji english native} synonyms } } } } }`;
const SEARCH_QUERY = `query($q:String){ Page(perPage:8){ media(search:$q,type:ANIME){
  id format episodes seasonYear startDate{year month} title{romaji english native} synonyms } } }`;
const SAVE_MUTATION = `mutation($mediaId:Int,$status:MediaListStatus,$progress:Int){
  SaveMediaListEntry(mediaId:$mediaId,status:$status,progress:$progress){ id status progress } }`;

// ---------- Title helpers ----------
export function norm(s) {
  return String(s ?? '').normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
    .replace(/&/g, ' and ').replace(/[^a-z0-9]+/g, ' ').trim().replace(/^the /, '');
}
// Title without season words, so every season of a show shares one base.
export function baseOf(title) {
  return norm(title)
    .replace(/\b(season|part|cour)\s*\d+\b/g, ' ')
    .replace(/\b\d+(st|nd|rd|th)\s+season\b/g, ' ')
    .replace(/\b(the )?final season\b/g, ' ')
    .replace(/\s+/g, ' ').trim();
}
function declaredSeason(titles) {
  for (const t of titles) {
    const n = norm(t);
    const m = n.match(/\bseason (\d+)\b/) || n.match(/\b(\d+)(?:st|nd|rd|th) season\b/);
    if (m) return +m[1];
  }
  return null;
}
const variantsOf = (media) => [media.title?.romaji, media.title?.english, media.title?.native, ...(media.synonyms ?? [])].filter(Boolean);
const startKey = (media) => (media.startDate?.year ?? media.seasonYear ?? 9999) * 100 + (media.startDate?.month ?? 0);

// Pick the AniList media for one local unit from a list of candidate media objects.
function pickMedia(unit, medias) {
  const base = baseOf(unit.title);
  const same = medias.filter((m) => variantsOf(m).some((v) => baseOf(v) === base));
  if (unit.season == null) {
    const movies = same.filter((m) => m.format === 'MOVIE');
    return movies.find((m) => unit.year && Math.abs((m.seasonYear ?? m.startDate?.year ?? 0) - unit.year) <= 1) ?? movies[0] ?? null;
  }
  const tv = same.filter((m) => TV_FORMATS.includes(m.format)).sort((a, b) => startKey(a) - startKey(b) || a.id - b.id);
  const declared = tv.find((m) => declaredSeason(variantsOf(m)) === unit.season);
  if (declared) return declared;
  // Season 1 is the one with no season word, or the earliest. Later seasons need a declared number
  // or a clean date order of entries that have no number.
  const numbered = tv.filter((m) => declaredSeason(variantsOf(m)) != null).length;
  if (unit.season === 1) return tv.find((m) => declaredSeason(variantsOf(m)) == null) ?? tv[0] ?? null;
  return numbered === 0 ? (tv[unit.season - 1] ?? null) : null;
}

// ---------- Build the local units from the desktop library lists ----------
// A unit is one AniList entry's worth of local files: a movie, or one season of a series.
export function buildUnits(snapshots) {
  const units = new Map();
  for (const items of snapshots) {
    for (const it of items) {
      if (!it.anime || !it.watchKey) continue;
      const isTv = it.season != null;
      const key = isTv ? `tv:${norm(it.title)}:${it.season}` : `movie:${norm(it.title)}:${it.year ?? ''}`;
      if (!units.has(key)) units.set(key, { key, title: it.title, year: it.year ?? null, season: isTv ? it.season : null, eps: new Map() });
      units.get(key).eps.set(it.watchKey, it.episode ?? 1); // the same file from two computers counts once
    }
  }
  return [...units.values()].map((u) => ({ ...u, eps: [...u.eps].map(([key, ep]) => ({ key, ep })).sort((a, b) => a.ep - b.ep) }));
}

// ---------- The sync ----------
// [watched] is a Map key -> {status, updatedAt} read from the watched table.
// Returns what to write locally and what was pushed; [writeWatched] and [pushEntry] are injected so tests need no network.
export async function runSync({ token, aniUserId, units, watched, writeWatched }) {
  const data = await gql(token, LIST_QUERY, { userId: aniUserId });
  const entries = (data.MediaListCollection?.lists ?? []).flatMap((l) => l.entries);
  const byMedia = new Map(entries.map((e) => [e.media.id, e]));
  const listed = entries.map((e) => e.media);

  const writes = [];          // rows for the watched table
  let pulled = 0, pushed = 0, searches = 0, truncated = false;
  const unmatched = [];

  for (const u of units) {
    let media = pickMedia(u, listed);
    let entry = media ? byMedia.get(media.id) : null;
    const rows = u.eps.map((e) => ({ ...e, cur: watched.get(e.key) ?? { status: 0, updatedAt: 0 } }));
    const localAt = Math.max(0, ...rows.map((r) => r.cur.updatedAt));
    const wCount = rows.filter((r) => r.cur.status === 1).length;
    const planned = rows.filter((r) => r.cur.status === 2).length;
    const anyLocal = rows.some((r) => r.cur.status !== 0);

    // An anime that is not on the AniList list yet: look it up, but only when there is something to send.
    if (!entry && anyLocal && (wCount > 0 || planned > 0)) {
      if (searches >= MAX_SEARCHES) { truncated = true; continue; }
      searches++;
      try {
        const found = await gql(token, SEARCH_QUERY, { q: u.title });
        media = pickMedia(u, found.Page?.media ?? []);
      } catch { media = null; }
    }
    if (!media) { unmatched.push(u.title + (u.season ? ` S${u.season}` : '')); continue; }

    const aStatus = entry?.status ?? null;
    const aProgress = entry?.progress ?? 0;
    const aAt = (entry?.updatedAt ?? 0) * 1000;

    if (entry && (aAt > localAt || !anyLocal)) {
      // AniList is newer (or there is nothing local yet): apply it to the local statuses.
      const stamp = Math.max(aAt, 1);
      const want = new Map();
      if (aStatus === 'COMPLETED') rows.forEach((r) => want.set(r.key, 1));
      else if (aStatus === 'CURRENT' || aStatus === 'REPEATING') rows.forEach((r) => want.set(r.key, r.ep <= aProgress ? 1 : (r.ep === aProgress + 1 ? 3 : 0)));
      else if (aStatus === 'PLANNING') rows.forEach((r) => want.set(r.key, r.cur.status === 1 ? 1 : 2));
      for (const r of rows) {
        if (want.has(r.key) && want.get(r.key) !== r.cur.status) { writes.push({ key: r.key, status: want.get(r.key), updatedAt: stamp }); pulled++; }
      }
    } else if (anyLocal && localAt > aAt) {
      // Local is newer: send it to AniList.
      let status, progress;
      if (wCount > 0 && wCount >= rows.length) { status = 'COMPLETED'; progress = media.episodes ?? rows.length; }
      else if (wCount > 0) { status = 'CURRENT'; progress = wCount; }
      else if (planned > 0) { status = 'PLANNING'; progress = 0; }
      else continue; // only "watching" markers: nothing to report
      if (status === aStatus && progress === aProgress) continue;
      if (pushed >= MAX_PUSHES) { truncated = true; continue; }
      await gql(token, SAVE_MUTATION, { mediaId: media.id, status, progress });
      pushed++;
    }
  }
  if (writes.length) await writeWatched(writes);
  return { pulled, pushed, unmatched: unmatched.slice(0, 15), unmatchedCount: unmatched.length, truncated };
}
