# First Launch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the first launch with Welcome, a folder of books, the books found in it, and notifications; and make
restored own books open again.

**Architecture:** Finding, choosing and remembering files lives in `bt-core` (`found.rs`) over the existing `Folder`
trait, so it is tested on a computer. Kotlin only adds a third slot, the picked folder itself. Adding stays in Dart,
because PDFs are opened there, as one queue that survives a restart. Tasks 1 to 6 only add; Task 7 swaps the flow and
deletes the old pages, so the app builds after every task.

**Tech Stack:** Rust (rusqlite, serde), flutter_rust_bridge 2.13 (`mise run gen`), Flutter, Kotlin.

**Spec:** `docs/superpowers/specs/2027-01-02-onboarding-design.md`. Pictures: `../mockups/v15-onboarding-final.html`.

## Global Constraints

- Wording exactly as in the spec and pictures. Title Case labels, no trailing "…", "source" and never "extension".
- No new packages and no database change. What is found, left out and waiting is kept in `found.json` beside the
  database, never in it: backups must not carry it.
- Colours from `Paper` / `Palette`, type from `Txt`, pictures from `Golpo`. Glass only on floating buttons.
- Motion: the app's own page transitions; nothing moves with Reduce Motion.
- Someone who already has a Booktale folder must never have it looked through without asking.
- Never run `cargo fmt`. Never run `flutter test` on the phone: it wipes the app's data. Integration tests run with
  `-d linux`, or on the phone as a `-t` APK with `adb install -r`.
- Work on branch `onboarding` from `main`. Commit after each task by listing files, never `git add -A`. No push.
- `mise run test` and `cd ui && flutter test` pass at the end of every task.

## Review Focus

1. **A TXT split by hand, then restored:** splitting it the automatic way gives other chapters. Its places must not be
   thrown away: it is refused, not filled in. Task 1.
2. **The folder can't be reached** (SD card out, access taken back): what is waiting stays waiting. Task 4.
3. **Coming back to the app while books are being added:** one run, no book twice. Task 4.
4. **A found book that is already in the library:** not added twice and not counted as added. Task 4.
5. **Names with `%`, `:`, emoji or another script, and two books of the same name in different folders:** all found,
   each opens. Tasks 2, 9.

## Files

| File | Job |
|---|---|
| `crates/bt-core/src/storage.rs`, `pdf.rs` | fill in a book whose file is missing |
| `crates/bt-core/src/found.rs` (new) | look through a folder, one book from several kinds, the record |
| `crates/bt-core/src/formats/epub.rs` | the cover alone |
| `crates/bt-ffi/src/api/found.rs` (new), `jni_folder.rs`, `api/folder.rs` | the same for the app |
| `ui/android/.../Folder.kt`, `MainActivity.kt` | the picked folder as slot 2; wait for the notification answer |
| `ui/lib/features/library/folder_books.dart` (new) | the queue that adds found books |
| `ui/lib/features/library/found_books_page.dart` (new) | Found *n* books, and No books in *folder* |
| `ui/lib/features/onboarding/onboarding.dart` | the flow; most of the old file goes |
| `ui/lib/features/onboarding/notify_step.dart` (new) | What should we tell you? |
| `ui/lib/features/onboarding/restore.dart` (new) | the restore pages, moved out as they are, and Bring your books back |
| `ui/lib/features/onboarding/bring.dart` (new) | `showBringHow`, moved out as it is, for Backup & Sync |
| `library_page.dart`, `storage_page.dart`, `backup_page.dart`, `browse.dart` | the other ways in |

---

### Task 1: A restored book takes its file back

**Files:** Modify and test `crates/bt-core/src/storage.rs` (`has_file` 585, `import_with` 595), `crates/bt-core/src/pdf.rs`
(`book_with_sha` 76, `import_pdf` 83)

**Interfaces — Produces:** `Store::file_missing(&self, book_id: i64) -> Result<bool>`;
`Store::missing_books(&self) -> Result<Vec<MissingBook>>` with `pub struct MissingBook { pub id: i64, pub key: String, pub file_name: String }`
(`key` is the 16 hex digits after `local:`). `has_file` and `book_with_sha` now answer `None` for a book whose file is
missing, so every way of adding a file goes on to fill it in.

