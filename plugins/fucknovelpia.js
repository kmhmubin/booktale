// FuckNovelPia (fucknovelpia.com), ported from Kothagolp's FuckNovelPiaProvider. Fan translations of Korean,
// Chinese and Japanese web novels; the site says 18+. Chapter pages always get a Cloudflare check (Verify Site).
const BASE = 'https://fucknovelpia.com';
const SORTS = [
  ['popular', 'Popular (30 Days)'], ['popular7', 'Trending (7 Days)'], ['popular_all', 'Popular (All Time)'],
  ['rating', 'Highest Rated'], ['updated', 'Recently Updated'], ['newest', 'Newest Added'],
  ['chapters_desc', 'Most Chapters'],
];
const ldBook = (html) =>
  bt.html
    .select(html, 'script[type="application/ld+json"]')
    .map((s) => {
      try {
        return JSON.parse(s.html);
      } catch (e) {
        return null;
      }
    })
    .find((j) => j && j['@type'] === 'Book') || {};

defineHtmlSource({
  id: 'fucknovelpia',
  name: 'FuckNovelPia',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  nsfw: true,
  allowedDomains: ['fucknovelpia.com'],
  popularUrl: (page) => `${BASE}/search.php?sort=popular&page=${page}`,
  searchUrl: (q, page) => `${BASE}/search.php?q=${q}&page=${page}`,
  filters: [{ id: 'sort', label: 'Sort By', kind: 'chips', options: SORTS.map(([id, label]) => ({ id, label })) }],
  browseUrl: (page, picked) => `${BASE}/search.php?sort=${picked.sort?.[0] || 'popular'}&page=${page}`,
  list: {
    item: 'li.card-book',
    link: 'a',
    title: 'h3.book__title',
    cover: 'div.book__cover img',
    // "36 ch · IMG · military"
    chapters: 'p.book__sub',
    next: 'a[rel=next]',
  },
  novelPage: {
    title: 'h1.novel-title',
    author: (html) => ldBook(html).author?.name,
    cover: 'img[data-full-cover]',
    summary: 'p.hero-summary',
    status: (html) => ldBook(html).creativeWorkStatus,
    genres: 'a.tag-genre',
  },
  // The page lists every chapter.
  chapters: (url, html) =>
    bt.html.select(html, 'ol#chapter-list li > a').map((a) => ({
      title: bt.html.selectFirst(a.html, '.chapter-item-main')?.text.trim() || a.text.trim(),
      url: bt.url.resolve(BASE, a.attrs.href),
    })),
  content: 'div.reader',
});
