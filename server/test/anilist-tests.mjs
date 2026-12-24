// Tests for the AniList two-way sync. AniList itself is replaced by a stub (globalThis.fetch),
// so nothing here touches the network. Run with: node --no-warnings test/anilist-tests.mjs

import assert from 'node:assert/strict';
import worker from '../src/index.js';
import { baseOf, buildUnits, runSync } from '../src/anilist.js';
import { makeD1 } from './d1shim.mjs';

let passed = 0;
async function test(name, fn) { await fn(); passed++; console.log(`ok - ${name}`); }

// ---- Fake AniList ----
const realFetch = globalThis.fetch;
let entries = [];     // the fake user's list
let saved = [];       // SaveMediaListEntry calls we received
let searchResult = []; // media returned by the search query
function fakeAniList() {
  globalThis.fetch = async (url, init) => {
    assert.equal(String(url), 'https://graphql.anilist.co'); // the only host the server may call
    const { query, variables } = JSON.parse(init.body);
    const ok = (data) => new Response(JSON.stringify({ data }), { status: 200 });
    if (query.includes('Viewer')) return ok({ Viewer: { id: 77, name: 'ani_user' } });
    if (query.includes('MediaListCollection')) return ok({ MediaListCollection: { lists: [{ entries }] } });
    if (query.includes('SaveMediaListEntry')) { saved.push(variables); return ok({ SaveMediaListEntry: { id: 1 } }); }
    if (query.includes('Page(')) return ok({ Page: { media: searchResult } });
    throw new Error('unexpected query');
  };
}

const media = (id, title, extra = {}) => ({ id, format: 'TV', episodes: 12, seasonYear: 2020, startDate: { year: 2020, month: 1 }, title: { romaji: title }, synonyms: [], ...extra });

await test('season words are stripped to one base title', () => {
  assert.equal(baseOf('Attack on Titan Season 2'), baseOf('Attack on Titan'));
  assert.equal(baseOf('Mob Psycho 100 2nd Season'), baseOf('Mob Psycho 100'));
  assert.notEqual(baseOf('Bleach'), baseOf('Naruto'));
});

await test('only anime files become units, one per season, duplicates counted once', () => {
  const a = [
    { title: 'Frieren', season: 1, episode: 1, watchKey: 'tv:frieren:1:1', anime: true },
    { title: 'Frieren', season: 1, episode: 2, watchKey: 'tv:frieren:1:2', anime: true },
    { title: 'Some Sitcom', season: 1, episode: 1, watchKey: 'tv:some sitcom:1:1', anime: false },
  ];
  const b = [{ title: 'Frieren', season: 1, episode: 2, watchKey: 'tv:frieren:1:2', anime: true }]; // second computer
  const units = buildUnits([a, b]);
  assert.equal(units.length, 1);
  assert.equal(units[0].eps.length, 2);
});

function unit(title, season, n) {
  return { key: `${title}:${season}`, title, year: null, season, eps: Array.from({ length: n }, (_, i) => ({ key: `tv:x:${season}:${i + 1}`, ep: i + 1 })) };
}

await test('pull: COMPLETED marks every episode watched, CURRENT marks progress and the next as watching', async () => {
  fakeAniList(); saved = [];
  entries = [{ mediaId: 1, status: 'COMPLETED', progress: 12, updatedAt: 1000, media: media(1, 'Show A') },
             { mediaId: 2, status: 'CURRENT', progress: 2, updatedAt: 1000, media: media(2, 'Show B') }];
  const writes = [];
  const r = await runSync({ token: 't', aniUserId: 1, watched: new Map(), writeWatched: async (w) => writes.push(...w),
    units: [{ ...unit('Show A', 1, 3), eps: [1, 2, 3].map((e) => ({ key: `a${e}`, ep: e })) }, { ...unit('Show B', 1, 4), eps: [1, 2, 3, 4].map((e) => ({ key: `b${e}`, ep: e })) }] });
  const by = Object.fromEntries(writes.map((w) => [w.key, w.status]));
  assert.deepEqual([by.a1, by.a2, by.a3], [1, 1, 1]);
  assert.deepEqual([by.b1, by.b2, by.b3, by.b4], [1, 1, 3, undefined]); // b4 is already 0
  assert.equal(r.pulled, 6); assert.equal(r.pushed, 0);
  globalThis.fetch = realFetch;
});

