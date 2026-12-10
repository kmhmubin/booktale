//! Bookmarks: a saved place in a chapter, with a short excerpt for the list (Figma 3.16).

use crate::storage::{Result, Store, now};

#[derive(Debug, Clone, PartialEq)]
pub struct Bookmark {
    pub id: i64,
    pub chapter_id: i64,
    /// Position in the book's chapter list.
    pub chapter_index: u32,
    pub paragraph_index: u32,
    pub start_offset: u32,
    pub excerpt: String,
    pub created_at: i64,
}

/// Excerpts are trimmed to this many characters (the list shows two lines).
const EXCERPT_CHARS: usize = 160;

impl Store {
    /// Bookmark a paragraph. Bookmarking the same paragraph again returns the existing one.
    pub fn add_bookmark(
        &self,
        book_id: i64,
        chapter_id: i64,
        paragraph_index: u32,
        start_offset: u32,
        text: &str,
    ) -> Result<i64> {
        if let Some(id) = self
            .conn
            .query_row(
                "SELECT id FROM bookmarks WHERE chapter_id = ?1 AND paragraph_index = ?2 AND deleted_at IS NULL",
                rusqlite::params![chapter_id, paragraph_index],
                |r| r.get(0),
            )
            .map(Some)
            .or_else(|e| {
                if matches!(e, rusqlite::Error::QueryReturnedNoRows) {
                    Ok(None)
                } else {
                    Err(e)
                }
            })?
        {
            return Ok(id);
        }
        let excerpt: String = text
            .split_whitespace()
            .collect::<Vec<_>>()
            .join(" ")
            .chars()
            .take(EXCERPT_CHARS)
            .collect();
        let t = now();
        self.conn.execute(
            "INSERT INTO bookmarks(book_id, chapter_id, paragraph_index, start_offset, selected_text, created_at, updated_at)
             VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?6)",
            rusqlite::params![book_id, chapter_id, paragraph_index, start_offset, excerpt, t],
        )?;
        Ok(self.conn.last_insert_rowid())
    }

    /// Soft delete (kept for sync and Undo).
    pub fn delete_bookmark(&self, id: i64) -> Result<()> {
        let t = now();
        self.conn.execute(
            "UPDATE bookmarks SET deleted_at = ?2, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NULL",
            rusqlite::params![id, t],
        )?;
        Ok(())
    }

    /// Undo a delete.
    pub fn restore_bookmark(&self, id: i64) -> Result<()> {
        self.conn.execute(
            "UPDATE bookmarks SET deleted_at = NULL, updated_at = ?2 WHERE id = ?1",
            rusqlite::params![id, now()],
        )?;
        Ok(())
    }

    /// A book's bookmarks, newest first.
    pub fn bookmarks(&self, book_id: i64) -> Result<Vec<Bookmark>> {
        let mut st = self.conn.prepare(
            "SELECT b.id, b.chapter_id, c.chapter_index, b.paragraph_index, b.start_offset, b.selected_text, b.created_at
             FROM bookmarks b JOIN chapters c ON c.id = b.chapter_id
             WHERE b.book_id = ?1 AND b.deleted_at IS NULL
             ORDER BY b.created_at DESC, b.id DESC",
        )?;
        let rows = st.query_map([book_id], |r| {
            Ok(Bookmark {
                id: r.get(0)?,
                chapter_id: r.get(1)?,
                chapter_index: r.get(2)?,
                paragraph_index: r.get(3)?,
                start_offset: r.get(4)?,
                excerpt: r.get(5)?,
                created_at: r.get(6)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }
}

#[cfg(test)]
mod tests {
    use crate::storage::Store;

    #[test]
    fn add_list_delete_restore() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path()).unwrap();
        let book = store
            .import_bytes("t.txt", "Chapter 1\n\nOne.\n\nChapter 2\n\nTwo.".as_bytes())
            .unwrap();
        let ch = store.chapters(book).unwrap();
        let long = "word ".repeat(100);

        let a = store.add_bookmark(book, ch[0].id, 1, 10, "  One.\n").unwrap();
        let b = store.add_bookmark(book, ch[1].id, 0, 0, &long).unwrap();
        assert_eq!(
            store.add_bookmark(book, ch[0].id, 1, 10, "One.").unwrap(),
            a,
            "same paragraph, same bookmark"
        );

        let list = store.bookmarks(book).unwrap();
        assert_eq!(list.iter().map(|m| m.id).collect::<Vec<_>>(), [b, a]);
        assert_eq!(list[1].excerpt, "One.");
        assert_eq!(list[0].excerpt.chars().count(), 160);
        assert_eq!(list[0].chapter_index, ch[1].chapter_index);

        store.delete_bookmark(a).unwrap();
        assert_eq!(store.bookmarks(book).unwrap().len(), 1);
        store.restore_bookmark(a).unwrap();
        assert_eq!(store.bookmarks(book).unwrap().len(), 2);
    }
}
