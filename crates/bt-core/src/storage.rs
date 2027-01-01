//! SQLite metadata + zstd chapter files under one app data directory (spec §7).
//! Prose never goes into SQLite; every stored path is relative to the data directory.

use std::fmt;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use rusqlite::{Connection, ErrorCode, OptionalExtension, ffi, params};
use sha2::{Digest, Sha256};

use crate::formats;
use crate::model::{Chapter, ChapterDoc, Progress, ReaderBlock};

#[derive(Debug)]
pub enum Error {
    Db(rusqlite::Error),
    Io(std::io::Error),
    Doc(serde_json::Error),
    NotFound,
    /// The file had no readable text.
    Empty,
    /// The file is a book format we read but this one is unusable (DRM, damaged EPUB).
    Format(String),
    /// A user value was rejected (empty or duplicate shelf name); the text is shown as is.
    Invalid(String),
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Error::Db(e) => write!(f, "database: {e}"),
            Error::Io(e) => write!(f, "file: {e}"),
            Error::Doc(e) => write!(f, "chapter file: {e}"),
            Error::NotFound => f.write_str("not found"),
            Error::Empty => f.write_str("no text found in file"),
            Error::Format(why) | Error::Invalid(why) => f.write_str(why),
        }
    }
}

impl std::error::Error for Error {}

impl From<rusqlite::Error> for Error {
    fn from(e: rusqlite::Error) -> Self {
        Error::Db(e)
    }
}
impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Error::Io(e)
    }
}
impl From<serde_json::Error> for Error {
    fn from(e: serde_json::Error) -> Self {
        Error::Doc(e)
    }
}

pub type Result<T> = std::result::Result<T, Error>;

