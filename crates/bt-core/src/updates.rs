//! Update checks and the Recent tab (spec §9.8, Figma 4.1, 4.19). Fetching is the caller's job; this is the
//! bookkeeping: which novels to check, which chapters are new, and what Recent > New and History list.

use rusqlite::params;

use crate::settings::UpdatePrefs;
use crate::storage::{Result, Store, now};

/// A library novel from a source, to check for new chapters.
#[derive(Debug, Clone, PartialEq)]
pub struct UpdateTarget {
    pub book_id: i64,
    pub source_id: String,
    pub url: String,
    pub title: String,
    /// Chapters on the device now.
    pub total_chapters: u32,
}

/// A chapter a check found (Recent > New).
#[derive(Debug, Clone, PartialEq)]
pub struct NewChapter {
    pub chapter_id: i64,
    pub book_id: i64,
    pub chapter_index: u32,
    pub title: String,
    pub first_seen_at: i64,
    pub is_read: bool,
    pub downloaded: bool,
}

/// A novel whose last update check failed (Update Problems, Figma 4.31).
#[derive(Debug, Clone, PartialEq)]
pub struct UpdateProblem {
    pub book_id: i64,
    /// The failure kind, as the app names it (e.g. "notResponding").
    pub problem: String,
    /// Page to verify in a browser, for site checks.
    pub url: Option<String>,
    /// When it started failing this way (unix s).
    pub since: i64,
}

/// The last place read in a book (Recent > History).
#[derive(Debug, Clone, PartialEq)]
pub struct HistoryEntry {
    pub book_id: i64,
    pub chapter_index: u32,
    /// How far into that chapter, 0–1.
    pub fraction: f64,
    pub read_at: i64,
}

const SHOWN: &str = "b.in_library = 1 AND b.hidden_at IS NULL AND b.deleted_at IS NULL";

impl Store {
    /// Library novels from sources that Update Settings lets through (hidden ones too: their chapters are
    /// found, never shown), and how many library novels from sources there are in all.
    pub fn update_targets(&self, prefs: &UpdatePrefs) -> Result<(Vec<UpdateTarget>, u32)> {
        const ONLINE: &str =
            "in_library = 1 AND deleted_at IS NULL AND source_id IS NOT NULL AND remote_id IS NOT NULL";
        let total: u32 = self.conn.query_row(&format!("SELECT count(*) FROM books WHERE {ONLINE}"), [], |r| r.get(0))?;
        let mut st = self.conn.prepare(&format!(
            "SELECT id, source_id, remote_id, title, total_chapters FROM books b
             WHERE {ONLINE}
               AND (?1 IS NULL OR EXISTS(SELECT 1 FROM book_shelves s WHERE s.book_id = b.id AND s.shelf_id = ?1))
               AND NOT (?2 AND EXISTS(SELECT 1 FROM novel_meta m WHERE m.book_id = b.id AND lower(m.status) LIKE 'complete%'))
               AND NOT (?3 AND NOT EXISTS(SELECT 1 FROM reading_progress p WHERE p.book_id = b.id))
             ORDER BY title COLLATE NOCASE"
        ))?;
        let rows = st.query_map(params![prefs.shelf, prefs.skip_completed, prefs.skip_unstarted], |r| {
            Ok(UpdateTarget {
                book_id: r.get(0)?,
                source_id: r.get(1)?,
                url: r.get(2)?,
                title: r.get(3)?,
                total_chapters: r.get(4)?,
            })
        })?;
        Ok((rows.collect::<rusqlite::Result<_>>()?, total))
    }

    /// After a check saved the whole chapter list: chapters past the last check's count are new (stamped now).
    /// The first check only sets the baseline. Returns how many are new.
    pub fn mark_new_chapters(&self, book_id: i64) -> Result<u32> {
        let tx = self.conn.unchecked_transaction()?;
        let synced: Option<i64> = tx.query_row("SELECT chapters_synced FROM books WHERE id = ?1", [book_id], |r| r.get(0))?;
        let new = match synced {
            Some(n) => tx.execute(
                "UPDATE chapters SET first_seen_at = ?3 WHERE book_id = ?1 AND chapter_index >= ?2 AND first_seen_at IS NULL",
                params![book_id, n, now()],
            )?,
            None => 0,
        };
        tx.execute("UPDATE books SET chapters_synced = total_chapters WHERE id = ?1", [book_id])?;
        tx.commit()?;
        Ok(new as u32)
    }

