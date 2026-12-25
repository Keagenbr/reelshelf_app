// Tests for the public AniList profile reader. AniList itself is replaced by a stub (globalThis.fetch),
// so nothing here touches the network. Run with: node --no-warnings test/anilist-tests.mjs

import assert from 'node:assert/strict';
import worker from '../src/index.js';
import { baseOf, fetchPublicList, downloadedIds } from '../public/js/anilist.js';
import { makeD1 } from './d1shim.mjs';

const realFetch = globalThis.fetch;
let passed = 0;
async function test(name, fn) { await fn(); passed++; console.log(`ok - ${name}`); }

// ---- Public AniList profile (AniList is replaced by a stub; nothing touches the network) ----
const media = (id, romaji, extra = {}) => ({ id, format: 'TV', episodes: 12, seasonYear: 2020, genres: ['Action'], synonyms: [],
  description: 'A <i>great</i> show.<br>Second line &amp; more.', trailer: { id: 'abc123XYZ', site: 'youtube' },
  coverImage: { large: 'https://s4.anilist.co/file/x.jpg' }, title: { romaji, english: null }, ...extra });
const fakeFetch = (payload, status = 200) => async (url, init) => {
  assert.equal(String(url), 'https://graphql.anilist.co'); // the only host the app may call
  assert.equal(init.headers.Authorization, undefined); // public profile: no token is ever sent
  return new Response(JSON.stringify(payload), { status });
};
const listPayload = (entries) => ({ data: { MediaListCollection: { user: { id: 5, name: 'kei' }, lists: [{ entries }, { entries }] } } });

await test('baseOf drops season words so every season shares one base', () => {
  assert.equal(baseOf('Attack on Titan Season 2'), baseOf('Attack on Titan'));
  assert.equal(baseOf('The Show 3rd Season'), 'show');
});

await test('a public list is read, de-duplicated and cleaned', async () => {
  const f = fakeFetch(listPayload([{ status: 'CURRENT', progress: 3, score: 8, updatedAt: 10, media: media(1, 'Show A') }]));
  const r = await fetchPublicList('kei', f);
  assert.equal(r.user.name, 'kei'); assert.equal(r.entries.length, 1); // the repeated custom list is ignored
  assert.equal(r.entries[0].media.description, 'A great show.\nSecond line & more.'); // tags removed
  assert.equal(r.entries[0].media.trailer, 'abc123XYZ');
});

await test('only AniList image hosts and well-formed trailer ids are kept', async () => {
  const bad = media(2, 'Show B', { coverImage: { large: 'https://evil.example/x.jpg' }, trailer: { id: '"><script>', site: 'youtube' } });
  const r = await fetchPublicList('kei', fakeFetch(listPayload([{ status: 'PLANNING', progress: 0, updatedAt: 1, media: bad }])));
  assert.equal(r.entries[0].media.cover, null); assert.equal(r.entries[0].media.trailer, null);
});

await test('bad names, private profiles and unknown users give a clear message', async () => {
  await assert.rejects(() => fetchPublicList('x'), /2 to 20/);
  await assert.rejects(() => fetchPublicList('kei', fakeFetch({ errors: [{ message: 'Private User' }] }, 403)), /private/i);
  await assert.rejects(() => fetchPublicList('kei', fakeFetch({ errors: [{ message: 'User not found' }] }, 404)), /No AniList user/);
});

await test('downloaded: entries whose title matches an anime in the library, in any language or season', async () => {
  const f = fakeFetch(listPayload([
    { status: 'COMPLETED', progress: 12, updatedAt: 3, media: media(1, 'Shingeki no Kyojin', { synonyms: ['Attack on Titan'] }) },
    { status: 'PLANNING', progress: 0, updatedAt: 2, media: media(2, 'Other Show') },
  ]));
  const { entries } = await fetchPublicList('kei', f);
  const ids = downloadedIds(entries, ['Attack on Titan Season 2']);
  assert.ok(ids.has(1)); assert.ok(!ids.has(2));
});

// ---- Through the Worker ----
const env = { DB: makeD1(), BOOTSTRAP_CODE: 'FIRST-RUN-CODE-1234', PWNED_CHECK: 'off' };
async function call(method, path, { body, token } = {}) {
  const headers = { 'Content-Type': 'application/json', 'CF-Connecting-IP': '9.9.9.9' };
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await worker.fetch(new Request(`https://api.test${path}`, { method, headers, body: body ? JSON.stringify(body) : undefined }), env);
  return { status: res.status, data: await res.json() };
}
const su = await call('POST', '/auth/signup', { body: { username: 'aniuser', password: 'correct horse battery', inviteCode: 'FIRST-RUN-CODE-1234' } });
const tok = su.data.token;

await test('the server does not handle AniList (the browser reads the public profile itself)', async () => {
  assert.equal((await call('GET', '/anilist', { token: tok })).status, 404);
});

await test('TMDB proxy: needs login, needs the server key, adds the key itself, allows only known paths', async () => {
  assert.equal((await call('GET', '/tmdb/search/movie?query=x')).status, 401);
  assert.equal((await call('GET', '/tmdb/search/movie?query=x', { token: tok })).status, 503); // no TMDB_KEY yet
  env.TMDB_KEY = 'server-secret';
  let seen = null;
  globalThis.fetch = async (url) => { seen = new URL(String(url)); return new Response(JSON.stringify({ results: [{ id: 1 }] }), { status: 200 }); };
  const ok = await call('GET', '/tmdb/search/movie?query=Rango&api_key=stolen', { token: tok });
  assert.equal(ok.status, 200); assert.equal(ok.data.results[0].id, 1);
  assert.equal(seen.pathname, '/3/search/movie');
  assert.equal(seen.searchParams.get('api_key'), 'server-secret'); // the caller's key is ignored
  assert.equal(seen.searchParams.get('query'), 'Rango');
  assert.equal((await call('GET', '/tmdb/account', { token: tok })).status, 404);
  assert.equal((await call('GET', '/tmdb/tv/5/season/2', { token: tok })).status, 200);
  assert.equal((await call('GET', '/tmdb/movie/5/videos', { token: tok })).status, 200); // trailers for the info popup
  assert.equal((await call('GET', '/tmdb/collection/10', { token: tok })).status, 200); // movie series in release order
  globalThis.fetch = realFetch; delete env.TMDB_KEY;
});

console.log(`\n${passed} tests passed`);
