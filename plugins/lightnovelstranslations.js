// Light Novel Translations (lightnovelstranslations.com), ported from Kothagolp's LightNovelTranslationsProvider.
const BASE = 'https://lightnovelstranslations.com';
const browse = (page, sort, status) => `${BASE}/browse/?paged=${page}&sortby=${sort}&status=${status}`;

// The table of contents is split into volumes, 50 chapters a page; the novel page carries volume 1 page 1. Each
// later page is `?tab=table_contents&lnt_volume=<id>&lnt_page=<n>`. Page `p` of the app's chapter list is the
// p-th of those, counted from the volume headings ("Volume 11 · 277 chapters").
const PAGE = 50;
const tocPages = (html) =>
  bt.html.select(html, 'section.lnt-volume').flatMap((v) => {
    const id = /data-volume="(\d+)"/.exec(v.outer)?.[1];
    const n = parseInt(bt.html.selectFirst(v.outer, 'h3.lnt-volume-heading span')?.text || '0', 10);
    return Array.from({ length: Math.max(1, Math.ceil(n / PAGE)) }, (_, i) => ({ id, page: i + 1 }));
  });

defineHtmlSource({
  id: 'lightnovelstranslations',
  name: 'Light Novel Translations',
  baseUrl: BASE,
  lang: 'en',
  version: '1.1.0',
  allowedDomains: ['lightnovelstranslations.com'],
  // Signed in on the site, chapters bought there read here too.
  signInUrl: 'https://lightnovelstranslations.com/my-account/',
  popularUrl: (page) => browse(page, 'most-liked', 'all'),
  searchUrl: (q, page) => `${BASE}/browse/?paged=${page}&field-search=${q}`,
  filters: [
    {
      id: 'sort',
      label: 'Sort By',
      kind: 'chips',
      options: [
        { id: 'most-liked', label: 'Most Liked' },
        { id: 'most-recent', label: 'Most Recent' },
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
      ],
    },
  ],
  browseUrl: (page, picked) => browse(page, picked.sort?.[0] || 'most-liked', picked.status?.[0] || 'all'),
  list: {
    item: 'article.read_list-story-item',
    link: 'h3 a',
    cover: 'div.item_thumb img',
    next: 'a.next.page-numbers',
  },
  novelPage: {
    title: 'div.novel_title h3',
    author: (html) =>
      bt.html.select(html, 'div.novel_detail_info li').find((l) => l.text.startsWith('Author:'))?.text.slice(7).trim(),
    cover: 'div.novel-image img, div.novel_image img',
    summary: 'div.novel_text',
    status: 'div.novel_status',
    genres: 'div.novel_tags_item span',
  },
  chapterPage: (url, page) => {
    const novel = url.split('?')[0];
    const main = bt.http.get(novel);
    const pages = tocPages(main);
    const at = pages[page - 1];
    if (!at) return { chapters: [], hasNext: false };
    const html =
      page === 1 ? main : bt.http.get(`${novel}?tab=table_contents&lnt_volume=${at.id}&lnt_page=${at.page}`);
    // Locked (paid) chapters have no `unlock` class.
    const chapters = bt.html
      .select(bt.html.selectFirst(html, `#lnt-volume-${at.id}`)?.html || '', 'li.chapter-item.unlock > a')
      .map((a) => ({ title: (a.attrs.title || a.text).trim(), url: a.attrs.href }));
    return { chapters, hasNext: page < pages.length };
  },
  content: 'div.text_story',
});
