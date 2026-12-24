// NovelCool (novelcool.com), ported from Kothagolp's NovelCoolProvider. The site's HTTPS certificate is broken (it
// names another host), so pages go over plain http. Its category lists are single pages, no paging.
const BASE = 'http://www.novelcool.com';
const http = (u) => (u ? u.replace(/^https:\/\/(www\.)?novelcool\.com/, BASE) : u);
// Covers: the image host answers on plain http only.
const pic = (u) => (u ? u.replace(/^https:\/\/img\./, 'http://img.') : null);
const GENRES = [
  'Action', 'Adventure', 'Comedy', 'Drama', 'Fantasy', 'Historical', 'Martial-Arts', 'Psychological', 'Romance',
  'Sci-fi', 'Slice-of-Life', 'Supernatural', 'Xuanhuan',
];

defineHtmlSource({
  id: 'novelcool',
  name: 'NovelCool',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['novelcool.com', 'www.novelcool.com', 'img.novelcool.com'],
  popularUrl: () => `${BASE}/category/popular.html`,
  searchUrl: (q) => `${BASE}/search?wd=${q}`,
  filters: [
    {
      id: 'list',
      label: 'Lists',
      kind: 'chips',
      options: [
        { id: 'popular', label: 'Popular' },
        { id: 'latest', label: 'Latest Releases' },
        { id: 'new_list', label: 'New Novels' },
        { id: 'completed', label: 'Completed' },
        { id: 'original', label: 'Original' },
      ],
    },
    // A genre replaces the list.
    { id: 'genre', label: 'Genres', kind: 'chips', optional: true, options: GENRES.map((g) => ({ id: g, label: g.replace(/-/g, ' ') })) },
  ],
  browseUrl: (page, picked) => `${BASE}/category/${picked.genre?.[0] || picked.list?.[0] || 'popular'}.html`,
  list: (html) => ({
    novels: bt.html
      .select(html, 'div.book-item')
      .map((row) => {
        const a = bt.html.selectFirst(row.outer, 'div.book-pic a');
        const img = bt.html.selectFirst(row.outer, 'img');
        return a && {
          title: (bt.html.selectFirst(row.outer, '[itemprop=name]')?.text || a.attrs.title || '').trim(),
          url: http(bt.url.resolve(BASE, a.attrs.href)),
          cover: pic(img && (img.attrs.lazy_url || img.attrs.src)),
        };
      })
      .filter((n) => n && n.title),
    hasNext: false,
  }),
  novelPage: {
    title: 'h1.bookinfo-title',
    author: (html) => bt.html.selectFirst(html, 'div.bookinfo-author')?.text.replace(/^\s*Author:\s*/, '').trim(),
    cover: 'img.bookinfo-pic-img',
    summary: (html) => {
      const s = bt.html.selectFirst(html, 'span[itemprop=description]')?.text.trim();
      return s && s !== 'N/A' ? s : null;
    },
    status: 'div.bk-cate-item.bk-cate-type1',
    genres: 'div.bk-cate-item [itemprop=keywords]',
    rating: 'span.bookinfo-rate-val',
    ratingCount: 'span.bookinfo-vote-num',
  },
  fixCover: pic,
  // Listed newest first.
  chapters: (url, html) =>
    bt.html
      .select(html, 'div.chp-item a[href]')
      .map((a) => ({
        title: (a.attrs.title || bt.html.selectFirst(a.outer, '.chapter-item-headtitle, .chapter-item-title')?.text || '').trim(),
        url: http(bt.url.resolve(BASE, a.attrs.href)),
      }))
      .reverse(),
  content: (html) =>
    bt.html
      .select(html, 'p.chapter-start-mark ~ p')
      .filter((p) => !(p.attrs.class || '').includes('chapter-end-mark'))
      .map((p) => p.outer)
      .join('') || null,
});
