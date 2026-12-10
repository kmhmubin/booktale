// FreeWebNovel, ported from Kothagolp's FreeWebNovelProvider.
// ponytail: popular + search only; genre/sort filters come with Browse filters.
defineHtmlSource({
  id: 'freewebnovel',
  name: 'FreeWebNovel',
  baseUrl: 'https://freewebnovel.com',
  // Page 1 has no number: /sort/most-popular/1 is a 301 to it.
  popularUrl: (page) => `https://freewebnovel.com/sort/most-popular${page > 1 ? '/' + page : ''}`,
  searchUrl: (q, page) => `https://freewebnovel.com/search?keyword=${q}${page > 1 ? '&page=' + page : ''}`,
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
