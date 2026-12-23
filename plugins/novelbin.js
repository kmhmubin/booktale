// NovelBin (novelbin.me), ported from Kothagolp's NovelBinProvider. Chapter links redirect to novelbin.com.
const GENRES = [
  'Action', 'Adult', 'Adventure', 'Comedy', 'Drama', 'Eastern', 'Ecchi', 'Fan Fiction', 'Fantasy', 'Game',
  'Gender Bender', 'Harem', 'Historical', 'Horror', 'Isekai', 'Josei', 'LitRPG', 'Magic', 'Martial Arts', 'Mature',
  'Mecha', 'Military', 'Mystery', 'Psychological', 'Reincarnation', 'Romance', 'School Life', 'Sci-fi', 'Seinen',
  'Shoujo', 'Shounen', 'Slice of Life', 'Smut', 'Sports', 'Supernatural', 'System', 'Thriller', 'Tragedy', 'Urban',
  'Wuxia', 'Xianxia', 'Xuanhuan', 'Yaoi', 'Yuri',
];

defineHtmlSource({
  id: 'novelbin',
  name: 'NovelBin',
  baseUrl: 'https://novelbin.me',
  lang: 'en',
  version: '1.2.0',
  allowedDomains: ['novelbin.me', 'novelbin.com'],
  popularUrl: (page) => `https://novelbin.me/sort/novelbin-popular${page > 1 ? '?page=' + page : ''}`,
  searchUrl: (q, page) => `https://novelbin.me/search?keyword=${q}${page > 1 ? '&page=' + page : ''}`,
  // Every list (overall or a genre) takes the same sort and status.
  filters: [
    {
      id: 'sort',
      label: 'Sort By',
      kind: 'chips',
      options: [
        { id: 'popular', label: 'Popular' },
        { id: 'LASTEST', label: 'Latest' },
        { id: 'NEW', label: 'New' },
        { id: 'ALL_TIME', label: 'Most Viewed' },
        { id: 'RATING', label: 'Top Rated' },
        { id: 'CHAPTERS', label: 'Most Chapters' },
      ],
    },
    {
      id: 'status',
      label: 'Status',
      kind: 'segments',
      options: [
        { id: 'any', label: 'Any' },
        { id: 'ongoing', label: 'Ongoing' },
        { id: 'completed', label: 'Completed' },
      ],
    },
    {
      id: 'genre',
      label: 'Genres',
      kind: 'chips',
      optional: true,
      options: GENRES.map((g) => ({ id: g.toLowerCase().replace(/ /g, '-'), label: g })),
    },
  ],
  browseUrl: (page, picked) => {
    const genre = picked.genre?.[0];
    const status = picked.status?.[0];
    const sort = picked.sort?.[0];
    const query = [sort && sort !== 'popular' ? 'sort=' + sort : '', page > 1 ? 'page=' + page : '']
      .filter(Boolean)
      .join('&');
    const base = genre ? `/novelbin-genres/${genre}` : '/sort/novelbin-popular';
    const tail = status && status !== 'any' ? '/' + status : '';
    return `https://novelbin.me${base}${tail}${query ? '?' + query : ''}`;
  },
  list: {
    item: 'div.list-novel > div.row',
    link: 'h3.novel-title > a',
    cover: 'img.cover',
    author: 'span.author',
    next: 'ul.pagination li.next:not(.disabled) a',
  },
  novelPage: {
    title: 'div.desc > h3.title',
    author: 'meta[property="og:novel:author"]@content',
    cover: 'div.book img',
    summary: 'div.desc-text',
    status: 'meta[property="og:novel:status"]@content',
    genres: 'ul.info > li.meta-chip-row > a',
    rating: 'span[itemprop=ratingValue]',
    ratingScale: 10,
    ratingCount: 'span[itemprop=reviewCount]',
  },
  similar: { item: 'li.related-novel', link: 'a', cover: 'img' },
  // Lists use 80×113 and 164×245 thumbnails (…/novel_80_113/x.jpg); the full cover is …/novel/x.jpg.
  fixCover: (url) => url.replace(/\/novel_\d+_\d+\//, '/novel/'),
  // The novel page shows the first chapters only; the site's archive endpoint returns all of them at once.
  chapters: (url) => {
    const slug = url.replace(/\/+$/, '').split('/').pop();
    return bt.html
      .select(bt.http.get(`https://novelbin.me/ajax/chapter-archive?novelId=${slug}`), 'li[data-chapter-item] a')
      .map((a) => ({ title: a.attrs.title || a.text, url: bt.url.resolve(url, a.attrs.href) }));
  },
  content: '#chr-content',
});