/// Versioned migrations; index + 1 = `PRAGMA user_version`. Append only, never edit a shipped one.
/// Tables for later features are added by the migration that ships the feature (spec §7.2).
const MIGRATIONS: &[&str] = &[r"
CREATE TABLE books(
    id INTEGER PRIMARY KEY,
    book_key TEXT NOT NULL UNIQUE,
    source_id TEXT,
    remote_id TEXT,
    title TEXT NOT NULL,
    author TEXT,
    synopsis TEXT,
    cover_url TEXT,
    cover_rel_path TEXT,
    file_rel_path TEXT,
    in_library INTEGER NOT NULL DEFAULT 1,
    hidden_at INTEGER,
    total_chapters INTEGER NOT NULL DEFAULT 0,
    added_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    last_read_at INTEGER,
    deleted_at INTEGER
);
CREATE TABLE chapters(
    id INTEGER PRIMARY KEY,
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    chapter_index INTEGER NOT NULL,
    chapter_number REAL,
    remote_url TEXT,
    title TEXT NOT NULL,
    word_count INTEGER NOT NULL DEFAULT 0,
    is_read INTEGER NOT NULL DEFAULT 0,
    read_at INTEGER,
    content_rel_path TEXT,
    content_sha256 TEXT,
    byte_size INTEGER,
    fetched_at INTEGER,
    UNIQUE(book_id, chapter_index)
);
CREATE INDEX chapters_remote ON chapters(book_id, remote_url);
CREATE TABLE reading_progress(
    book_id INTEGER PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
    chapter_id INTEGER NOT NULL REFERENCES chapters(id) ON DELETE CASCADE,
    furthest_chapter_index INTEGER NOT NULL,
    paragraph_index INTEGER NOT NULL DEFAULT 0,
    char_offset INTEGER NOT NULL DEFAULT 0,
    fraction REAL NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL
);
", r"
CREATE TABLE shelves(
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    sort_order INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    deleted_at INTEGER
);
CREATE TABLE book_shelves(
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    shelf_id INTEGER NOT NULL REFERENCES shelves(id) ON DELETE CASCADE,
    added_at INTEGER NOT NULL,
    PRIMARY KEY(book_id, shelf_id)
);
CREATE INDEX book_shelves_shelf ON book_shelves(shelf_id);
", r"
CREATE TABLE settings(
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL,
    updated_at INTEGER NOT NULL
);
", r"
CREATE TABLE bookmarks(
    id INTEGER PRIMARY KEY,
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    chapter_id INTEGER NOT NULL REFERENCES chapters(id) ON DELETE CASCADE,
    paragraph_index INTEGER NOT NULL,
    start_offset INTEGER NOT NULL,
    selected_text TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    deleted_at INTEGER
);
CREATE INDEX bookmarks_book ON bookmarks(book_id, deleted_at);
", r"
CREATE TABLE marks(
    id INTEGER PRIMARY KEY,
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    chapter_id INTEGER NOT NULL REFERENCES chapters(id) ON DELETE CASCADE,
    paragraph_index INTEGER NOT NULL,
    start_offset INTEGER NOT NULL,
    end_offset INTEGER NOT NULL,
    colour INTEGER NOT NULL,
    note TEXT NOT NULL DEFAULT '',
    selected_text TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    deleted_at INTEGER
);
CREATE INDEX marks_book ON marks(book_id, deleted_at);
", r"
-- What a source said about an online novel, kept so its page shows at once and offline (slice 6).
CREATE TABLE novel_meta(
    book_id INTEGER PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
    status TEXT,
    genres TEXT NOT NULL DEFAULT '[]',
    chapter_count INTEGER,
    more_chapters INTEGER NOT NULL DEFAULT 0,
    similar TEXT NOT NULL DEFAULT '[]',
    fetched_at INTEGER NOT NULL
);
", r"
-- Update checks (spec §9.8, Recent > New): when a chapter was first found by a check, and how many chapters the
-- last full check knew (NULL until the first check sets the baseline, so a novel's backlog is never 'new').
ALTER TABLE chapters ADD COLUMN first_seen_at INTEGER;
ALTER TABLE books ADD COLUMN chapters_synced INTEGER;
CREATE INDEX chapters_new ON chapters(first_seen_at) WHERE first_seen_at IS NOT NULL;
", r"
-- Update Problems (Figma 4.31): the last check of a novel failed. Cleared when a check works again.
CREATE TABLE update_problems(
    book_id INTEGER PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
    problem TEXT NOT NULL,
    url TEXT,
    since INTEGER NOT NULL
);
", r"
-- Hide from Recent (Figma 4.11): chapters found up to this time stay off Recent > New; later ones show again.
ALTER TABLE books ADD COLUMN recent_hidden_at INTEGER;
", r"
-- Remove from History / Clear History (Figma 4.22, 4.26): reads up to this time stay off Recent > History.
ALTER TABLE books ADD COLUMN history_cleared_at INTEGER;
", r"
-- Download queue (Figma 7.16): online chapters waiting to be fetched; survives restarts.
CREATE TABLE downloads(
    chapter_id INTEGER PRIMARY KEY REFERENCES chapters(id) ON DELETE CASCADE,
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    added_at INTEGER NOT NULL,
    state TEXT NOT NULL DEFAULT 'queued',
    attempts INTEGER NOT NULL DEFAULT 0,
    error TEXT
);
CREATE INDEX downloads_book ON downloads(book_id, state);
", r"
-- Statistics (Figma 7.3): seconds read per local day and hour, and chapters read to the end (once each).
CREATE TABLE reading_time(
    day TEXT NOT NULL,
    hour INTEGER NOT NULL,
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    seconds INTEGER NOT NULL,
    PRIMARY KEY(day, hour, book_id)
);
CREATE TABLE chapter_reads(
    chapter_id INTEGER PRIMARY KEY REFERENCES chapters(id) ON DELETE CASCADE,
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    day TEXT NOT NULL
);
CREATE INDEX chapter_reads_day ON chapter_reads(day);
", r"
-- Chapter bookmarks (Figma 2.20b, 2.22).
ALTER TABLE chapters ADD COLUMN bookmarked INTEGER NOT NULL DEFAULT 0;
-- Edit Novel (Figma 2.42): the user's title, author, description, tags and cover; source refreshes keep them.
ALTER TABLE books ADD COLUMN edited INTEGER NOT NULL DEFAULT 0;
", r"
-- Source rating, stars out of 5 (Figma 2.15).
ALTER TABLE novel_meta ADD COLUMN rating REAL;
ALTER TABLE novel_meta ADD COLUMN rating_count INTEGER;
", r"
-- Voice notes and scribbles on a passage (Figma 3.79–3.83): JSON, '' for plain highlights.
ALTER TABLE marks ADD COLUMN media TEXT NOT NULL DEFAULT '';
", r"
-- Sync (Figma 7.32–7.35, sync.rs): the last-writer-wins register this device publishes, one row per synced
-- record. `pending` = a value from another device not yet written to the library (its novel isn't here yet).
CREATE TABLE sync_state(
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL,
    at INTEGER NOT NULL,
    dev TEXT NOT NULL,
    pending INTEGER NOT NULL DEFAULT 0
);
", r"
-- Trackers (trackers/mod.rs, Figma 2.24): one row per novel per service, with its outbox state. `dirty` = a
-- change not sent yet, held until `not_before` (Undo window); `undo` = the values before the last mark.
CREATE TABLE book_tracks(
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    service TEXT NOT NULL,
    remote_id TEXT NOT NULL,
    entry_id TEXT NOT NULL DEFAULT '',
    title TEXT NOT NULL DEFAULT '',
    url TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL,
    chapter REAL NOT NULL DEFAULT 0,
    total INTEGER NOT NULL DEFAULT 0,
    score REAL NOT NULL DEFAULT 0,
    started TEXT NOT NULL DEFAULT '',
    finished TEXT NOT NULL DEFAULT '',
    private INTEGER NOT NULL DEFAULT 0,
    dirty INTEGER NOT NULL DEFAULT 0,
    not_before INTEGER NOT NULL DEFAULT 0,
    synced_at INTEGER NOT NULL DEFAULT 0,
    problem TEXT NOT NULL DEFAULT '',
    undo TEXT NOT NULL DEFAULT '',
    PRIMARY KEY(book_id, service)
);
", r"
-- Reading-time sync (sync.rs): `src` = the device that recorded the row ('' = this one), so minutes read on two
-- devices in the same hour add up instead of one replacing the other.
CREATE TABLE reading_time2(
    src TEXT NOT NULL DEFAULT '',
    day TEXT NOT NULL,
    hour INTEGER NOT NULL,
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    seconds INTEGER NOT NULL,
    PRIMARY KEY(src, day, hour, book_id)
);
INSERT INTO reading_time2(day, hour, book_id, seconds) SELECT day, hour, book_id, seconds FROM reading_time;
DROP TABLE reading_time;
ALTER TABLE reading_time2 RENAME TO reading_time;
CREATE INDEX reading_time_day ON reading_time(day);
", r"
-- For You's candidate pool (recommend.rs): every novel a source list showed, so picks improve over time.
CREATE TABLE rec_pool(
    url TEXT PRIMARY KEY,
    source_id TEXT NOT NULL,
    title TEXT NOT NULL,
    cover TEXT,
    genres TEXT NOT NULL DEFAULT '[]',
    seen_at INTEGER NOT NULL
);
CREATE INDEX rec_pool_seen ON rec_pool(seen_at);
", r"
-- AI helpers (lore.rs): chapter summaries, the story so far, Who's Who and pictures; spoiler-bounded by
-- reading_progress.furthest_chapter_index when made.
CREATE TABLE ai_summaries(
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    chapter INTEGER NOT NULL,
    text TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY(book_id, chapter)
);
CREATE TABLE ai_recaps(
    book_id INTEGER PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
    upto INTEGER NOT NULL,
    paragraphs TEXT NOT NULL,
    created_at INTEGER NOT NULL
);
CREATE TABLE lore_entries(
    id INTEGER PRIMARY KEY,
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    kind TEXT NOT NULL DEFAULT 'person',
    role TEXT NOT NULL DEFAULT '',
    aka TEXT NOT NULL DEFAULT '[]',
    about TEXT NOT NULL DEFAULT '',
    since INTEGER NOT NULL DEFAULT 1,
    relations TEXT NOT NULL DEFAULT '[]',
    keep INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX lore_book ON lore_entries(book_id);
CREATE TABLE ai_images(
    id INTEGER PRIMARY KEY,
    book_id INTEGER NOT NULL REFERENCES books(id) ON DELETE CASCADE,
    path TEXT NOT NULL,
    title TEXT NOT NULL,
    caption TEXT NOT NULL DEFAULT '',
    style TEXT NOT NULL DEFAULT '',
    subject TEXT,
    created_at INTEGER NOT NULL
);
", r"
-- Who's Who as a graph: which chapters each entry appears in (lore.rs). 'Appears with' is worked out from shared
-- chapters, so the AI never writes relationships.
CREATE TABLE lore_mentions(
    entry_id INTEGER NOT NULL REFERENCES lore_entries(id) ON DELETE CASCADE,
    chapter INTEGER NOT NULL,
    PRIMARY KEY(entry_id, chapter)
);
CREATE INDEX lore_mentions_chapter ON lore_mentions(chapter);
", r"
-- The Library's per-book counts (library.rs books_where) read these instead of every chapter row: with 3,000
-- books and a million chapters the list took seconds to load.
CREATE INDEX chapters_read ON chapters(book_id, is_read, chapter_index);
CREATE INDEX chapters_fetched ON chapters(book_id, fetched_at);
CREATE INDEX chapters_missing ON chapters(book_id) WHERE content_rel_path IS NULL;
", r"
-- How many chapter rows each book has, kept by triggers. When a book's chapters are numbered 0..n-1 with no gap
-- (the usual case) the Library's unread count is a subtraction instead of a count over its chapters.
ALTER TABLE books ADD COLUMN chapter_rows INTEGER NOT NULL DEFAULT 0;
UPDATE books SET chapter_rows = (SELECT count(*) FROM chapters c WHERE c.book_id = books.id);
CREATE TRIGGER chapter_rows_add AFTER INSERT ON chapters BEGIN
    UPDATE books SET chapter_rows = chapter_rows + 1 WHERE id = NEW.book_id;
END;
CREATE TRIGGER chapter_rows_del AFTER DELETE ON chapters BEGIN
    UPDATE books SET chapter_rows = chapter_rows - 1 WHERE id = OLD.book_id;
END;
", r"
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
", r"
-- Statistics › Insights (Figma 7.7): of each row's seconds, how many were spent listening (TTS).
ALTER TABLE reading_time ADD COLUMN listened INTEGER NOT NULL DEFAULT 0;
", r"
-- PDF books (pdf.rs). `state`: 0 text not read yet, 1 text ready, 2 no usable text. `page`: the exact page, from 0.
-- `chapter_pages`: first page of each chapter; `starts`: the (chapter, block) each page starts at. Both JSON.
CREATE TABLE pdf_books(
    book_id INTEGER PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
    pages INTEGER NOT NULL,
    state INTEGER NOT NULL DEFAULT 0,
    as_text INTEGER NOT NULL DEFAULT 0,
    outlined INTEGER NOT NULL DEFAULT 0,
    page INTEGER NOT NULL DEFAULT 0,
    chapter_pages TEXT NOT NULL,
    starts TEXT NOT NULL
);
", r"
-- Until 2027-01-01 finishing a chapter in the reader only counted it in Statistics; mark those read.
UPDATE chapters SET is_read = 1,
    read_at = (SELECT CAST(strftime('%s', r.day) AS INTEGER) + 43200 FROM chapter_reads r WHERE r.chapter_id = chapters.id)
WHERE is_read = 0 AND id IN (SELECT chapter_id FROM chapter_reads);
"];

/// Where an imported file's bytes come from.
pub(crate) enum FileSource<'a> {
    Bytes(&'a [u8]),
    /// A file that is ours to take: moved into the book's folder, never read into memory (PDFs can be huge).
    Take(&'a Path),
    /// A file to take, already read ([crate::import]).
    Staged(&'a Path, &'a crate::import::Staged),
}

pub struct Store {
    pub(crate) conn: Connection,
    pub(crate) root: PathBuf,
    /// Where `content/` (downloaded chapters) lives: `root`, or the SD card (Settings › Downloads › Save to,
    /// Figma 7.50). Kept in `root/content-dir`, outside the database, so a restore doesn't move it.
    pub(crate) content_base: PathBuf,
    /// The Booktale folder the person picked (Downloads, Backups, Local, Logs); `None` keeps them private.
    pub(crate) folder: Option<std::sync::Arc<dyn crate::folder::Folder>>,
    /// Set when a corrupt database was moved aside on open; the UI tells the user.
    pub quarantined: Option<PathBuf>,
}

/// Bring the schema up to date (also after a restore from an older backup).
pub(crate) fn migrate(conn: &Connection) -> Result<()> {
    let version: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    for (i, sql) in MIGRATIONS.iter().enumerate().skip(version as usize) {
        let tx = conn.unchecked_transaction()?;
        tx.execute_batch(sql)?;
        tx.pragma_update(None, "user_version", i as i64 + 1)?;
        tx.commit()?;
    }
    Ok(())
}

/// Schema version this build writes; a backup from a newer one can't be restored.
pub(crate) const SCHEMA_VERSION: usize = MIGRATIONS.len();

pub fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs() as i64)
}

/// SQLite says the file itself is broken, not that it couldn't get at it.
fn damaged(e: &Error) -> bool {
    matches!(e, Error::Db(e) if matches!(e.sqlite_error_code(), Some(ErrorCode::DatabaseCorrupt | ErrorCode::NotADatabase)))
}

fn copy_dir(from: &Path, to: &Path) -> Result<()> {
    fs::create_dir_all(to)?;
    let Ok(entries) = fs::read_dir(from) else { return Ok(()) };
    for e in entries {
        let e = e?;
        if e.file_type()?.is_dir() {
            copy_dir(&e.path(), &to.join(e.file_name()))?;
        } else {
            fs::copy(e.path(), to.join(e.file_name()))?;
        }
    }
    Ok(())
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// A book that is in the library without its file: [Store::missing_books].
#[derive(Debug, Clone, PartialEq)]
pub struct MissingBook {
    pub id: i64,
    /// The start of its file's SHA-256, as in `book_key`.
    pub key: String,
    pub file_name: String,
}

impl Store {
    /// Open (or create) the store in `root`. A damaged database is renamed to `booktale.sqlite.corrupt-<time>`
    /// and a fresh one is created instead of crashing. Any other failure (busy, no room) is an error: the
    /// reader's library stays where it is.
    pub fn open(root: impl Into<PathBuf>) -> Result<Store> {
        // The app and its workers may open it in the same moment; one creates and migrates it, the next finds it done.
        static ONE: Mutex<()> = Mutex::new(());
        let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
        let root = root.into();
        fs::create_dir_all(root.join("db"))?;
        fs::create_dir_all(root.join("tmp"))?;
        let db_path = root.join("db/booktale.sqlite");
        let (conn, quarantined) = match Self::connect(&db_path) {
            Ok(c) => (c, None),
            Err(e) if damaged(&e) && db_path.exists() => {
                let aside = db_path.with_extension(format!("sqlite.corrupt-{}", now()));
                fs::rename(&db_path, &aside)?;
                for ext in ["sqlite-wal", "sqlite-shm"] {
                    let _ = fs::remove_file(db_path.with_extension(ext));
                }
                (Self::connect(&db_path)?, Some(aside))
            }
            Err(e) => return Err(e),
        };
        // A card that's gone falls back to the phone: its chapters read as not downloaded and are fetched again.
        let content_base = fs::read_to_string(root.join("content-dir"))
            .ok()
            .map(PathBuf::from)
            .filter(|p| p.is_dir())
            .unwrap_or_else(|| root.clone());
        // Backups lived in `backups/` before the Booktale folder layout.
        if root.join("backups").is_dir() && !root.join("Backups").exists() {
            let _ = fs::rename(root.join("backups"), root.join("Backups"));
        }
        // Books half read when the app was closed; nothing in use is a day old.
        for e in fs::read_dir(root.join("tmp")).into_iter().flatten().flatten() {
            let old = e.metadata().and_then(|m| m.modified()).ok().and_then(|t| t.elapsed().ok()).is_some_and(|d| d.as_secs() > 86_400);
            if old {
                let _ = if e.path().is_dir() { fs::remove_dir_all(e.path()) } else { fs::remove_file(e.path()) };
            }
        }
        Ok(Store { conn, root, content_base, folder: None, quarantined })
    }

    fn connect(path: &Path) -> Result<Connection> {
        let conn = Connection::open(path)?;
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "synchronous", "NORMAL")?;
        conn.pragma_update(None, "foreign_keys", true)?;
        let check: String = conn.query_row("PRAGMA quick_check", [], |r| r.get(0))?;
        if check != "ok" {
            return Err(Error::Db(rusqlite::Error::SqliteFailure(ffi::Error::new(ffi::SQLITE_CORRUPT), Some(check))));
        }
        migrate(&conn)?;
        Ok(conn)
    }

    /// Write `bytes` to `rel` via `tmp/` + rename, so a killed process never leaves a half file.
    pub(crate) fn write_atomic(&self, rel: &str, bytes: &[u8]) -> Result<()> {
        if self.in_folder(rel) {
            return self.write_shared(rel, bytes);
        }
        static N: AtomicU64 = AtomicU64::new(0);
        let tmp = self.root.join("tmp").join(format!("{}-{}", std::process::id(), N.fetch_add(1, Ordering::Relaxed)));
        let mut f = fs::File::create(&tmp)?;
        f.write_all(bytes)?;
        f.sync_all()?;
        let dest = self.path(rel);
        fs::create_dir_all(dest.parent().unwrap())?;
        if fs::rename(&tmp, &dest).is_err() {
            // Another filesystem (the SD card): copy beside the file, then rename there.
            let near = dest.with_extension("part");
            fs::copy(&tmp, &near)?;
            fs::remove_file(&tmp)?;
            fs::rename(near, dest)?;
        }
        Ok(())
    }

    /// Absolute path of a stored relative path (covers, book files, chapter content).
    pub fn path(&self, rel: &str) -> PathBuf {
        let downloads = ["content", "Downloads"].iter().any(|t| rel == *t || rel.starts_with(&format!("{t}/")));
        if downloads { self.content_base.join(rel) } else { self.root.join(rel) }
    }

    /// Where downloaded chapters are saved; `None` = the phone (app folder).
    pub fn content_dir(&self) -> Option<PathBuf> {
        (self.content_base != self.root).then(|| self.content_base.clone())
    }

    /// Move downloaded chapters to `dir` (`None`: back to the phone). Copies, then removes the old copies, so
    /// a failed copy leaves everything where it was.
    pub fn set_content_dir(&mut self, dir: Option<PathBuf>) -> Result<()> {
        let to = dir.unwrap_or_else(|| self.root.clone());
        if to == self.content_base {
            return Ok(());
        }
        let from = self.path("content");
        copy_dir(&from, &to.join("content"))?;
        let downloads = (self.folder.is_none()).then(|| self.path("Downloads"));
        if let Some(d) = &downloads {
            copy_dir(d, &to.join("Downloads"))?;
        }
        if to == self.root {
            let _ = fs::remove_file(self.root.join("content-dir"));
        } else {
            fs::write(self.root.join("content-dir"), to.to_string_lossy().as_bytes())?;
        }
        self.content_base = to;
        let _ = fs::remove_dir_all(from);
        if let Some(d) = downloads {
            let _ = fs::remove_dir_all(d);
        }
        Ok(())
    }

    /// Import a book file (EPUB or TXT) into the library.
    pub fn import_path(&mut self, path: &Path) -> Result<i64> {
        let name = path.file_name().map_or("book".into(), |n| n.to_string_lossy().into_owned());
        self.import_bytes(&name, &fs::read(path)?)
    }

    /// Import book bytes (Android pickers give content, not paths). EPUB is recognised by its
    /// zip signature, anything else is read as TXT. `file_name` is the fallback title.
    /// Importing the same bytes again returns the existing book; a removed book comes back on the same
    /// rows, so its notes, bookmarks, shelves and reading progress return with it.
    pub fn import_bytes(&mut self, file_name: &str, bytes: &[u8]) -> Result<i64> {
        let sha = file_sha(bytes);
        if let Some(id) = self.has_file(&sha)? {
            return Ok(id);
        }
        self.import_read(file_name, &sha, bytes, read_book(bytes)?)
    }

    /// The person's own books whose file isn't on this device, as after restoring a backup on a new phone.
    pub fn missing_books(&self) -> Result<Vec<MissingBook>> {
        // A PDF is its file; any other book is its chapters' text.
        let mut st = self.conn.prepare(
            "SELECT b.id, b.book_key, coalesce(b.file_rel_path, ''), p.book_id IS NOT NULL,
                    EXISTS (SELECT 1 FROM chapters c WHERE c.book_id = b.id AND c.content_rel_path IS NULL)
             FROM books b LEFT JOIN pdf_books p ON p.book_id = b.id
             WHERE b.book_key LIKE 'local:%' AND b.in_library = 1 ORDER BY b.id",
        )?;
        let rows = st.query_map([], |r| Ok((r.get(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?, r.get(3)?, r.get(4)?)))?;
        let mut out = Vec::new();
        for row in rows {
            let (id, key, rel, pdf, no_text): (i64, String, String, bool, bool) = row?;
            if if pdf { rel.is_empty() || !self.path(&rel).exists() } else { no_text } {
                out.push(MissingBook { id, key: key["local:".len()..].into(), file_name: rel.rsplit('/').next().unwrap_or_default().into() });
            }
        }
        Ok(out)
    }

    /// The start of the SHA-256 of every book of the person's own in the library, with its file.
    pub(crate) fn own_keys(&self) -> Result<std::collections::HashSet<String>> {
        let mut st = self.conn.prepare("SELECT substr(book_key, 7) FROM books WHERE book_key LIKE 'local:%' AND in_library = 1")?;
        let mut keys = st.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<std::collections::HashSet<String>>>()?;
        for m in self.missing_books()? {
            keys.remove(&m.key);
        }
        Ok(keys)
    }

    fn file_missing(&self, book_id: i64) -> Result<bool> {
        Ok(self.missing_books()?.iter().any(|m| m.id == book_id))
    }

    /// The library's book made from this file, by its SHA-256. `None` too when the book is there without its file
    /// ([Store::missing_books]): adding the file fills it in.
    pub fn has_file(&self, sha: &str) -> Result<Option<i64>> {
        let key = format!("local:{}", &sha[..16]);
        let id: Option<i64> = self.conn.query_row("SELECT id FROM books WHERE book_key = ?1 AND in_library", [&key], |r| r.get(0)).optional()?;
        Ok(match id {
            Some(id) if self.file_missing(id)? => None,
            id => id,
        })
    }

    /// Add a file already read with [read_book].
    pub fn import_read(&mut self, file_name: &str, sha: &str, bytes: &[u8], book: formats::ParsedBook) -> Result<i64> {
        self.import_with(file_name, sha, &FileSource::Bytes(bytes), book)
    }

    pub(crate) fn import_with(&mut self, file_name: &str, sha: &str, source: &FileSource, book: formats::ParsedBook) -> Result<i64> {
        let key = format!("local:{}", &sha[..16]);
        let existing: Option<(i64, bool)> =
            self.conn.query_row("SELECT id, in_library FROM books WHERE book_key = ?1", [&key], |r| Ok((r.get(0)?, r.get(1)?))).optional()?;
        // Restored on a new phone without its file: the same book gets its text back, and keeps everything else.
        let refill = match existing {
            Some((id, true)) if !self.file_missing(id)? => return Ok(id),
            Some((_, here)) => here,
            None => false,
        };
        // Keep only the last path part so a crafted name can't write outside books/<id>/.
        let file_name = Path::new(file_name).file_name().map_or("book".into(), |n| n.to_string_lossy().into_owned());
        let name_title = Path::new(&file_name).file_stem().map_or("Untitled".into(), |s| s.to_string_lossy().replace(['_', '-'], " "));
        let (images, chapters) = (book.images, book.chapters);
        if chapters.is_empty() {
            return Err(Error::Empty);
        }
        // Splitting a text file by hand (Find Chapters) isn't remembered; other chapters would lose the places in them.
        if let (true, Some((id, _))) = (refill, existing)
            && file_name.to_ascii_lowercase().ends_with(".txt")
            && !self.chapters(id)?.iter().map(|c| (c.title.as_str(), i64::from(c.word_count))).eq(chapters.iter().map(|c| (c.title.as_str(), i64::from(c.word_count))))
        {
            return Err(Error::Invalid("This file was split into chapters another way. Remove the book, then add it again.".into()));
        }
        let title = book.title.unwrap_or(name_title);
        let t = now();

        // ponytail: files are written inside the transaction; a crash leaves orphan files, never dangling rows.
        if let Some((id, false)) = existing {
            self.reset_local_meta(id)?;
        }
        let tx = self.conn.unchecked_transaction()?;
        let book_id = if let Some((id, _)) = existing {
            if refill {
                tx.execute("UPDATE books SET updated_at = ?2, total_chapters = ?3 WHERE id = ?1", params![id, t, chapters.len() as i64])?;
            } else {
                tx.execute(
                    "UPDATE books SET in_library = 1, hidden_at = NULL, added_at = ?2, updated_at = ?2, total_chapters = ?3 WHERE id = ?1",
                    params![id, t, chapters.len() as i64],
                )?;
            }
            // Cut another way this time (Find Chapters): chapters past the new end go.
            tx.execute("DELETE FROM chapters WHERE book_id = ?1 AND chapter_index >= ?2", params![id, chapters.len() as i64])?;
            id
        } else {
            tx.execute(
                "INSERT INTO books(book_key, title, author, total_chapters, added_at, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?5)",
                params![key, title, book.author, chapters.len() as i64, t],
            )?;
            tx.last_insert_rowid()
        };
        // ponytail: cover stored as-is; Flutter decodes it at display size. Resized webp (spec §7.4) comes with the image lane.
        if let Some((img, ext)) = book.cover {
            let rel = format!("covers/{book_id}.{ext}");
            self.write_atomic(&rel, &img)?;
            tx.execute("UPDATE books SET cover_rel_path = ?1 WHERE id = ?2", params![rel, book_id])?;
        }
        for (name, img) in &images {
            self.write_atomic(&format!("content/{book_id}/{name}"), img)?;
        }
        if let FileSource::Staged(_, staged) = source {
            for name in &staged.pictures {
                self.take_file(&staged.picture(name), &format!("content/{book_id}/{name}"))?;
            }
        }
        let file_rel = format!("books/{book_id}/{file_name}");
        match source {
            FileSource::Bytes(b) => self.write_atomic(&file_rel, b)?,
            FileSource::Take(from) | FileSource::Staged(from, _) => self.take_file(from, &file_rel)?,
        }
        tx.execute("UPDATE books SET file_rel_path = ?1 WHERE id = ?2", params![file_rel, book_id])?;
        for (i, ch) in chapters.into_iter().enumerate() {
            // Same bytes = same chapters, so a returning book reuses its chapter rows (marks point at them).
            let chapter_id: i64 = tx.query_row(
                "INSERT INTO chapters(book_id, chapter_index, title, word_count) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(book_id, chapter_index) DO UPDATE SET title = excluded.title RETURNING id",
                params![book_id, i as i64, ch.title, ch.word_count],
                |r| r.get(0),
            )?;
            // A PDF's text comes later (Store::set_pdf_text): a long contents list must not write a file each.
            match source {
                FileSource::Bytes(_) => self.write_chapter(&tx, book_id, chapter_id, ch.blocks, t)?,
                FileSource::Staged(_, staged) => {
                    let rel = format!("content/{book_id}/{chapter_id}.zst");
                    self.take_file(&staged.chapter(i), &rel)?;
                    let (sha, size) = &staged.chapters[i];
                    set_content(&tx, chapter_id, &rel, sha, *size as i64, t)?;
                }
                FileSource::Take(_) => {}
            }
        }
        tx.commit()?;
        if !refill && file_name.to_ascii_lowercase().ends_with(".epub") {
            let genres = fs::File::open(self.path(&file_rel)).map(formats::epub_genres).unwrap_or_default();
            self.set_file_genres(book_id, &genres)?;
        }
        Ok(book_id)
    }

    /// Save a local book's chapter text and point its row at it.
    pub(crate) fn write_chapter(&self, conn: &Connection, book_id: i64, chapter_id: i64, blocks: Vec<ReaderBlock>, t: i64) -> Result<()> {
        let rel = format!("content/{book_id}/{chapter_id}.zst");
        let json = serde_json::to_vec(&ChapterDoc { v: 1, blocks })?;
        let zst = zstd::encode_all(&json[..], 3)?;
        self.write_atomic(&rel, &zst)?;
        set_content(conn, chapter_id, &rel, &hex(&Sha256::digest(&zst)), zst.len() as i64, t)
    }

    /// Move `from` to `rel`; across filesystems it is copied, then removed.
    fn take_file(&self, from: &Path, rel: &str) -> Result<()> {
        let dest = self.path(rel);
        fs::create_dir_all(dest.parent().unwrap())?;
        if fs::rename(from, &dest).is_err() {
            let near = dest.with_extension("part");
            fs::copy(from, &near)?;
            fs::rename(near, dest)?;
            let _ = fs::remove_file(from);
        }
        Ok(())
    }

    pub fn chapters(&self, book_id: i64) -> Result<Vec<Chapter>> {
        let mut st = self.conn.prepare(
            "SELECT id, book_id, chapter_index, title, word_count, is_read, content_rel_path IS NOT NULL, bookmarked,
                    COALESCE(first_seen_at, fetched_at), remote_url
             FROM chapters WHERE book_id = ?1 ORDER BY chapter_index",
        )?;
        let rows = st.query_map([book_id], |r| {
            Ok(Chapter {
                id: r.get(0)?,
                book_id: r.get(1)?,
                chapter_index: r.get(2)?,
                title: r.get(3)?,
                word_count: r.get(4)?,
                is_read: r.get(5)?,
                downloaded: r.get(6)?,
                bookmarked: r.get(7)?,
                date: r.get(8)?,
                url: r.get(9)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Bookmark or unbookmark chapters (Figma 2.21, 2.22).
    pub fn set_chapters_bookmarked(&self, ids: &[i64], on: bool) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        for id in ids {
            tx.execute("UPDATE chapters SET bookmarked = ?2 WHERE id = ?1", params![id, on])?;
        }
        tx.commit()?;
        Ok(())
    }

    pub fn chapter_title(&self, chapter_id: i64) -> Result<String> {
        Ok(self.conn.query_row("SELECT title FROM chapters WHERE id = ?1", [chapter_id], |r| r.get(0))?)
    }

    /// The chapter's blocks from its zstd file. `NotFound` if the chapter has no stored content.
    pub fn chapter_blocks(&self, chapter_id: i64) -> Result<Vec<ReaderBlock>> {
        let rel: Option<String> = self
            .conn
            .query_row("SELECT content_rel_path FROM chapters WHERE id = ?1", [chapter_id], |r| r.get(0))
            .optional()?
            .flatten();
        let rel = rel.ok_or(Error::NotFound)?;
        let json = zstd::decode_all(&self.read_rel(&rel)?[..])?;
        let mut blocks = serde_json::from_slice::<ChapterDoc>(&json)?.blocks;
        let dir = rel.rsplit_once('/').map_or("", |(d, _)| d);
        for b in &mut blocks {
            if let ReaderBlock::Image { path } = b {
                *path = self.picture_path(&format!("{dir}/{path}")).display().to_string();
            }
        }
        Ok(blocks)
    }

    /// Save where the reader is. (The stored `furthest_chapter_index` is legacy: [Store::progress] and unread counts
    /// use read marks instead, so an opened-but-unread chapter doesn't count.)
    pub fn save_progress(&self, book_id: i64, chapter_id: i64, paragraph_index: u32, char_offset: u32, fraction: f64) -> Result<()> {
        let t = now();
        let n = self.conn.execute(
            "INSERT INTO reading_progress(book_id, chapter_id, furthest_chapter_index, paragraph_index, char_offset, fraction, updated_at)
             SELECT ?1, id, chapter_index, ?3, ?4, ?5, ?6 FROM chapters WHERE id = ?2 AND book_id = ?1
             ON CONFLICT(book_id) DO UPDATE SET chapter_id = excluded.chapter_id,
                 furthest_chapter_index = max(furthest_chapter_index, excluded.furthest_chapter_index),
                 paragraph_index = excluded.paragraph_index, char_offset = excluded.char_offset,
                 fraction = excluded.fraction, updated_at = excluded.updated_at",
            params![book_id, chapter_id, paragraph_index, char_offset, fraction, t],
        )?;
        if n == 0 {
            return Err(Error::NotFound);
        }
        // Pause History (Figma 4.25): the place is still saved, the read isn't listed.
        if !self.history_paused()? {
            self.conn.execute("UPDATE books SET last_read_at = ?1 WHERE id = ?2", params![t, book_id])?;
        }
        Ok(())
    }

    pub fn progress(&self, book_id: i64) -> Result<Option<Progress>> {
        Ok(self
            .conn
            .query_row(
                "SELECT chapter_id, coalesce((SELECT max(chapter_index) FROM chapters WHERE book_id = ?1 AND is_read = 1), 0),
                        paragraph_index, char_offset, fraction FROM reading_progress WHERE book_id = ?1",
                [book_id],
                |r| {
                    Ok(Progress {
                        chapter_id: r.get(0)?,
                        furthest_chapter_index: r.get(1)?,
                        paragraph_index: r.get(2)?,
                        char_offset: r.get(3)?,
                        fraction: r.get(4)?,
                    })
                },
            )
            .optional()?)
    }

    #[cfg(test)]
    fn prose_in_db(&self, needle: &str) -> bool {
        let dump: String = self
            .conn
            .query_row("SELECT group_concat(coalesce(title,'') || coalesce(synopsis,''), '|') FROM books", [], |r| r.get(0))
            .unwrap_or_default();
        dump.contains(needle)
    }
}

fn set_content(conn: &Connection, chapter_id: i64, rel: &str, sha: &str, size: i64, t: i64) -> Result<()> {
    conn.execute(
        "UPDATE chapters SET content_rel_path = ?1, content_sha256 = ?2, byte_size = ?3, fetched_at = ?4 WHERE id = ?5",
        params![rel, sha, size, t, chapter_id],
    )?;
    Ok(())
}

/// What a book file is known by.
pub fn file_sha(bytes: &[u8]) -> String {
    hex(&Sha256::digest(bytes))
}

/// Read an EPUB or TXT file in memory (tests and small files; [crate::import::read_file] takes every kind from disk).
pub fn read_book(bytes: &[u8]) -> Result<formats::ParsedBook> {
    if bytes.starts_with(b"%PDF-") {
        return Err(Error::Format("PDFs are added through import_pdf".into()));
    }
    Ok(with_pictures(if bytes.starts_with(b"PK\x03\x04") {
        formats::parse_epub(bytes).map_err(|e| Error::Format(e.to_string()))?
    } else {
        formats::ParsedBook { title: None, author: None, language: None, cover: None, images: Vec::new(), chapters: formats::parse_txt(bytes) }
    }))
}

fn with_pictures(mut book: formats::ParsedBook) -> formats::ParsedBook {
    book.chapters = fetch_txt_images(book.chapters, &mut book.images);
    // Smaller bytes under the same name: the reader decodes by content, not extension.
    crate::picture::shrink_all(&mut book.images);
    book
}

/// Pictures a TXT file links to (see `formats::txt_paragraphs`): fetched now so the book reads offline, kept as
/// `img/<hash>.<ext>` in `images`. A link that can't be fetched, or a local path (pickers hand over the file alone),
/// drops its block. EPUB pictures are already in `images` and stay as they are.
// ponytail: fetched one by one during import; a progress row if TXT files with many pictures turn up.
pub(crate) fn fetch_txt_images(chapters: Vec<formats::ParsedChapter>, images: &mut Vec<(String, Vec<u8>)>) -> Vec<formats::ParsedChapter> {
    let known: std::collections::HashSet<String> = images.iter().map(|(n, _)| n.clone()).collect();
    chapters
        .into_iter()
        .map(|mut ch| {
            ch.blocks.retain_mut(|b| {
                let ReaderBlock::Image { path } = b else { return true };
                if known.contains(path.as_str()) {
                    return true;
                }
                if !path.starts_with("http://") && !path.starts_with("https://") {
                    return false;
                }
                let Ok(bytes) = crate::net::get_bytes(path, crate::net::DEFAULT_USER_AGENT) else { return false };
                let Some(ext) = image::guess_format(&bytes).ok().and_then(|f| f.extensions_str().first().copied()) else {
                    return false;
                };
                let name = format!("img/{}.{ext}", &hex(&Sha256::digest(&bytes))[..16]);
                if !images.iter().any(|(n, _)| *n == name) {
                    images.push((name.clone(), bytes));
                }
                *path = name;
                true
            });
            ch
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::library::Visibility;

    const NOVEL: &str = "Chapter 1\n\nThe quick brown fox jumps.\n\nChapter 2\n\nআমি বাংলায় গান গাই।\n\nChapter 3\n\nThe end.";

    fn setup() -> (tempfile::TempDir, Store, PathBuf) {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("my_novel.txt");
        fs::write(&file, NOVEL).unwrap();
        let store = Store::open(dir.path().join("data")).unwrap();
        (dir, store, file)
    }

    #[test]
    fn unread_count_with_and_without_gaps() {
        let (_dir, mut store, file) = setup();
        let id = store.import_path(&file).unwrap(); // chapters 0..2
        let unread = |s: &Store| s.book(id).unwrap().unwrap().unread;
        let rows = |s: &Store| {
            s.conn.query_row("SELECT chapter_rows FROM books WHERE id = ?1", [id], |r| r.get::<_, i64>(0)).unwrap()
        };
        assert_eq!((unread(&store), rows(&store)), (3, 3));
        let ch = store.chapters(id).unwrap();
        store.set_chapters_read(&[ch[1].id], true).unwrap();
        assert_eq!(unread(&store), 1, "only what comes after the furthest read chapter");
        // A gap (a later page of a list fetched first): counted, not subtracted.
        store.conn.execute("INSERT INTO chapters(book_id, chapter_index, title) VALUES (?1, 9, 'x')", [id]).unwrap();
        assert_eq!((unread(&store), rows(&store)), (2, 4));
        store.conn.execute("DELETE FROM chapters WHERE book_id = ?1 AND chapter_index = 9", [id]).unwrap();
        assert_eq!((unread(&store), rows(&store)), (1, 3));
        store.conn.execute("INSERT OR IGNORE INTO chapters(book_id, chapter_index, title) VALUES (?1, 0, 'd')", [id]).unwrap();
        assert_eq!(rows(&store), 3, "an ignored insert isn't counted");
    }

    #[test]
    fn what_a_closed_app_left_half_done_goes() {
        let (dir, store, _) = setup();
        let tmp = store.path("tmp");
        drop(store);
        let old = std::time::SystemTime::now() - std::time::Duration::from_secs(2 * 86_400);
        fs::create_dir_all(tmp.join("book-1-2/c")).unwrap();
        fs::write(tmp.join("found-1-2"), "x").unwrap();
        fs::write(tmp.join("found-1-3"), "being copied now").unwrap();
        for f in ["book-1-2", "found-1-2"] {
            fs::File::open(tmp.join(f)).unwrap().set_modified(old).unwrap();
        }
        let _s = Store::open(dir.path().join("data")).unwrap();
        let left: Vec<_> = fs::read_dir(&tmp).unwrap().map(|e| e.unwrap().file_name()).collect();
        assert_eq!(left, ["found-1-3"]);
    }

    /// The library as it is on a new phone: everything but the files.
    fn on_a_new_phone(s: &Store, dir: &Path) -> Store {
        let b = s.backup_now().unwrap();
        let mut new = Store::open(dir.join("new")).unwrap();
        new.restore_backup(&b.path).unwrap();
        new
    }

    #[test]
    fn a_restored_book_takes_its_file_back() {
        let (dir, mut store, _) = setup();
        let bytes = crate::formats::epub_tests::sample_epub3();
        let sha = file_sha(&bytes);
        let id = store.import_bytes("a.epub", &bytes).unwrap();
        assert!(store.missing_books().unwrap().is_empty());
        let ch = store.chapters(id).unwrap()[1].id;
        store.save_progress(id, ch, 1, 0, 0.5).unwrap();
        store.set_chapters_bookmarked(&[ch], true).unwrap();
        store.conn.execute("UPDATE books SET added_at = 77, hidden_at = 88, title = 'Mine' WHERE id = ?1", [id]).unwrap();

        let mut new = on_a_new_phone(&store, dir.path());
        assert!(new.chapter_blocks(ch).is_err(), "nothing to read yet");
        let missing = new.missing_books().unwrap();
        assert_eq!(missing, [MissingBook { id, key: sha[..16].into(), file_name: "a.epub".into() }]);
        assert_eq!(new.has_file(&sha).unwrap(), None, "so adding it goes on");

        assert_eq!(new.import_bytes("renamed.epub", &bytes).unwrap(), id, "the same book");
        assert!(new.missing_books().unwrap().is_empty());
        assert_eq!(new.has_file(&sha).unwrap(), Some(id));
        assert!(!new.chapter_blocks(ch).unwrap().is_empty());
        let at = new.progress(id).unwrap().unwrap();
        assert_eq!((at.chapter_id, at.paragraph_index), (ch, 1), "the place is kept");
        assert!(new.chapters(id).unwrap()[1].bookmarked);
        let row: (i64, i64, String) =
            new.conn.query_row("SELECT added_at, hidden_at, title FROM books WHERE id = ?1", [id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?))).unwrap();
        assert_eq!(row, (77, 88, "Mine".into()), "its details and where it was are the person's");
        assert_eq!(new.conn.query_row("SELECT count(*) FROM books", [], |r| r.get::<_, i64>(0)).unwrap(), 1);
    }

    #[test]
    fn a_text_file_cut_another_way_is_not_filled_in() {
        let (dir, mut store, _) = setup();
        let sha = file_sha(NOVEL.as_bytes());
        let cut = formats::parse_txt_with(NOVEL.as_bytes(), formats::TxtSplit::Whole, None).chapters;
        let id = store.import_read("n.txt", &sha, NOVEL.as_bytes(), crate::import::txt_book(None, cut)).unwrap();
        assert_eq!(store.chapters(id).unwrap().len(), 1);
        let mut new = on_a_new_phone(&store, dir.path());
        let e = new.import_bytes("n.txt", NOVEL.as_bytes()).unwrap_err();
        assert!(e.to_string().contains("split into chapters another way"), "{e}");
        assert_eq!(new.chapters(id).unwrap().len(), 1, "its chapters are left alone");
        assert_eq!(new.missing_books().unwrap().len(), 1);
    }

    #[test]
    fn a_text_file_cut_into_as_many_but_other_chapters_is_not_filled_in() {
        let (dir, mut store, _) = setup();
        let sha = file_sha(NOVEL.as_bytes());
        // Three chapters as the headings give, but at other places.
        let cut = formats::parse_txt_with(NOVEL.as_bytes(), formats::TxtSplit::Lines(4), None).chapters;
        assert_eq!(cut.len(), formats::parse_txt(NOVEL.as_bytes()).len(), "the case this is about");
        let id = store.import_read("n.txt", &sha, NOVEL.as_bytes(), crate::import::txt_book(None, cut)).unwrap();
        let mut new = on_a_new_phone(&store, dir.path());
        assert!(new.import_bytes("n.txt", NOVEL.as_bytes()).is_err());
        assert_eq!(new.chapters(id).unwrap(), store.chapters(id).unwrap().into_iter().map(|c| Chapter { downloaded: false, date: None, ..c }).collect::<Vec<_>>());

        // Cut the automatic way, it is filled in.
        let (dir, mut store, _) = setup();
        store.import_bytes("n.txt", NOVEL.as_bytes()).unwrap();
        let mut new = on_a_new_phone(&store, dir.path());
        new.import_bytes("n.txt", NOVEL.as_bytes()).unwrap();
        assert!(new.missing_books().unwrap().is_empty());
    }

    #[test]
    fn web_novels_are_never_missing_a_file() {
        let (_dir, store, _) = setup();
        store.conn.execute("INSERT INTO books(book_key, title, source_id, in_library, added_at, updated_at) VALUES ('x:1', 'W', 'x', 1, 1, 1)", []).unwrap();
        store.conn.execute("INSERT INTO chapters(book_id, chapter_index, title) VALUES (1, 0, 'a')", []).unwrap();
        assert!(store.missing_books().unwrap().is_empty());
    }

    #[test]
    fn mark_read_remove_and_add_back() {
        let (_dir, mut store, file) = setup();
        let id = store.import_path(&file).unwrap();
        let ch = store.chapters(id).unwrap();
        let book = |s: &Store| s.books(Visibility::ExcludeHidden, None).unwrap().into_iter().find(|b| b.id == id);
        store.save_progress(id, ch[1].id, 2, 0, 0.5).unwrap();

        let changed = store.mark_books_read(&[id], true).unwrap();
        assert_eq!(book(&store).unwrap().unread, 0);
        store.set_chapters_read(&changed, false).unwrap(); // Undo
        assert_eq!(book(&store).unwrap().unread, ch.len() as u32, "only opened, nothing read before");
        store.mark_books_read(&[id], true).unwrap();
        store.mark_books_read(&[id], false).unwrap();
        assert_eq!(store.progress(id).unwrap().unwrap().furthest_chapter_index, 0, "a book marked unread still opens");
        assert_eq!(book(&store).unwrap().unread, ch.len() as u32);
        assert_eq!(book(&store).unwrap().current_chapter_index, Some(1), "position kept");

        store.remove_books(&[id]).unwrap();
        assert!(book(&store).is_none());
        store.restore_books(&[id]).unwrap(); // Undo
        assert!(book(&store).is_some());
        store.remove_books(&[id]).unwrap();
        assert!(store.path(&format!("content/{id}")).exists(), "text kept until the next launch");
        store.purge_removed().unwrap();
        assert!(!store.path(&format!("content/{id}")).exists());

        // Same file again: same book and chapter rows, progress back, text readable.
        assert_eq!(store.import_path(&file).unwrap(), id);
        let back = book(&store).unwrap();
        assert_eq!((back.current_chapter_index, back.downloaded), (Some(1), true));
        assert_eq!(store.chapters(id).unwrap()[1].id, ch[1].id);
        assert!(!store.chapter_blocks(ch[1].id).unwrap().is_empty());
    }

    #[test]
    fn chapters_move_to_the_sd_card_and_back() {
        let (dir, mut store, file) = setup();
        let id = store.import_path(&file).unwrap();
        let ch = store.chapters(id).unwrap();
        let card = dir.path().join("card");
        fs::create_dir_all(&card).unwrap();

        store.set_content_dir(Some(card.clone())).unwrap();
        assert_eq!(store.content_dir(), Some(card.clone()));
        assert!(card.join(format!("content/{id}")).is_dir(), "moved to the card");
        assert!(!store.root.join(format!("content/{id}")).exists(), "and gone from the phone");
        assert!(!store.chapter_blocks(ch[1].id).unwrap().is_empty());
        drop(store);
        let mut store = Store::open(dir.path().join("data")).unwrap();
        assert_eq!(store.content_dir(), Some(card.clone()), "kept across launches");
        assert!(!store.chapter_blocks(ch[2].id).unwrap().is_empty());

        store.set_content_dir(None).unwrap();
        assert_eq!(store.content_dir(), None);
        assert!(!store.chapter_blocks(ch[1].id).unwrap().is_empty());
        assert!(!card.join("content").exists());

        // A card that's gone: back to the phone.
        store.set_content_dir(Some(card.clone())).unwrap();
        drop(store);
        fs::remove_dir_all(&card).unwrap();
        assert_eq!(Store::open(dir.path().join("data")).unwrap().content_dir(), None);
    }

    #[test]
    fn import_list_and_read_back() {
        let (_dir, mut store, file) = setup();
        let id = store.import_path(&file).unwrap();
        assert_eq!(store.import_path(&file).unwrap(), id, "same bytes, same book");

        let books = store.books(Visibility::ExcludeHidden, None).unwrap();
        assert_eq!(books.len(), 1);
        assert_eq!(books[0].title, "my novel");
        assert_eq!(books[0].total_chapters, 3);
        assert_eq!(books[0].current_chapter_index, None);
        assert!(books[0].book_key.starts_with("local:"));

        let chapters = store.chapters(id).unwrap();
        assert_eq!(chapters.iter().map(|c| c.title.as_str()).collect::<Vec<_>>(), ["Chapter 1", "Chapter 2", "Chapter 3"]);
        let blocks = store.chapter_blocks(chapters[1].id).unwrap();
        assert!(matches!(&blocks[1], ReaderBlock::Paragraph { text, .. } if text == "আমি বাংলায় গান গাই।"));

        assert!(!store.prose_in_db("quick brown fox"), "prose stays out of SQLite");
        assert!(store.root.join(format!("books/{id}/my_novel.txt")).exists());
        assert_eq!(fs::read_dir(store.root.join("tmp")).unwrap().count(), 0, "no leftover temp files");
    }

    #[test]
    fn chapters_finished_before_the_fix_become_read() {
        let (_dir, mut store, file) = setup();
        let id = store.import_path(&file).unwrap();
        let ch = store.chapters(id).unwrap();
        store.record_chapter_read(ch[0].id, 0).unwrap(); // as the reader did: counted, not marked
        store.conn.pragma_update(None, "user_version", SCHEMA_VERSION as i64 - 1).unwrap();
        migrate(&store.conn).unwrap();
        let ch = store.chapters(id).unwrap();
        assert!(ch[0].is_read && ch[1..].iter().all(|c| !c.is_read));
    }

    #[test]
    fn progress_keeps_furthest_chapter() {
        let (_dir, mut store, file) = setup();
        let id = store.import_path(&file).unwrap();
        let ch = store.chapters(id).unwrap();
        assert_eq!(store.progress(id).unwrap(), None);
        let b = &store.books(Visibility::ExcludeHidden, None).unwrap()[0];
        assert_eq!((b.unread, b.downloaded), (ch.len() as u32, true));

        // Opening chapter 3 by mistake isn't reading it: nothing moves.
        store.save_progress(id, ch[2].id, 1, 0, 0.9).unwrap();
        assert_eq!(store.progress(id).unwrap().unwrap().furthest_chapter_index, 0);
        assert_eq!(store.books(Visibility::ExcludeHidden, None).unwrap()[0].unread, ch.len() as u32);
        // Reading chapters 1–3 to the end does; re-opening chapter 1 afterwards doesn't pull it back.
        store.set_chapters_read(&ch[..3].iter().map(|c| c.id).collect::<Vec<_>>(), true).unwrap();
        store.save_progress(id, ch[0].id, 1, 5, 0.1).unwrap(); // re-reading chapter 1
        let p = store.progress(id).unwrap().unwrap();
        assert_eq!((p.chapter_id, p.furthest_chapter_index, p.char_offset), (ch[0].id, 2, 5));
        assert!(store.books(Visibility::ExcludeHidden, None).unwrap()[0].last_read_at.is_some());
        assert_eq!(store.books(Visibility::ExcludeHidden, None).unwrap()[0].current_chapter_index, Some(0));
        assert_eq!(store.books(Visibility::ExcludeHidden, None).unwrap()[0].unread, ch.len() as u32 - 3);

        assert!(matches!(store.save_progress(id, 9999, 0, 0, 0.0), Err(Error::NotFound)));
    }

    #[test]
    fn opening_from_two_places_at_once_is_not_damage() {
        for _ in 0..20 {
            // A fresh install: the app and its backup worker open the library in the same moment.
            let dir = tempfile::tempdir().unwrap();
            let opens: Vec<_> = (0..4)
                .map(|_| {
                    let root = dir.path().to_owned();
                    std::thread::spawn(move || Store::open(root).map(|s| s.quarantined))
                })
                .collect();
            for o in opens {
                assert_eq!(o.join().unwrap().unwrap(), None);
            }
        }
    }

    #[test]
    fn a_busy_library_is_never_set_aside() {
        let dir = tempfile::tempdir().unwrap();
        drop(Store::open(dir.path()).unwrap());
        let db = dir.path().join("db/booktale.sqlite");
        let other = Connection::open(&db).unwrap();
        other.pragma_update(None, "locking_mode", "EXCLUSIVE").unwrap();
        other.execute_batch("PRAGMA journal_mode=DELETE; BEGIN EXCLUSIVE;").unwrap();
        assert!(Store::open(dir.path()).is_err(), "says so instead");
        drop(other);
        assert_eq!(Store::open(dir.path()).unwrap().quarantined, None);
    }

    #[test]
    fn reopen_keeps_data_and_corrupt_db_is_quarantined() {
        let (dir, mut store, file) = setup();
        store.import_path(&file).unwrap();
        drop(store);
        let store = Store::open(dir.path().join("data")).unwrap();
        assert_eq!(store.books(Visibility::ExcludeHidden, None).unwrap().len(), 1);
        assert!(store.quarantined.is_none());
        drop(store);

        let db = dir.path().join("data/db/booktale.sqlite");
        for ext in ["sqlite-wal", "sqlite-shm"] {
            let _ = fs::remove_file(db.with_extension(ext));
        }
        fs::write(&db, b"this is not a database, just garbage bytes that fill a page...".repeat(100)).unwrap();
        let store = Store::open(dir.path().join("data")).unwrap();
        assert!(store.quarantined.as_ref().unwrap().exists());
        assert!(store.books(Visibility::ExcludeHidden, None).unwrap().is_empty());
    }

    #[test]
    fn import_bytes_strips_directories_from_name() {
        let (_dir, mut store, _) = setup();
        let id = store.import_bytes("../../evil/Some_Book.txt", NOVEL.as_bytes()).unwrap();
        assert!(store.root.join(format!("books/{id}/Some_Book.txt")).exists());
        assert_eq!(store.books(Visibility::ExcludeHidden, None).unwrap()[0].title, "Some Book");
    }

    #[test]
    fn txt_picture_lines() {
        let txt = "Chapter 1\n\nHello.\n\n![map](https://x.test/map.png)\n\n<img src='pics/a.jpg'>\n\n[img]https://x.test/b.webp[/img]\n\nhttps://x.test/c.jpeg?s=1\n\nSee ![inline](a.png) here.\n";
        let blocks = &formats::parse_txt(txt.as_bytes())[0].blocks;
        let pics: Vec<_> = blocks.iter().filter_map(|b| if let ReaderBlock::Image { path } = b { Some(path.as_str()) } else { None }).collect();
        assert_eq!(pics, ["https://x.test/map.png", "pics/a.jpg", "https://x.test/b.webp", "https://x.test/c.jpeg?s=1"]);

        // A local path, or a link that doesn't answer, leaves no empty picture behind.
        let (_dir, mut store, _) = setup();
        let id = store.import_bytes("p.txt", b"Chapter 1\n\nHello.\n\n![a](pics/a.png)\n\n![b](http://127.0.0.1:9/b.png)\n\nBye.\n").unwrap();
        let ch = store.chapters(id).unwrap()[0].id;
        let blocks = store.chapter_blocks(ch).unwrap();
        assert!(blocks.iter().all(|b| !matches!(b, ReaderBlock::Image { .. })), "{blocks:?}");
        assert_eq!(blocks.len(), 3, "heading, Hello, Bye: {blocks:?}");
    }

    #[test]
    fn import_epub_with_cover_and_author() {
        let (_dir, mut store, _) = setup();
        let id = store.import_bytes("whatever.epub", &crate::formats::epub_tests::sample_epub3()).unwrap();
        let b = &store.books(Visibility::ExcludeHidden, None).unwrap()[0];
        assert_eq!((b.title.as_str(), b.author.as_deref(), b.total_chapters), ("The Test Novel", Some("Ann Writer"), 2));
        let cover = b.cover_rel_path.as_deref().unwrap();
        assert_eq!(fs::read(store.path(cover)).unwrap(), b"\xff\xd8fakejpeg");
        let ch = store.chapters(id).unwrap();
        let blocks = store.chapter_blocks(ch[1].id).unwrap();
        let ReaderBlock::Image { path } = &blocks[2] else { panic!("{blocks:?}") };
        assert_eq!(fs::read(path).unwrap(), b"\x89PNGfig", "illustration on the device, absolute path");
        assert!(store.root.join(format!("books/{id}/whatever.epub")).exists());

        let broken = crate::formats::epub_tests::epub(&[("a.txt", b"x")]);
        assert!(matches!(store.import_bytes("bad.epub", &broken), Err(Error::Format(_))));
    }

    #[test]
    fn empty_file_is_rejected() {
        let (dir, mut store, _) = setup();
        let empty = dir.path().join("empty.txt");
        fs::write(&empty, "\n\n  \n").unwrap();
        assert!(matches!(store.import_path(&empty), Err(Error::Empty)));
    }
}
