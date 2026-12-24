# Local Book Metadata Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Local EPUB/TXT books can fetch title, author, description, tags and cover from Open Library and
Google Books (search, then pick a result, then review each field). The file's originals are kept, so Reset, a
removal purge, and re-importing the file all bring them back. Fetched details never sync.

**Architecture:** Fetched values are written into the existing `books` and `novel_meta` rows, so every screen
shows them with no changes. A new `local_meta` table keeps the file's originals and is used to restore them.
Providers live in a new `bt-core/src/metadata.rs`, built from pure JSON parsers plus a thin network wrapper over
`net::get`. The Flutter side reuses `EditNovelPage` in a local mode and adds two screens: search and review.

**Tech Stack:** Rust (rusqlite, serde_json, reqwest via `bt_core::net`, scraper via `formats::html`),
flutter_rust_bridge 2.13 (`mise run gen`), Flutter 3.50.

**Spec:** `docs/superpowers/specs/2026-12-25-local-book-metadata-design.md`

## Global Constraints

- Local book means `books.book_key LIKE 'local:%'`. Nothing in this plan changes behaviour for online-source novels.
- Fields: title, author, description (`books.synopsis`), tags (`novel_meta.genres` JSON), cover.
- Providers are keyless only: Open Library and Google Books. Requests carry only the search text and the User-Agent
  `Booktale/<CARGO_PKG_VERSION> (open-source reader)`, with no personal or contact data.
- Nothing is written until the user taps Apply on the review screen. Back writes nothing.
- The originals are saved once, on the first change to a local book (fetched or manual), and never overwritten
  afterwards.
- Sync never carries fetched or edited details of a local book that has a `local_meta` row, in either direction.
- Tests never touch the live network. Provider parsing is tested against inline JSON fixtures.
- Mobile only: phone check through the arm64 profile APK, installed with `adb install -r` (not `flutter test` on
  the device, which wipes data). The profile APK stays installed afterwards.
- `mise run test` (cargo tests + `flutter analyze`) passes at the end of every task.

## Review Focus

1. Re-importing a removed file **before** the next launch (no purge yet) must still show the file's details. Test
   in Task 2.
2. Applying a fetch **twice**: the second Apply must not overwrite the originals with the first fetch's values.
   Test in Task 1.
3. One provider down or rate-limited (Google 429, Open Library timeout): results from the other provider still
   show. Test in Task 4 (`search_with` using a fake fetcher).
4. Google `description` containing HTML (`<p>`, `<br>`, `&amp;`): it must be stored as plain paragraphs. Test in
   Task 4.
5. A manual edit on a local book, then Reset: the file's own title comes back and the extra cover files are
   deleted. Test in Task 1.

---

### Task 1: `local_meta` storage: originals, apply, reset

**Files:**
- Modify: `crates/bt-core/src/storage.rs` (append a migration to `MIGRATIONS`, tests module)
- Create: `crates/bt-core/src/local_meta.rs` (Store methods, `LocalMetaApply`)
- Modify: `crates/bt-core/src/lib.rs` (`pub mod local_meta;`)
- Modify: `crates/bt-core/src/remote.rs:241` (`edit_book`), `:277` (`set_user_cover`): call `save_originals`
  first

**Interfaces:**
- Produces:
  - `pub struct LocalMetaApply { pub title: Option<String>, pub author: Option<String>, pub synopsis: Option<String>, pub tags: Option<Vec<String>>, pub cover: Option<(Vec<u8>, String)>, pub provider: String, pub provider_id: String }`
    (`None` means keep the current value; `cover` holds bytes and an extension)
  - `impl Store { pub fn is_local(&self, book_id: i64) -> Result<bool>; pub(crate) fn save_originals(&self, book_id: i64) -> Result<()>; pub fn apply_local_meta(&self, book_id: i64, a: &LocalMetaApply) -> Result<()>; pub fn reset_local_meta(&self, book_id: i64) -> Result<()>; pub fn has_local_originals(&self, book_id: i64) -> Result<bool>; pub fn local_details(&self, book_id: i64) -> Result<LocalDetails> }`
  - `pub struct LocalDetails { pub title: String, pub author: Option<String>, pub synopsis: Option<String>, pub tags: Vec<String>, pub cover_rel_path: Option<String> }`

