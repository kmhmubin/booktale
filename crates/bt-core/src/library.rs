//! Library views: shelves and the Hidden Shelf (spec §9.5).
//!
//! Every query that lists books takes a [`Visibility`]. Only the Hidden Shelf screen asks for
//! `OnlyHidden`; the UI never filters, so a new screen cannot leak hidden books by mistake.

use rusqlite::{OptionalExtension, params};

use crate::model::Book;
use crate::storage::{Error, Result, Store, now};

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub enum Visibility {
    #[default]
    ExcludeHidden,
    OnlyHidden,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Shelf {
    pub id: i64,
    pub name: String,
    /// Visible (not hidden) books on the shelf.
    pub book_count: u32,
}

impl Store {
    /// Library books, most recently read first. `shelf` narrows to one shelf ("All" = `None`).
    pub fn books(&self, visibility: Visibility, shelf: Option<i64>) -> Result<Vec<Book>> {
        let hidden = match visibility {
            Visibility::ExcludeHidden => "b.hidden_at IS NULL",
            Visibility::OnlyHidden => "b.hidden_at IS NOT NULL",
        };
        self.books_where(
            &format!(
                "b.in_library = 1 AND {hidden}
                 AND (?1 IS NULL OR EXISTS (SELECT 1 FROM book_shelves s WHERE s.book_id = b.id AND s.shelf_id = ?1))"
            ),
            shelf,
        )
    }

    /// One book, in the library or not (an online novel being read before it is added).
    pub fn book(&self, id: i64) -> Result<Option<Book>> {
        Ok(self.books_where("b.id = ?1", Some(id))?.pop())
    }

    fn books_where(&self, cond: &str, p: Option<i64>) -> Result<Vec<Book>> {
        let sql = format!(
            "SELECT b.id, b.book_key, b.title, b.author, b.total_chapters, b.last_read_at, c.chapter_index, b.cover_rel_path,
                    b.added_at,
                    coalesce((SELECT max(fetched_at) FROM chapters x WHERE x.book_id = b.id), b.added_at),
                    -- Chapters after the furthest read one. Numbered 0..n-1 with no gap (chapter_rows = n), that's
                    -- n-1 minus its index; otherwise count them.
                    (SELECT CASE WHEN lo = 0 AND hi = b.chapter_rows - 1 THEN hi - read
                                 ELSE (SELECT count(*) FROM chapters x WHERE x.book_id = b.id AND x.chapter_index > read)
                            END
                     FROM (SELECT (SELECT min(chapter_index) FROM chapters x WHERE x.book_id = b.id) lo,
                                  (SELECT max(chapter_index) FROM chapters x WHERE x.book_id = b.id) hi,
                                  coalesce((SELECT max(y.chapter_index) FROM chapters y
                                            WHERE y.book_id = b.id AND y.is_read = 1), -1) read)),
                    f.book_id IS NOT NULL OR NOT EXISTS (SELECT 1 FROM chapters x WHERE x.book_id = b.id AND x.content_rel_path IS NULL),
                    b.cover_url, b.source_id, b.remote_id, f.book_id IS NOT NULL, coalesce(f.as_text AND f.state = 1, 0)
             FROM books b LEFT JOIN pdf_books f ON f.book_id = b.id
             LEFT JOIN reading_progress p ON p.book_id = b.id LEFT JOIN chapters c ON c.id = p.chapter_id
             WHERE b.deleted_at IS NULL AND {cond}
             ORDER BY b.last_read_at IS NULL, b.last_read_at DESC, b.added_at DESC"
        );
        let mut st = self.conn.prepare(&sql)?;
        let rows = st.query_map([p], |r| {
            Ok(Book {
                id: r.get(0)?,
                book_key: r.get(1)?,
                title: r.get(2)?,
                author: r.get(3)?,
                total_chapters: r.get(4)?,
                last_read_at: r.get(5)?,
                current_chapter_index: r.get(6)?,
                cover_rel_path: r.get(7)?,
                added_at: r.get(8)?,
                latest_chapter_at: r.get(9)?,
                unread: r.get(10)?,
                downloaded: r.get(11)?,
                cover_url: r.get(12)?,
                source_id: r.get(13)?,
                remote_url: r.get(14)?,
                pdf: r.get(15)?,
                pdf_as_text: r.get(16)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Mark every chapter of these books read, or all unread again (the reading position is kept, but the
    /// furthest chapter resets so the unread count is the whole book). Returns the chapters that changed,
    /// for Undo ([`Store::set_chapters_read`]).
    pub fn mark_books_read(&self, book_ids: &[i64], read: bool) -> Result<Vec<i64>> {
        let tx = self.conn.unchecked_transaction()?;
        let t = now();
        let mut changed = Vec::new();
        for id in book_ids {
            let mut st = tx.prepare_cached("UPDATE chapters SET is_read = ?2, read_at = CASE WHEN ?2 THEN ?3 END WHERE book_id = ?1 AND is_read != ?2 RETURNING id")?;
            let ids = st.query_map(params![id, read, t], |r| r.get(0))?.collect::<rusqlite::Result<Vec<i64>>>()?;
            changed.extend(ids);
            drop(st);
            if !read {
                tx.execute("UPDATE reading_progress SET furthest_chapter_index = -1 WHERE book_id = ?1", [id])?;
            }
            tx.execute("UPDATE books SET updated_at = ?2 WHERE id = ?1", params![id, t])?;
        }
        tx.commit()?;
        Ok(changed)
    }

    /// Set these chapters read or unread (Undo of Mark as Read).
    pub fn set_chapters_read(&self, chapter_ids: &[i64], read: bool) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        let t = now();
        for id in chapter_ids {
            tx.execute("UPDATE chapters SET is_read = ?2, read_at = CASE WHEN ?2 THEN ?3 END WHERE id = ?1", params![id, read, t])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Take books out of the library (Figma 1.23, 1.30). Their text stays until [`Store::purge_removed`] runs at
    /// the next launch, so Undo ([`Store::restore_books`]) is instant. Rows always stay: adding the same file
    /// again brings back notes, bookmarks, shelves and progress.
    pub fn remove_books(&self, book_ids: &[i64]) -> Result<()> {
        self.set_in_library(book_ids, false)
    }

    pub fn restore_books(&self, book_ids: &[i64]) -> Result<()> {
        self.set_in_library(book_ids, true)
    }

    fn set_in_library(&self, book_ids: &[i64], on: bool) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        let t = now();
        for id in book_ids {
            tx.execute("UPDATE books SET in_library = ?2, updated_at = ?3 WHERE id = ?1", params![id, on, t])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Delete Booktale's copy of the text and file of removed books. Called when the library opens.
    pub fn purge_removed(&self) -> Result<()> {
        let ids: Vec<i64> = {
            let mut st = self.conn.prepare("SELECT id FROM books WHERE in_library = 0 AND file_rel_path IS NOT NULL")?;
            st.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?
        };
        // Books removed after their file was already purged still hold fetched details.
        let stale: Vec<i64> = {
            let mut st = self.conn.prepare(
                "SELECT lm.book_id FROM local_meta lm JOIN books b ON b.id = lm.book_id WHERE b.in_library = 0",
            )?;
            st.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?
        };
        for id in stale {
            self.reset_local_meta(id)?;
        }
        for id in &ids {
            self.conn.execute(
                "UPDATE chapters SET content_rel_path = NULL, content_sha256 = NULL, byte_size = NULL, fetched_at = NULL WHERE book_id = ?1",
                [id],
            )?;
            self.conn.execute("UPDATE books SET file_rel_path = NULL WHERE id = ?1", [id])?;
            // ponytail: files go after the rows; a crash in between leaves orphan files, never dangling rows.
            for dir in ["content", "books"] {
                let _ = std::fs::remove_dir_all(self.path(&format!("{dir}/{id}")));
            }
        }
        Ok(())
    }

    /// Bytes of chapter text kept for online novels you opened but didn't add (Settings › Cached Pages, 7.42).
    pub fn cached_bytes(&self) -> Result<u64> {
        Ok(self.conn.query_row(
            "SELECT COALESCE(SUM(c.byte_size), 0) FROM chapters c JOIN books b ON b.id = c.book_id
             WHERE b.in_library = 0 AND b.file_rel_path IS NULL AND c.content_rel_path IS NOT NULL",
            [],
            |r| r.get::<_, i64>(0),
        )? as u64)
    }

    /// What the person's own books take: each file, and its text and pictures made ready to read.
    pub fn own_bytes(&self) -> Result<u64> {
        let text: i64 = self.conn.query_row(
            "SELECT COALESCE(SUM(c.byte_size), 0) FROM chapters c JOIN books b ON b.id = c.book_id
             WHERE b.in_library = 1 AND b.file_rel_path IS NOT NULL AND c.remote_url IS NULL",
            [],
            |r| r.get(0),
        )?;
        let size = |p: std::path::PathBuf| std::fs::metadata(p).map_or(0, |m| m.len());
        let mut st = self.conn.prepare("SELECT id, file_rel_path FROM books WHERE in_library = 1 AND file_rel_path IS NOT NULL")?;
        let rows = st.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))?;
        let mut all = text as u64;
        for row in rows {
            let (id, rel) = row?;
            all += size(self.path(&rel));
            let pictures = std::fs::read_dir(self.path(&format!("content/{id}/img"))).into_iter().flatten().flatten();
            all += pictures.map(|e| size(e.path())).sum::<u64>();
        }
        Ok(all)
    }

    /// Drop that text (7.43); it is fetched again if the novel is opened. Downloads in the library stay.
    pub fn clear_cached(&self) -> Result<u64> {
        let bytes = self.cached_bytes()?;
        let ids: Vec<i64> = {
            let mut st = self.conn.prepare("SELECT id FROM books WHERE in_library = 0 AND file_rel_path IS NULL")?;
            st.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?
        };
        for id in &ids {
            self.remove_downloads(*id);
            self.conn.execute(
                "UPDATE chapters SET content_rel_path = NULL, content_sha256 = NULL, byte_size = NULL, fetched_at = NULL WHERE book_id = ?1",
                [id],
            )?;
            let _ = std::fs::remove_dir_all(self.path(&format!("content/{id}")));
        }
        Ok(bytes)
    }

    /// Move books onto (`true`) or off (`false`) the Hidden Shelf. Also used for Undo.
    pub fn set_hidden(&self, book_ids: &[i64], hidden: bool) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        let t = now();
        for id in book_ids {
            tx.execute(
                "UPDATE books SET hidden_at = CASE WHEN ?2 THEN coalesce(hidden_at, ?3) END, updated_at = ?3 WHERE id = ?1",
                params![id, hidden, t],
            )?;
        }
        tx.commit()?;
        Ok(())
    }

    pub fn hidden_count(&self) -> Result<u32> {
        Ok(self.conn.query_row(
            "SELECT count(*) FROM books WHERE hidden_at IS NOT NULL AND in_library = 1 AND deleted_at IS NULL",
            [],
            |r| r.get(0),
        )?)
    }

    /// Shelves in the user's order.
    pub fn shelves(&self) -> Result<Vec<Shelf>> {
        let mut st = self.conn.prepare(
            "SELECT s.id, s.name,
                (SELECT count(*) FROM book_shelves bs JOIN books b ON b.id = bs.book_id
                 WHERE bs.shelf_id = s.id AND b.hidden_at IS NULL AND b.in_library = 1 AND b.deleted_at IS NULL)
             FROM shelves s WHERE s.deleted_at IS NULL ORDER BY s.sort_order, s.id",
        )?;
        let rows = st.query_map([], |r| Ok(Shelf { id: r.get(0)?, name: r.get(1)?, book_count: r.get(2)? }))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// A trimmed, non-empty name no other shelf uses (case-insensitive).
    fn shelf_name(&self, name: &str, except: Option<i64>) -> Result<String> {
        let name = name.split_whitespace().collect::<Vec<_>>().join(" ");
        if name.is_empty() {
            return Err(Error::Invalid("Shelf name can’t be empty.".into()));
        }
        let taken: Option<i64> = self
            .conn
            .query_row(
                "SELECT id FROM shelves WHERE deleted_at IS NULL AND lower(name) = lower(?1) AND id IS NOT ?2",
                params![name, except],
                |r| r.get(0),
            )
            .optional()?;
        if taken.is_some() {
            return Err(Error::Invalid(format!("You already have a shelf named “{name}”.")));
        }
        Ok(name)
    }

    /// New shelf at the end of the list.
    pub fn create_shelf(&self, name: &str) -> Result<i64> {
        let name = self.shelf_name(name, None)?;
        let t = now();
        self.conn.execute(
            "INSERT INTO shelves(name, sort_order, created_at, updated_at)
             VALUES (?1, (SELECT coalesce(max(sort_order), -1) + 1 FROM shelves WHERE deleted_at IS NULL), ?2, ?2)",
            params![name, t],
        )?;
        Ok(self.conn.last_insert_rowid())
    }

    pub fn rename_shelf(&self, id: i64, name: &str) -> Result<()> {
        let name = self.shelf_name(name, Some(id))?;
        self.conn.execute("UPDATE shelves SET name = ?1, updated_at = ?2 WHERE id = ?3", params![name, now(), id])?;
        Ok(())
    }

    /// Delete a shelf. Its books stay in the library. The row stays as a tombstone for sync.
    pub fn delete_shelf(&self, id: i64) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        tx.execute("DELETE FROM book_shelves WHERE shelf_id = ?1", [id])?;
        tx.execute("UPDATE shelves SET deleted_at = ?1, updated_at = ?1 WHERE id = ?2", params![now(), id])?;
        tx.commit()?;
        Ok(())
    }

    /// Set the shelf order to `ids` (first = leftmost chip).
    pub fn reorder_shelves(&self, ids: &[i64]) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        let t = now();
        for (i, id) in ids.iter().enumerate() {
            tx.execute("UPDATE shelves SET sort_order = ?1, updated_at = ?2 WHERE id = ?3", params![i as i64, t, id])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Shelves the book is on.
    pub fn book_shelf_ids(&self, book_id: i64) -> Result<Vec<i64>> {
        let mut st = self.conn.prepare("SELECT shelf_id FROM book_shelves WHERE book_id = ?1")?;
        let rows = st.query_map([book_id], |r| r.get(0))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Put the book on exactly these shelves (the Move to Shelf sheet's checkmarks).
    pub fn set_book_shelves(&self, book_id: i64, shelf_ids: &[i64]) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        let keep = serde_json::to_string(shelf_ids).map_err(Error::Doc)?;
        tx.execute(
            "DELETE FROM book_shelves WHERE book_id = ?1 AND shelf_id NOT IN (SELECT value FROM json_each(?2))",
            params![book_id, keep],
        )?;
        let t = now();
        for id in shelf_ids {
            tx.execute(
                "INSERT OR IGNORE INTO book_shelves(book_id, shelf_id, added_at)
                 SELECT ?1, id, ?3 FROM shelves WHERE id = ?2 AND deleted_at IS NULL",
                params![book_id, id, t],
            )?;
        }
        tx.commit()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store_with_books(n: usize) -> (tempfile::TempDir, Store, Vec<i64>) {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path()).unwrap();
        let ids = (0..n)
            .map(|i| store.import_bytes(&format!("book{i}.txt"), format!("Chapter 1\n\nText {i}.").as_bytes()).unwrap())
            .collect();
        (dir, store, ids)
    }

    #[test]
    fn own_books_take_their_file_text_and_pictures() {
        let (_d, mut store, ids) = store_with_books(1);
        let text: i64 = store.conn.query_row("SELECT byte_size FROM chapters WHERE book_id = ?1", [ids[0]], |r| r.get(0)).unwrap();
        let file = "Chapter 1\n\nText 0.".len() as u64;
        assert_eq!(store.own_bytes().unwrap(), text as u64 + file);
        let epub = crate::formats::epub_tests::sample_epub3();
        store.import_bytes("a.epub", &epub).unwrap();
        assert!(store.own_bytes().unwrap() > text as u64 + file + epub.len() as u64 + b"\x89PNGfig".len() as u64);
        store.remove_books(&ids).unwrap();
        assert!(store.own_bytes().unwrap() > epub.len() as u64);
    }

    fn ids(books: Vec<Book>) -> Vec<i64> {
        let mut v: Vec<i64> = books.into_iter().map(|b| b.id).collect();
        v.sort();
        v
    }

    #[test]
    fn hidden_books_only_on_hidden_shelf() {
        let (_d, store, b) = store_with_books(3);
        let shelf = store.create_shelf("Favourites").unwrap();
        store.set_book_shelves(b[1], &[shelf]).unwrap();
        store.set_hidden(&[b[1]], true).unwrap();

        assert_eq!(ids(store.books(Visibility::ExcludeHidden, None).unwrap()), [b[0], b[2]]);
        assert!(store.books(Visibility::ExcludeHidden, Some(shelf)).unwrap().is_empty(), "hidden leaks into shelves");
        assert_eq!(store.shelves().unwrap()[0].book_count, 0, "shelf count leaks hidden book");
        assert_eq!(ids(store.books(Visibility::OnlyHidden, None).unwrap()), [b[1]]);
        assert_eq!(store.hidden_count().unwrap(), 1);

        store.set_hidden(&[b[1]], false).unwrap(); // Undo
        assert_eq!(store.books(Visibility::ExcludeHidden, Some(shelf)).unwrap().len(), 1);
        assert!(store.books(Visibility::OnlyHidden, None).unwrap().is_empty());
    }

    #[test]
    fn shelves_create_rename_reorder_delete() {
        let (_d, store, b) = store_with_books(2);
        let a = store.create_shelf("  Reading   now ").unwrap();
        let c = store.create_shelf("Done").unwrap();
        assert!(matches!(store.create_shelf("reading NOW"), Err(Error::Invalid(_))));
        assert!(matches!(store.create_shelf("   "), Err(Error::Invalid(_))));
        assert!(matches!(store.rename_shelf(c, "Reading now"), Err(Error::Invalid(_))));
        store.rename_shelf(c, "Finished").unwrap();
        store.rename_shelf(c, "finished").unwrap(); // own name, other case: fine

        let names = |s: &Store| s.shelves().unwrap().into_iter().map(|x| x.name).collect::<Vec<_>>();
        assert_eq!(names(&store), ["Reading now", "finished"]);
        store.reorder_shelves(&[c, a]).unwrap();
        assert_eq!(names(&store), ["finished", "Reading now"]);

        store.set_book_shelves(b[0], &[a, c]).unwrap();
        store.set_book_shelves(b[1], &[a]).unwrap();
        assert_eq!(store.shelves().unwrap().iter().map(|s| s.book_count).collect::<Vec<_>>(), [1, 2]);
        store.set_book_shelves(b[0], &[c]).unwrap(); // unticks a
        assert_eq!(ids(store.books(Visibility::ExcludeHidden, Some(a)).unwrap()), [b[1]]);

        store.delete_shelf(c).unwrap();
        assert_eq!(names(&store), ["Reading now"]);
        assert_eq!(store.book_shelf_ids(b[0]).unwrap(), Vec::<i64>::new());
        assert_eq!(store.books(Visibility::ExcludeHidden, None).unwrap().len(), 2, "books stay in library");
        store.create_shelf("finished").unwrap(); // name free again after delete
        store.set_book_shelves(b[0], &[c]).unwrap(); // deleted shelf ignored
        assert!(store.book_shelf_ids(b[0]).unwrap().is_empty());
    }
}
