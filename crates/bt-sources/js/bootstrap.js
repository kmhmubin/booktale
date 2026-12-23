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
  /** `spec` is a selector, `selector@attr` for an attribute (the first match's text or attribute), or `(html) => value`. */
  const text = (html, spec) => {
    if (!spec) return null;
    if (typeof spec === 'function') return spec(html) || null;
    const [css, attr] = spec.split('@');
    const el = one(html, css);
    return (attr ? el?.attrs[attr] : el?.text) || null;
  };
  /** First number in `s` ("3,266 Chapters" → 3266). */
  const num = (s) => {
    const m = s && /\d[\d,]*/.exec(s);
    return m ? parseInt(m[0].replace(/,/g, ''), 10) : null;
  };
  const img = (el) => {
    const src = el && (el.attrs['data-src'] || el.attrs.src);
    if (!src || src.startsWith('data:')) return null;
    return c.fixCover ? c.fixCover(abs(src)) : abs(src);
  };
  /** One novel per `cfg.item` in `html`: `{ title, url, cover, chapters?, genre?, author? }`. */
  const novels = (html, cfg) =>
    bt.html
      .select(html, cfg.item)
      .map((row) => {
        const a = one(row.outer, cfg.link);
        if (!a || !a.attrs.href) return null;
        return {
          title: a.attrs.title || a.text,
          url: abs(a.attrs.href),
          cover: img(one(row.outer, cfg.cover)),
          chapters: num(text(row.outer, cfg.chapters)),
          genre: text(row.outer, cfg.genre),
          author: text(row.outer, cfg.author)?.trim() || null,
        };
      })
      .filter((n) => n && n.title);

  const list = (url) => {
    const html = bt.http.get(url);
    const found = novels(html, c.list);
    const hasNext = c.list.next ? one(html, c.list.next) != null : found.length > 0;
    return { novels: found, hasNext };
  };

  const chapterLinks = (html) =>
    bt.html.select(html, c.novelPage.chapter).map((a) => ({ title: a.attrs.title || a.text, url: abs(a.attrs.href) }));

  globalThis.__source = {
    id: c.id,
    name: c.name,
    baseUrl: c.baseUrl,
    lang: c.lang ?? null,
    version: c.version ?? null,
    /** Least ms between requests to the site (default 350, the host's pace). */
    rate: c.rate ?? null,
    allowedDomains: c.allowedDomains || [],
    /** The site's sign-in page when some chapters need an account (Figma 5.62). */
    signInUrl: c.signInUrl ?? null,
    popular: (page) => list(c.popularUrl(page)),
    /** Sort & Filter (Figma 5.41): `[{ id, label, kind: 'chips'│'segments'│'multi', optional?, disabledBy?, options }]`. */
    filters: c.filters || [],
    /** A page of novels for `picked` (`{ filterId: [optionId, …] }`); `browseUrl` builds the site's URL. */
    browse: (page, picked) => list(c.browseUrl ? c.browseUrl(page, picked) : c.popularUrl(page)),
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
        chapterCount: num(text(html, p.chapterCount)),
        // Stars out of 5 (Figma 2.15); `ratingScale` when the site counts out of 10.
        rating: (() => {
          const r = parseFloat(text(html, p.rating));
          return r > 0 ? Math.round((r * 5) / (p.ratingScale || 5) * 10) / 10 : null;
        })(),
        ratingCount: num(text(html, p.ratingCount)),
        // `similar` is selectors, or `(url, html) => [{ title, url, cover }]` (e.g. from a JSON endpoint).
        similar:
          typeof c.similar === 'function'
            ? c.similar(url, html).map((n) => ({ title: n.title, url: abs(n.url), cover: n.cover ? abs(n.cover) : null }))
            : c.similar
            ? novels(html, c.similar)
            : [],
        ...(c.chapters
          ? { chapters: c.chapters(url, html), moreChapters: false }
          : c.chapterPage
          ? (({ chapters, hasNext }) => ({ chapters, moreChapters: hasNext }))(c.chapterPage(url, 1))
          : { chapters: chapterLinks(html), moreChapters: false }),
      };
    },
    /** Page `page` (from 2) of a long chapter list: `{ chapters, hasNext }`. */
    chapterPage: (url, page) => c.chapterPage(url, page),
    chapter: (url) => {
      // `content` is a selector, or `(html) => chapter html` when the site needs cleaning first.
      const html = bt.http.get(url);
      const out = typeof c.content === 'function' ? c.content(html) : one(html, c.content)?.html;
      if (!out) throw new Error('No chapter text at ' + url);
      return out;
    },
  };
}
