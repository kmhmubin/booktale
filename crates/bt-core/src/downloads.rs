//! Download queue (Figma 7.16–7.21, spec Phase 4 `DownloadScheduler`): online chapters waiting to be fetched.
//! Rows live in SQLite, so a queue survives the app being closed or the phone restarting; the runner (bt-ffi,
//! driven by the Android worker) takes the next chapter of each novel, a few novels at a time.

use rusqlite::{OptionalExtension, params};
use serde::{Deserialize, Serialize};

use crate::storage::{Result, Store, now};

/// A fetch fails this many times before the novel shows "Couldn't download Chapter N" (7.16) and waits for Retry.
pub const ATTEMPTS: u32 = 3;

/// Settings › Downloads (Figma 7.50) and the queue's pause state.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct DownloadPrefs {
    /// Pause All (7.17).
    pub paused_all: bool,
    /// Novels paused one by one (the ⏸ on a row).
    pub paused: Vec<i64>,
    pub wifi_only: bool,
    /// Novels downloading at the same time (1–3).
    pub parallel: u32,
    /// Delete a downloaded chapter once it's read.
    pub delete_read: bool,
    /// Download new chapters found by the update check, for novels on `auto_shelf` (all when None).
    pub auto_new: bool,
    pub auto_shelf: Option<i64>,
    /// Finished downloads notification (7.51).
    pub notify_done: bool,
}

impl Default for DownloadPrefs {
    fn default() -> Self {
        DownloadPrefs {
            paused_all: false,
            paused: Vec::new(),
            wifi_only: true,
            parallel: 2,
            delete_read: false,
            auto_new: false,
            auto_shelf: None,
            notify_done: true,
        }
    }
}

/// One novel in the Downloading list (7.16–7.18).
#[derive(Debug, Clone, PartialEq)]
pub struct QueueRow {
    pub book_id: i64,
    pub title: String,
    pub cover_path: Option<String>,
    pub cover_url: Option<String>,
    /// Chapters of this batch done, and in it all together ("2 of 3").
    pub done: u32,
    pub total: u32,
    /// 1-based number of the chapter being fetched next.
    pub next_chapter: Option<u32>,
    /// Gave up on this chapter (1-based) until Retry.
    pub failed_chapter: Option<u32>,
    /// The next chapter failed before and is being tried again ("Retrying…").
    pub retrying: bool,
    pub paused: bool,
    /// How much of the next chapter has arrived, while it downloads and its size is known (4.18).
    pub percent: Option<u32>,
}

/// A novel with downloaded chapters (On This Device, 7.16).
#[derive(Debug, Clone, PartialEq)]
pub struct DeviceBook {
    pub book_id: i64,
    pub title: String,
    pub cover_path: Option<String>,
    pub cover_url: Option<String>,
    pub chapters: u32,
    pub bytes: u64,
}

const PREFS: &str = "downloads";

impl Store {
    pub fn download_prefs(&self) -> Result<DownloadPrefs> {
        self.group(PREFS)
    }

    pub fn set_download_prefs(&self, mut p: DownloadPrefs) -> Result<()> {
        p.parallel = p.parallel.clamp(1, 3);
        self.set_group(PREFS, &p)
    }

    /// Queue online chapters that aren't on the device; a failed one goes back in line. Returns how many were added.
    pub fn enqueue_downloads(&self, chapter_ids: &[i64]) -> Result<u32> {
        let mut n = 0;
        let at = now();
        for id in chapter_ids {
            n += self.conn.execute(
                "INSERT INTO downloads(chapter_id, book_id, added_at)
                 SELECT c.id, c.book_id, ?2 FROM chapters c JOIN books b ON b.id = c.book_id
                 WHERE c.id = ?1 AND c.content_rel_path IS NULL AND c.remote_url IS NOT NULL AND b.source_id IS NOT NULL
                 ON CONFLICT(chapter_id) DO UPDATE SET state = 'queued', attempts = 0, error = NULL
                 WHERE state = 'failed'",
                params![id, at],
            )? as u32;
        }
        Ok(n)
    }