Missing means: in the library, `book_key` starts with `local:`, and for a book in `pdf_books` its `file_rel_path` is not on
disk; for any other, a chapter has no `content_rel_path`.

- [ ] **Step 1: Failing tests** in `storage.rs` (EPUB, TXT) and `pdf.rs` (PDF). "Restored" is a backup taken in one store
  and restored in a second, empty one.

```rust
#[test]
fn a_restored_book_takes_its_file_back() {
    // bytes = formats::epub_tests::sample_epub3(); import, save_progress in chapter 2, bookmark it, put it on a shelf, hide nothing
    // ... restore into `b`
    assert_eq!(b.missing_books().unwrap().len(), 1);
    assert!(b.has_file(&sha).unwrap().is_none());
    assert_eq!(b.import_bytes("a.epub", &bytes).unwrap(), id, "the same book");
    assert!(b.missing_books().unwrap().is_empty());
    assert!(!b.chapter_blocks(chapter_2).unwrap().is_empty());
    assert_eq!(place(&b, id), place_before, "progress kept");
    assert_eq!(added_at(&b, id), added_before, "still where it was on the shelf");
    assert_eq!(b.library_count().unwrap(), 1);
}

#[test]
fn a_text_file_cut_another_way_is_not_filled_in() {
    // imported with TxtSplit::Lines(5), restored, then import_bytes cuts it by headings: another number of chapters
    assert!(b.import_bytes("a.txt", &bytes).is_err());
    assert_eq!(b.chapters(id).unwrap().len(), chapters_before);
}

#[test] // pdf.rs
fn a_restored_pdf_takes_its_file_back() {
    assert!(b.book_with_sha(&sha).unwrap().is_none());
    assert_eq!(b.import_pdf(&file, &sha, pdf).unwrap(), id);
    assert_eq!(b.pdf_info(id).unwrap().unwrap().page, page_before);
}
```

- [ ] **Step 2:** `cargo test -p bt-core takes_its_file_back; cargo test -p bt-core cut_another_way` → FAIL.
- [ ] **Step 3: Implement.** In `import_with`, an `in_library` book that is not missing returns its id as today. A missing one
  goes through the same path as a removed book coming back, except: no `reset_local_meta`, `set_file_genres` left out, and the
  `UPDATE books` leaves `hidden_at` and `added_at` alone. Before anything is written, a `.txt` whose chapter count differs
  from the rows there returns `Error::Invalid("This file was split into chapters another way. Remove the book, then add it again.")`.
- [ ] **Step 4:** Same commands, then `mise run test` → PASS.
- [ ] **Step 5:** Commit: `Restored books open again once their file is added`

---

### Task 2: Look through a folder

**Files:** Create `crates/bt-core/src/found.rs`; modify `lib.rs`, `formats/epub.rs`, `formats/mod.rs`, `stats.rs:151`

**Interfaces — Consumes:** `Folder`, `Entry`, `SHARED` (`folder.rs`), `format_of`, `format_rank` (`import.rs`), `MissingBook`.
**Produces:**

```rust
#[derive(Debug, Clone, PartialEq)]
pub struct Found { pub rel: String, pub title: String, pub format: &'static str, pub size: u64 }
/// Every book file, by folder and name. `count` hears the number so far; the library isn't held.
pub fn files(root: &dyn Folder, count: &dyn Fn(u32)) -> Vec<Found>;
/// One per book: same folder and name without its ending, the best `format_rank` kept.
pub fn one_each(files: Vec<Found>) -> Vec<Found>;
/// Files that are these missing books, by content; those with a missing book's file name are read first.
pub fn matching(root: &dyn Folder, files: &[Found], missing: &[MissingBook]) -> Vec<Found>;

pub struct Waiting { pub rel: String, pub auto: bool }
impl Store {
    pub fn found_on(&self) -> bool;
    pub fn set_found_on(&self, on: bool) -> Result<()>;
    /// Page 3 was confirmed: remember both lists, queue `add`, turn watching on.
    pub fn found_confirm(&self, add: &[String], leave: &[String]) -> Result<()>;
    /// Not remembered yet. For watching, `text` is false: TXT is left out.
    pub fn found_unknown(&self, books: Vec<Found>, text: bool) -> Result<Vec<Found>>;
    pub fn found_queue(&self, rels: &[String], auto: bool) -> Result<()>; // remembers them too
    pub fn found_waiting(&self) -> Result<Vec<Waiting>>;
    /// Whether an `auto` file with this content was taken before (moved or renamed since).
    pub fn found_taken(&self, sha: &str) -> Result<bool>;
    /// Out of the queue; `sha` when it was read.
    pub fn found_done(&self, rel: &str, sha: Option<&str>) -> Result<()>;
    /// Another folder: forget names and queue, keep contents, stop watching.
    pub fn found_moved(&self) -> Result<()>;
}
pub fn epub_cover<R: Read + Seek>(file: R) -> Option<Vec<u8>>; // formats
```

