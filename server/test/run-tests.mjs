// End-to-end tests for the Worker. A tiny D1 look-alike on top of Node's built-in SQLite
// lets us call worker.fetch() exactly as Cloudflare would. Run with: node test/run-tests.mjs

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import worker from '../src/index.js';

import { makeD1 } from './d1shim.mjs';

const env = { DB: makeD1(), BOOTSTRAP_CODE: 'FIRST-RUN-CODE-1234', PWNED_CHECK: 'off' }; // breach check is tested separately

async function call(method, path, { body, token, ip = '1.1.1.1' } = {}) {
  const headers = { 'Content-Type': 'application/json', 'CF-Connecting-IP': ip };
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await worker.fetch(
    new Request(`https://api.test${path}`, { method, headers, body: body ? JSON.stringify(body) : undefined }),
    env,
  );
  return { status: res.status, data: await res.json() };
}

let passed = 0;
async function test(name, fn) {
  await fn();
  passed++;
  console.log(`ok - ${name}`);
}

const PW = 'correct horse battery';
let adminToken;
let friendToken;

await test('health check needs no login', async () => {
  const r = await call('GET', '/health');
  assert.equal(r.status, 200);
});

await test('first sign-up needs the bootstrap code', async () => {
  const bad = await call('POST', '/auth/signup', { body: { username: 'owner', password: PW, inviteCode: 'WRONG-CODE' } });
  assert.equal(bad.status, 403);
  const ok = await call('POST', '/auth/signup', { body: { username: 'owner', password: PW, inviteCode: 'first-run-code-1234' } });
  assert.equal(ok.status, 201);
  assert.equal(ok.data.user.isAdmin, true);
  adminToken = ok.data.token;
});

await test('bootstrap code stops working once a user exists', async () => {
  const r = await call('POST', '/auth/signup', { body: { username: 'sneaky', password: PW, inviteCode: 'FIRST-RUN-CODE-1234' } });
  assert.equal(r.status, 403);
});

await test('short passwords and bad usernames are rejected', async () => {
  assert.equal((await call('POST', '/auth/signup', { body: { username: 'ab', password: PW, inviteCode: 'x' } })).status, 400);
  assert.equal((await call('POST', '/auth/signup', { body: { username: 'valid_name', password: 'short', inviteCode: 'x' } })).status, 400);
});

let invite;
await test('only an admin can create invites', async () => {
  assert.equal((await call('POST', '/admin/invites', { body: {} })).status, 401);
  const r = await call('POST', '/admin/invites', { token: adminToken, body: { days: 3 } });
  assert.equal(r.status, 201);
  assert.match(r.data.code, /^[A-Z0-9]{4}(-[A-Z0-9]{4}){3}$/);
  invite = r.data.code;
});

await test('an invite signs one person up, once', async () => {
  const r = await call('POST', '/auth/signup', { body: { username: 'friend', password: PW, inviteCode: invite.toLowerCase() } });
  assert.equal(r.status, 201);
  assert.equal(r.data.user.isAdmin, false);
  friendToken = r.data.token;
  const again = await call('POST', '/auth/signup', { body: { username: 'other', password: PW, inviteCode: invite } });
  assert.equal(again.status, 403);
  assert.equal((await call('POST', '/admin/invites', { token: friendToken, body: {} })).status, 403);
});

await test('a taken username does not burn the invite', async () => {
  const code = (await call('POST', '/admin/invites', { token: adminToken, body: {} })).data.code;
  const clash = await call('POST', '/auth/signup', { body: { username: 'FRIEND', password: PW, inviteCode: code } });
  assert.equal(clash.status, 409);
  const ok = await call('POST', '/auth/signup', { body: { username: 'third', password: PW, inviteCode: code } });
  assert.equal(ok.status, 201);
});

await test('an expired invite is refused', async () => {
  const code = (await call('POST', '/admin/invites', { token: adminToken, body: {} })).data.code;
  await env.DB.prepare('UPDATE invites SET expires_at = 1').run();
  const r = await call('POST', '/auth/signup', { body: { username: 'late', password: PW, inviteCode: code } });
  assert.equal(r.status, 403);
});

