// NovelFull (novelfull.com), ported from Kothagolp's AllNovelProvider.
const GENRES = [
  'Action', 'Adult', 'Adventure', 'Comedy', 'Drama', 'Eastern', 'Ecchi', 'Fantasy', 'Game', 'Gender Bender',
  'Harem', 'Historical', 'Horror', 'Isekai', 'Josei', 'LitRPG', 'Magical Realism', 'Martial Arts', 'Mature', 'Mecha',
  'Mystery', 'Psychological', 'Reincarnation', 'Romance', 'School Life', 'Sci-fi', 'Seinen', 'Shoujo', 'Shoujo Ai',
  'Shounen', 'Shounen Ai', 'Slice of Life', 'Smut', 'Sports', 'Supernatural', 'Tragedy', 'Video Games', 'Wuxia',
  'Xianxia', 'Xuanhuan', 'Yaoi', 'Yuri',
];
const BASE = 'https://novelfull.com';
const pageQ = (page) => (page > 1 ? '?page=' + page : '');
// The novel page lists Author, Genre, Status as `<div><h3>Label:</h3><a>…</a></div>`.
const info = (html, label) =>
  bt.html.select(html, 'div.info > div').find((d) => d.text.trim().startsWith(label));

defineHtmlSource({
  id: 'novelfull',
  name: 'NovelFull',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['novelfull.com'],
  popularUrl: (page) => `${BASE}/most-popular${pageQ(page)}`,
  searchUrl: (q, page) => `${BASE}/search?keyword=${q}${page > 1 ? '&page=' + page : ''}`,
  filters: [
    {
      id: 'sort',
      label: 'Lists',
      kind: 'chips',
      options: [
        { id: 'most-popular', label: 'Most Popular' },
        { id: 'hot-novel', label: 'Hot' },
        { id: 'latest-release-novel', label: 'Latest Release' },
        { id: 'completed-novel', label: 'Completed' },
      ],
    },
    // A genre replaces the list: the site has no sorted genre pages.
    { id: 'genre', label: 'Genres', kind: 'chips', optional: true, options: GENRES.map((g) => ({ id: g, label: g })) },
  ],
  browseUrl: (page, picked) => {
    const genre = picked.genre?.[0];
    return genre ? `${BASE}/genre/${encodeURIComponent(genre)}${pageQ(page)}` : `${BASE}/${picked.sort?.[0] || 'most-popular'}${pageQ(page)}`;
  },
  list: {
    item: 'div.list > div.row',
    link: 'h3.truyen-title > a',
    cover: 'img.cover',
    author: 'span.author',
    next: 'ul.pagination li.next a',
  },
  novelPage: {
    title: 'h3.title',
    author: (html) => info(html, 'Author') && bt.html.selectFirst(info(html, 'Author').html, 'a')?.text,
    cover: 'div.book img',
    summary: 'div.desc-text',
    status: (html) => info(html, 'Status') && bt.html.selectFirst(info(html, 'Status').html, 'a')?.text,
    genres: 'div.info > div > a[href^="/genre/"]',
    rating: 'div.small em strong:nth-child(1) span',
    ratingScale: 10,
    ratingCount: 'div.small em strong:nth-child(3) span',
  },
  // The novel page pages its chapter list 50 at a time; this endpoint returns all of them as <option>s.
  chapters: (url, html) => {
    const id = bt.html.selectFirst(html, '#rating')?.attrs['data-novel-id'];
    if (!id) return [];
    return bt.html
      .select(bt.http.get(`${BASE}/ajax-chapter-option?novelId=${id}`), 'option')
      .map((o) => ({ title: o.text.trim(), url: bt.url.resolve(BASE, o.attrs.value) }));
  },
  // Drop the "If you find any errors … report chapter" footer.
  content: (html) => bt.html.selectFirst(html, '#chapter-content')?.html.replace(/<div align="left">[\s\S]*?<\/div>/g, ''),
});
