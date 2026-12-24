# Local book metadata: fetch from free public catalogs

## Why

EPUB and TXT files imported into the library often carry poor details: a title made from the file name, no
author, no description, no cover. Users want what Calibre's "Download metadata" does: search a public catalog,
pick the right book, choose which fields to take, and have the book look right in the library.

Fetched details live only in Booktale's own storage, belong to that book, and disappear when the book is removed
from the library.

## Goals

- Local books (`book_key` starting `local:`) can open an **Edit details** page from the library.
- The page can **Fetch metadata**: search, then pick a result, then review it field by field (Calibre style).
- Fields: title, author, description, tags, cover.
- Providers: **Open Library** and **Google Books**, both free and keyless, searched together.
- **Reset to file info** puts back what the file itself said.
- Removing a local book from the library wipes the fetched details once the removal is final (the purge at the
  next launch). Re-adding the same file later shows the file's own details again.

## Non-goals

- Online-source novels: they already have Edit Novel and source refreshes. This feature is not shown for them.
- New display fields (year, publisher, ISBN, series, page count). The app has no place to show them. Add them
  when a screen needs them.
- Automatic or bulk matching. Every fetch is picked and reviewed by the user.
- Writing metadata back into the EPUB file.
- API keys or paid providers.

## Anti-goals (a failure even if it works)

- A wrong match silently replacing good details. Nothing is written until the user confirms the review screen.
- Fetched details outliving a removed book, coming back when the same file is re-added, or spreading to other
  devices through sync.
- Leaking anything personal to the providers. Requests carry only the search text and a generic User-Agent.

## Constraints and what exists today

- Edit Novel (Figma 2.42) is already built: `Store::edit_book` (`crates/bt-core/src/remote.rs:241`) writes title,
  author, synopsis, and tags (`novel_meta.genres`) and sets `books.edited = 1`. `Store::set_user_cover` saves a
  picked cover under a new name each time. UI: `EditNovelPage` in `ui/lib/features/browse/novel_settings.dart`.
- Edit Novel is reachable only from `NovelPage`. Tapping a local book opens the reader straight away
  (`ui/lib/features/library/library_page.dart:1202`). The library's long-press menu (`case 'remove'`, `case
  'share'`, …) is where a local book gets the new entry.
- Removing a book only sets `in_library = 0`. `Store::purge_removed` (`crates/bt-core/src/library.rs`) deletes the
  text and file at the next launch. Rows stay on purpose, so re-adding the same file brings back notes and
  progress. Re-import (`import_with`) does not touch the title, author, or synopsis of an existing row.
- HTTP goes through `bt_core::net` (one blocking reqwest client): `get` for JSON and `get_bytes` for covers.
- Sync (`sync.rs`) sends title, author, synopsis, and `edited` for books. Covers are not synced.

## Approaches considered

1. **Write fetched data straight into the book row.** Reuses `edit_book` with no other changes. But the file's
   own details are lost, and after a removal the fetched title survives a re-add. That breaks the removal goal.
2. **A separate overlay table, read on top of the book row.** Deleting the details is just dropping the row. But
   every place that shows a title, author, or cover (library, reader, search, stats, export, sync) would have to
   read the overlay first. That is many places to change and easy to miss one.
3. **Write into the book row, plus a small table that keeps the originals.** *(Chosen by the user.)* Display code
   stays untouched. Reset and the removal purge restore the originals from that table.

## Design

### Storage (bt-core)

New migration:

```sql
-- Local book details (fetched or edited): what the file itself said, so Reset and removal can put it back.
CREATE TABLE local_meta(
    book_id INTEGER PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    author TEXT,
    synopsis TEXT,
    tags TEXT NOT NULL DEFAULT '[]',
    cover_rel_path TEXT,
    provider TEXT,        -- 'openlibrary' | 'googlebooks' | NULL for manual edits only
    provider_id TEXT,     -- work key / volume id last applied
    fetched_at INTEGER
);
```

- **Originals are saved once.** The first change to a local book's details, whether fetched or typed by hand,
  inserts the row from the current book values (`INSERT OR IGNORE`). Later changes never overwrite the originals.
  This hooks into `edit_book` and `set_user_cover` when `book_key LIKE 'local:%'`, so manual edits can be reset
  too.
- **Apply** (`Store::apply_local_meta(book_id, fields)`): save originals, then write only the chosen fields. It
  uses the same SQL as `edit_book` (`edited = 1`), and the cover goes through `set_user_cover`. It records
  `provider`, `provider_id`, and `fetched_at`.
- **Reset to file info** (`Store::reset_local_meta`): write the originals back into `books` and `novel_meta.genres`,
  set `edited = 0`, delete `covers/{id}-*` files that are not the original cover, and drop the row.
- **Removal:** `purge_removed` calls the same reset for each local book it purges. Undo on the "Removed from
  Library" toast (`restore_books`) keeps the fetched details.
- **Re-import of a removed book** (row exists with `in_library = 0`, before or after purge): `import_with` calls the
  reset first, so the file's own details and cover come back. *(Builder's call.)* Re-importing a book still in the
  library already returns early and changes nothing.

### Providers (bt-core, new `metadata.rs`)

One function, `search(title, author) -> Vec<Candidate>`, queries both providers. If one fails, the results from
the other still show, with a short note in the results.

`Candidate { provider, provider_id, title, author, description, tags, cover_url, year }` (`year` is shown in the
results list only, to tell editions apart).

- **Open Library:** `https://openlibrary.org/search.json?title=…&author=…&limit=10&fields=key,title,author_name,first_publish_year,subject,cover_i`.
  The description needs a second call, `https://openlibrary.org{key}.json` (`description` is a string or
  `{value}`), made only for the candidate the user picks. Cover: `https://covers.openlibrary.org/b/id/{cover_i}-L.jpg`.
  Open Library asks clients to identify themselves: use a generic `Booktale/<version> (open-source reader)` UA,
  with no personal contact details.