await test('login works, and a wrong password does not', async () => {
  const ok = await call('POST', '/auth/login', { body: { username: 'Owner', password: PW } });
  assert.equal(ok.status, 200);
  const bad = await call('POST', '/auth/login', { body: { username: 'owner', password: 'wrong password!' }, ip: '2.2.2.2' });
  assert.equal(bad.status, 401);
  const unknown = await call('POST', '/auth/login', { body: { username: 'nobody', password: PW }, ip: '2.2.2.2' });
  assert.equal(unknown.status, 401);
  assert.equal(bad.data.error, unknown.data.error); // same message, so names cannot be probed
});

await test('five wrong passwords lock the account', async () => {
  for (let i = 0; i < 5; i++) {
    await call('POST', '/auth/login', { body: { username: 'third', password: 'nope nope nope' }, ip: `9.9.9.${i}` });
  }
  const locked = await call('POST', '/auth/login', { body: { username: 'third', password: PW }, ip: '9.9.9.99' });
  assert.equal(locked.status, 429);
});

await test('sync needs a login', async () => {
  assert.equal((await call('POST', '/sync', { body: {} })).status, 401);
  assert.equal((await call('POST', '/sync', { body: {}, token: 'not-a-token' })).status, 401);
});

await test('sync stores and returns wishlist, watched flags and profile', async () => {
  const r = await call('POST', '/sync', {
    token: friendToken,
    body: {
      wishlist: [{ uid: 'w-1', title: 'Arrival', year: 2016, status: 'wanted', updatedAt: 1000, deleted: false }],
      watched: [{ key: 'movie:heat:1995', watched: true, updatedAt: 1000 }],
      profile: {
        updatedAt: 1000,
        shareSources: false,
        data: {
          displayName: 'Fri', region: 'za',
          sources: [
            { id: 'a', name: 'Archive', url: 'https://archive.org/search?query={title}' },
            { id: 'b', name: 'Evil', url: 'javascript:alert({title})' },
            { id: 'c', name: 'No placeholder', url: 'https://example.com/' },
            { id: 'd', name: 'Plus and region', url: 'https://example.com/{region}/s?q={title_plus}&y={year}' },
          ],
        },
      },
    },
  });
  assert.equal(r.status, 200);
  assert.equal(r.data.wishlist.length, 1);
  assert.equal(r.data.watched[0].watched, true);
  assert.equal(r.data.profile.data.region, 'ZA');
  assert.deepEqual(r.data.profile.data.sources.map((s) => s.id), ['a', 'd']); // unsafe and invalid links dropped
});

await test('the newest change wins, and deletes are kept as tombstones', async () => {
  await call('POST', '/sync', { token: friendToken, body: { wishlist: [{ uid: 'w-1', title: 'Arrival', year: 2016, status: 'downloaded', updatedAt: 2000 }] } });
  const stale = await call('POST', '/sync', { token: friendToken, body: { wishlist: [{ uid: 'w-1', title: 'Arrival', year: 2016, status: 'wanted', updatedAt: 1500 }] } });
  assert.equal(stale.data.wishlist[0].status, 'downloaded'); // the older write lost
  const del = await call('POST', '/sync', { token: friendToken, body: { wishlist: [{ uid: 'w-1', title: 'Arrival', year: 2016, status: 'downloaded', updatedAt: 3000, deleted: true }] } });
  assert.equal(del.data.wishlist[0].deleted, true);
});

await test('users cannot see each other\'s data', async () => {
  const r = await call('POST', '/sync', { token: adminToken, body: {} });
  assert.equal(r.data.wishlist.length, 0);
  assert.equal(r.data.watched.length, 0);
});

await test('bad sync payloads are rejected', async () => {
  const badStatus = await call('POST', '/sync', { token: friendToken, body: { wishlist: [{ uid: 'x', title: 'T', status: 'hacked', updatedAt: 1 }] } });
  assert.equal(badStatus.status, 400);
  const many = Array.from({ length: 101 }, (_, i) => ({ uid: `u${i}`, title: 'T', status: 'wanted', updatedAt: 1 }));
  assert.equal((await call('POST', '/sync', { token: friendToken, body: { wishlist: many } })).status, 413);
  const full = Array.from({ length: 100 }, (_, i) => ({ uid: `u${i}`, title: 'T', status: 'wanted', updatedAt: 5 }));
  assert.equal((await call('POST', '/sync', { token: friendToken, body: { wishlist: full } })).status, 200);
});

