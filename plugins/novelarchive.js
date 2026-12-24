// Novel Archive (novelarchive.st, was novelarchive.cc), ported from Kothagolp's NovelArchiveProvider. JSON API.
const BASE = 'https://novelarchive.st';
const API = BASE + '/api';
const GENRES = [
  'Action', 'Adventure', 'Comedy', 'Drama', 'Eastern', 'Ecchi', 'Fantasy', 'Game', 'Gender Bender', 'Harem',
  'Historical', 'Horror', 'Isekai', 'Josei', 'LitRPG', 'Martial Arts', 'Mature', 'Mecha', 'Mystery',
  'Psychological', 'Reincarnation', 'Romance', 'School Life', 'Sci-fi', 'Seinen', 'Shounen', 'Slice of Life', 'Smut',
  'Supernatural', 'System', 'Thriller', 'Tragedy', 'Urban', 'Wuxia', 'Xianxia', 'Xuanhuan', 'Yaoi', 'Yuri',
];
// Links keep Kothagolp's form (`/novel?id=…`, `/reader?id=…&chapter=n`) so imported libraries match.
const idOf = (url) => /[?&]id=([^&#]+)/.exec(url)?.[1];
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const novels = (page, sort, genre) =>
  `${API}/novels?page=${page}&per_page=24${sort && sort !== 'recent' ? '&sort=' + sort : ''}${
    genre ? '&genres_include=' + encodeURIComponent(genre) : ''
  }`;

defineHtmlSource({
  id: 'novelarchive',
  name: 'Novel Archive',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['novelarchive.st', 'novelarchive.cc'],
  popularUrl: (page) => novels(page, 'popular'),
  searchUrl: (q, page) => `${API}/novels?search=${q}&fuzzy=1&per_page=24&page=${page}`,
  filters: [
    {
      id: 'sort',
      label: 'Sort By',
      kind: 'chips',
      options: [
        { id: 'popular', label: 'Popular' },
        { id: 'recent', label: 'Recent' },
        { id: 'rating', label: 'Top Rated' },
        { id: 'oldest', label: 'Oldest' },
      ],
    },
    { id: 'genre', label: 'Genres', kind: 'chips', optional: true, options: GENRES.map((g) => ({ id: g.toLowerCase(), label: g })) },
  ],
  browseUrl: (page, picked) => novels(page, picked.sort?.[0] || 'popular', picked.genre?.[0]),
  list: (body) => {
    const j = JSON.parse(body);
    return {
      novels: (j.novels || []).map((n) => ({
        title: n.title,
        url: `${BASE}/novel?id=${n.id}`,
        cover: n.cover_url ? bt.url.resolve(BASE, n.cover_url) : null,
        author: n.author || null,
      })),
      hasNext: !!j.pagination?.has_next,
    };
  },
  novelPage: (url) => {
    const n = JSON.parse(bt.http.get(`${API}/novels/${idOf(url)}`)).novel;
    // `genres` mixes genres with site menu labels.
    const skip = ['browse', 'latest novels', 'completed novels'];
    return {
      title: n.title,
      author: n.author || null,
      cover: n.cover_url || null,
      summary: (n.description || '').replace('Show More', '').trim() || null,
      status: n.release_status ? n.release_status[0].toUpperCase() + n.release_status.slice(1) : null,
      genres: (n.genres || '').split(',').map((g) => g.trim()).filter((g) => g && !skip.includes(g.toLowerCase())),
      chapterCount: parseInt(n.total_chapters, 10) || null,
      rating: parseFloat(n.rating) || null,
      ratingCount: n.rating_count || null,
      // Names come with the novel; a novel without them still lists its numbers.
      chapters: Array.from({ length: (n.chapter_names || []).length || parseInt(n.total_chapters, 10) || 0 }, (_, i) => ({
        title: n.chapter_names?.[i] || `Chapter ${i + 1}`,
        url: `${BASE}/reader?id=${n.id}&chapter=${i + 1}`,
      })),
    };
  },
  chapterText: (url) => {
    const n = /[?&]chapter=(\d+)/.exec(url)?.[1];
    const c = JSON.parse(bt.http.get(`${API}/novels/${idOf(url)}/chapters/${n}`)).chapter;
    if (!c?.content?.trim()) return null;
    return c.content
      .split('\n')
      .map((l) => l.trim())
      .filter(Boolean)
      .map((l) => `<p>${esc(l)}</p>`)
      .join('');
  },
});
