// Cyrisia (cyrisia.com), ported from Kothagolp's CyrisiaProvider. The site has no paged list or search: its whole
// catalogue is one 13 MB JSON list, paged and searched by the host (bt.http.jsonPage). Web novels only: comics have
// no text, and its "light novels" are retail ebooks (store rips), which this plugin leaves alone.
const BASE = 'https://cyrisia.com';
const enc = (s) => encodeURIComponent(s);
const PAGE = 24;

const page = (page, query) => {
  const r = bt.http.jsonPage(`${BASE}/api/bookshelf`, {
    start: (page - 1) * PAGE,
    count: PAGE,
    search: query ? ['name', query] : undefined,
    skip: ['kind', 'comic'],
  });
  const novels = r.items
    .filter((s) => s.kind === 'webnovel')
    .map((s) => ({
      title: s.name,
      url: `${BASE}/series/${enc(s.name)}`,
      // Covers come from the series and its first file.
      cover: s.epubs?.[0] ? `${BASE}/api/cover?series=${enc(s.name)}&v=${enc(s.epubs[0])}` : null,
    }));
  return { novels, hasNext: page * PAGE < r.total };
};

defineHtmlSource({
  id: 'cyrisia',
  name: 'Cyrisia',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['cyrisia.com'],
  // ponytail: the bootstrap fetches the list URL; point it at the site's smallest endpoint (335 bytes).
  popularUrl: (p) => `${BASE}/api/monthly-picks#page=${p}`,
  searchUrl: (q, p) => `${BASE}/api/monthly-picks#page=${p}&q=${q}`,
  // The list "URL" carries page and query in its fragment; nothing is fetched from it.
  list: (_, url) => {
    const f = (k) => new RegExp(`[#&]${k}=([^&]*)`).exec(url)?.[1];
    return page(parseInt(f('page'), 10) || 1, f('q') && decodeURIComponent(f('q')));
  },
  novelPage: (url) => {
    const html = bt.http.get(url);
    const meta = (p) => bt.html.selectFirst(html, `meta[property="og:${p}"]`)?.attrs.content || null;
    // Every chapter file is listed in `<script id="ch-data">` as rows [file, title, date].
    const raw = /<script[^>]*id="ch-data"[^>]*>([\s\S]*?)<\/script>/.exec(html)?.[1];
    const data = raw ? JSON.parse(raw) : { rows: [] };
    const series = data.series || meta('title');
    return {
      title: meta('title'),
      cover: meta('image'),
      summary: bt.html.selectFirst(html, '.series-meta p, [id^="syn-"]')?.text.trim() || meta('description'),
      genres: bt.html.select(html, '.meta-chip').map((c) => c.text.trim()).filter(Boolean),
      chapters: data.rows.map((r) => ({
        title: r[1] || r[0].replace(/\.txt$/, ''),
        url: `${BASE}/read/${enc(series)}/${enc(r[0])}`,
      })),
    };
  },
  content: '#ch-text',
});