    /// Chapters found by checks since `since` (unix s), newest first, for library novels that are not hidden.
    pub fn new_chapters(&self, since: i64) -> Result<Vec<NewChapter>> {
        let mut st = self.conn.prepare(&format!(
            "SELECT c.id, c.book_id, c.chapter_index, c.title, c.first_seen_at, c.is_read,
                    c.content_rel_path IS NOT NULL
             FROM chapters c JOIN books b ON b.id = c.book_id
             WHERE c.first_seen_at >= ?1 AND c.first_seen_at > COALESCE(b.recent_hidden_at, 0) AND {SHOWN}
             ORDER BY c.first_seen_at DESC, c.book_id, c.chapter_index"
        ))?;
        let rows = st.query_map([since], |r| {
            Ok(NewChapter {
                chapter_id: r.get(0)?,
                book_id: r.get(1)?,
                chapter_index: r.get(2)?,
                title: r.get(3)?,
                first_seen_at: r.get(4)?,
                is_read: r.get(5)?,
                downloaded: r.get(6)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Record a failed check. `since` stays put while the novel keeps failing the same way.
    pub fn set_update_problem(&self, book_id: i64, problem: &str, url: Option<&str>) -> Result<()> {
        self.conn.execute(
            "INSERT INTO update_problems(book_id, problem, url, since) VALUES(?1, ?2, ?3, ?4)
             ON CONFLICT(book_id) DO UPDATE SET url = excluded.url,
                 since = CASE WHEN problem = excluded.problem THEN since ELSE excluded.since END,
                 problem = excluded.problem",
            params![book_id, problem, url, now()],
        )?;
        Ok(())
    }

    /// Hide a novel's current new chapters from Recent (4.11); `at` None shows them again (Undo).
    /// Returns the previous value, for Undo.
    pub fn set_recent_hidden(&self, book_id: i64, at: Option<i64>) -> Result<Option<i64>> {
        let old = self.conn.query_row("SELECT recent_hidden_at FROM books WHERE id = ?1", [book_id], |r| r.get(0))?;
        self.conn.execute("UPDATE books SET recent_hidden_at = ?2 WHERE id = ?1", params![book_id, at])?;
        Ok(old)
    }

    pub fn clear_update_problem(&self, book_id: i64) -> Result<()> {
        self.conn.execute("DELETE FROM update_problems WHERE book_id = ?1", [book_id])?;
        Ok(())
    }

    /// Failing library novels that are not hidden, oldest problem first.
    pub fn update_problems(&self) -> Result<Vec<UpdateProblem>> {
        let mut st = self.conn.prepare(&format!(
            "SELECT p.book_id, p.problem, p.url, p.since FROM update_problems p JOIN books b ON b.id = p.book_id
             WHERE {SHOWN} ORDER BY p.since, b.title COLLATE NOCASE"
        ))?;
        let rows = st.query_map([], |r| {
            Ok(UpdateProblem { book_id: r.get(0)?, problem: r.get(1)?, url: r.get(2)?, since: r.get(3)? })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Books read, newest first, with where reading stopped. Hidden books never appear (spec §5).
    pub fn history(&self, limit: u32) -> Result<Vec<HistoryEntry>> {
        let mut st = self.conn.prepare(
            "SELECT b.id, c.chapter_index, p.fraction, b.last_read_at
             FROM books b JOIN reading_progress p ON p.book_id = b.id JOIN chapters c ON c.id = p.chapter_id
             WHERE b.last_read_at IS NOT NULL AND b.hidden_at IS NULL AND b.deleted_at IS NULL
             ORDER BY b.last_read_at DESC LIMIT ?1",
        )?;
        let rows = st.query_map([limit], |r| {
            Ok(HistoryEntry { book_id: r.get(0)?, chapter_index: r.get(1)?, fraction: r.get(2)?, read_at: r.get(3)? })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }
}

#[cfg(test)]
mod tests {
    use crate::remote::RemoteNovel;
    use crate::settings::UpdatePrefs;
    use crate::storage::Store;

    fn novel(chapters: usize) -> RemoteNovel {
        RemoteNovel {
            source_id: "s".into(),
            url: "https://x.example/n".into(),
            title: "N".into(),
            author: None,
            synopsis: None,
            cover_url: None,
            chapters: (1..=chapters).map(|i| (format!("Chapter {i}"), format!("https://x.example/n/{i}"))).collect(),
        }
    }

    #[test]
    fn first_check_is_the_baseline_then_later_chapters_are_new() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let id = store.save_remote(&novel(3)).unwrap();
        let all = UpdatePrefs::default();
        assert!(store.update_targets(&all).unwrap().0.is_empty(), "only library novels are checked");
        store.restore_books(&[id]).unwrap();
        assert_eq!(store.update_targets(&all).unwrap().0[0].book_id, id);
        let unstarted = UpdatePrefs { skip_unstarted: true, ..all.clone() };
        assert_eq!(store.update_targets(&unstarted).unwrap(), (vec![], 1), "never opened: skipped, still counted");
        let shelf = UpdatePrefs { shelf: Some(99), ..all };
        assert!(store.update_targets(&shelf).unwrap().0.is_empty());

        assert_eq!(store.mark_new_chapters(id).unwrap(), 0, "a novel's backlog is not new");
        store.save_remote(&novel(5)).unwrap();
        assert_eq!(store.mark_new_chapters(id).unwrap(), 2);
        assert_eq!(store.mark_new_chapters(id).unwrap(), 0, "stamped once");
        let new = store.new_chapters(0).unwrap();
        assert_eq!(new.iter().map(|c| c.chapter_index).collect::<Vec<_>>(), [3, 4]);
        assert_eq!(store.set_recent_hidden(id, Some(crate::storage::now())).unwrap(), None);
        assert!(store.new_chapters(0).unwrap().is_empty(), "hidden from Recent");
        store.set_recent_hidden(id, None).unwrap();
        assert_eq!(store.new_chapters(0).unwrap().len(), 2, "Undo");

        store.set_update_problem(id, "notResponding", None).unwrap();
        let since = store.update_problems().unwrap()[0].since;
        store.set_update_problem(id, "notResponding", None).unwrap();
        assert_eq!(store.update_problems().unwrap()[0].since, since, "same problem keeps its start");
        store.clear_update_problem(id).unwrap();
        assert!(store.update_problems().unwrap().is_empty());
        store.set_update_problem(id, "broken", None).unwrap();

        store.set_hidden(&[id], true).unwrap();
        assert!(store.new_chapters(0).unwrap().is_empty(), "hidden books never show");
        assert!(store.update_problems().unwrap().is_empty(), "hidden books never show");
    }
}
