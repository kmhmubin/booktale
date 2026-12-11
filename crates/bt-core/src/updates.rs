//! Update checks and the Recent tab (spec §9.8, Figma 4.1, 4.19). Fetching is the caller's job; this is the
//! bookkeeping: which novels to check, which chapters are new, and what Recent > New and History list.

use rusqlite::params;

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
    /// Library novels from sources (hidden ones too: their chapters are found, never shown).
    pub fn update_targets(&self) -> Result<Vec<UpdateTarget>> {
        let mut st = self.conn.prepare(
            "SELECT id, source_id, remote_id, title, total_chapters FROM books
             WHERE in_library = 1 AND deleted_at IS NULL AND source_id IS NOT NULL AND remote_id IS NOT NULL
             ORDER BY title COLLATE NOCASE",
        )?;
        let rows = st.query_map([], |r| {
            Ok(UpdateTarget {
                book_id: r.get(0)?,
                source_id: r.get(1)?,
                url: r.get(2)?,
                title: r.get(3)?,
                total_chapters: r.get(4)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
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
            "SELECT c.id, c.book_id, c.chapter_index, c.title, c.first_seen_at, c.is_read
             FROM chapters c JOIN books b ON b.id = c.book_id
             WHERE c.first_seen_at >= ?1 AND {SHOWN}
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
            })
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
        assert!(store.update_targets().unwrap().is_empty(), "only library novels are checked");
        store.restore_books(&[id]).unwrap();
        assert_eq!(store.update_targets().unwrap()[0].book_id, id);

        assert_eq!(store.mark_new_chapters(id).unwrap(), 0, "a novel's backlog is not new");
        store.save_remote(&novel(5)).unwrap();
        assert_eq!(store.mark_new_chapters(id).unwrap(), 2);
        assert_eq!(store.mark_new_chapters(id).unwrap(), 0, "stamped once");
        let new = store.new_chapters(0).unwrap();
        assert_eq!(new.iter().map(|c| c.chapter_index).collect::<Vec<_>>(), [3, 4]);

        store.set_hidden(&[id], true).unwrap();
        assert!(store.new_chapters(0).unwrap().is_empty(), "hidden books never show");
    }
}
