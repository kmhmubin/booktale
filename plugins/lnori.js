// Lnori (lnori.com), ported from Kothagolp's LnoriProvider. Light novels, one "chapter" per volume. The whole
// library (~900 series) is one page with no search: lists and search slice and filter it here. The page and
// query ride in the URL's #fragment, which never reaches the site.
const BASE = 'https://lnori.com';
const PAGE = 50;
const frag = (url) => {
  const out = {};
  for (const kv of (url.split('#')[1] || '').split('&')) {
    const [k, v] = kv.split('=');
    if (k) out[k] = decodeURIComponent(v || '');
  }
  return out;
};

defineHtmlSource({
  id: 'lnori',
  name: 'Lnori',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['lnori.com'],
  popularUrl: (page) => `${BASE}/library#page=${page}`,
  searchUrl: (q, page) => `${BASE}/library#page=${page}&q=${q}`,
  list: (html, url) => {
    const f = frag(url);
    const page = parseInt(f.page || '1', 10);
    const q = (f.q || '').toLowerCase().trim();
    // Each card carries title, author and tags as data attributes.
    const cards = bt.html.select(html, 'article.card').filter((c) => {
      if (!q) return true;
      const attr = (name) => (new RegExp(`${name}="([^"]*)"`).exec(c.outer)?.[1] || '').toLowerCase();
      return attr('data-t').includes(q) || attr('data-a').includes(q) || attr('data-tags').includes(q);
    });
    const novels = cards.slice((page - 1) * PAGE, page * PAGE).map((c) => {
      const a = bt.html.selectFirst(c.outer, 'a[href^="/series/"]');
      return {
        title: a.attrs['aria-label'],
        url: bt.url.resolve(BASE, a.attrs.href),
        cover: bt.html.selectFirst(c.outer, 'figure.card-cover img')?.attrs.src || null,
        author: /data-a="([^"]*)"/.exec(c.outer)?.[1] || null,
      };
    });
    return { novels, hasNext: page * PAGE < cards.length };
  },
  novelPage: {
    title: 'h1.s-title',
    author: 'p.author',
    cover: 'figure.cover-wrap img',
    summary: 'p.description',
    genres: 'nav.tags-box a.tag',
  },
  // Volumes.
  chapters: (url, html) =>
    bt.html.select(html, 'section.vol-grid article.card').map((v) => ({
      title: bt.html.selectFirst(v.outer, 'h3.card-title span')?.text || 'Volume',
      url: bt.url.resolve(BASE, bt.html.selectFirst(v.outer, 'a[href^="/book/"]').attrs.href),
    })),
  // A volume page holds every section, illustrations included; skip the cover.
  content: (html) =>
    bt.html
      .select(html, 'section.chapter')
      .filter((s) => !/id="[^"]*cover/i.test(s.outer.slice(0, 200)))
      .map((s) => s.html)
      .join('<hr>'),
});
