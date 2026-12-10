// Host API for source plugins (spec §9.1). The __-prefixed functions are Rust; plugins use `bt` and
// `defineHtmlSource` only.
const bt = {
  http: {
    /** GET `url` (must be on the source's own domains) and return the body text. */
    get: (url) => __http_get(url),
  },
  html: {
    /** Elements matching `css` in `html`, each `{ text, html, outer, attrs }`. */
    select: (html, css) => JSON.parse(__select(html, css, false)),
    selectFirst: (html, css) => JSON.parse(__select(html, css, true))[0] ?? null,
  },
  url: {
    resolve: (base, href) => __resolve(base, href),
  },
};

/**
 * Most HTML novel sites in ~30 lines: list pages, a novel page and a chapter page described by CSS selectors.
 * `chapterPage(url, page)` → `{ chapters, hasNext }` pages a long chapter list: the novel page returns page 1 and
 * the app loads the rest while the reader browses (spec §9.1 progressive TOC).
 */
function defineHtmlSource(c) {
  const abs = (href) => (href ? bt.url.resolve(c.baseUrl, href) : null);
  const one = (html, css) => (css ? bt.html.selectFirst(html, css) : null);
  const text = (html, css) => one(html, css)?.text || null;
  const img = (el) => {
    const src = el && (el.attrs['data-src'] || el.attrs.src);
    return src && !src.startsWith('data:') ? abs(src) : null;
  };

  const list = (url) => {
    const html = bt.http.get(url);
    const novels = bt.html
      .select(html, c.list.item)
      .map((row) => {
        const a = one(row.outer, c.list.link);
        if (!a || !a.attrs.href) return null;
        return { title: a.attrs.title || a.text, url: abs(a.attrs.href), cover: img(one(row.outer, c.list.cover)) };
      })
      .filter((n) => n && n.title);
    const hasNext = c.list.next ? one(html, c.list.next) != null : novels.length > 0;
    return { novels, hasNext };
  };

  const chapterLinks = (html) =>
    bt.html.select(html, c.novelPage.chapter).map((a) => ({ title: a.attrs.title || a.text, url: abs(a.attrs.href) }));

  globalThis.__source = {
    id: c.id,
    name: c.name,
    baseUrl: c.baseUrl,
    allowedDomains: c.allowedDomains || [],
    popular: (page) => list(c.popularUrl(page)),
    search: (query, page) => list(c.searchUrl(encodeURIComponent(query), page)),
    novel: (url) => {
      const html = bt.http.get(url);
      const p = c.novelPage;
      const title = text(html, p.title);
      if (!title) throw new Error('No novel title at ' + url);
      return {
        url,
        title,
        author: text(html, p.author),
        cover: img(one(html, p.cover)),
        summary: text(html, p.summary),
        status: text(html, p.status),
        genres: p.genres ? bt.html.select(html, p.genres).map((g) => g.text).filter(Boolean) : [],
        ...(c.chapterPage
          ? (({ chapters, hasNext }) => ({ chapters, moreChapters: hasNext }))(c.chapterPage(url, 1))
          : { chapters: chapterLinks(html), moreChapters: false }),
      };
    },
    /** Page `page` (from 2) of a long chapter list: `{ chapters, hasNext }`. */
    chapterPage: (url, page) => c.chapterPage(url, page),
    chapter: (url) => {
      const el = one(bt.http.get(url), c.content);
      if (!el) throw new Error('No chapter text at ' + url);
      return el.html;
    },
  };
}
