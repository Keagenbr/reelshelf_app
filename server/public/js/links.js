// Link-source templates ("find online" sites). Port of link_sources.dart.
// A template is a URL with placeholders: {title} {title_plus} {year} {region}.

export const DEFAULT_SOURCES = [
  { id: 'justwatch', name: 'JustWatch', url: 'https://www.justwatch.com/{region}/search?q={title}' },
  { id: 'archive', name: 'Internet Archive', url: 'https://archive.org/search?query={title}' },
];

// Returns an error message, or null when the source is fine.
export function validateSource(s) {
  if (!s.name || !s.name.trim()) return 'Give the site a name';
  if (!/\{title\}|\{title_plus\}/.test(s.url || '')) return 'The link needs {title} or {title_plus}';
  let u;
  try { u = new URL(s.url.replace(/\{[a-z_]+\}/g, 'x')); } catch { return 'That is not a valid link'; }
  if (!['http:', 'https:'].includes(u.protocol) || !u.hostname) return 'Only http and https links work';
  return null;
}

// Fill the placeholders for one title.
export function buildLink(template, { title, year, region }) {
  return template
    .replaceAll('{title_plus}', encodeURIComponent(title).replace(/%20/g, '+'))
    .replaceAll('{title}', encodeURIComponent(title))
    .replaceAll('{year}', year ? String(year) : '')
    .replaceAll('{region}', String(region || 'US').toLowerCase());
}

// ---- "Website + search style" for the Add site form (port of link_sources.dart) ----

// Common ways sites build their search address. The last choice in the form is "Custom".
export const SEARCH_STYLES = [
  { label: '/search?q=', pattern: '/search?q={title}' },
  { label: '/search?keyword=', pattern: '/search?keyword={title}' },
  { label: '/search?query=', pattern: '/search?query={title}' },
  { label: '/?s=  (WordPress sites)', pattern: '/?s={title_plus}' },
  { label: '/search/Title', pattern: '/search/{title}' },
  { label: '/?q=', pattern: '/?q={title}' },
];

// "anikototv.bz/home" becomes "https://anikototv.bz"; null when it is not a usable web address.
export function siteOrigin(input) {
  let t = String(input ?? '').trim();
  if (!t || t.includes('{')) return null;
  if (!t.includes('://')) t = `https://${t}`;
  let u;
  try { u = new URL(t); } catch { return null; }
  if (!['http:', 'https:'].includes(u.protocol) || !u.hostname.includes('.')) return null;
  return u.origin;
}

// Joins the website and the chosen style into a template. styleIndex === SEARCH_STYLES.length means Custom.
export function composeSource(site, styleIndex, custom) {
  const typed = String(site ?? '').trim();
  if (typed.includes('{title}') || typed.includes('{title_plus}')) { // a full template pasted in
    const problem = validateSource({ name: 'x', url: typed });
    return problem ? { error: problem } : { template: typed };
  }
  const origin = siteOrigin(typed);
  if (!origin) return { error: 'Enter the website, for example example.com' };
  let pattern = styleIndex < SEARCH_STYLES.length ? SEARCH_STYLES[styleIndex].pattern : String(custom ?? '').trim();
  if (!pattern) return { error: 'Enter the search path, for example /search?q={title}' };
  let template;
  if (/^https?:\/\//.test(pattern)) template = pattern;
  else {
    if (!pattern.startsWith('/') && !pattern.startsWith('?')) pattern = `/${pattern}`;
    template = origin + pattern;
  }
  const problem = validateSource({ name: 'x', url: template });
  return problem ? { error: problem } : { template };
}