- **Google Books:** `https://www.googleapis.com/books/v1/volumes?q=intitle:…+inauthor:…&maxResults=10`. Map
  `volumeInfo.title`, `authors`, `description` (HTML, so strip it to plain paragraphs), `categories`, and
  `imageLinks.thumbnail` (force https). Keyless calls share a per-IP quota. A 429 counts as "that provider
  failed".
- Tags: keep at most about 8, trimmed, with duplicates removed case-insensitively. Open Library subjects are noisy,
  so drop the ones longer than about 30 characters.
- The cover is downloaded only on Apply, through `net::get_bytes`.

### FFI (bt-ffi)

- `local_meta_search(title, author) -> Vec<MetaCandidate>`
- `local_meta_detail(candidate) -> MetaCandidate` (fills in the Open Library description)
- `local_meta_apply(book_id, candidate, fields: {title, author, description, tags, cover})`
- `local_meta_reset(book_id)`, and `local_meta_has_originals(book_id) -> bool` (shows the Reset button)

### UI (Flutter)

1. **Library long-press menu:** a new **Edit details** item, shown for local books only.
2. **Edit details page:** `EditNovelPage` takes local books. There is no source name, and its reset row reads
   **Reset to file info**. A new **Fetch metadata** row sits at the top.
3. **Search screen:** title and author fields, filled in from the book and editable. Results show cover, title,
   author, year, and a small source label.
4. **Review screen:** one row per field, showing the current value and then the fetched value, with a checkbox. A
   field the provider left empty shows no checkbox. **Apply** writes the checked fields and returns to Edit
   details. Back writes nothing.

Strings go in `app_localizations` like every other screen.

## Decisions made (builder's calls, user may override)

- Every review checkbox starts checked. The user unticks what they want to keep.
- The search runs when the Fetch Metadata page opens (with the prefilled title and author) and whenever the user taps Search. Nothing runs automatically on import.
- **Sync: details stay on this device (user's choice).** For a local book with a `local_meta` row, sync publishes
  the originals from `local_meta` (title, author, synopsis, `edited = false`), not the row's current values. A
  sync entry arriving for such a book doesn't overwrite its title, author, synopsis, or `edited`; the other fields
  (`lib`, `hidden`, …) apply as usual. Manual edits to local books also create the row, so they stay local too.
  Online-source novels sync as before. Changes go in `sync.rs` around the book export (≈line 387) and apply
  (≈line 642).
- `local_meta` is not in backups separately. Backups copy the database, so it comes back with a restore.
- No result caching: each search hits the network.

## Left to the builder

- Exact layout and motion of the search and review screens, following the existing Edit Novel and motion system.
- Title clean-up for the prefilled query (for example dropping "Vol. 1" or bracketed site tags).
- Error copy for offline, no results, and both providers failing.
- Tests: one bt-core test for apply → reset → originals back, and one for apply → remove → purge → re-add showing
  the file's details. Provider parsing gets tests against saved JSON fixtures (no live network in tests). Phone
  check through the usual profile APK flow.
