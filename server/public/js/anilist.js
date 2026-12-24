// Reads a PUBLIC AniList profile (no login, no token). AniList is called straight from the browser:
// it blocks the shared Cloudflare Workers addresses, so the server is never involved.

const GQL = 'https://graphql.anilist.co';

// Run a GraphQL request against AniList. Throws an Error with a readable message on failure.
export async function gql(query, variables = {}, fetchImpl = globalThis.fetch) {
  const res = await fetchImpl(GQL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
    body: JSON.stringify({ query, variables }),
  });
  let data = null;
  try { data = await res.json(); } catch { /* not JSON */ }
  if (res.status === 429) throw new Error('AniList is busy. Try again in a minute.');
  const msg = data?.errors?.[0]?.message;
  if (msg && /private/i.test(msg)) throw new Error('That AniList profile is private. In AniList go to Settings > Anime & Manga and turn off "Private", or use a public profile.');
  if (msg && /not found/i.test(msg)) throw new Error('No AniList user with that name.');
  if (!res.ok || data?.errors?.length) throw new Error(msg || `AniList error ${res.status}`);
  return data.data;
}

const LIST_QUERY = `query($u:String){ MediaListCollection(userName:$u,type:ANIME){ user{ id name } lists{ entries{
  status progress score(format:POINT_10) updatedAt
  media{ id format episodes seasonYear genres synonyms description(asHtml:false) trailer{ id site }
    coverImage{ large } title{ romaji english } } } } } }`;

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

// AniList descriptions contain a little HTML (<br>, <i>). Turn it into plain text; it is shown with textContent.
const plain = (s) => String(s ?? '').replace(/<br\s*\/?>/gi, '\n').replace(/<[^>]*>/g, '').replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#039;|&#39;/g, "'").trim();
// Only AniList's own image host is accepted, so a odd value can never become another site's URL.
const safeCover = (u) => (typeof u === 'string' && u.startsWith('https://s4.anilist.co/') ? u : null);
const safeYoutube = (t) => (t?.site?.toLowerCase() === 'youtube' && /^[A-Za-z0-9_-]{6,20}$/.test(t.id ?? '') ? t.id : null);

// Everything on a public list, newest change first. Each entry: { id, status, progress, score, updatedAt, media }.
export async function fetchPublicList(userName, fetchImpl) {
  const name = String(userName ?? '').trim();
  if (!/^[A-Za-z0-9_]{2,20}$/.test(name)) throw new Error('An AniList user name has 2 to 20 letters, digits or underscores.');
  const data = await gql(LIST_QUERY, { u: name }, fetchImpl);
  const col = data.MediaListCollection;
  const seen = new Set();
  const entries = [];
  for (const l of col?.lists ?? []) {
    for (const e of l.entries ?? []) {
      if (seen.has(e.media.id)) continue; // custom lists repeat entries
      seen.add(e.media.id);
      const m = e.media;
      entries.push({
        id: m.id, status: e.status, progress: e.progress ?? 0, score: e.score || null, updatedAt: e.updatedAt ?? 0,
        media: {
          id: m.id, format: m.format ?? null, episodes: m.episodes ?? null, year: m.seasonYear ?? null,
          genres: (m.genres ?? []).slice(0, 4), names: [m.title?.romaji, m.title?.english, ...(m.synonyms ?? [])].filter(Boolean),
          title: m.title?.english || m.title?.romaji || 'Untitled', romaji: m.title?.romaji ?? '',
          description: plain(m.description).slice(0, 1200), trailer: safeYoutube(m.trailer), cover: safeCover(m.coverImage?.large),
        },
      });
    }
  }
  entries.sort((a, b) => b.updatedAt - a.updatedAt);
  return { user: { id: col?.user?.id ?? null, name: col?.user?.name ?? name }, entries };
}

// Which AniList entries do you already have as files? [localTitles] are titles of anime in your library.
export function downloadedIds(entries, localTitles) {
  const bases = new Set(localTitles.map(baseOf).filter(Boolean));
  const ids = new Set();
  for (const e of entries) if (e.media.names.some((n) => bases.has(baseOf(n)))) ids.add(e.id);
  return ids;
}

// Plain labels for the list statuses.
export const ANI_GROUPS = [
  { key: 'watching', label: 'Watching', statuses: ['CURRENT', 'REPEATING'] },
  { key: 'planning', label: 'Plan to watch', statuses: ['PLANNING'] },
  { key: 'watched', label: 'Watched', statuses: ['COMPLETED'] },
];
