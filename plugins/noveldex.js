// NovelDex (noveldex.io), ported from Kothagolp's NovelDexProvider. Lists come from the site's JSON API; novel and
// chapter pages are Next.js, their data in the page's flight stream. Chapter text arrives XOR-scrambled with a key
// derived from fields on the same page (the site's reader undoes it in the browser); this does the same.
const BASE = 'https://noveldex.io';
const GENRES = [
  'action', 'adventure', 'comedy', 'drama', 'fantasy', 'harem', 'horror', 'isekai', 'martial-arts', 'mystery',
  'reincarnation', 'romance', 'sci-fi', 'slice-of-life', 'supernatural', 'system', 'thriller', 'wuxia', 'xianxia',
  'cultivation', 'regression', 'apocalypse', 'overpowered', 'transmigration',
];
const label = (id) => id.split('-').map((w) => w[0].toUpperCase() + w.slice(1)).join(' ');
const SEGMENT = { WEB_NOVEL: 'novel', MANHWA: 'manhwa', MANGA: 'manga', MANHUA: 'manhua', WEBTOON: 'webtoon' };
const abs = (u) => (u ? (u.startsWith('http') ? u : BASE + u) : null);
const clean = (t) => (t || '').replace(/ [—-] New Chapters/, '').trim();

/** The page's Next.js flight stream: every `self.__next_f.push([1, "…"])` string, joined. */
const flight = (html) => {
  let out = '';
  const re = /self\.__next_f\.push\(\[1,("(?:[^"\\]|\\.)*")\]\)/g;
  let m;
  while ((m = re.exec(html))) out += JSON.parse(m[1]);
  return out;
};
/** A JSON string value right after `"name":` (first match), unescaped. */
const str = (body, re) => {
  const m = re.exec(body);
  try {
    return m ? JSON.parse(`"${m[1]}"`) : null;
  } catch (e) {
    return null;
  }
};

const B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const base64 = (s) => {
  const out = [];
  let buf = 0;
  let bits = 0;
  for (const ch of s) {
    const v = B64.indexOf(ch);
    if (v < 0) continue; // padding, whitespace
    buf = (buf << 6) | v;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out.push((buf >> bits) & 0xff);
    }
  }
  return out;
};
const utf8 = (bytes) => {
  let s = '';
  for (let i = 0; i < bytes.length; ) {
    const b = bytes[i++];
    let c = b;
    if (b >= 0xf0) c = ((b & 7) << 18) | ((bytes[i++] & 63) << 12) | ((bytes[i++] & 63) << 6) | (bytes[i++] & 63);
    else if (b >= 0xe0) c = ((b & 15) << 12) | ((bytes[i++] & 63) << 6) | (bytes[i++] & 63);
    else if (b >= 0xc0) c = ((b & 31) << 6) | (bytes[i++] & 63);
    s += String.fromCodePoint(c);
  }
  return s;
};
/** The site's 32-byte key: FNV-1a over `hint|timestamp|nonce`, then stretched. */
const xorKey = (hint, ts, nonce) => {
  let h = 0x811c9dc5;
  for (const ch of `${hint}|${ts}|${nonce}`) h = Math.imul(h ^ ch.charCodeAt(0), 0x1000193) >>> 0;
  const key = [];
  for (let i = 0; i < 32; i++) {
    h = Math.imul(h ^ (Math.imul(i, 0x9e3779b9) >>> 0), 0x1000193) >>> 0;
    key.push(h & 0xff);
  }
  return key;
};
/** `$15b` points at the stream's text row `15b:T<hex size>,<text>`. The scrambled text is base64, so size = chars. */
const row = (body, ref) => {
  if (!ref.startsWith('$')) return ref;
  const at = body.indexOf(`\n${ref.slice(1)}:T`);
  if (at < 0) return null;
  const start = at + ref.length + 2;
  const comma = body.indexOf(',', start);
  return body.substr(comma + 1, parseInt(body.slice(start, comma), 16));
};

/** Every chapter with its lock state, from a chapter page's navigation list. */
const chapterList = (seriesUrl) => {
  const body = flight(bt.http.get(`${seriesUrl}/chapter/1`));
  const out = [];
  const re = /\{"number":(\d+),"title":("(?:[^"\\]|\\.)*"),"isLocked":(true|false),"coinPrice":\d+,"hasAccess":(true|false)/g;
  let m;
  while ((m = re.exec(body))) out.push({ n: +m[1], title: JSON.parse(m[2]), open: m[3] === 'false' || m[4] === 'true' });
  return out;
};

