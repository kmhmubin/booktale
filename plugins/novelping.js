// NovelPing (novelping.com, formerly NovelArrow), ported from Kothagolp's NovelArrowProvider. JSON API.
const BASE = 'https://novelping.com';
const API = BASE + '/api-web';
const GENRES = [
  'Action', 'Adventure', 'Comedy', 'Drama', 'Eastern', 'Ecchi', 'Fan-fiction', 'Fantasy', 'Game', 'Gender Bender',
  'Harem', 'Historical', 'Horror', 'Isekai', 'Josei', 'LitRPG', 'Martial Arts', 'Mature', 'Mecha', 'Mystery',
  'Psychological', 'Reincarnation', 'Romance', 'School Life', 'Sci-fi', 'Seinen', 'Shoujo', 'Shounen',
  'Slice of Life', 'Smut', 'Sports', 'Supernatural', 'System', 'Tragedy', 'Wuxia', 'Xianxia', 'Xuanhuan', 'Yaoi',
  'Yuri',
];
const cover = (id) => `https://images.novelping.com/novel/${id}.jpg`;
const title = (s) => s.toLowerCase().replace(/\b\w/g, (c) => c.toUpperCase());
const idOf = (url) => url.split('?')[0].replace(/\/+$/, '').split('/').pop();

defineHtmlSource({
  id: 'novelping',
  name: 'NovelPing',
  baseUrl: BASE,
  lang: 'en',
  version: '1.1.0',
  allowedDomains: ['novelping.com'],
  // Signed in on the site, chapters bought there read here too.
  signInUrl: `${BASE}/login-email`,
  // The site has no sort: lists come newest-updated first.
  popularUrl: (page) => `${API}/novels?page=${page}`,
  searchUrl: (q, page) => `${API}/search?keyword=${q}&page=${page}`,
  filters: [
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
    const status = picked.status?.[0];
    const genre = picked.genre?.[0];
    return `${API}/novels?page=${page}${status && status !== 'any' ? '&status=' + status : ''}${genre ? '&genre=' + genre : ''}`;
  },
  list: (body) => {
    const j = JSON.parse(body);
    return {
      novels: (j.items || []).map((n) => ({
        title: n.novel_name,
        url: `${BASE}/novel/${n.novel_id}`,
        cover: cover(n.novel_id),
        author: n.novel_author || null,
        chapters: parseInt(n.totalChapter, 10) || null,
      })),
      hasNext: !!j.pagination && j.pagination.page < j.pagination.totalPages,
    };
  },
  novelPage: (url) => {
    const id = idOf(url);
    const n = JSON.parse(bt.http.get(`${API}/novels/${id}`)).item?.novelInfo;
    if (!n) return null;
    const stars = parseFloat(n.avgPoint?.$numberDecimal);
    // Chapters marked premium, platinum or priced need coins on the site: left out, unless the signed-in
    // account owns them (the site marks those when it sees the sign-in).
    const owned = (c) => c.is_unlocked || c.unlocked || c.purchased || c.is_purchased || c.has_access || c.bought;
    const chapters = (JSON.parse(bt.http.get(`${API}/novels/${id}/chapters?sort=asc`)).items || [])
      .filter((c) => owned(c) || (!c.premium_content && !c.platinum_content && !c.coin_price))
      .map((c, i) => ({ title: c.chapter_name || `Chapter ${i + 1}`, url: `${BASE}/chapter/${id}/${c.chapter_id}` }));
    return {
      title: n.novel_name,
      author: n.novel_author || null,
      cover: cover(id),
      // novel_desc is HTML; the reader's summary is plain text.
      summary: bt.html.select(n.novel_desc || '', 'p').map((p) => p.text).join('\n\n') || null,
      status: { 0: 'Ongoing', 1: 'Completed' }[n.novel_status] || null,
      genres: (n.novel_genres || []).map(title),
      chapterCount: n.totalChapter || null,
      rating: stars > 0 ? Math.round(stars * 10) / 10 : null,
      ratingCount: n.voteCount || null,
      chapters,
    };
  },
  chapterText: (url) => {
    const [novel, chapter] = url.split('?')[0].split('/chapter/')[1].split('/');
    return JSON.parse(bt.http.get(`${API}/novels/${novel}/chapters/${chapter}`)).item?.chapterInfo?.chapter_content;
  },
});
