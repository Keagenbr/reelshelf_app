// Landing page for AniList's login. AniList redirects here with #access_token=... in the address.
// We hand that token to our own server (using the session saved by the web app) and leave.
import { IdbStore } from './db.js';
import { makeApi } from './api.js';

const msg = document.getElementById('m');
try {
  const params = new URLSearchParams(location.hash.slice(1));
  const aniToken = params.get('access_token');
  if (!aniToken) throw new Error('AniList did not send a token. Try connecting again from Profile.');
  history.replaceState(null, '', location.pathname); // do not leave the token in the address bar
  const db = new IdbStore();
  const session = await db.get('meta', 'token');
  if (!session) throw new Error('Sign in to Reelshelf first, then connect AniList from Profile.');
  const api = makeApi({ getToken: () => session });
  const r = await api.anilistConnect(aniToken);
  msg.textContent = `Linked as ${r.name}. Opening your profile...`;
  setTimeout(() => { location.href = '/#/profile'; }, 1200);
} catch (e) {
  msg.textContent = e.message;
}