The record is `found.json` in the library's directory, written with `write_atomic`:
`{ on: bool, names: [rel without ending], shas: [..], queue: [{rel, auto}] }`. A damaged or missing file counts as empty.

Rules for `files`: at most 8 folders below the root; names starting with `.` skipped; at the top, a folder called
`Booktale` (any case) is skipped, and if there is none the root is the Booktale folder itself, so `SHARED` are skipped.

- [ ] **Step 1: Failing tests** in `found.rs`, over `Dir` in a temporary directory.

```rust
#[test]
fn finds_books_and_leaves_the_rest() {
    // a.epub, b.PDF, notes.jpg, .hidden/c.epub, Booktale/Local/d.epub, 1/2/3/4/5/6/7/8/deep.fb2.zip,
    // 1/2/3/4/5/6/7/8/9/deeper.epub, "50%: день 📚.epub", x/Same.epub, y/Same.epub
    assert_eq!(names, ["a.epub", "b.PDF", "deep.fb2.zip", "50%: день 📚.epub", "x/Same.epub", "y/Same.epub"]); // as sets
    assert_eq!(counts.last(), Some(&6));
}
#[test]
fn a_booktale_folder_picked_itself_leaves_out_its_own_files() { /* Downloads/x.epub, Backups, Logs, Local/y.epub skipped; z.epub found */ }
#[test]
fn several_kinds_are_one_book() {
    // Dune/Dune.pdf, Dune/Dune.mobi, Dune/Dune.epub, Other/Dune.pdf
    assert_eq!(rels, ["Dune/Dune.epub", "Other/Dune.pdf"]);
}
#[test]
fn left_out_and_removed_books_stay_away() {
    // confirm(add a, leave b): neither is unknown; b at another size and a.pdf beside a.epub are not unknown either;
    // done(a, sha): found_taken(sha); queue is empty; c.txt is unknown with text, not without
}
#[test]
fn nothing_is_watched_until_confirmed() { /* new store: !found_on(); after found_confirm(&[], &[]): on */ }
#[test]
fn another_folder_starts_over_but_knows_contents() { /* after found_moved: names and queue empty, !on, sha still taken */ }
#[test]
fn a_restore_leaves_the_record_alone() { /* confirm, restore an older backup: found_on() and names unchanged */ }
#[test]
fn matching_reads_only_what_it_must() { /* counting Folder: with the right name present, one file is opened */ }
```

  In `epub.rs`: `epub_cover(sample_epub3())` equals `parse_epub`'s cover; `None` for junk. In `stats.rs`, change
  `reminder_skips_days_already_read`: one unopened book gives `("Walk", "Ready when you are.")`, and an empty library
  `("Time to read", "Ready when you are.")`.
- [ ] **Step 2:** `cargo test -p bt-core found; cargo test -p bt-core reminder; cargo test -p bt-core epub_cover` → FAIL.
- [ ] **Step 3: Implement** to the signatures. `reminder()` names the book with the newest `added_at` when none was opened.
  `epub_cover` uses the package reading `epub_genres` already does, and never reads chapters.
- [ ] **Step 4:** Same commands, then `mise run test` → PASS.
- [ ] **Step 5:** Commit: `Find books in a folder, and remember what was left out`

---

### Task 3: The picked folder reaches the app

