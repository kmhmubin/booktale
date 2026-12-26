# Sources blueprint

How a novel site becomes a Booktale source, end to end, and what is left to build. FreeWebNovel (FWN) is the
reference source: every rule here is proven on it first, so the next source is config plus fixtures, not new
app code. Builds on the architecture spec §9.1 (engine, plugin repo, challenge ladder); Figma 5.22–5.65 are the
screens.

## 1. Layers

```
plugins/<id>.js          JS: selectors + URL builders (defineHtmlSource), ~30–60 lines per site
                         (submodule: github.com/kmhmubin/booktale-extensions)
bt-sources               Rust: QuickJS sandbox, bt.* host API, typed results, typed errors
bt-core                  Rust: net (pacing, cookies, challenge detection), storage (books, chapters, cache)
bt-ffi api/sources.rs    Rust → Dart: one function per screen need, typed errors
ui/features/browse       Flutter: Browse > Sources, Source page, Novel page; every state in Figma
```

Selector specs are CSS, or `css@attr` for an attribute (`div#indexListPage@data-total-chapters`). Numbers are
read from text by the host ("3,266 Chapters" → 3266).

Rule: a site-specific fact lives only in its plugin. Rust and Flutter never mention a site.

## 2. Plugin contract (v1)

A plugin calls `defineHtmlSource({...})`. Fields marked * are required.

| Field | Shape | Used by |
|---|---|---|
| `id`* `name`* `baseUrl`* `lang` `version` | strings | Sources list, storage keys |
| `allowedDomains` | hosts the plugin may fetch | sandbox |
| `rate` | ms between requests to one host (default 350) | net pacing |
| `fixCover(url)` | rewrite a cover URL (thumbnail → full size) | every cover |
| `popularUrl(page, filters)`* `searchUrl(q, page, filters)` `latestUrl(page)` | URL builders | Source page |
| `filters` | `[{ id, label, kind: 'chips'│'segments'│'multi', optional?, disabledBy?, options: [{ id, label }] }]` | Sort & Filter (5.41) |
| `browseUrl(page, picked)` | URL for `{ filterId: [optionId] }`; only groups set away from their default are passed | Sort & Filter |
| `list` | `{ item, link, cover, next, chapters?, genre?, author?, status? }` selectors | grid + list view (5.40), Search Manually (1.47d) |
| `novelPage` | `{ title, author, cover, summary, status, genres, chapterCount? }`; each a selector, `selector@attr` or `(html) => value` | Novel page (2.1) |
| `chapters(url, html)` | full chapter list in as few requests as the site allows | Novel page |
| `chapterPage(url, page)` | `{ chapters, hasNext }`, when the site only pages | progressive TOC |
| `similar` | `{ item, link, cover }` for the site's related novels, or `(url, html) => [{ title, url, cover }]` | Similar tab (2.20) |
| `content`* | chapter text selector, or `(html) => chapter html` when the site needs cleaning | Reader |

What the host guarantees back to the app (`bt-sources` types):

