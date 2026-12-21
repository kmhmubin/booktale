//! Backups (Figma 7.30–7.38): a zstd-compressed copy of the library database, `Backups/booktale-<time>-<novels>.booktale`
//! (in the Booktale folder when one is picked).
//! Chapter text, covers and book files stay out, so a backup is small; online chapters are fetched again on read and
//! your own books come back when their file is added again.

use std::fs;
use std::path::{Path, PathBuf};

use rusqlite::{Connection, MAIN_DB};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::storage::{Error, Result, SCHEMA_VERSION, Store, hex, migrate, now};

/// Backups kept, manual and automatic together ("keeps the last 7").
pub const KEEP: usize = 7;

#[derive(Debug, Clone, PartialEq)]
pub struct BackupInfo {
    pub path: PathBuf,
    /// Unix seconds.
    pub at: i64,
    pub novels: u32,
    pub bytes: u64,
}

#[derive(Serialize, Deserialize)]
#[serde(default)]
pub struct BackupPrefs {
    pub auto: bool,
    /// Unix seconds of the last backup, 0 = never.
    pub last: i64,
}

impl Default for BackupPrefs {
    fn default() -> Self {
        Self { auto: true, last: 0 }
    }
}

fn parse(path: &Path) -> Option<(i64, u32)> {
    let stem = path.file_name()?.to_str()?.strip_prefix("booktale-")?.strip_suffix(".booktale")?;
    let (at, novels) = stem.split_once('-')?;
    Some((at.parse().ok()?, novels.parse().ok()?))
}

impl Store {
    pub fn backup_prefs(&self) -> Result<BackupPrefs> {
        self.group("backup")
    }

    pub fn set_backup_auto(&self, on: bool) -> Result<()> {
        let mut p = self.backup_prefs()?;
        p.auto = on;
        self.set_group("backup", &p)
    }

    fn library_count(&self) -> Result<u32> {
        Ok(self.conn.query_row("SELECT COUNT(*) FROM books WHERE in_library = 1", [], |r| r.get(0))?)
    }

    /// Back Up Now: write a new backup and keep the newest [KEEP].
    pub fn backup_now(&self) -> Result<BackupInfo> {
        let at = now();
        let mut p = self.backup_prefs()?;
        p.last = at;
        self.set_group("backup", &p)?; // inside the copy, so a restored library knows when it was saved
        let tmp = self.root.join("tmp/backup.sqlite");
        let _ = fs::remove_file(&tmp);
        self.conn.execute("VACUUM INTO ?1", [tmp.to_string_lossy()])?;
        let zst = zstd::encode_all(&fs::read(&tmp)?[..], 9)?;
        fs::remove_file(&tmp)?;
        let novels = self.library_count()?;
        let rel = format!("Backups/booktale-{at}-{novels}.booktale");
        self.write_atomic(&rel, &zst)?;
        for old in self.backups()?.into_iter().skip(KEEP) {
            self.remove_rel(&format!("Backups/{}", old.path.file_name().unwrap_or_default().to_string_lossy()));
        }
        Ok(BackupInfo { path: self.backup_path(&rel), at, novels, bytes: zst.len() as u64 })
    }

    /// Automatic Backup: once a day, when it is on. Called after each update check.
    // ponytail: rides on the update check (every 12 h by default); its own WorkManager job if updates are turned off.
    pub fn backup_if_due(&self) -> Result<bool> {
        let p = self.backup_prefs()?;
        // 20 h, not 24: a 12-hourly check that lands a minute early would otherwise skip a whole day.
        if !p.auto || now() - p.last < 20 * 3600 {
            return Ok(false);
        }
        self.backup_now().map(|_| true)
    }

    /// Backups on this device, newest first.
    pub fn backups(&self) -> Result<Vec<BackupInfo>> {
        let mut out = Vec::new();
        for e in self.list_rel("Backups") {
            let path = self.backup_path(&format!("Backups/{}", e.name));
            if let Some((at, novels)) = parse(&path) {
                out.push(BackupInfo { bytes: e.size, path, at, novels });
            }
        }
        out.sort_by_key(|b| std::cmp::Reverse(b.at));
        Ok(out)
    }