- [ ] **Step 1: Write the failing tests** in `local_meta.rs` `#[cfg(test)]`. Use the same `setup()` shape as
  `storage.rs:763` (a temp dir, `Store::open`, `import_bytes("my_novel.txt", NOVEL)`).

```rust
#[test]
fn apply_then_reset_restores_file_details() {
    // import → apply {title "Real Title", author "A. Writer", synopsis "Blurb", tags ["Fantasy"], cover jpg}
    // assert local_details == fetched values, book.edited == true, has_local_originals == true
    // reset_local_meta → title == "my novel", author None, synopsis None, tags [], edited false,
    // has_local_originals false, no covers/{id}-*.jpg file left on disk
}
#[test]
fn second_apply_keeps_first_originals() {
    // apply title "First", then apply title "Second"; reset → title == "my novel"
}
#[test]
fn manual_edit_is_resettable_on_local_books_only() {
    // local: edit_book(id, "Typed", …) → has_local_originals true; reset → "my novel"
    // online novel (save_remote(&novel("u1", 5)) as in sync tests): edit_book → has_local_originals false
}
#[test]
fn apply_none_fields_keep_current() {
    // apply with only author Some("X") → title unchanged, author "X"
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cargo test -p bt-core local_meta`
Expected: compile error (`apply_local_meta` not found).

- [ ] **Step 3: Add the migration** (appended as a new element at the end of `MIGRATIONS`). Copy the SQL from the
  spec's Storage section exactly (`local_meta` with columns `book_id, title, author, synopsis, tags,
  cover_rel_path, provider, provider_id, fetched_at`).

- [ ] **Step 4: Implement the Store methods.**
  - `save_originals`: a no-op unless `is_local`. Otherwise `INSERT OR IGNORE INTO local_meta(book_id, title,
    author, synopsis, tags, cover_rel_path) SELECT b.id, b.title, b.author, b.synopsis, coalesce(m.genres,'[]'),
    b.cover_rel_path FROM books b LEFT JOIN novel_meta m ON m.book_id = b.id WHERE b.id = ?1`.
  - `edit_book` and `set_user_cover` call `self.save_originals(book_id)?` as their first line.
  - `apply_local_meta`: `save_originals`, then for each `Some` field write it with the same trimming as
    `edit_book` (title trimmed, error if empty; author and synopsis empty → NULL; tags trimmed, empties dropped).
    Set `edited = 1`. Cover goes through `set_user_cover`. Update `local_meta` with provider, provider_id,
    `fetched_at = now()`. Use one transaction for the rows; the cover file is written first, as `set_user_cover`
    already does.
  - `reset_local_meta`: read the row (return `Ok(())` if there is none). Write title, author, synopsis and
    cover_rel_path back to `books` and tags to `novel_meta.genres`. Set `edited = 0`. Delete the row. Then remove
    every `covers/{id}-*` file whose rel path is not the original `cover_rel_path` (list the `covers` dir via
    `self.path("covers")`).

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cargo test -p bt-core local_meta && cargo test -p bt-core`
Expected: all pass (existing Edit Novel tests are unchanged for online novels).

- [ ] **Step 6: Commit**

```bash
git add crates/bt-core/src/local_meta.rs crates/bt-core/src/lib.rs crates/bt-core/src/storage.rs crates/bt-core/src/remote.rs
git commit -m "Keep local books' original details so edits and fetches can be reset"
```

---

### Task 2: Removal purge and re-import restore the file's details

**Files:**
- Modify: `crates/bt-core/src/library.rs:145` (`purge_removed`)
- Modify: `crates/bt-core/src/storage.rs:533` (`import_with`)
- Test: `crates/bt-core/src/local_meta.rs` tests

**Interfaces:**
- Consumes: `Store::reset_local_meta(book_id)` (Task 1).

- [ ] **Step 1: Write the failing tests**

