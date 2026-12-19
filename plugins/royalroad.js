// Royal Road (royalroad.com), ported from Kothagolp's RoyalRoadProvider. Scripts get a Cloudflare check here:
// the app passes it with Verify Site (5.24) and replays the cookies.
const GENRES = [
  ['action', 'Action'], ['adventure', 'Adventure'], ['comedy', 'Comedy'], ['contemporary', 'Contemporary'],
  ['drama', 'Drama'], ['fantasy', 'Fantasy'], ['historical', 'Historical'], ['horror', 'Horror'],
  ['mystery', 'Mystery'], ['psychological', 'Psychological'], ['romance_main', 'Romance'], ['satire', 'Satire'],
  ['sci_fi', 'Sci-fi'], ['one_shot', 'Short Story'], ['thriller', 'Thriller'], ['tragedy', 'Tragedy'],
];
const STATUS = ['ONGOING', 'COMPLETED', 'HIATUS', 'STUB', 'DROPPED', 'INACTIVE'];

defineHtmlSource({
  id: 'royalroad',
  name: 'Royal Road',
  baseUrl: 'https://www.royalroad.com',
  lang: 'en',
  version: '1.2.0',
  allowedDomains: ['www.royalroad.com', 'royalroad.com'],
  // Some fictions need an account (Figma 5.62).
  signInUrl: 'https://www.royalroad.com/account/login',
  rate: 500,
  popularUrl: (page) => `https://www.royalroad.com/fictions/best-rated${page > 1 ? '?page=' + page : ''}`,
  searchUrl: (q, page) =>
    `https://www.royalroad.com/fictions/search?title=${q}&globalFilters=true${page > 1 ? '&page=' + page : ''}`,
  filters: [
    {
      id: 'sort',
      label: 'Lists',
      kind: 'chips',
      options: [
        { id: 'best-rated', label: 'Best Rated' },
        { id: 'trending', label: 'Trending' },
        { id: 'active-popular', label: 'Ongoing' },
        { id: 'complete', label: 'Completed' },
        { id: 'weekly-popular', label: 'Popular This Week' },
        { id: 'latest-updates', label: 'Latest Updates' },
        { id: 'new', label: 'Newest' },
        { id: 'rising-stars', label: 'Rising Stars' },
      ],
    },
    { id: 'genre', label: 'Genres', kind: 'chips', optional: true, options: GENRES.map(([id, label]) => ({ id, label })) },
  ],
  browseUrl: (page, picked) => {
    const q = [picked.genre?.[0] ? 'genre=' + picked.genre[0] : '', page > 1 ? 'page=' + page : ''].filter(Boolean);
    return `https://www.royalroad.com/fictions/${picked.sort?.[0] || 'best-rated'}${q.length ? '?' + q.join('&') : ''}`;
  },
  list: {
    item: 'div.fiction-list-item',
    link: 'h2.fiction-title > a',
    cover: 'figure img',
    // Trending and Rising Stars are one page: no pagination at all.
    next: 'ul.pagination li.page-active + li a',
    chapters: (row) => /([\d,]+) Chapters/.exec(row)?.[1],
  },
  novelPage: {
    title: 'div.fic-header h1',
    author: 'div.fic-header h4 a',
    cover: 'div.cover-art-container img',
    summary: 'div.description',
    // Labels read "Original", "COMPLETED", "109 Chapters".
    status: (html) => bt.html.select(html, 'span.label').map((l) => l.text.trim()).find((t) => STATUS.includes(t)),
    genres: 'span.tags a',
    rating: 'meta[property="books:rating:value"]@content',
  },
  // The novel page carries every chapter as JSON in a script.
  chapters: (url, html) => {
    const m = /window\.chapters\s*=\s*(\[.*?\]);/s.exec(html);
    return m ? JSON.parse(m[1]).map((c) => ({ title: c.title, url: bt.url.resolve(url, c.url) })) : [];
  },
  similar: (url) => {
    const id = /\/fiction\/(\d+)/.exec(url)?.[1];
    if (!id) return [];
    return JSON.parse(bt.http.get(`https://www.royalroad.com/fictions/similar?fictionId=${id}`)).map((n) => ({
      title: n.title,
      url: n.url,
      cover: n.cover,
    }));
  },
  // Each chapter hides one anti-copy paragraph with a class its own <style> sets to display: none.
  content: (html) => {
    const el = bt.html.selectFirst(html, 'div.chapter-content');
    if (!el) return null;
    const hidden = /\.(\w+)\s*\{[^{}]*display:\s*none/.exec(html)?.[1];
    if (!hidden) return el.html;
    return el.html.replace(new RegExp(`<(\\w+)[^>]*class="[^"]*${hidden}[^"]*"[^>]*>[\\s\\S]*?</\\1>`, 'g'), '');
  },
});
