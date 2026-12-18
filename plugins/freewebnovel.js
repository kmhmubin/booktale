// FreeWebNovel, ported from Kothagolp's FreeWebNovelProvider.
defineHtmlSource({
  id: 'freewebnovel',
  name: 'FreeWebNovel',
  baseUrl: 'https://freewebnovel.com',
  lang: 'en',
  version: '1.1.0',
  // Page 1 has no number: /sort/most-popular/1 is a 301 to it.
  popularUrl: (page) => `https://freewebnovel.com/sort/most-popular${page > 1 ? '/' + page : ''}`,
  searchUrl: (q, page) => `https://freewebnovel.com/search?keyword=${q}${page > 1 ? '&page=' + page : ''}`,
  // The site lists one sort, or one genre, or Completed (overall or in a genre). Search takes no filters.
  filters: [
    {
      id: 'sort',
      label: 'Sort By',
      kind: 'chips',
      disabledBy: ['status', 'genre'], // genre and Completed lists have their own order
      options: [
        { id: 'most-popular', label: 'Popular' },
        { id: 'latest-release', label: 'Latest' },
        { id: 'latest-novel', label: 'New' },
      ],
    },
    {
      id: 'status',
      label: 'Status',
      kind: 'segments',
      options: [
        { id: 'any', label: 'Any' },
        { id: 'completed', label: 'Completed' },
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
    const n = page > 1 ? '/' + page : '';
    const genre = picked.genre?.[0];
    const completed = picked.status?.[0] === 'completed';
    if (genre) return `https://freewebnovel.com/genre/${genre}${completed ? '/completed' : ''}${n}`;
    if (completed) return `https://freewebnovel.com/sort/completed-novel${n}`;
    return `https://freewebnovel.com/sort/${picked.sort?.[0] || 'most-popular'}${n}`;
  },
  list: {
    item: 'div.li-row',
    link: 'h3.tit > a',
    cover: 'div.pic img',
    next: 'span.jump-pc strong + a', // the page after the current one
    chapters: 'a.chapter span.s1',
    genre: 'span.glyphicon-th-list + div.right a',
  },
  novelPage: {
    title: 'h1.tit',
    author: 'span[title=Author] + div a',
    cover: 'div.pic img',
    summary: 'div.inner',
    status: 'span[title=Status] + div a',
    genres: 'span[title=Genre] + div a',
    rating: '#indexListPage@data-score',
    ratingCount: (html) => /"ratingCount":(\d+)/.exec(html)?.[1],
    chapter: 'ul#idData li a, ul.chapter-list li a',
    chapterCount: 'div#indexListPage@data-total-chapters',
  },
  // "Same Author" and "Related Novels" side lists.
  similar: { item: 'ul.ul-list6 li', link: 'h3.tit a.con', cover: 'div.pic img' },
  // Side lists use 33 px thumbnails (…/1991ss.jpg); the full cover is …/1991s.jpg.
  fixCover: (url) => url.replace(/ss\.jpg$/, 's.jpg'),
  // The novel page lists 40 chapters; the site's own JSON endpoint pages the full list, 200 at a time (its cap:
// a bigger pageSize still returns 200, and the old one-shot /api/chapterlist.php answers "Invalid chapter request").
  chapterPage: (url, page) => {
    const json = JSON.parse(bt.http.get(`${url}?ajax=chapters&page=${page}&pageSize=200`));
    const chapters = bt.html
      .select(json.html || '', 'a[href*=chapter]')
      .map((a) => ({ title: a.attrs.title || a.text, url: bt.url.resolve(url, a.attrs.href) }));
    return { chapters, hasNext: chapters.length >= 200 };
  },
  content: 'div.txt',
});