**Files:** Create `crates/bt-ffi/src/api/found.rs`; modify `api/mod.rs`, `api/folder.rs` (`folder_move`), `jni_folder.rs`,
`ui/android/app/src/main/kotlin/app/booktale/Folder.kt`; generated files by `mise run gen`

**Interfaces — Consumes:** Task 2. **Produces** (Dart names in camelCase):

```rust
pub struct FoundBook { pub rel: String, pub title: String, pub format: String, pub size: u64 }
pub struct FoundCopy { pub path: String, pub sha: String }
#[frb(sync)] pub fn found_on() -> bool;
pub fn set_found_on(on: bool) -> Result<(), String>;
#[frb(sync)] pub fn found_count() -> u32;              // a static the scan keeps up to date; the page reads it on a timer
pub fn found_scan() -> Result<Vec<FoundBook>, String>; // one_each, not remembered, TXT included
pub fn found_confirm(add: Vec<String>, leave: Vec<String>) -> Result<(), String>;
pub fn found_look() -> Result<u32, String>;            // when watching: queue what is new as `auto`; how many
pub fn found_waiting() -> Result<Vec<String>, String>;
/// None: gone, or an `auto` file taken before; either way out of the queue. Err: can't be reached now, still waiting.
pub fn found_copy(rel: String) -> Result<Option<FoundCopy>, String>;
pub fn found_done(rel: String, sha: String) -> Result<(), String>;
pub fn found_cover(rel: String) -> Option<Vec<u8>>;    // EPUB only
pub fn missing_count() -> Result<u32, String>;
pub fn found_missing() -> Result<u32, String>;         // queue the files that fill in missing books (not `auto`)
#[cfg(not(target_os = "android"))] pub fn found_dir(path: Option<String>); // the folder on a computer, and in tests
```

- [ ] **Step 1: Kotlin.** `at(2)` is the picked tree with its own document id. `id()` must not put a `/` after a base ending
  in `:`. `picked()`: the folder already in use is a success, not an error; nothing is left pending. `where()` is unchanged.
- [ ] **Step 2: Rust.** `jni_folder::source()` is `Picked { slot: 2 }` when `has(0)`. The scan and the cover reading run without
  `with(...)`. `folder_move` calls `found_moved()` after it succeeds, both ways. `found_copy` copies into `tmp/` through
  `copy_out` and hashes with `pdf_sha`.
- [ ] **Step 3: Dart.** `_channel 'pick'` returning the folder already in use must not start a move: in
  `chooseBooktaleFolder`, compare with `folderWhere()` before picking (not only when lost) and return true.
- [ ] **Step 4:** `mise run gen && mise run test && (cd ui && flutter analyze && flutter build apk --debug --target-platform android-arm64)` → all pass.
- [ ] **Step 5:** Commit: `The chosen folder can be looked through on Android`

---

### Task 4: Add found books, one queue

**Files:** Create `ui/lib/features/library/folder_books.dart`, `ui/integration_test/folder_books_test.dart`; modify
`ui/lib/features/more/booktale_folder.dart` (`bringLocalBooks`), `ui/lib/features/shell.dart`

**Interfaces — Consumes:** Task 3, `addBookFile` (`pdf_import.dart`), `libraryChanged`. **Produces:**

```dart
abstract final class FolderBooks {
  /// What the last run did; null until one ends. `back`: it filled in restored books.
  static final result = ValueNotifier<({int added, int failed, bool back, int missing})?>(null);
  /// Onboarding is open: say nothing yet.
  static bool quiet = false;
  static Future<void> confirm(List<String> add, List<String> leave); // foundConfirm, then run()
  static Future<void> bringBack();  // foundMissing, then run(back)
  static Future<void> resume();     // foundLook when watching, then run()
  static void tell(BuildContext context); // shows and clears result, unless quiet or nothing to say
}
```

- Words: "Added 31 books", "Added 31 books. 1 couldn’t be added.", "Brought back 30 of 32 books", singulars "1 book".
  Zero added and zero failed says nothing.
- `run`: one at a time; a second call while running makes it go round once more at the end. For each waiting file:
  `foundCopy`, `addBookFile` with no password question, `foundDone` (also after a failure, which is logged with
  `logLine('Folder: $rel: $e')`). When `foundCopy` throws, the file stays waiting, is not counted, and the run goes on.