    /// A backup's path as [BackupInfo] gives it: a file path when private, else `Backups/<name>` (relative), which
    /// [Self::restore_backup] reads from the Booktale folder.
    fn backup_path(&self, rel: &str) -> PathBuf {
        if self.in_folder(rel) { PathBuf::from(rel) } else { self.path(rel) }
    }

    /// Replace the library with a backup file (one of [Self::backups] or a picked file). Returns the novel count.
    pub fn restore_backup(&mut self, path: &Path) -> Result<u32> {
        let bad = || Error::Invalid("This file isn’t a Booktale backup.".into());
        let bytes = if path.is_relative() { self.read_rel(&path.to_string_lossy())? } else { fs::read(path)? };
        let raw = zstd::decode_all(&bytes[..]).map_err(|_| bad())?;
        let tmp = self.root.join("tmp/restore.sqlite");
        fs::write(&tmp, raw)?;
        let result = (|| {
            {
                let src = Connection::open(&tmp).map_err(|_| bad())?;
                let ok: String = src.query_row("PRAGMA quick_check", [], |r| r.get(0)).map_err(|_| bad())?;
                let version: i64 = src.query_row("PRAGMA user_version", [], |r| r.get(0))?;
                let has_books: bool = src
                    .query_row("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'books'", [], |_| Ok(true))
                    .unwrap_or(false);
                if ok != "ok" || !has_books {
                    return Err(bad());
                }
                if version as usize > SCHEMA_VERSION {
                    return Err(Error::Invalid("This backup is from a newer Booktale. Update the app first.".into()));
                }
            }
            self.conn.restore(MAIN_DB, &tmp, None::<fn(rusqlite::backup::Progress)>)?;
            migrate(&self.conn)?;
            self.relink_files()
        })();
        let _ = fs::remove_file(&tmp);
        result?;
        self.library_count()
    }

    /// After a restore: keep a downloaded chapter only if its file is here and is the same text (a backup from
    /// another phone may name a file this phone uses for a different chapter), drop missing covers, then delete
    /// chapter and cover files nothing points at.
    fn relink_files(&self) -> Result<()> {
        type Row = (i64, String, Option<String>, i64, i64, String, bool);
        let rows: Vec<Row> = {
            let mut q = self.conn.prepare(
                "SELECT id, content_rel_path, content_sha256, book_id, chapter_index, title, remote_url IS NOT NULL
                 FROM chapters WHERE content_rel_path IS NOT NULL",
            )?;
            q.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?)))?
                .collect::<rusqlite::Result<_>>()?
        };
        let tx = self.conn.unchecked_transaction()?;
        let mut kept = std::collections::HashSet::new();
        let same = |rel: &str, sha: &Option<String>| {
            self.read_rel(rel).is_ok_and(|b| sha.as_deref() == Some(hex(&Sha256::digest(&b)).as_str()))
        };
        for (id, rel, sha, book, index, title, online) in rows {
            // A backup from before the Booktale folder names `content/<book>/<id>.zst`; the chapter may since have
            // moved to its place in Downloads.
            let moved = || -> Option<String> {
                let rel = format!("{}/{}", self.download_dir(book).ok()?, crate::folder::chapter_file(index, &title));
                same(&rel, &sha).then_some(rel)
            };
            if same(&rel, &sha) {
                kept.insert(rel);
            } else if let Some(new) = online.then(moved).flatten() {
                tx.execute("UPDATE chapters SET content_rel_path = ?1 WHERE id = ?2", rusqlite::params![new, id])?;
                kept.insert(new);
            } else {
                tx.execute(
                    "UPDATE chapters SET content_rel_path = NULL, content_sha256 = NULL, byte_size = NULL, fetched_at = NULL
                     WHERE id = ?1",
                    [id],
                )?;
            }
        }
        let covers: Vec<(i64, String)> = {
            let mut q = tx.prepare("SELECT id, cover_rel_path FROM books WHERE cover_rel_path IS NOT NULL")?;
            q.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?
        };
        for (id, rel) in covers {
            if self.path(&rel).exists() {
                kept.insert(rel);
            } else {
                tx.execute("UPDATE books SET cover_rel_path = NULL WHERE id = ?1", [id])?;
            }
        }
        tx.commit()?;
        remove_unlisted(&self.content_base, &self.path("content"), &kept);
        if !self.has_folder() {
            // ponytail: files in a picked Booktale folder are left alone; they're the person's to tidy.
            remove_unlisted(&self.content_base, &self.path("Downloads"), &kept);
        }
        remove_unlisted(&self.root, &self.path("covers"), &kept);
        Ok(())
    }
}

