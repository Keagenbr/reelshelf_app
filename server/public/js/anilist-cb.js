// Landing page for AniList's login. AniList redirects here with #access_token=... in the address.
// The token is checked with AniList straight from this browser and kept on this device only.
import { IdbStore } from './db.js';
import { gql, VIEWER_QUERY } from './anilist.js';

const msg = document.getElementById('m');
try {
  const params = new URLSearchParams(location.hash.slice(1));
  const aniToken = params.get('access_token');
  if (!aniToken) throw new Error('AniList did not send a token. Try connecting again from Profile.');
  history.replaceState(null, '', location.pathname); // do not leave the token in the address bar
  const viewer = (await gql(aniToken, VIEWER_QUERY)).Viewer;
  const db = new IdbStore();
  await db.put('meta', 'anilist', { token: aniToken, id: viewer.id, name: viewer.name, connectedAt: Date.now() });
  msg.textContent = `Linked as ${viewer.name} on this device.`;
  // Offer the token for the desktop / Android app (the page stays open so there is time to copy it).
  const box = document.getElementById('t');
  box.hidden = false;
  document.getElementById('c').onclick = async () => {
    try { await navigator.clipboard.writeText(aniToken); document.getElementById('c').textContent = 'Copied'; } catch { document.getElementById('c').textContent = 'Copy failed'; }
  };
} catch (e) {
  msg.textContent = e.message;
}
