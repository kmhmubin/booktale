// NovelNice (novelnice.com). Kothagolp's NovelNiceProvider targets the site's old Madara theme; the site is now a
// Next.js app with server-rendered pages, so this is a fresh port of the same site.
const GENRES = [
  'action', 'adventure', 'comedy', 'drama', 'eastern', 'fantasy', 'game', 'historical', 'horror', 'josei',
  'martial-arts', 'mystery', 'psychological', 'romance', 'school-life', 'sci-fi', 'shounen', 'slice-of-life',
  'sports', 'supernatural', 'urban', 'video-games', 'war', 'wuxia', 'xianxia', 'xuanhuan',
];
const BASE = 'https://novelnice.com';
const label = (id) => id.split('-').map((w) => w[0].toUpperCase() + w.slice(1)).join(' ');
// The novel page shows Status · Chapters · Rating · Views as a four-cell grid.
const stat = (n) => `div.grid-cols-4 > div:nth-child(${n}) > div:nth-child(1)`;

defineHtmlSource({
  id: 'novelnice',
  name: 'NovelNice',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['novelnice.com'],
  popularUrl: (page) => `${BASE}/novels?sort=views&page=${page}`,
  searchUrl: (q, page) => `${BASE}/novels?q=${q}&page=${page}`,
  filters: [
    {
      id: 'sort',
      label: 'Sort',
      kind: 'chips',
      options: [
        { id: 'views', label: 'Most Read' },
        { id: 'latest', label: 'Latest Update' },
        { id: 'rating', label: 'Top Rated' },
        { id: 'newest', label: 'New' },
        { id: 'az', label: 'A–Z' },
      ],
    },
    {
      id: 'status',
      label: 'Status',
      kind: 'chips',
      optional: true,
      options: [
        { id: 'ongoing', label: 'Ongoing' },
        { id: 'completed', label: 'Completed' },
        { id: 'hiatus', label: 'Hiatus' },
      ],
    },
    { id: 'genre', label: 'Genres', kind: 'chips', optional: true, options: GENRES.map((g) => ({ id: g, label: label(g) })) },
  ],
  browseUrl: (page, picked) =>
    `${BASE}/novels?sort=${picked.sort?.[0] || 'views'}` +
    (picked.status?.[0] ? `&status=${picked.status[0]}` : '') +
    (picked.genre?.[0] ? `&genre=${picked.genre[0]}` : '') +
    `&page=${page}`,
  list: {
    item: 'div.grid > a[href^="/read/"]',
    link: 'a',
    title: 'h3',
    cover: 'img',
    next: 'a[href*="page="]:last-child',
  },
  novelPage: {
    title: 'h1',
    author: (html) =>
      bt.html.select(html, 'a[href^="/novel-author/"]').map((a) => a.text.trim()).join(', '),
    cover: 'img[loading=eager]',
    // The synopsis starts with a stray "Description" heading copied from the old site.
    summary: (html) => bt.html.selectFirst(html, 'div.whitespace-pre-line')?.text.replace(/^\s*Description\s*/, ''),
    status: stat(1),
    chapterCount: stat(2),
    rating: (html) => parseFloat(bt.html.selectFirst(html, stat(3))?.text) || null,
    genres: 'a[href^="/novel-genre/"]',
  },
  // The chapter index pages 100 chapters at a time, oldest first.
  chapterPage: (url, page) => {
    const html = bt.http.get(`${url}/chapters?page=${page}&sort=asc`);
    const chapters = bt.html
      .select(html, 'a[href*="/chapter-"]')
      .map((a) => ({
        title: (bt.html.selectFirst(a.outer, 'p')?.text || a.text).trim(),
        url: bt.url.resolve(BASE, a.attrs.href),
      }));
    return { chapters, hasNext: chapters.length >= 100 };
  },
  // Drop the site's "If you find any errors …" footer line.
  content: (html) =>
    bt.html
      .selectFirst(html, 'div.chapter-prose')
      ?.html.replace(/<p>(?:(?!<\/p>)[\s\S])*If you find any errors[\s\S]*?<\/p>/, ''),
});