defineHtmlSource({
  id: 'noveldex',
  name: 'NovelDex',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['noveldex.io'],
  // Signed in, the chapters bought on the site read here too.
  signInUrl: `${BASE}/login`,
  popularUrl: (page) => `${BASE}/api/series?page=${page}&limit=24&sort=popular`,
  searchUrl: (q, page) => `${BASE}/api/series?page=${page}&limit=24&q=${q}`,
  filters: [
    {
      id: 'sort',
      label: 'Sort',
      kind: 'chips',
      options: [
        { id: 'popular', label: 'Popular' },
        { id: 'latest', label: 'Recently Updated' },
        { id: 'newest', label: 'Newest' },
        { id: 'views', label: 'Most Views' },
        { id: 'longest', label: 'Longest' },
        { id: 'rating', label: 'Top Rated' },
      ],
    },
    { id: 'genre', label: 'Genres', kind: 'chips', optional: true, options: GENRES.map((g) => ({ id: g, label: label(g) })) },
  ],
  browseUrl: (page, picked) => {
    const sort = picked.sort?.[0] || 'popular';
    return `${BASE}/api/series?page=${page}&limit=24` + (sort !== 'latest' ? `&sort=${sort}` : '') +
      (picked.genre?.[0] ? `&genre=${picked.genre[0]}` : '');
  },
  list: (body) => {
    const json = JSON.parse(body);
    const novels = (json.data || []).map((s) => ({
      title: clean(s.title),
      url: `${BASE}/series/${SEGMENT[s.type] || 'novel'}/${s.urlSlug || s.slug}`,
      cover: abs(s.coverImage),
    }));
    return { novels, hasNext: !!json.meta?.hasMore };
  },
  novelPage: (url) => {
    const base = url.replace(/\/+$/, '');
    const body = flight(bt.http.get(base));
    const status = /"bannerImage":"[^"]*","status":"([A-Z_]+)"/.exec(body)?.[1];
    const rating = parseFloat(/"type":"[A-Z_]+","rating":([\d.]+)/.exec(body)?.[1]);
    const genres = /"genres":\[(\{"name"[^\]]*)\]/.exec(body)?.[1] || '';
    const parts = base.split('/');
    const series = `${BASE}/series/${parts[parts.length - 2]}/${parts[parts.length - 1]}`;
    return {
      title: clean(str(body, /"title":"((?:[^"\\]|\\.)*)","slug":/)),
      author: str(body, /\\"author\\":\{\\"@type\\":\\"Person\\",\\"name\\":\\"([^\\"]*)\\"/) ||
        str(body, /"team":\{"name":"((?:[^"\\]|\\.)*)"/),
      cover: abs(/"coverImage":"(\/[^"]+)","bannerImage"/.exec(body)?.[1]),
      summary: str(body, /"description":"((?:[^"\\]|\\.)*)","coverImage"/),
      status: status ? status[0] + status.slice(1).toLowerCase().replace(/_/g, ' ') : null,
      genres: [...genres.matchAll(/"name":"((?:[^"\\]|\\.)*)"/g)].map((g) => JSON.parse(`"${g[1]}"`)),
      rating: rating > 0 ? Math.round(rating * 5) / 10 : null, // out of 10
      ratingCount: +/"ratingCount":(\d+)/.exec(body)?.[1] || null,
      // Locked chapters need coins on the site; only open ones (free, or bought when signed in) are listed.
      chapters: chapterList(series)
        .filter((c) => c.open)
        .map((c) => ({ title: c.title, url: `${series}/chapter/${c.n}` })),
    };
  },
  chapterText: (url) => {
    const body = flight(bt.http.get(url));
    const x = /"xorEncryption"\s*:\s*\{([^}]+)\}/.exec(body)?.[1];
    if (!x) throw new Error('NovelDex sent no chapter text (locked?)');
    const field = (name) => new RegExp(`"${name}"\\s*:\\s*"?([^",]+)"?`).exec(x)?.[1];
    const data = row(body, field('encryptedBase64'));
    const key = xorKey(field('partialKeyHint'), field('timestamp'), field('clientNonce'));
    const html = utf8(base64(data).map((b, i) => b ^ key[i % 32]));
    // Drop the zero-width watermark characters it hides in the text.
    return html.replace(/[­͏​-‏⁠-⁤⁩﻿￾]+/g, '');
  },
});
