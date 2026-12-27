//! The Booktale folder: Downloads, Backups, Local and Logs where people can find them. On Android it's a folder the
//! person picks (Storage Access Framework, no path), reached through [Folder]; without one, the same layout lives in
//! the private data directory. The database, covers and imported books always stay private.

use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::Arc;

use rusqlite::params;
use serde::{Deserialize, Serialize};

use crate::storage::{Result, Store, now};

/// Top folders that live in the Booktale folder.
pub const SHARED: [&str; 4] = ["Downloads", "Backups", "Local", "Logs"];

pub fn is_shared(rel: &str) -> bool {
    SHARED.iter().any(|top| rel.strip_prefix(top).is_some_and(|r| r.is_empty() || r.starts_with('/')))
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Mode {
    Read,
    /// Create or truncate, making missing parent folders.
    Write,
    Append,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Entry {
    pub name: String,
    pub size: u64,
    pub dir: bool,
}

/// A folder files are opened in by relative path (`Downloads/<source>/Mother of Learning/0001 Prologue.zst`).
pub trait Folder: Send + Sync {
    fn open(&self, rel: &str, mode: Mode) -> io::Result<File>;
    /// A file, or a folder with everything in it. Already gone is fine.
    fn remove(&self, rel: &str) -> io::Result<()>;
    /// What's in a folder; empty when it doesn't exist.
    fn list(&self, rel: &str) -> io::Result<Vec<Entry>>;
}

/// A plain directory: the private data directory, the SD card, or tests.
pub struct Dir(pub PathBuf);

impl Folder for Dir {
    fn open(&self, rel: &str, mode: Mode) -> io::Result<File> {
        let p = self.0.join(rel);
        if mode != Mode::Read
            && let Some(parent) = p.parent()
        {
            fs::create_dir_all(parent)?;
        }
        match mode {
            Mode::Read => File::open(p),
            Mode::Write => File::create(p),
            Mode::Append => OpenOptions::new().create(true).append(true).open(p),
        }
    }

    fn remove(&self, rel: &str) -> io::Result<()> {
        let p = self.0.join(rel);
        let r = if p.is_dir() { fs::remove_dir_all(p) } else { fs::remove_file(p) };
        match r {
            Err(e) if e.kind() != io::ErrorKind::NotFound => Err(e),
            _ => Ok(()),
        }
    }

    fn list(&self, rel: &str) -> io::Result<Vec<Entry>> {
        let Ok(rd) = fs::read_dir(self.0.join(rel)) else { return Ok(Vec::new()) };
        let mut out = Vec::new();
        for e in rd.flatten() {
            let m = e.metadata()?;
            out.push(Entry { name: e.file_name().to_string_lossy().into_owned(), size: m.len(), dir: m.is_dir() });
        }
        Ok(out)
    }
}

/// A file or folder name made safe for any filesystem (FAT on SD cards too).
pub fn file_name(s: &str) -> String {
    let s: String = s
        .chars()
        .map(|c| if c.is_control() || r#"/\:*?"<>|"#.contains(c) { ' ' } else { c })
        .collect();
    let s = s.split_whitespace().collect::<Vec<_>>().join(" ");
    let s: String = s.chars().take(80).collect();
    let s = s.trim_end_matches(['.', ' ']).to_string();
    if s.is_empty() { "Untitled".into() } else { s }
}

/// `2026-12-21` for a Unix time (UTC).
pub(crate) fn day(t: i64) -> String {
    // Howard Hinnant's days-to-civil.
    let z = t.div_euclid(86_400) + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}")
}

#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(default)]
struct LocalPrefs {
    /// `name:size` of files in Local already brought in, so a book removed from the library stays removed.
    seen: Vec<String>,
}

/// What [Store::import_local] did.
#[derive(Debug, Default, PartialEq)]
pub struct LocalImport {
    pub added: Vec<i64>,
    /// Files that aren't readable books (named, so the app can say which).
    pub failed: Vec<String>,
}

const LOG_DAYS: i64 = 7;

impl Store {
    /// Use the Booktale folder (`None`: the private data directory). Doesn't move anything; see [Self::move_shared].
    pub fn set_folder(&mut self, folder: Option<Arc<dyn Folder>>) {
        self.folder = folder;
    }

    pub fn has_folder(&self) -> bool {
        self.folder.is_some()
    }

    /// Where `rel` lives: the Booktale folder for its shared tops, else the private directory (downloads follow the
    /// SD card setting).
    pub(crate) fn at(&self, rel: &str) -> Arc<dyn Folder> {
        Self::at_with(self.folder.as_ref(), &self.root, &self.content_base, rel)
    }

    fn at_with(folder: Option<&Arc<dyn Folder>>, root: &Path, content: &Path, rel: &str) -> Arc<dyn Folder> {
        match folder {
            Some(f) if is_shared(rel) => f.clone(),
            _ if rel.starts_with("content/") || rel.starts_with("Downloads/") => Arc::new(Dir(content.to_path_buf())),
            _ => Arc::new(Dir(root.to_path_buf())),
        }
    }

    /// In the picked folder (not reachable by path).
    pub(crate) fn in_folder(&self, rel: &str) -> bool {
        self.folder.is_some() && is_shared(rel)
    }

    pub(crate) fn read_rel(&self, rel: &str) -> Result<Vec<u8>> {
        let mut out = Vec::new();
        self.at(rel).open(rel, Mode::Read)?.read_to_end(&mut out)?;
        Ok(out)
    }

    /// Write to the Booktale folder. Not atomic (Android's document access has no rename-over): a cut-off chapter
    /// fails to decode and reads as not downloaded.
    pub(crate) fn write_shared(&self, rel: &str, bytes: &[u8]) -> Result<()> {
        let mut f = self.at(rel).open(rel, Mode::Write)?;
        f.write_all(bytes)?;
        f.sync_all()?;
        Ok(())
    }

    pub(crate) fn remove_rel(&self, rel: &str) {
        let _ = self.at(rel).remove(rel);
    }

    pub(crate) fn list_rel(&self, rel: &str) -> Vec<Entry> {
        self.at(&format!("{rel}/")).list(rel).unwrap_or_default()
    }

    /// `Downloads/<Source>/<Novel>`: where this novel's chapters go. Stays put once a chapter is saved, even if the
    /// novel is renamed; another novel with the same name gets its id added.
    pub(crate) fn download_dir(&self, book_id: i64) -> Result<String> {
        let existing: Option<String> = self
            .conn
            .query_row(
                "SELECT content_rel_path FROM chapters WHERE book_id = ?1 AND content_rel_path LIKE 'Downloads/%' LIMIT 1",
                [book_id],
                |r| r.get(0),
            )
            .ok();
        if let Some(dir) = existing.as_deref().and_then(|r| r.rsplit_once('/')).map(|(d, _)| d.to_string()) {
            return Ok(dir);
        }
        let (title, source): (String, Option<String>) =
            self.conn.query_row("SELECT title, source_id FROM books WHERE id = ?1", [book_id], |r| Ok((r.get(0)?, r.get(1)?)))?;
        let source = source.unwrap_or_else(|| "Files".into());
        let source = self.extensions().ok().and_then(|s| s.installed.get(&source).map(|i| i.entry.name.clone())).unwrap_or(source);
        let dir = format!("Downloads/{}/{}", file_name(&source), file_name(&title));
        let taken: bool = self
            .conn
            .query_row(
                "SELECT 1 FROM chapters WHERE book_id != ?1 AND content_rel_path LIKE ?2 || '/%' LIMIT 1",
                params![book_id, dir],
                |_| Ok(true),
            )
            .unwrap_or(false);
        Ok(if taken { format!("{dir} ({book_id})") } else { dir })
    }

    /// Delete a novel's downloaded chapters folder (call before its rows are cleared).
    pub(crate) fn remove_downloads(&self, book_id: i64) {
        let rel: Option<String> = self
            .conn
            .query_row(
                "SELECT content_rel_path FROM chapters WHERE book_id = ?1 AND content_rel_path LIKE 'Downloads/%' LIMIT 1",
                [book_id],
                |r| r.get(0),
            )
            .ok();
        if let Some((dir, _)) = rel.as_deref().and_then(|r| r.rsplit_once('/')) {
            self.remove_rel(dir);
        }
    }

    /// Move Downloads, Backups, Local and Logs to `to` (a newly picked folder, or `None` for the private directory),
    /// then use it. Copies first and deletes the old copies only when everything arrived, so a failure leaves
    /// things where they were. Also moves chapters downloaded before the Booktale folder existed (`content/`).
    pub fn move_shared(&mut self, to: Option<Arc<dyn Folder>>) -> Result<()> {
        let src = |rel: &str| Self::at_with(self.folder.as_ref(), &self.root, &self.content_base, rel);
        let dst = |rel: &str| Self::at_with(to.as_ref(), &self.root, &self.content_base, rel);
        let same = |rel: &str| Arc::ptr_eq(&src(rel), &dst(rel)) || (self.folder.is_none() && to.is_none());
        let mut moved = Vec::new();
        for top in SHARED {
            if same(&format!("{top}/")) {
                continue;
            }
            copy_tree(&*src(&format!("{top}/")), &*dst(&format!("{top}/")), top)?;
            moved.push(top);
        }
        for top in moved {
            let _ = src(&format!("{top}/")).remove(top);
        }
        self.folder = to;
        self.adopt_old_downloads()
    }

    /// Chapters of online novels saved under `content/<book>/` (before the Booktale folder) move to Downloads.
    fn adopt_old_downloads(&self) -> Result<()> {
        let books: Vec<i64> = {
            let mut q = self.conn.prepare(
                "SELECT DISTINCT book_id FROM chapters WHERE content_rel_path LIKE 'content/%' AND remote_url IS NOT NULL",
            )?;
            q.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?
        };
        for book in books {
            let dir = self.download_dir(book)?;
            let rows: Vec<(i64, i64, String, String)> = {
                let mut q = self.conn.prepare(
                    "SELECT id, chapter_index, title, content_rel_path FROM chapters
                     WHERE book_id = ?1 AND content_rel_path LIKE 'content/%' AND remote_url IS NOT NULL",
                )?;
                q.query_map([book], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?
                    .collect::<rusqlite::Result<_>>()?
            };
            let old_dir = format!("content/{book}");
            for e in self.list_rel(&format!("{old_dir}/img")) {
                let bytes = self.read_rel(&format!("{old_dir}/img/{}", e.name))?;
                self.write_any(&format!("{dir}/img/{}", e.name), &bytes)?;
            }
            for (id, index, title, rel) in rows {
                let Ok(bytes) = self.read_rel(&rel) else { continue };
                let new = format!("{dir}/{}", chapter_file(index, &title));
                self.write_any(&new, &bytes)?;
                self.conn.execute("UPDATE chapters SET content_rel_path = ?1 WHERE id = ?2", params![new, id])?;
                self.remove_rel(&rel);
            }
            if self.list_rel(&old_dir).iter().all(|e| e.dir) {
                self.remove_rel(&old_dir); // only pictures were left
            }
        }
        Ok(())
    }

    /// Write anywhere: the folder, or the private directory atomically.
    pub(crate) fn write_any(&self, rel: &str, bytes: &[u8]) -> Result<()> {
        self.write_atomic(rel, bytes)
    }

    pub(crate) fn local_seen_keys(&self) -> Result<Vec<String>> {
        Ok(self.group::<LocalPrefs>("local")?.seen)
    }

    /// This file in Local was brought in (or can't be): don't try it again.
    pub fn mark_local_seen(&self, name: &str, size: u64) -> Result<()> {
        let mut prefs: LocalPrefs = self.group("local")?;
        prefs.seen.push(format!("{name}:{size}"));
        self.set_group("local", &prefs)
    }

    /// EPUB and TXT files dropped in `Local` that aren't in the library yet come in. Each file is brought in once;
    /// one removed from the library later stays removed.
    pub fn import_local(&mut self) -> Result<LocalImport> {
        let mut prefs: LocalPrefs = self.group("local")?;
        let mut out = LocalImport::default();
        for e in self.list_rel("Local") {
            let lower = e.name.to_lowercase();
            let key = format!("{}:{}", e.name, e.size);
            if e.dir || !(lower.ends_with(".epub") || lower.ends_with(".txt")) || prefs.seen.contains(&key) {
                continue;
            }
            prefs.seen.push(key);
            match self.read_rel(&format!("Local/{}", e.name)).and_then(|b| self.import_bytes(&e.name, &b)) {
                Ok(id) => out.added.push(id),
                Err(_) => out.failed.push(e.name),
            }
        }
        self.set_group("local", &prefs)?;
        Ok(out)
    }

    /// One line in today's log (`Logs/booktale-2026-12-21.log`), in the phone's time (`offset` seconds from UTC).
    pub fn log(&self, line: &str, offset: i64) -> Result<()> {
        let t = now() + offset;
        let rel = format!("Logs/booktale-{}.log", day(t));
        let secs = t.rem_euclid(86_400);
        let mut f = self.at(&rel).open(&rel, Mode::Append)?;
        writeln!(f, "{:02}:{:02}:{:02} {line}", secs / 3600, secs / 60 % 60, secs % 60)?;
        Ok(())
    }

    /// The last `max` lines of yesterday's and today's logs. Files are named by the phone's date, which can be a day
    /// either side of UTC's, so the days around UTC's today are all read.
    pub fn recent_log(&self, max: usize) -> String {
        let t = now();
        let mut lines: Vec<String> = Vec::new();
        for d in [day(t - 2 * 86_400), day(t - 86_400), day(t), day(t + 86_400)] {
            if let Ok(b) = self.read_rel(&format!("Logs/booktale-{d}.log")) {
                lines.extend(String::from_utf8_lossy(&b).lines().map(|l| format!("{d} {l}")));
            }
        }
        lines[lines.len().saturating_sub(max)..].join("\n")
    }

    /// Logs older than a week go.
    pub fn prune_logs(&self) {
        let oldest = day(now() - LOG_DAYS * 86_400);
        for e in self.list_rel("Logs") {
            if let Some(d) = e.name.strip_prefix("booktale-").and_then(|n| n.strip_suffix(".log"))
                && d < oldest.as_str()
            {
                self.remove_rel(&format!("Logs/{}", e.name));
            }
        }
    }

    /// A picture saved with a chapter, as a file the app can show: itself when private, else a copy kept in
    /// `cache/img/` (pictures are named by their hash, so one copy serves every chapter).
    pub(crate) fn picture_path(&self, rel: &str) -> PathBuf {
        if !self.in_folder(rel) {
            return self.path(rel);
        }
        let name = rel.rsplit('/').next().unwrap_or(rel);
        let cached = self.root.join("cache/img").join(name);
        if !cached.exists()
            && let Ok(bytes) = self.read_rel(rel)
        {
            let _ = fs::create_dir_all(cached.parent().unwrap()).and_then(|_| fs::write(&cached, bytes));
        }
        cached
    }
}

/// `0001 Chapter One.zst` for the first chapter (`index` counts from 0): sorts in reading order in any file manager.
pub(crate) fn chapter_file(index: i64, title: &str) -> String {
    format!("{:04} {}.zst", index + 1, file_name(title))
}

fn copy_tree(from: &dyn Folder, to: &dyn Folder, rel: &str) -> Result<()> {
    for e in from.list(rel)? {
        let child = format!("{rel}/{}", e.name);
        if e.dir {
            copy_tree(from, to, &child)?;
        } else {
            let mut bytes = Vec::new();
            from.open(&child, Mode::Read)?.read_to_end(&mut bytes)?;
            let mut f = to.open(&child, Mode::Write)?;
            f.write_all(&bytes)?;
            f.sync_all()?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::ReaderBlock;

    fn store() -> (tempfile::TempDir, Store) {
        let dir = tempfile::tempdir().unwrap();
        let s = Store::open(dir.path().join("data")).unwrap();
        (dir, s)
    }

    /// An online novel with two chapters; the first downloaded with a picture.
    fn novel(s: &Store) -> (i64, i64) {
        s.conn
            .execute(
                "INSERT INTO books(book_key, title, source_id, in_library, added_at, updated_at)
                 VALUES ('src:fwn:x', 'Shadow: Slave?', 'fwn', 1, 0, 0)",
                [],
            )
            .unwrap();
        let book = s.conn.last_insert_rowid();
        for i in 1..=2 {
            s.conn
                .execute(
                    "INSERT INTO chapters(book_id, chapter_index, title, remote_url) VALUES (?1, ?2, ?3, 'u' || ?2)",
                    params![book, i, format!("Chapter {i}")],
                )
                .unwrap();
        }
        let ch = s.conn.query_row("SELECT id FROM chapters WHERE book_id = ?1 AND chapter_index = 1", [book], |r| r.get(0)).unwrap();
        (book, ch)
    }

    #[test]
    fn names_and_days() {
        assert!(is_shared("Downloads/a") && is_shared("Logs") && !is_shared("DownloadsX/a") && !is_shared("content/1"));
        assert_eq!(file_name(" a/b:c*  d. "), "a b c d");
        assert_eq!(file_name("..."), "Untitled");
        assert_eq!(day(0), "1970-01-01");
        assert_eq!(day(1_798_243_200), "2026-12-26");
    }

    #[test]
    fn downloads_go_to_the_folder_and_read_back() {
        let (dir, mut s) = store();
        let (book, ch) = novel(&s);
        s.set_folder(Some(Arc::new(Dir(dir.path().join("Booktale")))));
        let img = s.save_chapter_image(ch, b"png!", "png").unwrap();
        s.save_chapter_text(ch, vec![(false, "Hello.".into()), (false, format!("{}{img}", crate::formats::IMAGE))]).unwrap();
        let rel: String = s.conn.query_row("SELECT content_rel_path FROM chapters WHERE id = ?1", [ch], |r| r.get(0)).unwrap();
        assert_eq!(rel, "Downloads/fwn/Shadow Slave/0002 Chapter 1.zst", "index 1 is the second chapter");
        assert!(dir.path().join("Booktale").join(&rel).is_file());
        assert!(!dir.path().join("data/Downloads").exists(), "nothing private");
        let blocks = s.chapter_blocks(ch).unwrap();
        let pic = blocks.iter().find_map(|b| if let ReaderBlock::Image { path } = b { Some(path.clone()) } else { None });
        let pic = pic.expect("picture block");
        assert!(pic.contains("cache/img") && std::fs::read(pic).unwrap() == b"png!", "picture copied out to show");
        s.remove_downloads(book);
        assert!(!dir.path().join("Booktale/Downloads/fwn/Shadow Slave").exists());
    }

    #[test]
    fn moving_carries_old_and_new_downloads_and_backups() {
        let (dir, mut s) = store();
        let (_, ch) = novel(&s);
        // A chapter saved the old way (content/<book>/<chapter>.zst, with a picture beside it).
        s.save_chapter_text(ch, vec![(false, "One.".into())]).unwrap();
        let new: String = s.conn.query_row("SELECT content_rel_path FROM chapters WHERE id = ?1", [ch], |r| r.get(0)).unwrap();
        let book: i64 = s.conn.query_row("SELECT book_id FROM chapters WHERE id = ?1", [ch], |r| r.get(0)).unwrap();
        let legacy = format!("content/{book}/{ch}.zst");
        s.write_atomic(&legacy, &s.read_rel(&new).unwrap()).unwrap();
        s.write_atomic(&format!("content/{book}/img/aa.png"), b"p").unwrap();
        s.remove_rel(&new);
        s.conn.execute("UPDATE chapters SET content_rel_path = ?1 WHERE id = ?2", params![legacy, ch]).unwrap();
        s.backup_now().unwrap();
        s.log("hello", 0).unwrap();
        let picked = dir.path().join("Booktale");
        s.move_shared(Some(Arc::new(Dir(picked.clone())))).unwrap();
        let rel: String = s.conn.query_row("SELECT content_rel_path FROM chapters WHERE id = ?1", [ch], |r| r.get(0)).unwrap();
        assert!(picked.join(&rel).is_file(), "{rel}");
        assert!(picked.join("Downloads/fwn/Shadow Slave/img/aa.png").is_file(), "picture came along");
        assert!(!dir.path().join(format!("data/content/{book}")).exists(), "old folder gone");
        assert_eq!(s.chapter_blocks(ch).unwrap().len(), 1);
        assert_eq!(s.backups().unwrap().len(), 1, "backup moved");
        assert!(std::fs::read_dir(picked.join("Logs")).unwrap().count() == 1);
        assert!(!dir.path().join("data/Backups").exists() && !dir.path().join("data/Downloads").exists());
        // A backup in the folder restores (its path is relative: there is no file path).
        let b = s.backups().unwrap().remove(0);
        assert!(b.path.is_relative());
        assert_eq!(s.restore_backup(&b.path).unwrap(), 1);
        // And back to private.
        s.move_shared(None).unwrap();
        assert_eq!(s.chapter_blocks(ch).unwrap().len(), 1);
        assert!(!picked.join("Downloads").exists());
    }

    #[test]
    fn local_files_come_in_once() {
        let (dir, mut s) = store();
        let picked = dir.path().join("Booktale");
        s.set_folder(Some(Arc::new(Dir(picked.clone()))));
        std::fs::create_dir_all(picked.join("Local")).unwrap();
        std::fs::write(picked.join("Local/My Book.txt"), "Chapter 1\n\nHello there.\n").unwrap();
        std::fs::write(picked.join("Local/notes.pdf"), "x").unwrap();
        std::fs::write(picked.join("Local/empty.epub"), "").unwrap();
        let r = s.import_local().unwrap();
        assert_eq!(r.added.len(), 1);
        assert_eq!(r.failed, ["empty.epub"]);
        assert_eq!(s.import_local().unwrap(), LocalImport::default(), "not again");
    }

    #[test]
    fn old_logs_go() {
        let (dir, mut s) = store();
        let picked = dir.path().join("Booktale");
        s.set_folder(Some(Arc::new(Dir(picked.clone()))));
        std::fs::create_dir_all(picked.join("Logs")).unwrap();
        std::fs::write(picked.join("Logs/booktale-2020-01-01.log"), "old").unwrap();
        s.log("today", 0).unwrap();
        s.prune_logs();
        assert!(s.recent_log(5).ends_with(" today"));
        let names: Vec<_> = std::fs::read_dir(picked.join("Logs")).unwrap().map(|e| e.unwrap().file_name()).collect();
        assert_eq!(names.len(), 1);
    }

    #[test]
    fn recent_log_reads_a_phone_ahead_of_utc() {
        let (_dir, s) = store();
        // Kiribati is 14 hours ahead: its date is often UTC's tomorrow.
        s.log("from the future", 14 * 3600).unwrap();
        s.log("from behind", -12 * 3600).unwrap();
        let log = s.recent_log(10);
        assert!(log.contains("from the future") && log.contains("from behind"), "{log}");
    }
}
