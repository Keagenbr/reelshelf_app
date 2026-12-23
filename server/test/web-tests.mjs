// Tests for the mobile web app's logic: parser, links, and sync against the REAL Worker.
// Run with: node --no-warnings test/web-tests.mjs
import assert from 'node:assert/strict';
import worker from '../src/index.js';
import { makeD1 } from './d1shim.mjs';
import { parseFilename, watchKey, groupKey, normalizeTitle } from '../public/js/parser.js';
import { buildLink, validateSource, composeSource, siteOrigin, SEARCH_STYLES } from '../public/js/links.js';
import { MemoryStore } from '../public/js/db.js';
import { makeApi } from '../public/js/api.js';
import * as sync from '../public/js/sync.js';

let n = 0;
const test = async (name, fn) => { await fn(); n++; console.log(`ok - ${name}`); };

// ---- Parser ----
await test('parses a movie filename', () => {
  const p = parseFilename('The.Matrix.1999.1080p.BluRay.x264.mkv');
  assert.deepEqual([p.title, p.year, p.quality, p.season], ['The Matrix', 1999, '1080p', null]);
  assert.equal(watchKey(p), 'movie:the matrix:1999');
});
await test('parses an episode filename', () => {
  const p = parseFilename('Breaking.Bad.S02E05.720p.HDTV.x264.mp4');
  assert.deepEqual([p.title, p.season, p.episode], ['Breaking Bad', 2, 5]);
  assert.equal(watchKey(p), 'tv:breaking bad:2:5');
  assert.equal(groupKey(p), 'tv:breaking bad');
});
await test('year in the title is kept when a later year exists', () => {
  const p = parseFilename('2012.2009.1080p.BluRay.mkv');
  assert.equal(p.year, 2009);
  assert.equal(p.title, '2012');
});
await test('plain names get low confidence, short titles lower', () => {
  assert.equal(parseFilename('holiday video.mp4').confidence, 0.6);
  assert.equal(parseFilename('x.mp4').confidence, 0.2);
});
await test('normalizeTitle ignores punctuation and case', () => assert.equal(normalizeTitle('Spider-Man: Homecoming'), 'spider man homecoming'));

// ---- Links ----
await test('link templates fill placeholders', () => {
  assert.equal(buildLink('https://x.com/{region}?q={title}', { title: 'Up & Away', region: 'ZA' }), 'https://x.com/za?q=Up%20%26%20Away');
  assert.equal(buildLink('https://x.com/?q={title_plus}&y={year}', { title: 'a b', year: 2001 }), 'https://x.com/?q=a+b&y=2001');
});
await test('link validation', () => {
  assert.equal(validateSource({ name: 'A', url: 'https://a.com/?q={title}' }), null);
  assert.ok(validateSource({ name: 'A', url: 'https://a.com/' }));
  assert.ok(validateSource({ name: '', url: 'https://a.com/{title}' }));
  assert.ok(validateSource({ name: 'A', url: 'javascript:alert({title})' }));
});


// ---- Add site: website + search style ----
await test('composeSource joins a website and a search style', () => {
  assert.equal(composeSource('example.com', 0, '').template, 'https://example.com/search?q={title}');
  assert.equal(composeSource('https://example.com/', 3, '').template, 'https://example.com/?s={title_plus}');
  assert.equal(composeSource('example.com', SEARCH_STYLES.length, '/find/{title}').template, 'https://example.com/find/{title}');
  assert.ok(composeSource('nonsense', 0, '').error);
  assert.ok(composeSource('', 0, '').error);
  assert.equal(siteOrigin('example.com'), 'https://example.com');
  // A full template pasted into the website box still works.
  assert.equal(composeSource('https://a.com/s?q={title}', 0, '').template, 'https://a.com/s?q={title}');
});

// ---- Sync, two "browsers" against the real Worker ----
const env = { DB: makeD1(), BOOTSTRAP_CODE: 'FIRST-RUN-CODE-1234', PWNED_CHECK: 'off' };
const fetchImpl = (url, init) => worker.fetch(new Request(`https://api.test${url}`, { ...init, headers: { ...init.headers, 'CF-Connecting-IP': '2.2.2.2' } }), env);
const mkClient = () => { const c = { token: null, db: new MemoryStore() }; c.api = makeApi({ getToken: () => c.token, fetchImpl }); return c; };