```rust
#[test]
fn removal_purge_wipes_fetched_details() {
    // import, apply title "Fetched"; remove_books([id]); purge_removed()
    // book(id).title == "my novel", has_local_originals false
}
#[test]
fn reimport_before_purge_shows_file_details() {
    // import, apply "Fetched"; remove_books([id]); import_bytes same name+bytes → same id
    // title == "my novel", in_library true
}
#[test]
fn undo_keeps_fetched_details() {
    // import, apply "Fetched"; remove_books; restore_books → title "Fetched"
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cargo test -p bt-core removal_purge reimport_before undo_keeps`
Expected: the first two FAIL (title is "Fetched"); `undo_keeps` passes.

- [ ] **Step 3: Implement.**
  - `purge_removed`: for each purged id, call `self.reset_local_meta(*id)?` before the file deletion.
  - `import_with`: in the `Some((id, false))` branch, call `self.reset_local_meta(id)?` before opening the
    transaction.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cargo test -p bt-core`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add crates/bt-core/src/library.rs crates/bt-core/src/storage.rs crates/bt-core/src/local_meta.rs
git commit -m "Removing or re-importing a local book brings back the file's own details"
```

---

### Task 3: Sync keeps local details on this device

**Files:**
- Modify: `crates/bt-core/src/sync.rs:386` (`scan`, the books query) and `:640` (`apply`, the `"book"` arm)
- Test: `crates/bt-core/src/sync.rs` tests (use the existing `device()` and `sync(&[…], &mut files)` helpers)

**Interfaces:**
- Consumes: the `local_meta` table (Task 1).

- [ ] **Step 1: Write the failing test**

```rust
#[test]
fn local_book_details_stay_on_device() {
    // a and b both import_bytes("x.txt", NOVEL) (same local: key); sync
    // a.apply_local_meta(title "Fetched"); sync a→b→a
    // b's title == "x"; a's title == "Fetched"
    // b.edit_book(title "B's own"); sync b→a → a's title still "Fetched"
    // a.remove_books + sync → b's in_library == false (other fields still sync)
}
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `cargo test -p bt-core local_book_details_stay`
Expected: FAIL (b's title == "Fetched").

- [ ] **Step 3: Implement.**
  - `scan`: `LEFT JOIN local_meta lm ON lm.book_id = books.id`. Select `coalesce(lm.title, title)`,
    `CASE WHEN lm.book_id IS NULL THEN author ELSE lm.author END`, the same for synopsis, and
    `CASE WHEN lm.book_id IS NULL THEN edited ELSE 0 END` for `edited`.
  - `apply` `"book"` arm: if `local_meta` has a row for `id`, run an UPDATE that sets only `cover_url,
    in_library, hidden_at, recent_hidden_at, history_cleared_at`. Otherwise keep the existing UPDATE.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cargo test -p bt-core sync`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add crates/bt-core/src/sync.rs
git commit -m "Sync leaves local books' fetched and edited details on the device"
```

---

### Task 4: Providers: Open Library + Google Books

**Files:**
- Create: `crates/bt-core/src/metadata.rs`
- Modify: `crates/bt-core/src/lib.rs` (`pub mod metadata;`)

**Interfaces:**
- Produces:
  - `#[derive(Debug, Clone, PartialEq)] pub struct Candidate { pub provider: String /* "openlibrary" | "googlebooks" */, pub provider_id: String, pub title: String, pub author: Option<String>, pub description: Option<String>, pub tags: Vec<String>, pub cover_url: Option<String>, pub year: Option<i32> }`
  - `pub struct SearchResult { pub candidates: Vec<Candidate>, pub failed: Vec<String> /* provider names that errored */ }`
  - `pub fn search(title: &str, author: Option<&str>) -> SearchResult`
  - `pub(crate) fn search_with(title: &str, author: Option<&str>, get: impl Fn(&str) -> Result<String, net::FetchError>) -> SearchResult`
  - `pub fn detail(c: Candidate) -> Candidate` (Open Library only: fills `description` from the work JSON;
    returns other candidates unchanged and keeps `c` as it is on error)
  - `pub fn fetch_cover(url: &str) -> Result<(Vec<u8>, String), net::FetchError>` (extension from the URL as in
    `source_keep_cover`, defaulting to `"jpg"`)
  - Parsers: `fn parse_openlibrary(json: &str) -> Vec<Candidate>`, `fn parse_google(json: &str) -> Vec<Candidate>`,
    `fn parse_ol_description(json: &str) -> Option<String>`, `fn clean_tags(raw: impl IntoIterator<Item = String>) -> Vec<String>`

