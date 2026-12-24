// Chikari (chikari.moe), ported from Kothagolp's LightNovelWorldProvider. Everything comes from the site's JSON API.
const BASE = 'https://chikari.moe';
const API = BASE + '/api';
const LIMIT = 24;
const CHAPTERS = 500; // the API's cap per page
// Chapter links keep Kothagolp's form, `/novels/<slug>~~<number>`, so imported libraries match.
const slugOf = (url) => url.split('~~')[0].replace(/\/+$/, '').split('/').pop();
const num = (n) => String(Number(n));
const novels = (items) =>
  items.map((o) => ({ title: o.title, url: `${BASE}/novels/${o.slug}`, cover: o.cover_url || null }));
const STATUS = { releasing: 'Ongoing', completed: 'Completed', hiatus: 'On Hiatus', cancelled: 'Cancelled' };
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const series = (page, sort, status) =>
  `${API}/series?type=novel&sort=${sort}&limit=${LIMIT}&offset=${(page - 1) * LIMIT}${status ? '&status=' + status : ''}`;

defineHtmlSource({
  id: 'chikari',
  name: 'Chikari',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.0',
  allowedDomains: ['chikari.moe'],
  popularUrl: (page) => series(page, 'popular'),
  searchUrl: (q) => `${API}/novels/search?q=${q}&limit=40`,
  filters: [
    {
      id: 'sort',
      label: 'Sort By',
      kind: 'chips',
      options: [
        { id: 'popular', label: 'Popular' },
        { id: 'updated', label: 'Latest Updates' },
        { id: 'added', label: 'Newest Added' },
        { id: 'top_rated', label: 'Top Rated' },
      ],
    },
    {
      id: 'status',
      label: 'Status',
      kind: 'segments',
      options: [
        { id: 'any', label: 'Any' },
        { id: 'releasing', label: 'Ongoing' },
        { id: 'completed', label: 'Completed' },
        { id: 'hiatus', label: 'Hiatus' },
      ],
    },
  ],
  browseUrl: (page, picked) => {
    const status = picked.status?.[0];
    return series(page, picked.sort?.[0] || 'popular', status && status !== 'any' ? status : '');
  },
  // Lists answer `{ items, total, offset }`; search answers a bare array, one page.
  list: (body) => {
    const j = JSON.parse(body);
    if (Array.isArray(j)) return { novels: novels(j), hasNext: false };
    return { novels: novels(j.items || []), hasNext: j.offset + LIMIT < j.total };
  },
  novelPage: (url) => {
    const m = JSON.parse(bt.http.get(`${API}/novels/${slugOf(url)}`));
    return {
      title: m.title,
      author: m.authors?.[0]?.name || null,
      cover: m.cover_url || null,
      summary: m.description || null,
      status: STATUS[m.status] || m.status || null,
      genres: (m.genres || []).map((g) => g.name),
      chapterCount: m.chapter_count || null,
      rating: m.rating ? Math.round(m.rating * 5) / 10 : null, // out of 10
      ratingCount: m.rating_count || null,
    };
  },
  chapterPage: (url, page) => {
    const slug = slugOf(url);
    const j = JSON.parse(bt.http.get(`${API}/novels/${slug}/chapters?order=asc&limit=${CHAPTERS}&offset=${(page - 1) * CHAPTERS}`));
    const chapters = (j.items || []).map((c) => ({
      title: c.title?.trim() || `Chapter ${num(c.number)}`,
      url: `${BASE}/novels/${slug}~~${num(c.number)}`,
    }));
    return { chapters, hasNext: page * CHAPTERS < j.total };
  },
  // The API sends plain text, paragraphs split by blank lines.
  chapterText: (url) => {
    const n = url.split('~~')[1];
    const j = JSON.parse(bt.http.get(`${API}/novels/${slugOf(url)}/chapters/${n}/read`));
    if (!j.body) return null;
    return j.body
      .split(/\n{2,}/)
      .map((p) => p.trim())
      .filter(Boolean)
      .map((p) => `<p>${esc(p).replace(/\n/g, '<br>')}</p>`)
      .join('');
  },
});