const A = mkClient(), B = mkClient();
await test('signup + login through the web API client', async () => {
  const r = await A.api.signup('webuser', 'correct horse battery', 'FIRST-RUN-CODE-1234');
  A.token = r.token;
  assert.equal(r.user.isAdmin, true);
  B.token = (await B.api.login('webuser', 'correct horse battery')).token;
});
await test('wishlist, watched and profile sync between two devices', async () => {
  const w = await sync.addWish(A.db, 'Dune', 2021);
  await sync.setWatched(A.db, 'movie:dune:2021', true);
  const p = await sync.getProfile(A.db); p.data.displayName = 'Web'; p.shareSources = true; await sync.saveProfile(A.db, p);
  await sync.syncNow(A.db, A.api);
  await sync.syncNow(B.db, B.api);
  assert.equal((await B.db.get('wishlist', w.uid)).title, 'Dune');
  assert.equal((await B.db.get('watched', 'movie:dune:2021')).watched, true);
  assert.equal((await sync.getProfile(B.db)).data.displayName, 'Web');
});
await test('deleting on one device removes it on the other (tombstone)', async () => {
  const [w] = await A.db.all('wishlist');
  await sync.removeWish(A.db, w.uid);
  await sync.syncNow(A.db, A.api);
  await sync.syncNow(B.db, B.api);
  assert.equal((await B.db.get('wishlist', w.uid)).deleted, true);
});
await test('offline sync keeps local data and reports a network error', async () => {
  const off = makeApi({ getToken: () => A.token, fetchImpl: async () => { throw new Error('down'); } });
  await sync.addWish(A.db, 'Heat', 1995);
  await assert.rejects(() => sync.syncNow(A.db, off), (e) => e.status === 0);
  assert.equal((await A.db.all('wishlist')).filter((x) => !x.deleted).length, 1);
});
await test('friend sources endpoint works from the client', async () => {
  const r = await B.api.friendSources('webuser');
  assert.ok(Array.isArray(r.sources));
});
await test('sign-out clears account data', async () => {
  await sync.clearAccountData(A.db);
  assert.equal((await A.db.all('wishlist')).length, 0);
});

await test('desktop library snapshot reaches the web client', async () => {
  const dev = { deviceId: 'desktop-device-1', deviceName: 'Test PC' };
  const put = await fetchImpl('/library', { method: 'PUT', headers: { 'content-type': 'application/json', authorization: `Bearer ${A.token}` },
    body: JSON.stringify({ ...dev, items: [{ title: 'Heat', year: 1995, quality: '1080p', watchKey: 'movie:heat:1995', file: 'Heat.1995.mkv' }] }) });
  assert.equal(put.status, 200);
  await sync.pullLibrary(A.db, A.api);
  const stored = await A.db.get('meta', 'desktopLibrary');
  assert.equal(stored[0].deviceName, 'Test PC');
  assert.equal(stored[0].items[0].title, 'Heat');
});
await test('change password works from the web client and revokes old tokens', async () => {
  await assert.rejects(() => A.api.changePassword('wrong password here', 'another long passphrase 1'), (e) => e.status === 403);
  const oldB = B.token;
  const r = await A.api.changePassword('correct horse battery', 'another long passphrase 1');
  A.token = r.token;
  await assert.rejects(() => B.api.friendSources('webuser'), (e) => e.status === 401); // B still holds the old token
  assert.ok(oldB);
  assert.ok((await A.api.login('webuser', 'another long passphrase 1')).token);
  await assert.rejects(() => A.api.changePassword('another long passphrase 1', 'short'), (e) => e.status === 400);
});

await test('watch status (to watch / watching / watched) syncs between devices', async () => {
  await sync.setStatus(A.db, 'movie:heat:1995', 3);
  await sync.setStatus(A.db, 'movie:ronin:1998', 2);
  await sync.setWatched(A.db, 'movie:alien:1979', true);
  await sync.syncNow(A.db, A.api);
  // Read what the server holds, using the second device's own sync.
  B.token = (await B.api.login('webuser', 'another long passphrase 1')).token;
  await sync.syncNow(B.db, B.api);
  assert.equal((await B.db.get('watched', 'movie:heat:1995')).status, 3);
  assert.equal((await B.db.get('watched', 'movie:ronin:1998')).status, 2);
  const w = await B.db.get('watched', 'movie:alien:1979');
  assert.equal(w.status, 1); assert.equal(w.watched, true);
});

console.log(`\n${n} web tests passed`);