- [ ] **Step 1: Write the failing tests** with inline JSON fixtures:

```rust
#[test]
fn openlibrary_search_parses() {
    // {"docs":[{"key":"/works/OL1W","title":"Mushoku Tensei","author_name":["Rifujin na Magonote"],
    //   "first_publish_year":2014,"cover_i":123,"subject":["Fantasy","Reincarnation","x".repeat(40)]}]}
    // → provider "openlibrary", provider_id "/works/OL1W", author Some("Rifujin na Magonote"), year Some(2014),
    //   cover_url Some("https://covers.openlibrary.org/b/id/123-L.jpg"), tags ["Fantasy","Reincarnation"]
}
#[test]
fn openlibrary_description_string_or_object() {
    // {"description":"Plain"} → Some("Plain"); {"description":{"type":"/type/text","value":"Obj"}} → Some("Obj"); {} → None
}
#[test]
fn google_parses_and_strips_html() {
    // {"items":[{"id":"abc","volumeInfo":{"title":"T","authors":["A","B"],"publishedDate":"2019-05-01",
    //   "description":"<p>One &amp; two.</p><p>Three<br>four</p>","categories":["Fiction / Fantasy"],
    //   "imageLinks":{"thumbnail":"http://books.google.com/x?zoom=1"}}}]}
    // → author Some("A, B"), year Some(2019), description Some("One & two.\n\nThree\nfour"),
    //   cover_url starts with "https://", tags ["Fiction / Fantasy"]
}
#[test]
fn clean_tags_dedupes_and_caps() {
    // ["Fantasy","fantasy"," Magic ",""," x"*31, 10 more distinct] → first is "Fantasy", no "fantasy", "Magic" trimmed, len == 8
}
#[test]
fn one_provider_failing_keeps_the_other() {
    // search_with fake: URLs containing "googleapis" → Err(FetchError::Http{status:429,..}); openlibrary → fixture
    // → candidates from openlibrary only, failed == ["Google Books"]
}
#[test]
fn search_urls_encode_query() {
    // fake records URLs; search_with("Re:Zero Vol. 1", Some("Nagatsuki")) →
    // one URL starts "https://openlibrary.org/search.json?title=Re%3AZero" and contains "&author=Nagatsuki"
    // other starts "https://www.googleapis.com/books/v1/volumes?q=intitle%3ARe%3AZero"
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cargo test -p bt-core metadata`
Expected: compile error.

- [ ] **Step 3: Implement.**
  - URLs: Open Library:
    `https://openlibrary.org/search.json?title={t}[&author={a}]&limit=10&fields=key,title,author_name,first_publish_year,subject,cover_i`.
    Google Books: `https://www.googleapis.com/books/v1/volumes?q=intitle:{t}[+inauthor:{a}]&maxResults=10`. Build
    them with `net::Url::parse_with_params` so values are percent-encoded.
  - `search` calls `search_with` with a closure over `net::get(url, None, UA)` that maps `status >= 400` to
    `FetchError::Http`. Run the two providers on two `std::thread::scope` threads. Order the results Open Library
    first, then Google Books. `failed` uses the display names "Open Library" and "Google Books".
  - Google description: `formats::html::html_paragraphs` joined with `"\n\n"`. If the output keeps `<br>` as a
    line break inside a paragraph, that satisfies the test; adjust the expected string only if `html_paragraphs`
    splits on `<br>` instead.
  - `clean_tags`: trim, drop empty or longer than 30 chars, dedupe case-insensitively keeping the first, take 8.
  - UA const: `concat!("Booktale/", env!("CARGO_PKG_VERSION"), " (open-source reader)")`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cargo test -p bt-core metadata`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add crates/bt-core/src/metadata.rs crates/bt-core/src/lib.rs
git commit -m "Search Open Library and Google Books for book details"
```

