// NovelBin (novelbin.cc). Kothagolp's NovelBinProvider reads novelbin.me; this mirror is the one that stays up, on
// a different site engine, so it is a fresh port.
const BASE = 'https://novelbin.cc';
const GENRES = [
  'Webnovel', 'Fantasy', 'Romance', 'Action', 'Adventure', 'Science fiction', 'Comedy', 'Harem', 'Slice of Life',
  'Adult', 'Drama', 'Mystery', 'Reincarnation', 'Supernatural', 'Sci-fi', 'Eastern', 'Martial Arts', 'Mature',
  'Historical', 'Xianxia', 'Psychological', 'Fan-Fiction', 'School Life', 'Xuanhuan', 'Tragedy', 'Game', 'Yaoi',
  'Josei', 'Smut', 'Villain', 'Ecchi', 'Shounen', 'Urban', 'Seinen', 'Horror', 'Wuxia', 'Isekai', 'Gender Bender',
  'Billionaire', 'Sports', 'Shoujo', 'Magic', 'System', 'Yuri', 'Mecha', 'Litrpg', 'Thriller', 'Modern Life',
];
const pageQ = (page) => (page > 1 ? '?page=' + page : '');
const LISTS = { popular: '/allvisit/', latest: '/dayvisit/', completed: '/full.html' };

defineHtmlSource({
  id: 'novelbin',
  name: 'NovelBin',
  baseUrl: BASE,
  lang: 'en',
  version: '2.0.0',
  // Near half its catalogue ("sexy kahani", Adult, Smut) and the top of its rankings are adult.
  nsfw: true,
  allowedDomains: ['novelbin.cc'],
  popularUrl: (page) => `${BASE}/allvisit/${pageQ(page)}`,
  searchUrl: (q, page) => `${BASE}/search?keyword=${q}${page > 1 ? '&page=' + page : ''}`,
  filters: [
    {
      id: 'list',
      label: 'Lists',
      kind: 'chips',
      options: [
        { id: 'popular', label: 'Most Popular' },
        { id: 'latest', label: 'Latest Updates' },
        { id: 'completed', label: 'Completed' },
      ],
    },
    // A genre replaces the list: the site has no sorted genre pages.
    { id: 'genre', label: 'Genres', kind: 'chips', optional: true, options: GENRES.map((g) => ({ id: g, label: g })) },
  ],
  browseUrl: (page, picked) => {
    const genre = picked.genre?.[0];
    if (genre) return `${BASE}/genre/${encodeURIComponent(genre).replace(/%20/g, '+')}/${pageQ(page)}`;
    return BASE + (LISTS[picked.list?.[0]] || LISTS.popular) + pageQ(page);
  },
  list: {
    item: 'a.civic-book-row',
    link: 'a',
    title: 'h3',
    cover: 'img',
    author: '.civic-book-author',
    chapters: '.civic-book-stats b',
    next: 'a[aria-label="Next page"]',
  },
  novelPage: {
    title: 'h1',
    author: 'p.civic-author',
    cover: 'img[alt^="Cover of"]',
    summary: 'div.civic-synopsis',
    status: 'meta[property="og:novel:status"]@content',
    genres: 'div.civic-detail-summary div.civic-taxonomy-links a',
    chapterCount: 'dl.civic-fact-grid > div:nth-child(1) > dd',
  },
  // The page lists the first 30 chapters by title; every chapter lives at /chapter-N, so the rest follow from the
  // count. ponytail: numbered titles past 30; read them from the chapter pages if the site adds a full list.
  chapters: (url, html) => {
    const base = url.replace(/\/+$/, '');
    const titles = {};
    bt.html.select(html, 'ol.civic-chapter-ledger a').forEach((a) => {
      const n = /chapter-(\d+)$/.exec(a.attrs.href)?.[1];
      if (n) titles[n] = bt.html.selectFirst(a.outer, 'strong')?.text.trim();
    });
    const total = parseInt(bt.html.selectFirst(html, 'dl.civic-fact-grid > div:nth-child(1) > dd')?.text.replace(/,/g, ''), 10) ||
      Object.keys(titles).length;
    return Array.from({ length: total }, (_, i) => ({ title: titles[i + 1] || `Chapter ${i + 1}`, url: `${base}/chapter-${i + 1}` }));
  },
  content: '#chr-content',
});