- `NovelItem { title, url, cover?, chapters?, genre?, author? }`
- `NovelDetails { title, url, author?, cover?, summary?, status, genres, chapterCount?, similar: [NovelItem], chapters: [ChapterLink], moreChapters }`
- `ChapterLink { title, url }`
- Status (Ongoing, Completed, Hiatus, else the site's word), whitespace, relative URLs, `data:` covers and the
  novel itself in `similar` are normalised by the host, once, for every source. Plugins return raw text.
- Rating, alternative title, update date and chapter numbers wait for a screen that shows them.

## 3. Speed

Where time goes today on FWN (one novel open, 3,266 chapters):

| Step | Now | Target |
|---|---|---|
| Novel page | 1 request + 1 for TOC page 1 | same, run back to back with no pacing wait inside one call |
| Full TOC | 17 paged requests ≈ 6–9 s | stays paged: the site caps `pageSize` at 200 and `/api/chapterlist.php` now answers "Invalid chapter request" (checked 2026-12-11). The total (`data-total-chapters`) shows at once instead. |
| HTML parsing | each `bt.html.select` re-parsed the whole page | **done:** parsed once per call (novel page 17 → 8 ms on a laptop) |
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

Challenge ladder (spec §9.1; steps 2–3 wired in slice 3): solve in the visible WebView, store cookies + UA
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
| 5.62–5.65 | Sign-in sources | done |
| 5.60, 5.61 | Open a link | removed (2026-12-26): novels come from installed sources only |
| 5.1–5.21 | For You | later |

## 6. Adding a source (target checklist)

1. `plugins/<id>.js` with `defineHtmlSource`.
2. Save a list, search, novel, chapter-list and chapter page under `crates/bt-sources/tests/fixtures/<id>/`.
3. Copy `freewebnovel_fixtures` in `bt-sources/src/source.rs`: it serves the saved pages by URL
   (`Source::offline`) and checks the contract (titles, covers, paging, status, count, similar, text).
4. Live check (not built): `booktale-cli test-source <id>`.
5. No Rust or Flutter change. If one is needed, the contract is missing a field: add it here first.

## 7. Build order (one slice ≈ one sitting)

1. **Engine (done 2026-12-11):** parse-once DOM, normalised status, list `chapters`/`genre`, total chapter count,
   real Similar, typed `SourceFailure { problem: Check│Offline│NotResponding│Broken }` over FFI, FWN fixture
   test (`cargo test -p bt-sources`). Fixed on the way: FWN infinite scroll stopped after page 1 (no
   `rel=next`), search ignored pages, page 1 cost a redirect. `bt.http.post` waits for a source that needs it.
2. **States (done 2026-12-11):** loading skeleton, loading-more dot, Couldn't load more, Needs a Quick Check,
   Not responding, Offline, Couldn't read (broken source), No results, results count. Shared `StateView`,
   `StateIcon`, `LoadingDot`, `FailureView`. Verify in Browser and Search All Sources wait for slices 3 and a
   second source.
3. **Verify Site (done 2026-12-11):** Needs a Quick Check → Verify in Browser opens the 5.24 sheet
   (`ChallengeActivity`, own `:web` process that ends with the sheet) → cookies + WebView UA saved per host
   (settings `clearances`, loaded at start) → every request to that host replays them → "<source> is ready"
   (5.25) and retry. Proven live on wuxiabox.com (`integration_test/challenge_test.dart`). Step 4 (WebView
   request proxy for fingerprint-bound hosts such as ScribbleHub) waits for such a source.
4. **Sort & Filter (done 2026-12-11):** plugin `filters` + `browseUrl`, sheet (5.41) applying live behind it
   (5.42), filtered header and badge (5.43), No Novels Match (5.44). `disabledBy` dims groups a site can't
   combine (FWN: no sort inside a genre or Completed). Search ignores filters.
5. **Source page chrome (done 2026-12-11):** More menu (5.39: Show as List/Grid, Open Website), List view
   (5.40: genre · chapters, In Library), cover hold menu (5.50: Add/Remove, Share, Open in Browser; adding a
   never-opened novel loads its page first via `source_book_id` → `source_novel`), toast with Undo (5.51).
   Later: Pin Source (slice 7), Extension Details (5.27), Already in Library from another source (5.52, needs a
   second source). Grid/list choice lasts the app run.
6. **Instant reopen (done 2026-12-11):** every novel page load also saves status, genres, chapter count and
   similar novels in table `novel_meta` (library DB, migration 6); reopening shows that copy at once
   (`source_novel_saved`) and refreshes behind it, with a toast if the site can't be reached. Library novels
   keep their cover on the device (`covers/<id>.<ext>`, `source_keep_cover` on add). List pages are cached in
   memory for 5 minutes (In Library badges still come from the device). Plugin `rate` (ms) sets the host's pace.
7. **Sources list (done 2026-12-11):** Pinned group in pin order, then the rest; "Last used today";
   touch-and-hold Pin/Unpin and Open Website (5.23); Pin Source in the source's More menu. Stored in settings
   group `sources`. Later: Extension Details (5.27), Get More Sources (Extensions), per-language groups.

8. **Second source: NovelBin (done 2026-12-12):** `plugins/novelbin.js` on novelbin.me (Kothagolp's
   novel-bin.com no longer answers; chapter links redirect to novelbin.com, so both are `allowedDomains`).
   Full chapter list from `/ajax/chapter-archive?novelId=<slug>` in one request (3,267 links parse in ~80 ms,
   release) through the new `chapters(url, html)` hook. Sort, status and genre all combine. Covers: the site's
   image host `images.novelbin.me` has no DNS record (dead for everyone, 12 Dec), so the app's title covers show.
   Fixture test `novelbin_fixtures`. Second-choice candidates checked 12 Dec: RoyalRoad and LightNovelWorld
   answer with a Cloudflare check (need Verify Site, can't save fixtures from a script); NovelFire 522; LibRead OK.

9. **Third source: Royal Road (done 2026-12-12):** `plugins/royalroad.js`. Scripts get a Cloudflare check, so
   the app passes it with Verify Site; fixtures were saved from a normal browser visit, trimmed by hand
   (`tests/fixtures/royalroad`). Full chapter list from the novel page's `window.chapters` JSON; Similar from
   `/fictions/similar?fictionId=` (JSON); the anti-copy paragraph each chapter hides with a `display: none`
   class is stripped. Contract additions: `similar` and `content` may be functions.

10. **Plugin repo + Extensions (done 2026-12-12):** the official repository is `plugins/` in this repo:
    `booktale-cli plugins-index plugins <key>` writes `index.json` (id, name, lang, version, url, sha256,
    base_url, allowed_domains) and `index.json.sig` (hex Ed25519 over the exact bytes). The signing seed lives
    outside the repo (`~/.config/booktale/plugin-signing.key`); the app pins the public key
    (`bt-ffi api/extensions.rs`). The app ships the same index + plugins as a snapshot, so sources work offline
    and the first install needs no network; the live index is fetched from
    `raw.githubusercontent.com/kmhmubin/booktale/main/plugins/index.json` once pushed. Every plugin's bytes
    must match its `sha256`. Other repositories (5.57) join Not Trusted; their extensions, and any update that
    reaches a new domain, stay off until reviewed (5.36, 5.59). State: settings group `extensions`
    (installed code + cached indexes). Screens 5.22 entry points, 5.27–5.36, 5.55–5.59. Later: editable
    Website/Language in Source Settings, per-repo icons.
    Publishing: bump `version` in the plugin, rerun `plugins-index`, commit both, push.
    **No sources by default (2026-12-19):** Booktale provides no sources, for copyright safety. Release builds
    start with no sources and no repository (`set_test_sources(false)` from `main.dart` when `kReleaseMode`);
    readers add community lists by link (onboarding 0.15, Extensions › Repositories). Debug and profile builds
    keep `plugins/` as bundled **test sources** until the app is polished. Links that resolve to a list:
    `github.com/owner/repo` (root `index.json`), `github.com/owner/repo/tree/<branch>/<folder>`,
    `.../blob/<branch>/<folder>/index.json`, or any URL to a folder or `index.json`. Ours as a community link:
    `https://github.com/kmhmubin/booktale/tree/main/plugins`.
    **Own repository (2026-12-24):** the plugins moved to `github.com/kmhmubin/booktale-extensions` (index at
    its root), checked out here as the `plugins/` submodule (`git submodule update --init`). The official link
    is now `raw.githubusercontent.com/kmhmubin/booktale-extensions/HEAD/index.json`; saved state pointing at the
    old one moves over. Adding the official link by hand (onboarding or Repositories) gets the signature check
    and starts trusted. Only debug builds compile the snapshot in (`cfg(debug_assertions)`); release and
    profile builds carry no plugin code. A plugin that needs host functions newer than the app's `PLUGIN_API`
    (bt-core `extensions.rs`) sets `api: N`; older apps drop it from every index. Testing a plugin before it's
    signed: `tools/serve.sh` in the extensions repo plus Extensions › Repositories › Add Developer Repository
    (debug builds, `http://127.0.0.1:8000` over `adb reverse`). The fixture tests stay here in `bt-sources`:
    they test this app's host API against the real plugins; bump the submodule, then run them.
    **Plugin API 2 (2026-12-26),** for WTR-LAB, Fiction Zone and WuxiaWorld: `bt.http.send(url, { method,
    headers, body, binary })` for API requests (a JSON body, or byte lists both ways for gRPC-web),
    `bt.http.cookie(url, name)` for a token a site keeps in a cookie after Sign In (own hosts only),
    `bt.needSignIn(message)` for a page that needs an account (SourceProblem `signIn`: the reader and failure
    screens offer Sign In; a download fails instead of saving a cut-off chapter), and `fetchList(url)` for list
    pages a plain GET can't reach. Fixed with it: bare `allowedDomains` entries (no scheme) were dropped, so only
    `baseUrl`'s host was ever allowed. Sign In keeps cookies only, so a site that holds its token in browser
    storage (WuxiaWorld's OIDC) can't unlock paid chapters: that plugin lists free chapters only.
    **Sources 2026-12-26 (35 plugins):** +Novgo, NovelHall, Asianovel, ScrollersPub, WoopRead, MVLEMPYR, Novelpia
    (sign-in via its TKEY cookie → `Login-At`), WuxiaBox, Scribble Hub, Empire Novel, TheNovel (Cloudflare on
    some or all pages) and Novelito (blocks non-browser TLS outright: all of it through `bt.http.render`).
    Dropped: Xnovel (Qwik site, chapter list only pages through server calls); Novel Cult pending (its check needs
    a person, so its pages were never seen).
    `bt.http.render(url, wait)` returns only the `wait` elements' HTML, once they hold over 200 characters of
    visible text, so name everything the plugin reads in `wait`. Renders run one at a time (the platform side
    cancels an unanswered one), a call may render up to four pages, and pages stay readable for two minutes; the
    rendered HTML travels to the app as a cache file (a 700 KB page broke Binder's 1 MB limit). Browse covers the
    plain image loader is refused (Cloudflare) are fetched again through `net::get_bytes` with the clearance.

## Live check on a phone (2026-12-26)
`ui/integration_test/source_tour_test.dart` opens every bundled source once at a reader's pace: list (scrolled 5
screens), novel page, first chapter, with screenshots. It is not a stress test; keep it gentle or sites block us.
Needs a debug build (profile builds carry no plugins): `flutter build apk --debug -t integration_test/source_tour_test.dart
--dart-define=ONLY=a,b`, then `adb install -r` and `am start`; read the `TOUR` lines in logcat.
- 33 of 35 read a chapter. NovelCool's server answered 504 (also from a PC); Novelpia wants a sign-in for chapter 1.
- Feeds keep four screens loaded below the reader (`screensAhead` in `browse.dart`) and ask for three pages at once
  from a site with tiny pages. LibRead and Webnovel have one-page popular lists, so theirs go on through the site's
  other lists.
- A site that refuses the app even with a passed check's cookies has its pages fetched by that browser
  (`_fetchInBrowser`, `net::set_fetched`), for the rest of the run.
- Summaries from a site's JSON lose their HTML in `bootstrap.js` (`plain`), not in each plugin.