await test('friend sources are private until shared', async () => {
  assert.equal((await call('GET', '/users/friend/sources', { token: adminToken })).status, 404);
  assert.equal((await call('GET', '/users/friend/sources')).status, 401);
  await call('POST', '/sync', { token: friendToken, body: { profile: { updatedAt: 5000, shareSources: true, data: { sources: [{ id: 'a', name: 'Archive', url: 'https://archive.org/search?query={title}' }] } } } });
  const r = await call('GET', '/users/friend/sources', { token: adminToken });
  assert.equal(r.status, 200);
  assert.equal(r.data.sources[0].name, 'Archive');
  assert.equal((await call('GET', '/users/ghost/sources', { token: adminToken })).status, 404);
});

await test('logout ends the session', async () => {
  assert.equal((await call('GET', '/me', { token: friendToken })).status, 200);
  await call('POST', '/auth/logout', { token: friendToken });
  assert.equal((await call('GET', '/me', { token: friendToken })).status, 401);
});

await test('unknown routes and bad JSON are handled', async () => {
  assert.equal((await call('GET', '/nope')).status, 404);
  const res = await worker.fetch(new Request('https://api.test/auth/login', { method: 'POST', body: '{not json' }), env);
  assert.equal(res.status, 400);
});


// ---------- Library snapshot ----------
await test('desktop publishes its library and the web app reads it back', async () => {
  const items = [
    { title: 'Dune', year: 2021, quality: '1080p', watchKey: 'movie:dune:2021', file: 'Dune (2021).mkv' },
    { title: 'The Bear', season: 2, episode: 5, watchKey: 'tv:the bear:2:5', file: 'The Bear - S02E05.mp4' },
    { title: '', year: 2000 }, // no title: dropped
  ];
  assert.equal((await call('PUT', '/library', { token: adminToken, body: { deviceId: 'desktop-abc123', deviceName: 'Office PC', items } })).data.count, 2);
  const r = await call('GET', '/library', { token: adminToken });
  assert.equal(r.data.devices.length, 1);
  assert.equal(r.data.devices[0].deviceName, 'Office PC');
  assert.equal(r.data.devices[0].items[1].episode, 5);
  // a second publish replaces the first
  await call('PUT', '/library', { token: adminToken, body: { deviceId: 'desktop-abc123', deviceName: 'Office PC', items: [items[0]] } });
  assert.equal((await call('GET', '/library', { token: adminToken })).data.devices[0].items.length, 1);
});

await test('library snapshot keeps poster path and movie series, and drops a bad poster path', async () => {
  const items = [
    { title: 'Dune', year: 2021, tmdbId: 438631, poster: '/abc_DEF-1.jpg', collId: 726871, collName: 'Dune Collection', watchKey: 'movie:dune:2021' },
    { title: 'Evil', year: 2020, tmdbId: 1, poster: 'https://evil.example/x.jpg', collId: 'x', watchKey: 'movie:evil:2020' },
  ];
  await call('PUT', '/library', { token: adminToken, body: { deviceId: 'desktop-poster1', deviceName: 'PC', items } });
  const d = (await call('GET', '/library', { token: adminToken })).data.devices.find((x) => x.deviceId === 'desktop-poster1');
  assert.equal(d.items[0].poster, '/abc_DEF-1.jpg');
  assert.equal(d.items[0].collId, 726871);
  assert.equal(d.items[0].collName, 'Dune Collection');
  assert.equal(d.items[1].poster, null);
  assert.equal(d.items[1].collId, null);
});

await test('library endpoints need a login, a valid device id, and are private per user', async () => {
  assert.equal((await call('GET', '/library')).status, 401);
  assert.equal((await call('PUT', '/library', { token: adminToken, body: { deviceId: 'x', items: [] } })).status, 400);
  const inv = (await call('POST', '/admin/invites', { token: adminToken, body: {} })).data.code;
  const other = await call('POST', '/auth/signup', { body: { username: 'reader', password: PW, inviteCode: inv } });
  assert.equal((await call('GET', '/library', { token: other.data.token })).data.devices.length, 0);
});

