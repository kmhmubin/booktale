// Novel Buddy (novelbuddy.me), ported from Kothagolp's NovelBuddyProvider. JSON API at api.novelbuddy.me.
const BASE = 'https://novelbuddy.me';
const API = 'https://api.novelbuddy.me';
// Novel links are /titles/<id>-<slug>; chapter links keep Kothagolp's form, `<page>~~<novel id>/<chapter id>`.
const idOf = (url) => /\/titles\/([^-/]+)-/.exec(url)?.[1];
const abs = (u) => (u?.startsWith('//') ? 'https:' + u : u || null);
const search = (page, sort, status) => `${API}/titles/search?sort=${sort}&status=${status}&limit=24&page=${page}`;

defineHtmlSource({
  id: 'novelbuddy',
  name: 'Novel Buddy',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['novelbuddy.me'],
  popularUrl: (page) => search(page, 'views', 'all'),
  searchUrl: (q, page) => `${API}/titles/search?q=${q}&limit=24&page=${page}`,
  filters: [
    {
      id: 'sort',
      label: 'Sort By',
      kind: 'chips',
      options: [
        { id: 'views', label: 'Most Viewed' },
        { id: 'popular', label: 'Popular' },
        { id: 'latest', label: 'Latest Updated' },
        { id: 'rating', label: 'Top Rated' },
        { id: 'chapters', label: 'Most Chapters' },
      ],
    },
    {
      id: 'status',
      label: 'Status',
      kind: 'segments',
      options: [
        { id: 'all', label: 'Any' },
        { id: 'ongoing', label: 'Ongoing' },
        { id: 'completed', label: 'Completed' },
        { id: 'hiatus', label: 'Hiatus' },
      ],
    },
  ],
  browseUrl: (page, picked) => search(page, picked.sort?.[0] || 'views', picked.status?.[0] || 'all'),
  list: (body) => {
    const d = JSON.parse(body).data || {};
    return {
      novels: (d.items || []).map((n) => ({ title: n.name, url: bt.url.resolve(BASE, n.url), cover: abs(n.cover) })),
      hasNext: !!d.pagination?.has_next,
    };
  },
  novelPage: (url) => {
    const id = idOf(url);
    const t = JSON.parse(bt.http.get(`${API}/titles/${id}`)).data?.title;
    if (!t) return null;
    // The API lists chapters newest first.
    const chapters = (JSON.parse(bt.http.get(`${API}/titles/${id}/chapters`)).data?.chapters || [])
      .slice()
      .sort((a, b) => a.number - b.number)
      .map((c) => ({ title: c.name, url: `${bt.url.resolve(BASE, c.url)}~~${id}/${c.id}` }));
    return {
      title: t.name,
      author: [...new Set((t.authors || []).map((a) => a.name))].join(', ') || null,
      cover: abs(t.cover),
      summary: bt.html.select(t.summary || '', 'p').map((p) => p.text).join('\n\n') || null,
      status: t.status || null,
      genres: (t.genres || []).map((g) => g.name),
      rating: parseFloat(t.rating) || null,
      ratingCount: t.rating_stats?.total || null,
      chapters,
    };
  },
  chapterText: (url) => {
    const [titleId, chapterId] = (url.split('~~')[1] || '').split('/');
    if (!titleId || !chapterId) return null;
    return JSON.parse(bt.http.get(`${API}/titles/${titleId}/chapters/${chapterId}`)).data?.chapter?.content;
  },
});