- Counted as added only when the book's id was not in the library before. `libraryChanged` goes up at most once a second,
  and at the end.
- `bringLocalBooks` calls `resume()` after Local. `HomeShell` listens to `result` and calls `tell`.

- [ ] **Step 1: Failing tests** in `folder_books_test.dart` with a temporary library and `foundDir(path: ...)`; books from
  `tools/make_test_books.py`, copied in as small files:
  - `adds what was ticked and nothing else` → library holds the ticked titles; result `(added: 2, failed: 1)` with one damaged EPUB.
  - `a book already in the library is not counted` → `added: 0`.
  - `a folder that can't be reached keeps its books waiting` → delete the folder's read permission, run, `foundWaiting()` still
    holds both; give it back, `resume()`, both added.
  - `two calls make one run` → `await Future.wait([resume(), resume()])` adds each book once.
  - `a new file comes in by itself, a text file and a left-out one do not`.
  - `removed from the library, then moved in the folder: stays away`.
- [ ] **Step 2:** `cd ui && flutter test integration_test/folder_books_test.dart -d linux` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4:** Same command → PASS.
- [ ] **Step 5:** Commit: `Books found in the folder come into the library`

---

### Task 5: Found Books

**Files:** Create `ui/lib/features/library/found_books_page.dart`, `ui/test/found_books_test.dart`

**Interfaces — Consumes:** `foundScan`, `foundCount`, `foundCover`, `FolderBooks.confirm`, `chooseBooktaleFolder`.
**Produces:**

```dart
/// Looks, then shows Found n books or No books in folder. [onDone] runs after Add, Continue or Not Now (`skipped`).
/// [step] draws the three-part progress line (onboarding); null outside it.
class FoundBooksPage extends StatefulWidget {
  const FoundBooksPage({super.key, required this.folder, required this.onDone, this.step, this.scan = foundScan, this.freeSpace});
  final Future<List<FoundBook>> Function() scan;
  final Future<int> Function()? freeSpace; // tests; otherwise `booktale/screen`
  final void Function({bool skipped, String? first}) onDone; // first: title of the first book being added
}
/// Choose a folder, then the page above. For the library and Settings.
Future<void> chooseFolderOfBooks(BuildContext context);
```

- Looking: `Golpo('Search')`, "Looking for books", and "n found" from `foundCount` four times a second.
- Found: title "Found 32 books" (or "Found 1 book"), "3 folders · 410 MB" (`sizeOf`), Deselect All / Select All in accent,
  the library's `_CoverGrid` (made public as `CoverGrid`), a tick on each cover, `ob-next` pill "Add 32 Books", or
  "Continue" with none ticked. Everything starts ticked except TXT. Each cell is a button for screen readers: title, ticked.
- Covers: asked for when a cell is built, two at a time, kept for the page's life; until then and for other kinds, the
  plain cover `BookCover` draws for a book without one.
- Not enough room (ticked sizes over `freeSpace` from `booktale/screen`): the pill is off and the line above it says
  "Needs 2.1 GB. 800 MB is free."
- Empty: `Golpo('Search')`, "No books in Scans", the spec's text, Choose Another Folder, Continue (`confirm([], [])`), and
  Not Now in onboarding.
- Going back adds nothing and turns nothing on.

- [ ] **Step 1: Failing widget tests** with a fake `scan`: counts and sizes in the title; TXT starts unticked and the
  button says "Add 2 Books"; tapping a cover makes it "Add 1 Book"; Deselect All gives "Continue"; 800 MB free turns the
  button off and shows the line; an empty list shows "No books in Scans"; at text size 2.0 on 360×640 nothing overflows.
- [ ] **Step 2:** `cd ui && flutter test test/found_books_test.dart` → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4:** Same command → PASS.
- [ ] **Step 5:** Commit: `Found Books: see what is in the folder before adding it`

---

### Task 6: What should we tell you?