// ---------- Passwords ----------
let pwToken;
let PW_NOW = PW; // the password the test user currently has
await test('friend library: opt-in only, titles only, hidden titles never leave the server; linked sites and the AniList name are cleaned', async () => {
  // The friend signs in again (the logout test above ended the old session).
  friendToken = (await call('POST', '/auth/login', { body: { username: 'friend', password: PW }, ip: '3.3.3.3' })).data.token;
  // The friend publishes a library but is not sharing yet.
  const put = await call('PUT', '/library', { token: friendToken, body: { deviceId: 'device-friend-1', deviceName: 'PC', items: [
    { title: 'Heat', year: 1995, watchKey: 'movie:heat:1995', file: 'Heat.1995.mkv' },
    { title: 'The Matrix', year: 1999, watchKey: 'movie:the matrix:1999', poster: '/matrix.jpg', file: 'matrix.mp4' },
    { title: 'Lucifer', season: 1, episode: 1, watchKey: 'tv:lucifer:1:1', file: 'l1.mkv' },
    { title: 'Lucifer', season: 1, episode: 2, watchKey: 'tv:lucifer:1:2', file: 'l2.mkv' },
  ] } });
  assert.equal(put.status, 200);
  assert.equal((await call('GET', '/users/friend/library', { token: adminToken })).status, 404); // not sharing
  assert.equal((await call('GET', '/users/friend/library')).status, 401); // needs a login

  const prof = await call('POST', '/sync', { token: friendToken, body: { profile: { updatedAt: 9000, shareSources: false, data: {
    displayName: 'Fri', region: 'za', shareLibrary: true, hidden: ['movie:heat:1995', 'bad-key'], anilistUser: 'Pal_1',
    sources: [{ id: 's1', name: 'Down', url: 'https://dl.example.com/?q={title}' }, { id: 's2', name: 'Anime', url: 'https://a.example.com/s/{title_plus}' }],
    sites: { download: 's1', watch: 'nope', anime: 's2' },
  } } } });
  assert.equal(prof.status, 200);
  const d = prof.data.profile.data;
  assert.equal(d.sites.watch, ''); // an id that is not one of the sources is dropped
  assert.equal(d.sites.download, 's1');
  assert.equal(d.sites.anime, 's2');
  assert.equal(d.anilistUser, 'Pal_1');
  assert.deepEqual(d.hidden, ['movie:heat:1995']); // malformed key dropped

  // Signing up with the admin's invite already made them friends; remove that to test friend codes.
  assert.equal((await call('DELETE', '/friends/friend', { token: adminToken })).status, 200);

  // Connect using the friend's share code before reading their library.
  const code = await call('POST', '/friends/code', { token: friendToken });
  assert.equal(code.status, 200);
  assert.match(code.data.code, /^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{4}$/);
  assert.equal((await call('GET', '/users/friend/library', { token: adminToken })).status, 404);
  const linked = await call('POST', '/friends/connect', { token: adminToken, body: { code: code.data.code.toLowerCase() } });
  assert.equal(linked.status, 200);
  assert.equal(linked.data.username, 'friend');
  const list = await call('GET', '/friends', { token: adminToken });
  assert.equal(list.status, 200);
  assert.equal(list.data.friends[0].username, 'friend');

  const r = await call('GET', '/users/friend/library', { token: adminToken });
  assert.equal(r.status, 200);
  assert.deepEqual(r.data.items.map((i) => i.title), ['Lucifer', 'The Matrix']); // Heat is hidden
  assert.equal(r.data.items.find((i) => i.title === 'Lucifer').count, 2);
  assert.equal(r.data.items.find((i) => i.title === 'The Matrix').poster, '/matrix.jpg');
  assert.ok(!JSON.stringify(r.data).includes('mkv') && !JSON.stringify(r.data).includes('mp4')); // no file names
  assert.equal((await call('DELETE', '/friends/friend', { token: adminToken })).status, 200);
  assert.equal((await call('GET', '/users/friend/library', { token: adminToken })).status, 404);
});

await test('password policy: length, username, repetition, common passwords', async () => {
  const inv = (await call('POST', '/admin/invites', { token: adminToken, body: {} })).data.code;
  const r = await call('POST', '/auth/signup', { body: { username: 'pwuser', password: PW, inviteCode: inv } });
  pwToken = r.data.token;
  const change = (newPassword, currentPassword = PW) => call('POST', '/auth/password', { token: pwToken, body: { currentPassword, newPassword } });
  assert.equal((await change('short12345')).status, 400);                 // under 12 characters
  assert.equal((await change('my-PWUSER-password')).status, 400);         // contains the username
  assert.equal((await change('aaaaaaaaaaaaaaaa')).status, 400);           // repetitive
  assert.equal((await change('Password-1234')).status, 400);              // common
  assert.equal((await change(PW)).status, 400);                           // same as the current one
});