await test('push: newer local progress is sent to AniList as CURRENT with a count', async () => {
  fakeAniList(); saved = [];
  entries = [{ mediaId: 1, status: 'CURRENT', progress: 1, updatedAt: 1000, media: media(1, 'Show A') }];
  const watched = new Map([['a1', { status: 1, updatedAt: 5_000_000 }], ['a2', { status: 1, updatedAt: 5_000_000 }], ['a3', { status: 0, updatedAt: 0 }]]);
  const r = await runSync({ token: 't', aniUserId: 1, watched, writeWatched: async () => assert.fail('nothing to write locally'),
    units: [{ ...unit('Show A', 1, 3), eps: [1, 2, 3].map((e) => ({ key: `a${e}`, ep: e })) }] });
  assert.equal(r.pushed, 1);
  assert.deepEqual(saved[0], { mediaId: 1, status: 'CURRENT', progress: 2 });
  globalThis.fetch = realFetch;
});

await test('seasons are paired by the number in the AniList title', async () => {
  fakeAniList(); saved = [];
  entries = [{ mediaId: 10, status: 'COMPLETED', progress: 12, updatedAt: 1000, media: media(10, 'Show Z') },
             { mediaId: 11, status: 'COMPLETED', progress: 12, updatedAt: 1000, media: media(11, 'Show Z Season 2', { startDate: { year: 2022, month: 1 } }) }];
  const writes = [];
  await runSync({ token: 't', aniUserId: 1, watched: new Map(), writeWatched: async (w) => writes.push(...w),
    units: [{ ...unit('Show Z', 2, 1), eps: [{ key: 'z2e1', ep: 1 }] }] });
  assert.equal(writes.length, 1); assert.equal(writes[0].key, 'z2e1'); assert.equal(writes[0].status, 1);
  globalThis.fetch = realFetch;
});

await test('a title AniList cannot find is reported, not guessed', async () => {
  fakeAniList(); entries = []; searchResult = [];
  const watched = new Map([['q1', { status: 1, updatedAt: 9_000_000 }]]);
  const r = await runSync({ token: 't', aniUserId: 1, watched, writeWatched: async () => {}, units: [{ ...unit('Unknown Show', 1, 1), eps: [{ key: 'q1', ep: 1 }] }] });
  assert.equal(r.unmatchedCount, 1); assert.equal(r.pushed, 0);
  globalThis.fetch = realFetch;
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

await test('the AniList endpoints need a login and start disconnected', async () => {
  assert.equal((await call('GET', '/anilist')).status, 401);
  assert.deepEqual((await call('GET', '/anilist', { token: tok })).data, { connected: false, name: null });
  assert.equal((await call('POST', '/anilist/sync', { token: tok })).status, 409);
});

await test('connect validates the token with AniList, then sync pulls into the watched list', async () => {
  fakeAniList(); saved = [];
  assert.equal((await call('PUT', '/anilist', { token: tok, body: { token: 'short' } })).status, 400);
  const c = await call('PUT', '/anilist', { token: tok, body: { token: 'x'.repeat(40) } });
  assert.equal(c.data.name, 'ani_user');
  // The desktop publishes its library (one anime series with two episodes).
  const put = await call('PUT', '/library', { token: tok, body: { deviceId: 'device-one-1', deviceName: 'PC', items: [
    { title: 'Show A', season: 1, episode: 1, watchKey: 'tv:show a:1:1', file: 'a1.mkv', anime: true },
    { title: 'Show A', season: 1, episode: 2, watchKey: 'tv:show a:1:2', file: 'a2.mkv', anime: true },
  ] } });
  assert.equal(put.status, 200);
  entries = [{ mediaId: 1, status: 'COMPLETED', progress: 2, updatedAt: 1000, media: media(1, 'Show A', { episodes: 2 }) }];
  const s = await call('POST', '/anilist/sync', { token: tok });
  assert.equal(s.status, 200); assert.equal(s.data.pulled, 2);
  const sync = await call('POST', '/sync', { token: tok, body: { since: 0, wishlist: [], watched: [] } });
  const keys = (sync.data.watched ?? []).filter((w) => w.status === 1 || w.watched === true).map((w) => w.key).sort();
  assert.deepEqual(keys, ['tv:show a:1:1', 'tv:show a:1:2']);
  globalThis.fetch = realFetch;
});

await test('disconnect removes the stored token', async () => {
  assert.equal((await call('DELETE', '/anilist', { token: tok })).data.connected, false);
  assert.equal((await call('GET', '/anilist', { token: tok })).data.connected, false);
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
