// PawRead (pawread.com), ported from Kothagolp's PawReadProvider.
const BASE = 'https://www.pawread.com';
const GENRES = [
  'Fantasy', 'Action', 'Xuanhuan', 'Romance', 'Adventure', 'Sci-fi', 'Horror', 'Mystery', 'Comedy', 'School Life',
  'Martial Arts', 'History', 'Drama',
];
const listUrl = (genre, sort, page) => `${BASE}/list/all-${genre.replace(/ /g, '+')}/${sort}/${page}/`;
// The novel page carries a schema.org Book with author, genres and rating.
const book = (html) => {
  const ld = bt.html
    .select(html, 'script[type="application/ld+json"]')
    .map((s) => s.html)
    .find((s) => s.includes('"Book"'));
  try {
    return ld ? JSON.parse(ld) : {};
  } catch (e) {
    return {};
  }
};

defineHtmlSource({
  id: 'pawread',
  name: 'PawRead',
  baseUrl: BASE,
  lang: 'en',
  version: '1.1.0',
  allowedDomains: ['pawread.com', 'www.pawread.com', 'res.pawread.com'],
  // Signed in on the site, chapters bought there read here too.
  signInUrl: `${BASE}/login/`,
  popularUrl: (page) => listUrl('All', 'click', page),
  searchUrl: (q, page) => `${BASE}/search/?keywords=${q}&page=${page}`,
  filters: [
    {
      id: 'sort',
      label: 'Sort',
      kind: 'chips',
      options: [
        { id: 'click', label: 'Most Clicked' },
        { id: 'update', label: 'Time Updated' },
        { id: 'post', label: 'Time Posted' },
      ],
    },
    { id: 'genre', label: 'Genres', kind: 'chips', optional: true, options: GENRES.map((g) => ({ id: g, label: g })) },
  ],
  browseUrl: (page, picked) => listUrl(picked.genre?.[0] || 'All', picked.sort?.[0] || 'click', page),
  list: {
    item: '.list-comic-thumbnail',
    link: '.caption > h3 > a',
    cover: '.image-link > img',
    next: '.pagination li.next a',
  },
  // The novel page has every chapter as `onclick="goC('id')"`. Chapters marked with a lock or "can free" icon need an
  // account (or coins) and show a four-paragraph teaser otherwise, so only the open ones are listed.
  novelPage: (url) => {
    const html = bt.http.get(url);
    const b = book(html);
    const base = url.replace(/\/$/, '');
    return {
      title: bt.html.selectFirst(html, 'h1')?.text.trim(),
      author: b.author?.name || null,
      cover: b.image || null,
      summary: b.description?.trim() || null,
      status: bt.html.selectFirst(html, '#tab1_board span.label')?.text.trim() || null,
      genres: [].concat(b.genre || []),
      rating: parseFloat(b.aggregateRating?.ratingValue) || null,
      // ponytail: a regex, not bt.html.select — selecting 2,000+ rows runs the plugin out of memory.
      chapters: html
        .split('class="item-box"')
        .slice(1)
        .filter((x) => !x.includes('#i-lock') && !x.includes('#i-canfree'))
        .map((x) => {
          const id = /goC\('(\d+)'\)/.exec(x)?.[1];
          const title = /class="c_title">([^<]*)</.exec(x)?.[1].trim();
          return id && { title: title || 'Chapter', url: `${base}/${id}.html` };
        })
        .filter((c) => c),
    };
  },
  content: '#chapter_item',
});