**Files:** Create `ui/lib/features/onboarding/notify_step.dart`, `ui/test/notify_step_test.dart`; modify `MainActivity.kt`
(`askNotifications` 303, `onRequestPermissionsResult` 29), `onboarding.dart` (`askAfterFirstAdd`), `settings_pages.dart`
(`_time` becomes the public `pickTime(BuildContext, Rect anchor, int now) -> Future<int?>` used by both)

**Interfaces — Produces:** `class NotifyStep extends StatefulWidget { const NotifyStep({super.key, this.book, required this.onDone, this.load = updateSettings, this.save = setUpdateSettings}); final String? book; final VoidCallback onDone; }`
(`load` and `save` let the widget test run without the engine).
`askNotifications` answers `true`/`false` once the person has (at once below Android 13 or when already allowed).

- The app pref `ask.newChapters` becomes `done` when New Chapters is switched off here, or notifications are allowed.
- `askAfterFirstAdd`: with `ask.newChapters` done, it skips the alerts sheet; if `notify` is on and notifications are
  allowed, it still asks about the background once (own pref `ask.background`). If `askNotifications` answers false
  without a question having been shown (`shouldShowRequestPermissionRationale` is false after a refusal), the sheet's
  button opens `notificationSettings`.

- [ ] **Step 1: Failing widget tests** with a mocked `booktale/screen` channel: three switches on and "Every day at 9 PM"
  (`clockTime`); picking 8 AM changes that line and the sample; all off shows Continue, no Not Now, and never calls
  `askNotifications`; Turn On saves `reminder: 1260, backup: true` and asks exactly once; `onDone` waits for the answer and
  runs after a refusal too; Not Now saves nothing; the sample names `book`, or "Time to read"; no overflow at text size 2.0
  on 360×640.
- [ ] **Step 2:** `cd ui && flutter test test/notify_step_test.dart` → FAIL.
- [ ] **Step 3: Implement.** Other callers of
  `askNotifications` ignore its answer, as now.
- [ ] **Step 4:** Same command → PASS, and `mise run test`.
- [ ] **Step 5:** Commit: `One page for notifications, asked once`

---

### Task 7: The new flow

**Files:** Rewrite `ui/lib/features/onboarding/onboarding.dart`; create `restore.dart`, `bring.dart` beside it; modify
`ui/lib/main.dart`, `backup_page.dart` (imports), `novel_page.dart` (imports); rewrite `ui/integration_test/onboarding_test.dart`

