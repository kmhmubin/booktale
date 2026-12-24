// LibRead (libread.com), ported from Kothagolp's LibReadProvider. Same site engine as FreeWebNovel; its chapter
// links redirect to freewebnovel.com.
const BASE = 'https://libread.com';
const n = (page) => (page > 1 ? '/' + page : '');

defineHtmlSource({
  id: 'libread',
  name: 'LibRead',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['libread.com', 'freewebnovel.com'],
  // Most Popular is one page of 50.
  popularUrl: () => `${BASE}/sort/most-popular`,
  // Search is a POST form and answers one page.
  searchForm: (q) => ({ url: `${BASE}/search`, form: { searchkey: q } }),
  filters: [
    {
      id: 'sort',
      label: 'Sort By',
      kind: 'chips',
      disabledBy: ['genre'],
      options: [
        { id: 'latest-release', label: 'Latest' },
        { id: 'latest-novel', label: 'New' },
        { id: 'completed-novel', label: 'Completed' },
        { id: 'most-popular', label: 'Popular' },
      ],
    },
    {
      id: 'genre',
      label: 'Genres',
      kind: 'chips',
      optional: true,
      options: [
      { id: 'Action', label: 'Action' },
      { id: 'Adult', label: 'Adult' },
      { id: 'Adventure', label: 'Adventure' },
      { id: 'Comedy', label: 'Comedy' },
      { id: 'Drama', label: 'Drama' },
      { id: 'Eastern', label: 'Eastern' },
      { id: 'Ecchi', label: 'Ecchi' },
      { id: 'Fan-fic', label: 'Fan-fic' },
      { id: 'Fantasy', label: 'Fantasy' },
      { id: 'Game', label: 'Game' },
      { id: 'Gender+Bender', label: 'Gender Bender' },
      { id: 'Harem', label: 'Harem' },
      { id: 'Historical', label: 'Historical' },
      { id: 'Horror', label: 'Horror' },
      { id: 'Josei', label: 'Josei' },
      { id: 'Martial+Arts', label: 'Martial Arts' },
      { id: 'Mature', label: 'Mature' },
      { id: 'Mecha', label: 'Mecha' },
      { id: 'Mystery', label: 'Mystery' },
      { id: 'Psychological', label: 'Psychological' },
      { id: 'Reincarnation', label: 'Reincarnation' },
      { id: 'Romance', label: 'Romance' },
      { id: 'School+Life', label: 'School Life' },
      { id: 'Sci-fi', label: 'Sci-fi' },
      { id: 'Seinen', label: 'Seinen' },
      { id: 'Shoujo', label: 'Shoujo' },
      { id: 'Shounen', label: 'Shounen' },
      { id: 'Shounen+Ai', label: 'Shounen Ai' },
      { id: 'Slice+of+Life', label: 'Slice of Life' },
      { id: 'Smut', label: 'Smut' },
      { id: 'Sports', label: 'Sports' },
      { id: 'Supernatural', label: 'Supernatural' },
      { id: 'System', label: 'System' },
      { id: 'Tragedy', label: 'Tragedy' },
      { id: 'Wuxia', label: 'Wuxia' },
      { id: 'Xianxia', label: 'Xianxia' },
      { id: 'Xuanhuan', label: 'Xuanhuan' },
      { id: 'Yaoi', label: 'Yaoi' },
      ],
    },
  ],
  browseUrl: (page, picked) => {
    const genre = picked.genre?.[0];
    if (genre) return `${BASE}/genre/${genre}${n(page)}`;
    const sort = picked.sort?.[0] || 'latest-release';
    return `${BASE}/sort/${sort}${sort === 'most-popular' ? '' : n(page)}`;
  },
  list: {
    item: 'div.li-row',
    link: 'h3.tit > a',
    cover: 'div.pic img',
    next: 'div.pages strong + a',
    genre: 'span.glyphicon-th-list + div.right a',
  },
  novelPage: {
    title: 'h1.tit',
    author: 'span[title=Author] + div a',
    cover: 'div.m-imgtxt div.pic img',
    summary: 'div.inner',
    status: 'span[title=Status] + div a',
    genres: 'span[title=Genre] + div a',
    chapterCount: (html) => /totalChapters\s*:\s*(\d+)/.exec(html)?.[1],
  },
  similar: { item: 'ul.ul-list6 li', link: 'h3.tit a', cover: 'div.pic img' },
  // Side lists use thumbnails (…/1991ss.jpg); the full cover is …/1991s.jpg.
  fixCover: (url) => url.replace(/ss\.jpg$/, 's.jpg'),
  // The novel page lists 40 chapters; the site's JSON endpoint pages the full list, 200 at a time.
  chapterPage: (url, page) => {
    const json = JSON.parse(bt.http.get(`${url}?ajax=chapters&page=${page}&pageSize=200`));
    const chapters = bt.html
      .select(json.html || '', 'a[href*=chapter]')
      .map((a) => ({ title: a.attrs.title || a.text, url: bt.url.resolve(url, a.attrs.href) }));
    return { chapters, hasNext: chapters.length >= 200 };
  },
  content: 'div.txt',
});