/// Delete files under `dir` whose path relative to `root` isn't in `keep`, then empty folders.
fn remove_unlisted(root: &Path, dir: &Path, keep: &std::collections::HashSet<String>) {
    let Ok(entries) = fs::read_dir(dir) else { return };
    for e in entries.flatten() {
        let p = e.path();
        if p.is_dir() {
            remove_unlisted(root, &p, keep);
            let _ = fs::remove_dir(&p); // only succeeds when empty
        } else if let Ok(rel) = p.strip_prefix(root)
            && !keep.contains(&rel.to_string_lossy().replace('\\', "/"))
        {
            let _ = fs::remove_file(&p);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TXT: &[u8] = b"Chapter 1\n\nHello there, reader.\n\nChapter 2\n\nSecond chapter text.\n";

    #[test]
    fn backup_then_restore_brings_the_library_back() {
        let dir = tempfile::tempdir().unwrap();
        let mut s = Store::open(dir.path()).unwrap();
        let book = s.import_bytes("one.txt", TXT).unwrap();
        let b = s.backup_now().unwrap();
        assert_eq!(b.novels, 1);
        assert_eq!(s.backups().unwrap(), vec![b.clone()]);

        // Library changes after the backup; a stray file appears that nothing points at.
        s.import_bytes("two.txt", b"Only one chapter of a second book.\n").unwrap();
        fs::write(dir.path().join("content/999.zst"), b"orphan").unwrap();
        // A downloaded chapter whose file no longer matches (another phone's chapter under the same name).
        let rel: String = s
            .conn
            .query_row("SELECT content_rel_path FROM chapters WHERE book_id = ?1 AND chapter_index = 1", [book], |r| {
                r.get(0)
            })
            .unwrap();
        fs::write(dir.path().join(&rel), b"different text").unwrap();

        assert_eq!(s.restore_backup(&b.path).unwrap(), 1);
        let kept: i64 = s
            .conn
            .query_row("SELECT COUNT(*) FROM chapters WHERE content_rel_path IS NOT NULL", [], |r| r.get(0))
            .unwrap();
        assert_eq!(kept, 1, "matching chapter kept, changed one dropped");
        assert!(!dir.path().join("content/999.zst").exists());
        assert!(!dir.path().join(&rel).exists());
    }

    #[test]
    fn keeps_the_newest_seven_and_rejects_other_files() {
        let dir = tempfile::tempdir().unwrap();
        let mut s = Store::open(dir.path()).unwrap();
        for i in 0..9 {
            fs::create_dir_all(dir.path().join("Backups")).unwrap();
            fs::write(dir.path().join(format!("Backups/booktale-{i}-0.booktale")), b"x").unwrap();
        }
        s.backup_now().unwrap();
        assert_eq!(s.backups().unwrap().len(), KEEP);
        assert!(!s.backup_if_due().unwrap(), "just backed up");

        let junk = dir.path().join("junk.booktale");
        fs::write(&junk, zstd::encode_all(&b"not sqlite"[..], 3).unwrap()).unwrap();
        assert!(matches!(s.restore_backup(&junk), Err(Error::Invalid(_))));
        fs::write(&junk, b"not even zstd").unwrap();
        assert!(matches!(s.restore_backup(&junk), Err(Error::Invalid(_))));
    }
}