    /// The next chapter of each novel that may download now, oldest novel first, at most `max` novels.
    pub fn next_downloads(&self, max: u32) -> Result<Vec<i64>> {
        let p = self.download_prefs()?;
        if p.paused_all {
            return Ok(Vec::new());
        }
        let mut st = self.conn.prepare(
            "SELECT d.book_id, (SELECT d2.chapter_id FROM downloads d2 JOIN chapters c ON c.id = d2.chapter_id
                                WHERE d2.book_id = d.book_id AND d2.state = 'queued' ORDER BY c.chapter_index LIMIT 1)
             FROM downloads d WHERE d.state = 'queued' GROUP BY d.book_id ORDER BY MIN(d.added_at), d.book_id",
        )?;
        let rows: Vec<(i64, i64)> = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?;
        Ok(rows.into_iter().filter(|(b, _)| !p.paused.contains(b)).map(|(_, c)| c).take(max as usize).collect())
    }

    /// The chapter's text was saved. A novel whose batch is all done leaves the queue.
    pub fn download_done(&self, chapter_id: i64) -> Result<()> {
        self.conn.execute("UPDATE downloads SET state = 'done', error = NULL WHERE chapter_id = ?1", [chapter_id])?;
        self.conn.execute(
            "DELETE FROM downloads WHERE book_id = (SELECT book_id FROM downloads WHERE chapter_id = ?1)
             AND NOT EXISTS (SELECT 1 FROM downloads o WHERE o.book_id = downloads.book_id AND o.state != 'done')",
            [chapter_id],
        )?;
        Ok(())
    }

    /// A fetch failed: tried again later, until [ATTEMPTS] failures.
    pub fn download_failed(&self, chapter_id: i64, error: &str) -> Result<()> {
        self.conn.execute(
            "UPDATE downloads SET attempts = attempts + 1, error = ?2,
                    state = CASE WHEN attempts + 1 >= ?3 THEN 'failed' ELSE 'queued' END
             WHERE chapter_id = ?1",
            params![chapter_id, error, ATTEMPTS],
        )?;
        Ok(())
    }

    /// Retry (7.18): the novel's failed chapters go back in line.
    pub fn retry_downloads(&self, book_id: i64) -> Result<()> {
        self.conn.execute(
            "UPDATE downloads SET state = 'queued', attempts = 0 WHERE book_id = ?1 AND state = 'failed'",
            [book_id],
        )?;
        Ok(())
    }

    /// Stop downloading a novel (or everything): its waiting chapters leave the queue; downloaded ones stay.
    pub fn cancel_downloads(&self, book_id: Option<i64>) -> Result<()> {
        match book_id {
            Some(b) => self.conn.execute("DELETE FROM downloads WHERE book_id = ?1", [b])?,
            None => self.conn.execute("DELETE FROM downloads", [])?,
        };
        Ok(())
    }

    /// Pause or resume one novel, or all of them (`None`).
    pub fn pause_downloads(&self, book_id: Option<i64>, paused: bool) -> Result<()> {
        let mut p = self.download_prefs()?;
        match book_id {
            None => {
                p.paused_all = paused;
                if !paused {
                    p.paused.clear();
                }
            }
            Some(b) => {
                p.paused.retain(|x| *x != b);
                if paused {
                    p.paused.push(b);
                }
            }
        }
        self.set_download_prefs(p)
    }

    /// Chapters still to fetch that may download now (not paused, not given up on).
    pub fn downloads_waiting(&self) -> Result<u32> {
        Ok(self.next_downloads(u32::MAX)?.len() as u32)
    }

    pub fn download_queue(&self) -> Result<Vec<QueueRow>> {
        let p = self.download_prefs()?;
        let mut st = self.conn.prepare(
            "SELECT d.book_id, b.title, b.cover_rel_path, b.cover_url,
                    SUM(d.state = 'done'), COUNT(*),
                    (SELECT c.chapter_index FROM downloads q JOIN chapters c ON c.id = q.chapter_id
                     WHERE q.book_id = d.book_id AND q.state = 'queued' ORDER BY c.chapter_index LIMIT 1),
                    (SELECT c.chapter_index FROM downloads q JOIN chapters c ON c.id = q.chapter_id
                     WHERE q.book_id = d.book_id AND q.state = 'failed' ORDER BY c.chapter_index LIMIT 1),
                    (SELECT q.attempts > 0 FROM downloads q JOIN chapters c ON c.id = q.chapter_id
                     WHERE q.book_id = d.book_id AND q.state = 'queued' ORDER BY c.chapter_index LIMIT 1),
                    (SELECT q.chapter_id FROM downloads q JOIN chapters c ON c.id = q.chapter_id
                     WHERE q.book_id = d.book_id AND q.state = 'queued' ORDER BY c.chapter_index LIMIT 1)
             FROM downloads d JOIN books b ON b.id = d.book_id
             GROUP BY d.book_id ORDER BY MIN(d.added_at), d.book_id",
        )?;
        let rows = st
            .query_map([], |r| {
                let book_id: i64 = r.get(0)?;
                let cover: Option<String> = r.get(2)?;
                Ok(QueueRow {
                    book_id,
                    title: r.get(1)?,
                    cover_path: cover.map(|c| self.path(&c).display().to_string()),
                    cover_url: r.get(3)?,
                    done: r.get(4)?,
                    total: r.get(5)?,
                    next_chapter: r.get::<_, Option<u32>>(6)?.map(|i| i + 1),
                    failed_chapter: r.get::<_, Option<u32>>(7)?.map(|i| i + 1),
                    retrying: r.get::<_, Option<bool>>(8)?.unwrap_or(false),
                    paused: p.paused_all || p.paused.contains(&book_id),
                    percent: r.get::<_, Option<i64>>(9)?.and_then(crate::net::progress),
                })
            })?
            .collect::<rusqlite::Result<_>>()?;
        Ok(rows)
    }

    /// Online novels with chapters on the device, biggest first.
    pub fn device_books(&self) -> Result<Vec<DeviceBook>> {
        let mut st = self.conn.prepare(
            "SELECT b.id, b.title, b.cover_rel_path, b.cover_url, COUNT(*), SUM(COALESCE(c.byte_size, 0))
             FROM chapters c JOIN books b ON b.id = c.book_id
             WHERE c.content_rel_path IS NOT NULL AND c.remote_url IS NOT NULL AND b.deleted_at IS NULL
             GROUP BY b.id ORDER BY 6 DESC, b.title",
        )?;
        let rows = st
            .query_map([], |r| {
                let cover: Option<String> = r.get(2)?;
                Ok(DeviceBook {
                    book_id: r.get(0)?,
                    title: r.get(1)?,
                    cover_path: cover.map(|c| self.path(&c).display().to_string()),
                    cover_url: r.get(3)?,
                    chapters: r.get(4)?,
                    bytes: r.get::<_, i64>(5)? as u64,
                })
            })?
            .collect::<rusqlite::Result<_>>()?;
        Ok(rows)
    }

    /// A novel's downloaded chapters, newest first (7.19): `(chapter id, 1-based number, title, bytes)`.
    pub fn book_downloads(&self, book_id: i64) -> Result<Vec<(i64, u32, String, u64)>> {
        let mut st = self.conn.prepare(
            "SELECT id, chapter_index + 1, title, COALESCE(byte_size, 0) FROM chapters
             WHERE book_id = ?1 AND content_rel_path IS NOT NULL AND remote_url IS NOT NULL ORDER BY chapter_index DESC",
        )?;
        let rows = st
            .query_map([book_id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get::<_, i64>(3)? as u64)))?
            .collect::<rusqlite::Result<_>>()?;
        Ok(rows)
    }

    /// "Delete read chapters" (7.50): drop the text of read online chapters, for novels where it is on (`all` is
    /// the app setting; Novel Settings 2.51 can override it). Returns how many.
    pub fn delete_read_downloads(&self, all: bool) -> Result<u32> {
        let rows: Vec<(i64, i64)> = {
            let mut st = self.conn.prepare(
                "SELECT id, book_id FROM chapters WHERE is_read = 1 AND content_rel_path IS NOT NULL AND remote_url IS NOT NULL",
            )?;
            st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?
        };
        let mut on = std::collections::HashMap::new();
        let mut ids = Vec::new();
        for (id, book) in rows {
            if !on.contains_key(&book) {
                on.insert(book, self.novel_prefs(book)?.delete_read.unwrap_or(all));
            }
            if on[&book] {
                ids.push(id);
            }
        }
        self.delete_chapter_text(&ids)?;
        Ok(ids.len() as u32)
    }

    /// Book id of a queued chapter (the runner's notification names the novel).
    pub fn download_book(&self, chapter_id: i64) -> Result<Option<i64>> {
        Ok(self.conn.query_row("SELECT book_id FROM downloads WHERE chapter_id = ?1", [chapter_id], |r| r.get(0)).optional()?)
    }
}

