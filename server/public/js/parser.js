// Filename parser: turns "The.Matrix.1999.1080p.BluRay.x264.mkv" into title, year, season/episode.
// This is a line-for-line port of the Flutter app's filename_parser.dart so both apps agree.

// Lower-case and keep only letters/digits, so "Spider-Man" and "spider man" compare equal.
export function normalizeTitle(t) {
  return String(t).toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim();
}

// Words that mark the end of the title (quality, codec, source tags).
const JUNK = /\b(2160p|1080p|720p|576p|480p|4k|uhd|blu ?ray|brrip|bdrip|webrip|web-dl|webdl|web dl|hdtv|dvdrip|x264|x265|h264|h265|hevc|xvid|aac|ac3|dts|remux|hdr|10bit|proper|repack|extended|unrated|imax)\b/i;
const RES = /\b(2160p|1080p|720p|576p|480p)\b/i;
const SE1 = /\bs(\d{1,2})\s?e(\d{1,3})\b/i; // S02E05
const SE2 = /\b(\d{1,2})x(\d{2,3})\b/i; // 2x05

export function parseFilename(fileName) {
  // 1. drop the extension, 2. dots/underscores/brackets become spaces
  let name = fileName.replace(/\.[A-Za-z0-9]{2,4}$/, '');
  name = name.replace(/[._\[\]()]/g, ' ').replace(/\s+/g, ' ').trim();

  // Season/episode marker (makes it a series episode)
  let season = null, episode = null, markerStart = -1, markerEnd = -1;
  const m = SE1.exec(name) || SE2.exec(name);
  if (m) {
    season = parseInt(m[1], 10);
    episode = parseInt(m[2], 10);
    markerStart = m.index;
    markerEnd = m.index + m[0].length;
  }

  // First junk token position
  const j = JUNK.exec(name);
  const junkStart = j ? j.index : -1;

  // Year: the LAST plausible year before the junk and the marker, never at position 0
  let year = null, yearStart = -1;
  const limit = Math.min(markerStart >= 0 ? markerStart : Infinity, junkStart >= 0 ? junkStart : Infinity);
  const yr = /\b((?:19|20)\d{2})\b/g;
  let y;
  while ((y = yr.exec(name))) {
    if (y.index > 0 && y.index < limit) { year = parseInt(y[1], 10); yearStart = y.index; }
  }

  // Cut the title at the earliest of marker / year / junk
  const cuts = [markerStart, yearStart, junkStart].filter((n) => n >= 0);
  let title = cuts.length ? name.slice(0, Math.min(...cuts)) : name;
  if (!title.trim() && markerEnd >= 0) {
    // "S01E02 Title 1080p": the title follows the marker
    let rest = name.slice(markerEnd);
    const j2 = JUNK.exec(rest);
    if (j2) rest = rest.slice(0, j2.index);
    title = rest;
  }
  title = title.trim().replace(/-+$/, '').trim();
  // All lower case names get capitalised words
  if (title === title.toLowerCase()) title = title.replace(/\b[a-z]/g, (c) => c.toUpperCase());

  const q = RES.exec(name);
  const quality = q ? q[1].toLowerCase() : null;
  let confidence = year !== null || season !== null ? 0.9 : 0.6;
  if (title.length < 2) confidence = 0.2;
  return { title, year, season, episode, quality, confidence };
}

export const isEpisode = (p) => p.season !== null && p.episode !== null;

// Key for the "watched" flag; identical to the Flutter app so flags sync across both.
export function watchKey(p) {
  const n = normalizeTitle(p.title);
  return isEpisode(p) ? `tv:${n}:${p.season}:${p.episode}` : `movie:${n}:${p.year ?? ''}`;
}

// Key that groups episodes into one series card (movies group by themselves).
export function groupKey(p) {
  const n = normalizeTitle(p.title);
  return isEpisode(p) ? `tv:${n}` : `movie:${n}:${p.year ?? ''}`;
}
