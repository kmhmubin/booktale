// Fenrir Realm (fenrirealm.com), ported from Kothagolp's FenrirRealmProvider. Lists and novels come from the site's
// JSON API. Chapter text is held back behind the site's own check (Turnstile, then a proof-of-work), run by its
// reader in the browser; so the chapter page is rendered by the app's browser and the text read from that.
const BASE = 'https://fenrirealm.com';
const API = `${BASE}/api/new/v2`;
const cover = (c) => (c ? (c.startsWith('http') ? c : `${BASE}/${c.replace(/^\/+/, '')}`) : null);
const slugOf = (url) => url.replace(/^https?:\/\/[^/]+\/(series\/)?/, '').split('/')[0];

/** TipTap JSON (the API's "json" chapter format) to HTML. */
const esc = (t) => t.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const tiptap = (n) => {
  const inner = () => (n.content || []).map(tiptap).join('');
  switch (n.type) {
    case 'text': {
      let t = esc(n.text || '');
      for (const m of n.marks || []) {
        if (m.type === 'bold') t = `<b>${t}</b>`;
        else if (m.type === 'italic') t = `<i>${t}</i>`;
        else if (m.type === 'underline') t = `<u>${t}</u>`;
        else if (m.type === 'strike') t = `<s>${t}</s>`;
      }
      return t;
    }
    case 'paragraph': return `<p>${inner()}</p>`;
    case 'heading': return `<h3>${inner()}</h3>`;
    case 'hardBreak': return '<br>';
    case 'horizontalRule': return '<hr>';
    case 'blockquote': return `<blockquote>${inner()}</blockquote>`;
    case 'image': return n.attrs?.src ? `<img src="${n.attrs.src}">` : '';
    default: return inner();
  }
};

/** Open to read: free and released, or bought on the site (seen when signed in). */
const open = (c) => {
  if (c.bought?.bought_at) return true;
  const l = c.locked || {};
  return !(l.price > 0) && !(l.unlocked_at && Date.parse(l.unlocked_at) > Date.now());
};

// The site's chapter HTML hides decoy rows (aria-hidden, 1px) between the paragraphs and watermarks the text with
// zero-width characters: keep the visible top-level rows, drop the marks.
const story = (html) =>
  bt.html
    .select(html, 'html > :is(p, h1, h2, h3, img, figure):not([aria-hidden="true"])')
    .map((e) => e.outer)
    .join('')
    .replace(/[\u200B-\u200D\u2060\uFEFF\uFE00-\uFE0F]|[\u{E0100}-\u{E01EF}]/gu, '') || null;

defineHtmlSource({
  id: 'fenrirrealm',
  name: 'Fenrir Realm',
  baseUrl: BASE,
  lang: 'en',
  version: '1.0.5',
  allowedDomains: ['fenrirealm.com'],
  // Signed in, the chapters bought on the site read here too.
  signInUrl: `${BASE}/auth/login`,
  popularUrl: (page) => `${API}/series?page=${page}&per_page=20&status=any&sort=popular`,
  searchUrl: (q, page) => `${API}/series?page=${page}&per_page=20&search=${q}`,
  filters: [
    {
      id: 'sort',
      label: 'Sort',
      kind: 'chips',
      options: [
        { id: 'popular', label: 'Popular' },
        { id: 'latest', label: 'Latest' },
        { id: 'updated', label: 'Updated' },
      ],
    },
    {
      id: 'status',
      label: 'Status',
      kind: 'segments',
      options: [
        { id: 'any', label: 'All' },
        { id: 'on-going', label: 'Ongoing' },
        { id: 'completed', label: 'Completed' },
      ],
    },
  ],
  browseUrl: (page, picked) =>
    `${API}/series?page=${page}&per_page=20&status=${picked.status?.[0] || 'any'}&sort=${picked.sort?.[0] || 'popular'}`,
  list: (body) => {
    const json = JSON.parse(body);
    return {
      novels: (json.data || []).map((s) => ({ title: s.title, url: `${BASE}/series/${s.slug}`, cover: cover(s.cover) })),
      hasNext: (json.meta?.current_page || 1) < (json.meta?.last_page || 1),
    };
  },
  novelPage: (url) => {
    const slug = slugOf(url);
    const s = JSON.parse(bt.http.get(`${API}/series/${slug}`));
    const chapters = JSON.parse(bt.http.get(`${API}/series/${slug}/chapters`));
    return {
      title: s.title,
      author: s.user?.name || s.user?.username || null,
      cover: cover(s.cover),
      summary: (s.description || '').trim() || null,
      status: s.status || null,
      genres: (s.genres || []).map((g) => g.name),
      chapters: chapters
        .filter(open)
        .map((c) => ({
          title: c.name || c.title || `Chapter ${c.number}`,
          url: `${BASE}/series/${slug}/${c.group?.slug ? c.group.slug + '/' : ''}${c.slug}`,
        })),
    };
  },
  chapterText: (url) => {
    const path = url.replace(/^https?:\/\/[^/]+\/series\//, '').split('/');
    const c = JSON.parse(bt.http.get(`${API}/series/${path[0]}/chapters/${path[path.length - 1]}`));
    const format = c.content_format || 'json';
    if (c.content && format !== 'locked') {
      if (format === 'json') return tiptap(JSON.parse(c.content));
      return format === 'text' ? c.content.split('\n').map((p) => `<p>${esc(p)}</p>`).join('') : story(c.content);
    }
    // Held back for the browser: render the chapter page and read the reader's paragraphs.
    // The story is `.chapter-view .reader-area`; `#reader-area` is the reader's settings panel.
    return story(bt.http.render(url, '.chapter-view .reader-area > :is(p, h1, h2, h3, img, figure):not([aria-hidden="true"])'));
  },
});