#[cfg(test)]
mod tests {
    use crate::remote::RemoteNovel;
    use crate::storage::Store;

    fn novel(store: &Store, url: &str, n: usize) -> (i64, Vec<i64>) {
        let id = store
            .save_remote(&RemoteNovel {
                source_id: "freewebnovel".into(),
                url: url.into(),
                title: url.into(),
                author: None,
                synopsis: None,
                cover_url: None,
                chapters: (1..=n).map(|i| (format!("Chapter {i}"), format!("{url}/{i}"))).collect(),
            })
            .unwrap();
        let ids = store.chapters(id).unwrap().iter().map(|c| c.id).collect();
        (id, ids)
    }

    #[test]
    fn delete_read_follows_novel_settings() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let (a, ac) = novel(&store, "https://x.example/a", 1);
        let (_, bc) = novel(&store, "https://x.example/b", 1);
        for &c in [ac[0], bc[0]].iter() {
            store.save_chapter_text(c, vec![(false, "x".into())]).unwrap();
            store.conn.execute("UPDATE chapters SET is_read = 1 WHERE id = ?1", [c]).unwrap();
        }
        let p = crate::settings::NovelPrefs { delete_read: Some(true), ..Default::default() };
        store.set_novel_prefs(a, &p).unwrap();
        assert_eq!(store.delete_read_downloads(false).unwrap(), 1, "only the novel that asks");
        assert_eq!(store.delete_read_downloads(true).unwrap(), 1, "the app setting covers the rest");
    }

    #[test]
    fn queue_takes_one_chapter_per_novel_in_order_and_survives_reopen() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let (a, ac) = novel(&store, "https://x.example/a", 3);
        let (b, bc) = novel(&store, "https://x.example/b", 2);
        assert_eq!(store.enqueue_downloads(&ac).unwrap(), 3);
        assert_eq!(store.enqueue_downloads(&ac).unwrap(), 0, "no duplicates");
        store.enqueue_downloads(&bc).unwrap();
        assert_eq!(store.next_downloads(5).unwrap(), [ac[0], bc[0]]);
        assert_eq!(store.next_downloads(1).unwrap(), [ac[0]]);

        // Done: the next chapter of that novel comes up; "1 of 3".
        store.save_chapter_text(ac[0], vec![(false, "x".into())]).unwrap();
        store.download_done(ac[0]).unwrap();
        drop(store);
        let store = Store::open(dir.path()).unwrap();
        let q = store.download_queue().unwrap();
        assert_eq!((q[0].book_id, q[0].done, q[0].total, q[0].next_chapter), (a, 1, 3, Some(2)));
        assert_eq!(store.next_downloads(5).unwrap(), [ac[1], bc[0]]);

        // Pause one novel; Pause All.
        store.pause_downloads(Some(a), true).unwrap();
        assert_eq!(store.next_downloads(5).unwrap(), [bc[0]]);
        store.pause_downloads(None, true).unwrap();
        assert!(store.next_downloads(5).unwrap().is_empty());
        assert!(store.download_queue().unwrap().iter().all(|r| r.paused));
        store.pause_downloads(None, false).unwrap();
        assert_eq!(store.next_downloads(5).unwrap(), [ac[1], bc[0]]);

        // A novel whose batch is complete leaves the queue; the device list shows it.
        for c in &bc {
            store.save_chapter_text(*c, vec![(false, "y".into())]).unwrap();
            store.download_done(*c).unwrap();
        }
        assert!(store.download_queue().unwrap().iter().all(|r| r.book_id != b));
        let dev = store.device_books().unwrap();
        assert_eq!(dev.iter().find(|d| d.book_id == b).map(|d| d.chapters), Some(2));
        assert_eq!(store.book_downloads(b).unwrap()[0].1, 2, "newest first");
    }

    #[test]
    fn failures_retry_then_wait_for_retry() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let (a, ac) = novel(&store, "https://x.example/a", 2);
        store.enqueue_downloads(&ac).unwrap();
        store.download_failed(ac[0], "timeout").unwrap();
        let q = &store.download_queue().unwrap()[0];
        assert!(q.retrying && q.failed_chapter.is_none());
        store.download_failed(ac[0], "timeout").unwrap();
        store.download_failed(ac[0], "timeout").unwrap();
        let q = &store.download_queue().unwrap()[0];
        assert_eq!(q.failed_chapter, Some(1));
        assert_eq!(store.next_downloads(5).unwrap(), [ac[1]], "the rest keep going");
        store.retry_downloads(a).unwrap();
        assert_eq!(store.next_downloads(5).unwrap(), [ac[0]]);
        assert_eq!(store.enqueue_downloads(&ac).unwrap(), 0);
        store.cancel_downloads(Some(a)).unwrap();
        assert!(store.download_queue().unwrap().is_empty());
    }
}
