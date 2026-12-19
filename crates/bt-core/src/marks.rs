//! Marks: a highlighted passage inside one paragraph, with an optional note (Figma 3.71–3.73, 3.18).

use crate::storage::{Result, Store, now};

#[derive(Debug, Clone, PartialEq)]
pub struct Mark {
    pub id: i64,
    pub chapter_id: i64,
    /// Position in the book's chapter list.
    pub chapter_index: u32,
    pub paragraph_index: u32,
    /// Character offsets into the paragraph, `start..end`.
    pub start_offset: u32,
    pub end_offset: u32,
    /// Index into the highlight palette (0 gold, 1 rust, 2 green, 3 blue).
    pub colour: u8,
    pub note: String,
    pub text: String,
    /// Voice note or scribble as JSON (`{"voice":file,"secs":n}` / `{"strokes":[...]}`); '' for a highlight.
    pub media: String,
    pub created_at: i64,
    pub updated_at: i64,
}

impl Store {
    /// Highlight `start..end` of a paragraph. `text` is the selected passage.
    #[allow(clippy::too_many_arguments)]
    pub fn add_mark(
        &self,
        book_id: i64,
        chapter_id: i64,
        paragraph_index: u32,
        start: u32,
        end: u32,
        colour: u8,
        note: &str,
        text: &str,
        media: &str,
    ) -> Result<i64> {
        let (start, end) = (start.min(end), start.max(end));
        let t = now();
        self.conn.execute(
            "INSERT INTO marks(book_id, chapter_id, paragraph_index, start_offset, end_offset, colour, note, selected_text,
                               media, created_at, updated_at)
             VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?10)",
            rusqlite::params![book_id, chapter_id, paragraph_index, start, end, colour, note.trim(), text, media, t],
        )?;
        Ok(self.conn.last_insert_rowid())
    }

    /// Change a mark's colour and note (an empty note removes it).
    pub fn update_mark(&self, id: i64, colour: u8, note: &str) -> Result<()> {
        self.conn.execute(
            "UPDATE marks SET colour = ?2, note = ?3, updated_at = ?4 WHERE id = ?1",
            rusqlite::params![id, colour, note.trim(), now()],
        )?;
        Ok(())
    }

    /// Soft delete (kept for sync and Undo).
    pub fn delete_mark(&self, id: i64) -> Result<()> {
        let t = now();
        self.conn.execute(
            "UPDATE marks SET deleted_at = ?2, updated_at = ?2 WHERE id = ?1 AND deleted_at IS NULL",
            rusqlite::params![id, t],
        )?;
        Ok(())
    }

    /// Undo a delete.
    pub fn restore_mark(&self, id: i64) -> Result<()> {
        self.conn.execute(
            "UPDATE marks SET deleted_at = NULL, updated_at = ?2 WHERE id = ?1",
            rusqlite::params![id, now()],
        )?;
        Ok(())
    }

    /// Books with marks, most recently marked first: `(book id, count)` (Figma 7.22). Hidden novels left out.
    pub fn marked_books(&self) -> Result<Vec<(i64, u32)>> {
        let mut st = self.conn.prepare(
            "SELECT m.book_id, COUNT(*) FROM marks m JOIN books b ON b.id = m.book_id
             WHERE m.deleted_at IS NULL AND b.hidden_at IS NULL AND b.deleted_at IS NULL
             GROUP BY m.book_id ORDER BY MAX(m.created_at) DESC",
        )?;
        Ok(st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?)
    }

    /// A book's marks in reading order.
    pub fn marks(&self, book_id: i64) -> Result<Vec<Mark>> {
        let mut st = self.conn.prepare(
            "SELECT m.id, m.chapter_id, c.chapter_index, m.paragraph_index, m.start_offset, m.end_offset, m.colour,
                    m.note, m.selected_text, m.created_at, m.updated_at, m.media
             FROM marks m JOIN chapters c ON c.id = m.chapter_id
             WHERE m.book_id = ?1 AND m.deleted_at IS NULL
             ORDER BY c.chapter_index, m.paragraph_index, m.start_offset, m.id",
        )?;
        let rows = st.query_map([book_id], |r| {
            Ok(Mark {
                id: r.get(0)?,
                chapter_id: r.get(1)?,
                chapter_index: r.get(2)?,
                paragraph_index: r.get(3)?,
                start_offset: r.get(4)?,
                end_offset: r.get(5)?,
                colour: r.get(6)?,
                note: r.get(7)?,
                text: r.get(8)?,
                created_at: r.get(9)?,
                updated_at: r.get(10)?,
                media: r.get(11)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }
}

#[cfg(test)]
mod tests {
    use crate::storage::Store;

    #[test]
    fn add_update_list_delete_restore() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path()).unwrap();
        let book = store
            .import_bytes("t.txt", "Chapter 1\n\nOne two.\n\nChapter 2\n\nThree four.".as_bytes())
            .unwrap();
        let ch = store.chapters(book).unwrap();

        let b = store.add_mark(book, ch[1].id, 1, 6, 0, 2, "", "Three", "").unwrap();
        let a = store.add_mark(book, ch[0].id, 1, 0, 3, 0, "  turns.  ", "One", r#"{"voice":"a.m4a"}"#).unwrap();

        let list = store.marks(book).unwrap();
        assert_eq!(list.iter().map(|m| m.id).collect::<Vec<_>>(), [a, b], "reading order");
        assert_eq!((list[1].start_offset, list[1].end_offset), (0, 6), "range normalised");
        assert_eq!(list[0].note, "turns.");
        assert_eq!(list[0].media, r#"{"voice":"a.m4a"}"#);

        store.update_mark(a, 3, "").unwrap();
        let m = &store.marks(book).unwrap()[0];
        assert_eq!((m.colour, m.note.as_str()), (3, ""));

        store.delete_mark(a).unwrap();
        assert_eq!(store.marks(book).unwrap().len(), 1);
        store.restore_mark(a).unwrap();
        assert_eq!(store.marks(book).unwrap().len(), 2);
    }
}
