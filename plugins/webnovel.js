// Webnovel (webnovel.com), ported from Kothagolp's WebnovelProvider. The site sends Booktale's phone user agent to
// m.webnovel.com, so this reads the mobile pages. Their lists don't page (the app loads more by script), so each
// list is its first 20 novels.
const BASE = 'https://m.webnovel.com';
const RANKS = [
  ['power_rank', 'Power Ranking'],
  ['popular_rank', 'Popular'],
  ['collection_rank', 'Most Collected'],
  ['engagement_rank', 'Engagement'],
  ['update_rank', 'Most Updated'],
];
const GENRES = [
  ['fantasy-male', 'Fantasy'], ['eastern-male', 'Eastern'], ['action-male', 'Action'], ['urban-male', 'Urban'],
  ['games-male', 'Games'], ['scifi-male', 'Sci-fi'], ['history-male', 'History'], ['horror-male', 'Horror'],
  ['war-male', 'War'], ['sports-male', 'Sports'], ['realistic-male', 'Realistic'], ['acg-male', 'ACG'],
  ['fantasy-female', 'Fantasy Romance'], ['general-female', 'General Romance'], ['urban-female', 'Urban Romance'],
  ['history-female', 'History Romance'], ['scifi-female', 'Sci-fi Romance'], ['teen-female', 'Teen'],
  ['lgbt-female', 'LGBT+'],
];
const bookId = (url) => /_(\d{10,})/.exec(url)?.[1] || /\/book\/(\d{10,})/.exec(url)?.[1];
const cover = (id) => `https://book-pic.webnovel.com/bookcover/${id}/300/300.jpg`;
/** A JSON string field from the page's embedded book data. */
const field = (html, name) => {
  const m = new RegExp(`"${name}":("(?:[^"\\\\]|\\\\.)*"|[\\d.]+)`).exec(html);
  try {
    return m ? JSON.parse(m[1]) : null;
  } catch (e) {
    return null;
  }
};
const meta = (html, prop) => bt.html.selectFirst(html, `meta[property="og:${prop}"]`)?.attrs.content || null;

defineHtmlSource({
  id: 'webnovel',
  name: 'Webnovel',
  baseUrl: BASE,
  lang: 'en',
  version: '1.1.0',
  allowedDomains: ['webnovel.com', 'm.webnovel.com', 'www.webnovel.com', 'book-pic.webnovel.com'],
  // Signed in on the site, chapters bought there read here too.
  signInUrl: 'https://passport.webnovel.com/login.html',
  popularUrl: () => `${BASE}/ranking/novel/all_time/power_rank`,
  searchUrl: (q) => `${BASE}/search?keywords=${q}`,
  filters: [
    { id: 'rank', label: 'Rankings', kind: 'chips', options: RANKS.map(([id, label]) => ({ id, label })) },
    { id: 'genre', label: 'Genres', kind: 'chips', optional: true, options: GENRES.map(([id, label]) => ({ id, label })) },
  ],
  browseUrl: (page, picked) =>
    picked.genre?.[0]
      ? `${BASE}/stories/novel-${picked.genre[0]}`
      : `${BASE}/ranking/novel/all_time/${picked.rank?.[0] || 'power_rank'}`,
  // Cover images load by script; the cover URL follows from the book id.
  list: (html) => {
    const seen = new Set();
    const novels = bt.html
      .select(html, 'a[href^="/book/"][title]')
      .map((a) => ({ title: a.attrs.title, url: bt.url.resolve(BASE, a.attrs.href), cover: cover(bookId(a.attrs.href)) }))
      .filter((n) => bookId(n.url) && !seen.has(n.url) && seen.add(n.url));
    return { novels, hasNext: false };
  },
  novelPage: (url) => {
    const html = bt.http.get(url);
    const id = bookId(url);
    const tags = (meta(html, 'tag') || '').split('、').filter(Boolean);
    const score = field(html, 'totalScore');
    // ponytail: a regex, not bt.html.select — the catalog has 2,000+ rows and selecting them runs out of memory.
    // Chapters with a lock icon need coins; only the free ones are listed.
    const chapters = bt.http
      .get(`${BASE}/book/${id}/catalog`)
      .split('<a ')
      .filter((a) => a.includes(`/book/${id}/`) && !a.includes('<svg'))
      .map((a) => {
        const href = /href="([^"]+)"/.exec(a)?.[1];
        const title = /<strong[^>]*><span>([^<]*)<\/span>/.exec(a)?.[1];
        return href && title && { title: title.replace(/&amp;/g, '&').replace(/&#x27;/g, "'").trim(), url: href };
      })
      .filter((c) => c);
    return {
      title: bt.html.selectFirst(html, 'h1')?.text.trim() || meta(html, 'title'),
      author: meta(html, 'author'),
      cover: cover(id),
      summary: (field(html, 'description') || meta(html, 'description') || '').trim() || null,
      status: { 30: 'Ongoing', 50: 'Completed' }[field(html, 'actionStatus')] || null,
      genres: [field(html, 'categoryName'), ...tags.map((t) => t[0] + t.slice(1).toLowerCase())].filter(Boolean),
      rating: score > 0 ? score : null,
      ratingCount: field(html, 'voters'),
      chapterCount: field(html, 'totalChapterNum'),
      chapters,
    };
  },
  content: (html) =>
    bt.html
      .selectFirst(html, 'div[class*="styles_content__"]')
      ?.html.replace(/<pirate>[\s\S]*?<\/pirate>/g, '')
      .replace(/Find authorized novels in Webnovel[\s\S]*?for visiting\./gi, ''),
});
