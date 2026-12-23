// Local library for the web app. Browsers cannot scan a disk, so the person picks files or a folder.
// - Chromium desktop (and some Android): folder/file pickers give *handles* we keep in IndexedDB.
//   Handles survive restarts but permission has to be granted again once per session.
// - Everywhere else (Safari/iOS/Firefox): a plain <input type=file>. Those File objects only live
//   until the page closes, so the entry stays in the library and shows "Re-select file".
import { parseFilename, groupKey, watchKey, isEpisode } from './parser.js';

const VIDEO_EXT = /\.(mp4|m4v|mkv|webm|mov|avi|ts|wmv|mpg|mpeg)$/i;
export const isVideoName = (n) => VIDEO_EXT.test(n);

// Files that live only for this page session (File objects from an <input>), by library id.
const sessionFiles = new Map();

export const hasPicker = () => typeof window !== 'undefined' && 'showOpenFilePicker' in window;
export const hasFolderPicker = () => typeof window !== 'undefined' && 'showDirectoryPicker' in window;

// Stable id so adding the same file twice does not duplicate it.
const idOf = (name, size) => `${name}::${size}`;

// Turn a File into a library record (no file contents are copied).
function record(name, size, handle) {
  const p = parseFilename(name);
  return {
    id: idOf(name, size), name, size, handle: handle ?? null, addedAt: Date.now(),
    title: p.title, year: p.year, season: p.season, episode: p.episode, quality: p.quality,
    gkey: groupKey(p), wkey: watchKey(p), episodeKind: isEpisode(p),
  };
}

// Add files from an <input> or a drop. Returns how many videos were added.
export async function addFiles(db, files) {
  let n = 0;
  for (const f of files) {
    if (!isVideoName(f.name)) continue;
    const r = record(f.name, f.size, null);
    sessionFiles.set(r.id, f);
    await db.put('library', r.id, r);
    n++;
  }
  return n;
}

// Chromium pickers: keep handles so files can be opened again next session.
export async function pickFilesWithHandles(db) {
  const handles = await window.showOpenFilePicker({ multiple: true, types: [{ description: 'Videos', accept: { 'video/*': ['.mp4', '.m4v', '.mkv', '.webm', '.mov', '.avi'] } }] });
  let n = 0;
  for (const h of handles) {
    const f = await h.getFile();
    if (!isVideoName(f.name)) continue;
    const r = record(f.name, f.size, h);
    sessionFiles.set(r.id, f);
    await db.put('library', r.id, r);
    n++;
  }
  return n;
}

export async function pickFolderWithHandles(db) {
  const dir = await window.showDirectoryPicker();
  let n = 0;
  // Walk the folder tree and keep a handle for every video.
  async function walk(d) {
    for await (const h of d.values()) {
      if (h.kind === 'directory') await walk(h);
      else if (isVideoName(h.name)) {
        const f = await h.getFile();
        const r = record(f.name, f.size, h);
        sessionFiles.set(r.id, f);
        await db.put('library', r.id, r);
        n++;
      }
    }
  }
  await walk(dir);
  return n;
}

// Get a playable File for a record, or null when the person has to re-select it.
// Asks for permission again if a stored handle needs it (must be called from a tap).
export async function openFile(rec) {
  const live = sessionFiles.get(rec.id);
  if (live) return live;
  if (rec.handle) {
    try {
      let perm = await rec.handle.queryPermission({ mode: 'read' });
      if (perm !== 'granted') perm = await rec.handle.requestPermission({ mode: 'read' });
      if (perm === 'granted') {
        const f = await rec.handle.getFile();
        sessionFiles.set(rec.id, f);
        return f;
      }
    } catch { /* file moved or deleted: fall through to re-select */ }
  }
  return null;
}

// Re-attach a file picked by hand to an existing record.
export function attachFile(rec, file) { sessionFiles.set(rec.id, file); }
export const isAvailable = (rec) => sessionFiles.has(rec.id);

// Can this browser play the file? "maybe"/"probably" from canPlayType, judged by extension.
export function playSupport(name, videoEl) {
  const ext = name.split('.').pop().toLowerCase();
  const types = { mp4: 'video/mp4', m4v: 'video/mp4', webm: 'video/webm', mov: 'video/quicktime', mkv: 'video/x-matroska' };
  const t = types[ext];
  if (!t) return false;
  return videoEl.canPlayType(t) !== '';
}

// Group library records into cards: movies alone, episodes grouped per series.
export function groupLibrary(records) {
  const groups = new Map();
  for (const r of records) {
    if (!groups.has(r.gkey)) groups.set(r.gkey, { key: r.gkey, title: r.title, year: r.episodeKind ? null : r.year, isTv: r.episodeKind, items: [] });
    groups.get(r.gkey).items.push(r);
  }
  for (const g of groups.values()) g.items.sort((a, b) => (a.season ?? 0) - (b.season ?? 0) || (a.episode ?? 0) - (b.episode ?? 0) || a.name.localeCompare(b.name));
  return [...groups.values()].sort((a, b) => a.title.localeCompare(b.title));
}