await test('a password found in a breach is refused (k-anonymity lookup)', async () => {
  const bad = 'unluckily-leaked-passphrase';
  const sha1 = [...new Uint8Array(await crypto.subtle.digest('SHA-1', new TextEncoder().encode(bad)))].map((b) => b.toString(16).padStart(2, '0')).join('').toUpperCase();
  const realFetch = globalThis.fetch;
  let askedUrl = '';
  globalThis.fetch = async (url) => { askedUrl = String(url); return new Response(`0018A45C4D1DEF81644B54AB7F969B88D65:0\r\n${sha1.slice(5)}:42\r\n`); };
  env.PWNED_CHECK = 'on';
  try {
    const r = await call('POST', '/auth/password', { token: pwToken, body: { currentPassword: PW, newPassword: bad } });
    assert.equal(r.status, 400);
    assert.match(r.data.error, /breach/);
    assert.equal(askedUrl, `https://api.pwnedpasswords.com/range/${sha1.slice(0, 5)}`); // only 5 characters were sent
    globalThis.fetch = async () => { throw new Error('offline'); }; // service down: fail open
    assert.equal((await call('POST', '/auth/password', { token: pwToken, body: { currentPassword: PW, newPassword: bad } })).status, 200);
    PW_NOW = bad;
  } finally {
    globalThis.fetch = realFetch;
    env.PWNED_CHECK = 'off';
  }
});

await test('changing the password ends other sessions and returns a new token', async () => {
  // (the previous test already changed it when the lookup service was down)
  const old = pwToken;
  assert.equal((await call('GET', '/me', { token: old })).status, 401);
  assert.equal((await call('POST', '/auth/login', { body: { username: 'pwuser', password: PW } })).status, 401);
  const login = await call('POST', '/auth/login', { body: { username: 'pwuser', password: PW_NOW } });
  assert.equal(login.status, 200);
  pwToken = login.data.token;
});

await test('a wrong current password is a 403 (no sign-out) and repeated guesses lock out', async () => {
  const change = (currentPassword) => call('POST', '/auth/password', { token: pwToken, ip: '7.7.7.7', body: { currentPassword, newPassword: 'another-long-passphrase-9' } });
  const first = await change('not the password');
  assert.equal(first.status, 403);
  assert.equal((await call('GET', '/me', { token: pwToken })).status, 200); // still signed in
  for (let i = 0; i < 4; i++) await change('still wrong');
  assert.equal((await change(PW_NOW)).status, 429);
});

await test('changing the password needs a login', async () => {
  assert.equal((await call('POST', '/auth/password', { body: { currentPassword: PW, newPassword: 'whatever-long-passphrase' } })).status, 401);
});

await test('download info and delete account need the password and remove everything', async () => {
  const inv = await call('POST', '/admin/invites', { token: adminToken, body: {} });
  const su = await call('POST', '/auth/signup', { body: { username: 'leaver', password: PW, inviteCode: inv.data.code } });
  assert.equal(su.status, 201);
  const t = su.data.token;
  await call('PUT', '/library', { token: t, body: { deviceId: 'leaver-pc-0001', deviceName: 'PC', items: [{ title: 'Heat', year: 1995 }] } });
  // A wrong password is a 403 for both routes
  assert.equal((await call('POST', '/account/export', { token: t, body: { password: 'nope-nope-nope' } })).status, 403);
  assert.equal((await call('POST', '/account/delete', { token: t, body: { password: 'nope-nope-nope' } })).status, 403);
  assert.equal((await call('POST', '/account/export', { body: { password: PW } })).status, 401); // needs a login
  // Download info: the data is there, the password is not
  const ex = await call('POST', '/account/export', { token: t, body: { password: PW } });
  assert.equal(ex.status, 200);
  assert.equal(ex.data.account.username, 'leaver');
  assert.equal(ex.data.libraryDevices[0].items[0].title, 'Heat');
  assert.ok(!JSON.stringify(ex.data).includes('pw_hash'));
  // Delete: the session stops working and the name is free again
  assert.equal((await call('POST', '/account/delete', { token: t, body: { password: PW } })).status, 200);
  assert.equal((await call('GET', '/me', { token: t })).status, 401);
  const login = await call('POST', '/auth/login', { body: { username: 'leaver', password: PW, device: 'x' } });
  assert.equal(login.status, 401);
});