---

### Task 5: FFI and Dart bindings

**Files:**
- Create: `crates/bt-ffi/src/api/metadata.rs`
- Modify: `crates/bt-ffi/src/api/mod.rs` (`pub mod metadata;`)
- Generated: `ui/lib/src/rust/**` (via `mise run gen`)

**Interfaces:**
- Consumes: Tasks 1 and 4.
- Produces (Dart names follow the generator: camelCase):
  - `pub struct MetaCandidate { provider, provider_id, title, author: Option<String>, description: Option<String>, tags: Vec<String>, cover_url: Option<String>, year: Option<i32> }`
    (mirror of `Candidate`, with `From` both ways)
  - `pub struct MetaSearch { pub candidates: Vec<MetaCandidate>, pub failed: Vec<String> }`
  - `pub struct MetaFields { pub title: bool, pub author: bool, pub description: bool, pub tags: bool, pub cover: bool }`
  - `pub struct LocalBookDetails { pub title: String, pub author: Option<String>, pub synopsis: Option<String>, pub tags: Vec<String>, pub cover_path: Option<String> /* absolute, via Store::path */, pub has_originals: bool }`
  - `pub fn local_meta_search(title: String, author: Option<String>) -> MetaSearch`
  - `pub fn local_meta_detail(candidate: MetaCandidate) -> MetaCandidate`
  - `pub fn local_meta_apply(book_id: i64, candidate: MetaCandidate, fields: MetaFields) -> Result<(), String>`:
    downloads the cover only if `fields.cover && cover_url.is_some()`, then builds a `LocalMetaApply` (a field is
    `Some` only if it is ticked and the candidate has a value)
  - `pub fn local_meta_reset(book_id: i64) -> Result<(), String>`
  - `pub fn local_book_details(book_id: i64) -> Result<LocalBookDetails, String>`

- [ ] **Step 1: Implement the functions,** following the `with(|s| …)` pattern in `crates/bt-ffi/src/api/sources.rs:425`.

- [ ] **Step 2: Generate the bindings**

Run: `mise run gen`
Expected: `ui/lib/src/rust/api/metadata.dart` exists with `localMetaSearch`, `localMetaApply`, etc.

- [ ] **Step 3: Verify the build**

Run: `cargo build -p bt_ffi && cd ui && flutter analyze`
Expected: no errors.

- [ ] **Step 4: Commit**

```bash
git add -A crates/bt-ffi ui/lib/src/rust
git commit -m "Expose local book metadata to the app"
```

---

### Task 6: Edit details for local books (library menu + EditNovelPage local mode)

**Files:**
- Modify: `ui/lib/features/browse/novel_settings.dart:20-215` (`EditNovelPage`)
- Modify: `ui/lib/features/browse/novel_page.dart:500` (call site)
- Modify: `ui/lib/features/library/library_page.dart:~370` (menu row) and the `switch (action)` (~line 392)
- Modify: `ui/lib/l10n/app_en.arb` (new strings), then run `flutter gen-l10n`

**Interfaces:**
- Consumes: `localBookDetails`, `localMetaReset` (Task 5).
- Produces: `EditNovelPage({Key? key, required int bookId, required String title, String? author, String? synopsis, List<String> genres = const [], String? coverPath, String? sourceName})`.
  `sourceName == null` means local mode. Also `static Future<void> openLocal(BuildContext context, int bookId)`,
  which loads `localBookDetails` and pushes the page.

- [ ] **Step 1: Refactor the constructor** to the fields above and update the `novel_page.dart` call site to pass
  `info.bookId, info.title, info.author, info.summary, info.genres, info.coverPath, widget.source.name`.

- [ ] **Step 2: Local mode.** When `sourceName == null`, hide "From …" and the source-cover row, show the Reset row
  labelled `l10n.resetToFileInfo` (shown when `has_originals`) calling `localMetaReset`, and put a
  `l10n.fetchMetadata` row first (it opens Task 7's `MetadataSearchPage`; when that page returns `true`, reload
  `localBookDetails` into the state and bump `libraryChanged.value`).

