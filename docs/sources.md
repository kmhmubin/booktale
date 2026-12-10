# Sources blueprint

How a novel site becomes a Booktale source, end to end, and what is left to build. FreeWebNovel (FWN) is the
reference source: every rule here is proven on it first, so the next source is config plus fixtures, not new
app code. Builds on the architecture spec §9.1 (engine, plugin repo, challenge ladder); Figma 5.22–5.65 are the
screens.

## 1. Layers

```
plugins/<id>.js          JS: selectors + URL builders (defineHtmlSource), ~30–60 lines per site
bt-sources               Rust: QuickJS sandbox, bt.* host API, typed results, typed errors
bt-core                  Rust: net (pacing, cookies, challenge detection), storage (books, chapters, cache)
bt-ffi api/sources.rs    Rust → Dart: one function per screen need, typed errors
ui/features/browse       Flutter: Browse > Sources, Source page, Novel page; every state in Figma
```

Rule: a site-specific fact lives only in its plugin. Rust and Flutter never mention a site.

## 2. Plugin contract (v1)

A plugin calls `defineHtmlSource({...})`. Fields marked * are required.

| Field | Shape | Used by |
|---|---|---|
| `id`* `name`* `baseUrl`* `lang` `version` | strings | Sources list, storage keys |
| `allowedDomains` | hosts the plugin may fetch | sandbox |
| `rate` | ms between requests to one host (default 350) | net pacing |
| `popularUrl(page, filters)`* `searchUrl(q, page, filters)` `latestUrl(page)` | URL builders | Source page |
| `filters` | `[{ id, label, type: 'sort'│'one'│'many', options: [{ id, label }] }]` | Sort & Filter (5.41) |
| `list` | `{ item, link, cover, next, chapters?, genre?, status? }` selectors | grid + list view (5.40) |
| `novelPage` | `{ title, author, cover, summary, status, genres, rating?, altTitle?, chapterCount?, updated? }` | Novel page (2.1) |
| `chapters(url, html)` | full chapter list in as few requests as the site allows | Novel page |
| `chapterPage(url, page)` | `{ chapters, hasNext }`, when the site only pages | progressive TOC |
| `similar` | selector for the site's "you may also like" | Similar tab (2.20) |
| `content`* | chapter text selector; `strip` selectors removed first (ads, notes) | Reader |

What the host guarantees back to the app (`bt-sources` types):

- `NovelItem { title, url, cover?, chapters?, genre?, status? }`
- `NovelDetails { title, url, author?, cover?, summary?, status: Ongoing│Completed│Hiatus│Unknown, genres, rating?, altTitle?, chapters: [ChapterLink], moreChapters }`
- `ChapterLink { title, url, number? }` with `number` parsed by the host from the title when the plugin gives none.
- Status, whitespace, relative URLs, `data:` covers and duplicate chapters are normalised by the host, once, for
  every source. Plugins return raw text.

## 3. Speed

Where time goes today on FWN (one novel open, 3,266 chapters):

| Step | Now | Target |
|---|---|---|
| Novel page | 1 request + 1 for TOC page 1 | same, run back to back with no pacing wait inside one call |
| Full TOC | 17 paged requests × (≥350 ms pace + ~0.2 s) ≈ 6–9 s | 1 POST to `/api/chapterlist.php` (Kothagolp proved it), paged endpoint as fallback |
| HTML parsing | each `bt.html.select` re-parses the whole page (~8 parses of 80 KB per novel) | parse once per document: the host caches the parsed DOM for the call |
| Reopen a novel | full network load | show the saved copy at once, refresh in the background |
| Back to the grid | page 1 fetched again | in-memory response cache (5 min) for list pages |

Pacing stays: FWN answered 403 after ~8 fast requests during this audit. `rate` makes it per source.

## 4. Errors → screens

`SourceError` crosses FFI as a typed enum (today it is a `String`), so the UI picks the screen, never a parse of
the message.

| Error | Meaning | Screen |
|---|---|---|
| `ChallengeRequired { url }` | Cloudflare check | 5.53 Needs a Quick Check → 5.24 Verify Site (ChallengeActivity) → 5.25 Verified, retry |
| `Offline` | no network | 5.20 Offline |
| `Http { status }` / timeout | site down or blocking | 5.54 Isn't Responding (Try Again, Open in Browser) |
| `Plugin` | selectors broke, site changed | 5.54 with "the source may need an update" |
| any error on page ≥ 2 | | 5.46 Couldn't load more · Try Again, grid stays |

Challenge ladder (spec §9.1, spiked 2026-12-05, not wired yet): solve in the visible WebView, store cookies + UA
per host, replay from Rust; hosts where replay fails go through `WebFetcher`.

## 5. Screens (Figma 5.22–5.65) and status

| Figma | Screen | Status |
|---|---|---|
| 5.22 | Browse > Sources: Pinned, by language, Find more sources | list only |
| 5.23 | Source hold menu: Pin, Open Website, Extension Details | — |
| 5.37–5.38 | Source page grid, Loading | grid ✓, loading is a spinner |
| 5.39–5.40 | More menu, List view | — |
| 5.41–5.44 | Sort & Filter, live count, Filtered, No Matches | — |
| 5.45–5.46 | Loading more, Couldn't load more | spinner only |
| 5.47–5.49 | Search typing, Results "24 results for …", No Results | search ✓, header/empty — |
| 5.50–5.52 | Cover hold menu: Add to Library, Share, Open in Browser | — |
| 5.53–5.54, 5.24–5.25 | Needs verification, Not responding, Verify Site | — |
| 5.27–5.36, 5.55–5.59 | Extensions, repositories, updates | later (plugin repo) |
| 5.60–5.65 | Open a link, sign-in sources | later |
| 5.1–5.21 | For You | later |

## 6. Adding a source (target checklist)

1. `plugins/<id>.js` with `defineHtmlSource`.
2. Save one list page, one novel page, one chapter page under `crates/bt-sources/tests/fixtures/<id>/`.
3. `cargo test -p bt-sources` parses the fixtures offline and checks the contract (titles, covers, ≥1 chapter,
   status normalised, text non-empty).
4. `booktale-cli test-source <id>` runs the same checks live.
5. No Rust or Flutter change. If one is needed, the contract is missing a field: add it here first.

## 7. Build order (one slice ≈ one sitting)

1. **Engine:** parse-once DOM, `bt.http.post`, FWN full TOC in one request, normalised status/numbers, list
   `chapters`/`genre`, typed `SourceError` over FFI, FWN fixture tests.
2. **States:** loading skeleton, Couldn't load more, Not responding, Offline, No results, results count.
3. **Verify Site:** wire the challenge ladder into source calls (5.53, 5.24, 5.25).
4. **Sort & Filter:** plugin `filters`, 5.41–5.44.
5. **Source page chrome:** More menu, List view, cover hold menu (5.39, 5.40, 5.50–5.52).
6. **Instant reopen:** saved copy first, response cache, per-source `rate`.
7. **Sources list:** pinned, last used, hold menu (5.22, 5.23).

Then a second source (the plugin repo and Extensions screens come with the third).
