// FreeWebNovel, ported from Kothagolp's FreeWebNovelProvider.
// ponytail: popular + search only; genre/sort filters come with Browse filters.
defineHtmlSource({
  id: 'freewebnovel',
  name: 'FreeWebNovel',
  baseUrl: 'https://freewebnovel.com',
  popularUrl: (page) => `https://freewebnovel.com/sort/most-popular/${page}`,
  searchUrl: (q) => `https://freewebnovel.com/search?keyword=${q}`,
  list: { item: 'div.li-row', link: 'h3.tit > a', cover: 'div.pic img', next: 'a[rel=next]' },
  novelPage: {
    title: 'h1.tit',
    author: 'span[title=Author] + div a',
    cover: 'div.pic img',
    summary: 'div.inner',
    status: 'span[title=Status] + div a',
    genres: 'span[title=Genre] + div a',
    chapter: 'ul#idData li a, ul.chapter-list li a',
  },
  // The novel page lists 40 chapters; the site's own JSON endpoint pages the rest, 200 at a time.
  chapters: (url, html) => {
    const out = [];
    const seen = new Set();
    for (let page = 1; page <= 100; page++) {
      const json = JSON.parse(bt.http.get(`${url}?ajax=chapters&page=${page}&pageSize=200`));
      const links = bt.html.select(json.html || '', 'a[href*=chapter]');
      let added = false;
      for (const a of links) {
        const u = bt.url.resolve(url, a.attrs.href);
        if (seen.has(u)) continue;
        seen.add(u);
        out.push({ title: a.attrs.title || a.text, url: u });
        added = true;
      }
      if (!added) break;
    }
    return out;
  },
  content: 'div.txt',
});