**Interfaces — Consumes:** Tasks 4 to 6. **Produces:** `Onboarding`, `needsOnboarding()`, `askAfterFirstAdd` unchanged in
name and type; `class BringBooksBack extends StatelessWidget { const BringBooksBack({super.key, required this.onDone}); }`;
test hooks `pickFileForTest` (kept), `pickFolderForTest` (`Future<String?> Function()?`, returns the folder's name).

- [ ] **Step 1: Move, changing nothing:** the restore pages to `restore.dart`, `showBringHow` with its parts to `bring.dart`.
  `flutter analyze` is clean. Commit: `Onboarding: restore and import pages in their own files`
- [ ] **Step 2: Failing integration tests**, replacing the old ones; keep the `askAfterFirstAdd` test, adjusted to Task 6:
  - Get Started → Not Now: library, `needsOnboarding()` false.
  - Folder → Found → Add → Turn On Notifications: closed, the books are in the library.
  - Closing the folder picker stays on `ob-folder`.
  - Folder without books → Continue → Not Now: closed, `foundOn()` true.
  - Choose Files Instead → notifications → closed, the book is there.
  - Back from Found, then the same folder again: Found shows the same books, nothing was added.
  - Restore a file whose own books are missing → `ob-bring-back` → folder → closed with `restored: true`, and the book opens
    at its old place.
  - Restore with nothing missing → closed, no `ob-bring-back`.
- [ ] **Step 3:** `cd ui && flutter test integration_test/onboarding_test.dart -d linux` → FAIL.
- [ ] **Step 4: Implement.** Welcome: the shelf from the picture drawn with plain boxes and `Golpo('Reading')`, edge to edge on a
  phone and as wide as the column on a tablet. Folder page: the folder drawing with three sample covers, drawn in code.
  Page texts, buttons and captions from the spec's table. `Onboarding` sets `FolderBooks.quiet` while open; `main.dart`
  calls `FolderBooks.tell` when it closes. iOS shows only Choose Files. After a restore there is no Back. Bringing books back
  runs behind the library, which opens at once. Delete `_Start`, `_Folder`, `_NeedSources`, `_Bringing`, `_Matches`,
  `_Sources`, `_ListByLink`, `_PickSources`, `_Installing`, `_Taste`, `_GenreChip`, `_KeepSafe` and whatever only they used.
- [ ] **Step 5:** Same command → PASS; `flutter analyze` has no unused code.
- [ ] **Step 6:** Commit: `First launch: your folder, your books, your notifications`

---

### Task 8: The other ways in

**Files:** Modify `library_page.dart` (`_empty` 697), `storage_page.dart` (`_folderMenu`, 207–222), `backup_page.dart` (after a
restore), `browse.dart` (`_list` 300–335), `ui/test/places_test.dart` or a new `ui/test/browse_start_test.dart`

- [ ] **Step 1: Failing tests:** Browse with no sources and no places shows "More places to get books" with Add a Catalogue,
  Google Drive and Add a Repository, and no tabs; with one place the tabs are back.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3: Implement.**
  - Empty library (nothing filtered, no shelf, not hidden): "Your shelf is ready", the spec's text, Add Books, and Choose
    Folder (`chooseFolderOfBooks`) unless `foundOn()`.
  - Storage: under Booktale Folder, `SwitchRow` **Add New Books From This Folder**, shown when there is a folder. Turning it on
    opens `FoundBooksPage`, and it stays off unless that is confirmed. Picking a first folder here, or another one while it
    was on, opens `FoundBooksPage` too.
  - Backup & Sync: after a restore with `missingCount() > 0`, `BringBooksBack` opens over the library.
  - Browse: the page as a widget of its own in `setup_parts.dart` style, from `SetupGroup` and `SetupRow`, calling
    `addPlace(context, catalogue: true)`, `addFromDrive`, `addRepository`.
  - `sources_page` help, `settings_help.dart` and `settings search` words that mention the old setup are brought in line.
- [ ] **Step 4:** `cd ui && flutter test && flutter test integration_test/onboarding_test.dart -d linux` → PASS.
- [ ] **Step 5:** Commit: `Choose a folder of books from the library and Settings`

---

### Task 9: On the phone and the tablet

Devices: phone `0902926X20000F9E`, tablet `8bd8c7a1`. The phone holds the person's data: back it up first, and test the first
launch in a build whose application id ends in `.fresh` (a local `applicationIdSuffix`, not committed), so nothing is wiped.

- [ ] **Step 1:** A test folder on each: 30 books in subfolders, one locked PDF, one damaged EPUB, one TXT, a Calibre-style
  folder with three kinds, and a name with `%`, `:` where the phone allows it, emoji and Bengali.
- [ ] **Step 2:** Walk every row of the spec's table with a screenshot of each page, compared with the picture; both answers to
  Android's question; the app closed while adding, then opened.
- [ ] **Step 3:** A folder with 2,000 files: the count moves, scrolling stays smooth, memory does not run away. Write down the times.
- [ ] **Step 4:** Try to pick Downloads and the whole storage. Write in the spec what Android does.
- [ ] **Step 5:** Update over the person's own install with `adb install -r` of the profile build: no first launch, the folder is
  not looked through, the switch is off. Leave that build installed, and remove `.fresh` and the test folders.
- [ ] **Step 6:** Commit any fixes, each with a test where one is possible.

---

### Task 10: PC

After `onboarding` is merged into `main` (the person decides when), in the worktree `booktale-desktop`, branch `desktop`, local only.

- [ ] **Step 1:** Merge `main`. `source()` is the folder that holds `desk_path()`; `folder_move` calls `found_moved()` there too;
  `deskHost` answers `askNotifications` with `true`.
- [ ] **Step 2:** `mise run gen && mise run test && cd ui && flutter test && flutter test integration_test/onboarding_test.dart -d linux` → PASS.
- [ ] **Step 3:** Run it with an empty data folder and walk the spec's table at a narrow and a wide window, in light and dark.
- [ ] **Step 4:** Commit the merge.