await test('crash reports: signed-in users send, only admins read and clear', async () => {
  assert.equal((await call('POST', '/reports', { body: { kind: 'x' } })).status, 401);
  const sent = await call('POST', '/reports', { token: friendToken, body: { kind: 'Dart error', message: 'boom', stack: 'a\nb', appVersion: '2.0.3', platform: 'android', device: 'Redmi' } });
  assert.equal(sent.status, 201);
  assert.equal((await call('GET', '/admin/reports', { token: friendToken })).status, 403);
  const list = await call('GET', '/admin/reports', { token: adminToken });
  assert.equal(list.status, 200);
  assert.equal(list.data.reports[0].message, 'boom');
  assert.equal(list.data.reports[0].device, 'Redmi');
  assert.equal((await call('POST', '/admin/reports/clear', { token: friendToken, body: {} })).status, 403);
  assert.equal((await call('POST', '/admin/reports/clear', { token: adminToken, body: {} })).status, 200);
  assert.equal((await call('GET', '/admin/reports', { token: adminToken })).data.reports.length, 0);
});

await test('sync sends only what changed since the last sync, and library lists only the changed ones', async () => {
  const full = await call('POST', '/sync', { token: friendToken, body: { since: 0 } });
  assert.equal(full.status, 200);
  assert.ok(full.data.watched.length > 0); // a first sync (since 0) gets everything
  const t = full.data.serverTime;
  const none = await call('POST', '/sync', { token: friendToken, body: { since: t + 60000 } });
  assert.deepEqual(none.data.wishlist, []);
  assert.deepEqual(none.data.watched, []);
  await call('POST', '/sync', { token: friendToken, body: { watched: [{ key: 'movie:delta:2020', watched: true, status: 1, updatedAt: 9999 }] } });
  const delta = await call('POST', '/sync', { token: friendToken, body: { since: t } });
  assert.ok(delta.data.watched.some((w) => w.key === 'movie:delta:2020'));
  assert.ok(delta.data.watched.length < full.data.watched.length + 1); // only the new row, not the whole list again
  const upload = await call('POST', '/sync', { token: friendToken, body: { pull: false, watched: [] } });
  assert.equal(upload.data.profile, null); // an upload call that does not pull sends nothing back
  const libNone = await call('GET', `/library?since=${Date.now() + 60000}`, { token: adminToken });
  assert.deepEqual(libNone.data.devices, []);
});

await test('download status is private to the account and drops magnet links', async () => {
  const join = await call('POST', '/auth/signup', { ip: '9.9.9.1', body: { username: 'dl_owner', password: PW, inviteCode: (await call('POST', '/admin/invites', { token: adminToken, body: { days: 1 } })).data.code } });
  const token = join.data.token;
  const items = [{ id: 1, title: 'Film', status: 'downloading', progress: 0.5, magnet: 'magnet:?x', savePath: '/a' }, { title: 'bad', status: 'nope' }];
  assert.equal((await call('PUT', '/downloads', { token, body: { deviceId: 'phone-0001', deviceName: 'Phone', items } })).status, 200);
  const mine = await call('GET', '/downloads', { token });
  assert.equal(mine.data.devices[0].items.length, 1);
  assert.equal(mine.data.devices[0].items[0].magnet, undefined);
  assert.equal((await call('GET', '/downloads', { token: adminToken })).data.devices.length, 0);
  assert.equal((await call('GET', '/downloads')).status, 401);
});

await test('an invite makes both people friends, and the backfill covers earlier sign-ups', async () => {
  const code = (await call('POST', '/admin/invites', { token: adminToken, body: {} })).data.code;
  const join = await call('POST', '/auth/signup', { ip: '9.9.9.2', body: { username: 'invitee', password: PW, inviteCode: code } });
  const names = async (token) => (await call('GET', '/friends', { token })).data.friends.map((f) => f.username);
  assert.ok((await names(adminToken)).includes('invitee'));
  assert.deepEqual(await names(join.data.token), ['owner']);

  // Pretend the account signed up before this feature, then apply the one-off migration.
  await env.DB.prepare('DELETE FROM friendships').run();
  const sql = readFileSync(new URL('../migrations/0005_invite_friends.sql', import.meta.url), 'utf8');
  await env.DB.prepare(sql.replace(/--.*$/gm, '').trim()).run();
  assert.deepEqual(await names(join.data.token), ['owner']);
  await env.DB.prepare(sql.replace(/--.*$/gm, '').trim()).run(); // no duplicate rows
  assert.deepEqual(await names(join.data.token), ['owner']);
});

console.log(`\n${passed} tests passed`);