- [ ] **Step 3: Library menu.** Add `MenuRow(key: const Key('cover-edit-details'), label: l10n.editDetails, icon:
  'edit', onTap: () => Navigator.of(context).pop('details'))` before `MenuGap`, only when
  `book.bookKey.startsWith('local:')`. Add `case 'details': await EditNovelPage.openLocal(context, book.id); await
  _refresh();`. Check that an icon named `edit` exists in the app's icon set, otherwise use the one Edit Novel
  uses.

- [ ] **Step 4: Strings** in `app_en.arb`: `editDetails` "Edit Details", `fetchMetadata` "Fetch Metadata",
  `resetToFileInfo` "Reset to File Info". Run `cd ui && flutter gen-l10n`.

- [ ] **Step 5: Verify**

Run: `cd ui && flutter analyze`
Expected: no issues.

- [ ] **Step 6: Commit**

```bash
git add -u ui/lib
git commit -m "Edit Details for local books from the library"
```

---

### Task 7: Metadata search and review screens

**Files:**
- Create: `ui/lib/features/library/metadata_fetch.dart` (`MetadataSearchPage`, `MetadataReviewPage`)
- Modify: `ui/lib/l10n/app_en.arb`

**Interfaces:**
- Consumes: `localMetaSearch`, `localMetaDetail`, `localMetaApply`, `MetaCandidate`, `MetaFields` (Task 5).
- Produces: `MetadataSearchPage({required int bookId, required String title, String? author})`, popping `true`
  after a successful Apply.

- [ ] **Step 1: Search page.** It has title and author text fields (prefilled; the builder strips `Vol. N`,
  `[…]` and `(…)` from the prefill only), a Search button, and a list of results. Each row shows the cover
  (`cover_url`, or a placeholder), title, author, year, and a provider label (`Open Library` / `Google Books`).
  Results show a spinner while searching. Empty states: `noMetadataResults` "No matches. Try a shorter title.",
  plus a note `providerFailed` "{name} didn't answer" for each name in `failed`. If both providers failed, show
  "Couldn't reach Open Library or Google Books. Check your connection." Tapping a row calls `localMetaDetail` and
  then pushes the review page.

- [ ] **Step 2: Review page.** One row per field: title, author, description, tags, cover. Each row shows the
  label, the current value (muted), the fetched value, and a checkbox that starts ticked. Rows where the
  candidate has no value show "Not found" and no checkbox. The cover row shows both thumbnails. Apply (with key
  `metadata-apply`) calls `localMetaApply`, then pops `true` through both pages. While applying, the button shows
  progress. On error, show a Toast with the message and stay on the page.

- [ ] **Step 3: Use the existing components and motion** (`theme/components.dart`, the `MenuRow` and `Paper`
  styles, the route transitions from the motion system). Don't add new dependencies.

- [ ] **Step 4: Verify**

Run: `cd ui && flutter analyze`
Expected: no issues.

- [ ] **Step 5: Commit**

```bash
git add -A ui/lib
git commit -m "Search and review screens for fetching local book details"
```

---

### Task 8: Phone check

- [ ] **Step 1: Build and install the profile APK**

Run: `cd ui && flutter build apk --profile --target-platform android-arm64 && adb install -r build/app/outputs/flutter-apk/app-profile.apk && adb shell am start -n <package>/.MainActivity`
Expected: the app opens and the library is intact. Time the run to avoid the launcher tick at :x1:08.

- [ ] **Step 2: Walk the flow** on a local EPUB with poor details: long-press → Edit Details → Fetch Metadata →
  Search → pick → untick Description → Apply. The library tile shows the new title and cover, and the description
  is unchanged.

- [ ] **Step 3: Reset** → the file's title and cover come back.

- [ ] **Step 4: Removal:** Apply again, Remove from Library, Undo: the fetched details stay. Remove again, then
  re-import the same file: the file's own details come back.

- [ ] **Step 5: Offline:** airplane mode → Search shows the "Couldn't reach…" message. Nothing crashes. Stream
  logcat to a file during the run.

- [ ] **Step 6: Leave the profile APK installed.**
