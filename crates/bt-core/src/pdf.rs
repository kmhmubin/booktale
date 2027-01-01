//! PDF books: the file as it is, for Original Pages, and its text as chapters, for Read as Text. Import only copies
//! the file and lays out chapters, so a book of any size opens at once; its text is read in the background and lands
//! with [Store::set_pdf_text]. Both views share `reading_progress`: `pdf_books.starts` says where each page begins.

use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};

use rusqlite::{OptionalExtension, params};
use sha2::{Digest, Sha256};

use crate::folder::Mode;
use crate::formats::{ParsedBook, PdfMark, PdfPart, PdfText, chapter, page_starts, pdf_parts};
use crate::storage::{Error, FileSource, Result, Store, hex, now};

/// `pdf_books.state`.
pub const WAITING: u32 = 0;
pub const TEXT: u32 = 1;
pub const NO_TEXT: u32 = 2;

/// A PDF as Dart found it, on its way into the library.
pub struct NewPdf {
    pub file_name: String,
    pub title: Option<String>,
    pub author: Option<String>,
    pub pages: u32,
    pub marks: Vec<PdfMark>,
    pub cover: Option<(Vec<u8>, String)>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct PdfInfo {
    /// The PDF itself; `None` when it isn't on this device (a restored backup).
    pub path: Option<PathBuf>,
    pub pages: u32,
    pub state: u32,
    /// Read as Text was the last view used.
    pub as_text: bool,
    /// Where reading is, from 0.
    pub page: u32,
    pub chapter_pages: Vec<u32>,
}

struct Row {
    pages: u32,
    state: u32,
    as_text: bool,
    outlined: bool,
    page: u32,
    chapter_pages: Vec<u32>,
    starts: Vec<(u32, u32)>,
}

/// The file's key, read as a stream: a PDF can be larger than the phone's memory.
pub fn pdf_sha(path: &Path) -> Result<String> {
    sha_of(std::fs::File::open(path)?)
}

pub(crate) fn sha_of(mut f: std::fs::File) -> Result<String> {
    let mut h = Sha256::new();
    let mut buf = vec![0u8; 1 << 20];
    loop {
        match f.read(&mut buf)? {
            0 => return Ok(hex(&h.finalize())),
            n => h.update(&buf[..n]),
        }
    }
}

/// The page a saved place is on. Pages can share a place (pictures, a long paragraph): `exact` settles which.
fn page_of(starts: &[(u32, u32)], at: (u32, u32), exact: u32) -> u32 {
    if starts.get(exact as usize) == Some(&at) {
        return exact;
    }
    (starts.partition_point(|&s| s <= at) as u32).saturating_sub(1)
}

impl Store {
    /// The library's book with this file, if it is there already.
    pub fn book_with_sha(&self, sha: &str) -> Result<Option<i64>> {
        self.has_file(sha)
    }

    /// Add a PDF. `file` (ours to take: it is moved when it can be) goes into the book's folder; `sha` is the picked
    /// file's, which differs from `file`'s when that is an unlocked copy.
    pub fn import_pdf(&mut self, file: &Path, sha: &str, pdf: NewPdf) -> Result<i64> {
        if pdf.pages == 0 {
            return Err(Error::Empty);
        }
        if let Some(id) = self.book_with_sha(sha)?
            && self.pdf_row(id)?.is_some()
        {
            return Ok(id);
        }
        // A removed book coming back keeps the chapters it had, so its notes and place still fit.
        let key = format!("local:{}", &sha[..16]);
        let known: Option<i64> = self.conn.query_row("SELECT id FROM books WHERE book_key = ?1", [&key], |r| r.get(0)).optional()?;
        let before = known.and_then(|id| Some((id, self.pdf_row(id).ok()??)));
        let (parts, outlined) = match &before {
            Some((id, row)) => (self.pdf_chapters(*id, row)?, row.outlined),
            None => (pdf_parts(&pdf.marks, pdf.pages), !pdf.marks.is_empty()),
        };
        let chapter_pages: Vec<u32> = parts.iter().map(|p| p.page).collect();
        let book = ParsedBook {
            title: pdf.title,
            author: pdf.author,
            language: None,
            cover: pdf.cover,
            images: Vec::new(),
            chapters: parts.into_iter().map(|p| chapter(p.title, [])).collect(),
        };
        let id = self.import_with(&pdf.file_name, sha, &FileSource::Take(file), book)?;
        match before {
            // Places saved in it still count in the old text's blocks, which reading it again brings back.
            Some(_) => self.conn.execute("UPDATE pdf_books SET state = 0, as_text = 0 WHERE book_id = ?1", [id])?,
            None => self.conn.execute(
                "INSERT OR REPLACE INTO pdf_books(book_id, pages, outlined, chapter_pages, starts) VALUES (?1, ?2, ?3, ?4, ?5)",
                params![
                    id,
                    pdf.pages,
                    outlined,
                    serde_json::to_string(&chapter_pages)?,
                    serde_json::to_string(&page_starts(&chapter_pages, pdf.pages))?
                ],
            )?,
        };
        Ok(id)
    }

    fn pdf_row(&self, book_id: i64) -> Result<Option<Row>> {
        let row = self
            .conn
            .query_row(
                "SELECT pages, state, as_text, outlined, page, chapter_pages, starts FROM pdf_books WHERE book_id = ?1",
                [book_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get::<_, String>(5)?, r.get::<_, String>(6)?)),
            )
            .optional()?;
        let Some((pages, state, as_text, outlined, page, cp, st)) = row else { return Ok(None) };
        Ok(Some(Row { pages, state, as_text, outlined, page, chapter_pages: serde_json::from_str(&cp)?, starts: serde_json::from_str(&st)? }))
    }

    /// The chapters as they are now, to read the text into.
    fn pdf_chapters(&self, book_id: i64, row: &Row) -> Result<Vec<PdfPart>> {
        let titles = self.chapters(book_id)?;
        Ok(titles.into_iter().zip(&row.chapter_pages).map(|(c, &page)| PdfPart { title: c.title, page, top: None }).collect())
    }

    /// `None`: not a PDF.
    pub fn pdf_info(&self, book_id: i64) -> Result<Option<PdfInfo>> {
        let Some(row) = self.pdf_row(book_id)? else { return Ok(None) };
        let rel: Option<String> = self.conn.query_row("SELECT file_rel_path FROM books WHERE id = ?1", [book_id], |r| r.get(0))?;
        let at: Option<(u32, u32)> = self
            .conn
            .query_row(
                "SELECT c.chapter_index, p.paragraph_index FROM reading_progress p JOIN chapters c ON c.id = p.chapter_id WHERE p.book_id = ?1",
                [book_id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        Ok(Some(PdfInfo {
            path: rel.map(|r| self.path(&r)).filter(|p| p.exists()),
            pages: row.pages,
            state: row.state,
            as_text: row.as_text && row.state == TEXT,
            page: at.map_or(row.page, |at| page_of(&row.starts, at, row.page)).min(row.pages.saturating_sub(1)),
            chapter_pages: row.chapter_pages,
        }))
    }

    /// The page on screen in Original Pages.
    pub fn save_pdf_page(&self, book_id: i64, page: u32) -> Result<()> {
        let row = self.pdf_row(book_id)?.ok_or(Error::NotFound)?;
        let page = page.min(row.pages.saturating_sub(1));
        self.conn.execute("UPDATE pdf_books SET page = ?2 WHERE book_id = ?1", params![book_id, page])?;
        let (c, block, fraction) = self.pdf_place(&row.starts, &row.chapter_pages, row.pages, page);
        let chapter_id: i64 =
            self.conn.query_row("SELECT id FROM chapters WHERE book_id = ?1 AND chapter_index = ?2", params![book_id, c], |r| r.get(0))?;
        self.save_progress(book_id, chapter_id, block, 0, fraction)
    }

    /// (chapter, block, how far into the chapter) of a page.
    fn pdf_place(&self, starts: &[(u32, u32)], chapter_pages: &[u32], pages: u32, page: u32) -> (u32, u32, f64) {
        let (c, block) = starts.get(page as usize).copied().unwrap_or((0, 0));
        let from = chapter_pages.get(c as usize).copied().unwrap_or(0);
        let to = chapter_pages.iter().copied().find(|&p| p > from).unwrap_or(pages);
        (c, block, f64::from(page.saturating_sub(from)) / f64::from(to.saturating_sub(from).max(1)))
    }

    /// Where a bookmark on `page` belongs: (chapter id, block).
    pub fn pdf_mark_place(&self, book_id: i64, page: u32) -> Result<(i64, u32)> {
        let row = self.pdf_row(book_id)?.ok_or(Error::NotFound)?;
        let (c, block) = row.starts.get(page as usize).copied().unwrap_or((0, 0));
        let id = self.conn.query_row("SELECT id FROM chapters WHERE book_id = ?1 AND chapter_index = ?2", params![book_id, c], |r| r.get(0))?;
        Ok((id, block))
    }

    /// This book's bookmarks: (bookmark id, page).
    pub fn pdf_marks(&self, book_id: i64) -> Result<Vec<(i64, u32)>> {
        let Some(row) = self.pdf_row(book_id)? else { return Ok(Vec::new()) };
        let mut st = self.conn.prepare(
            "SELECT m.id, c.chapter_index, m.paragraph_index FROM bookmarks m JOIN chapters c ON c.id = m.chapter_id WHERE m.book_id = ?1",
        )?;
        let marks = st
            .query_map([book_id], |r| Ok((r.get(0)?, (r.get(1)?, r.get(2)?), ())))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(marks.into_iter().map(|(id, at, _)| (id, page_of(&row.starts, at, u32::MAX))).collect())
    }

    /// Point saved progress, if any, at `page` after the chapters changed. Not a read: "last read" stays.
    fn pdf_go(&self, book_id: i64, page: u32, starts: &[(u32, u32)]) -> Result<()> {
        let (c, block) = starts.get(page as usize).copied().unwrap_or((0, 0));
        self.conn.execute(
            "UPDATE reading_progress SET paragraph_index = ?3, char_offset = 0,
                 chapter_id = (SELECT id FROM chapters WHERE book_id = ?1 AND chapter_index = ?2) WHERE book_id = ?1",
            params![book_id, c, block],
        )?;
        Ok(())
    }

    pub fn set_pdf_as_text(&self, book_id: i64, on: bool) -> Result<()> {
        self.conn.execute("UPDATE pdf_books SET as_text = ?2 WHERE book_id = ?1", params![book_id, on])?;
        Ok(())
    }

    /// Books whose text hasn't been read yet, newest first, with their files.
    pub fn pdfs_waiting(&self) -> Result<Vec<(i64, PathBuf)>> {
        let mut st = self.conn.prepare(
            "SELECT b.id, b.file_rel_path FROM pdf_books p JOIN books b ON b.id = p.book_id
             WHERE p.state = 0 AND b.in_library = 1 AND b.file_rel_path IS NOT NULL ORDER BY b.added_at DESC, b.id DESC",
        )?;
        let rows = st.query_map([], |r| Ok((r.get(0)?, r.get::<_, String>(1)?)))?.collect::<rusqlite::Result<Vec<_>>>()?;
        Ok(rows.into_iter().map(|(id, rel)| (id, self.path(&rel))).filter(|(_, p)| p.exists()).collect())
    }

    /// The chapters to read the text into, and whether they come from the PDF's contents list.
    pub fn pdf_layout(&self, book_id: i64) -> Result<(Vec<PdfPart>, bool)> {
        let row = self.pdf_row(book_id)?.ok_or(Error::NotFound)?;
        Ok((self.pdf_chapters(book_id, &row)?, row.outlined))
    }

    /// The text is read: `None` when there is none worth reading. Chapters found in it replace the page ranges the
    /// book was imported with; read marks and the place are carried over by page.
    pub fn set_pdf_text(&mut self, book_id: i64, text: Option<PdfText>) -> Result<()> {
        let row = self.pdf_row(book_id)?.ok_or(Error::NotFound)?;
        let Some(text) = text else {
            self.conn.execute("UPDATE pdf_books SET state = 2, as_text = 0 WHERE book_id = ?1", [book_id])?;
            return Ok(());
        };
        let old = self.chapters(book_id)?;
        let same = old.len() == text.chapters.len() && row.chapter_pages == text.chapter_pages && row.starts == text.starts;
        let marks = if same { Vec::new() } else { self.pdf_marks(book_id)? };
        // Pages of the chapters marked read.
        let ends = |pages: &[u32], c: usize| pages.get(c + 1).copied().unwrap_or(row.pages);
        let read: Vec<(u32, u32)> = old
            .iter()
            .enumerate()
            .filter(|(c, ch)| ch.is_read && *c < row.chapter_pages.len())
            .map(|(c, _)| (row.chapter_pages[c], ends(&row.chapter_pages, c)))
            .collect();
        let covered = |a: u32, z: u32| (a..z.max(a + 1)).all(|p| read.iter().any(|r| r.0 <= p && p < r.1));
        let info_page = self.pdf_info(book_id)?.map_or(row.page, |i| i.page);

        let t = now();
        let tx = self.conn.unchecked_transaction()?;
        let count = text.chapters.len();
        for (i, ch) in text.chapters.into_iter().enumerate() {
            let id: i64 = tx.query_row(
                "INSERT INTO chapters(book_id, chapter_index, title, word_count) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(book_id, chapter_index) DO UPDATE SET title = excluded.title, word_count = excluded.word_count RETURNING id",
                params![book_id, i as i64, ch.title, ch.word_count],
                |r| r.get(0),
            )?;
            self.write_chapter(&tx, book_id, id, ch.blocks, t)?;
            if !same {
                let on = covered(text.chapter_pages[i], ends(&text.chapter_pages, i));
                tx.execute("UPDATE chapters SET is_read = ?2 WHERE id = ?1", params![id, on])?;
            }
        }
        tx.execute(
            "UPDATE pdf_books SET state = 1, page = ?2, chapter_pages = ?3, starts = ?4 WHERE book_id = ?1",
            params![book_id, info_page, serde_json::to_string(&text.chapter_pages)?, serde_json::to_string(&text.starts)?],
        )?;
        if !same {
            // Before the old rows go: progress and bookmarks point at them.
            self.pdf_go(book_id, info_page, &text.starts)?;
            for (id, page) in marks {
                let (c, block) = text.starts.get(page as usize).copied().unwrap_or((0, 0));
                tx.execute(
                    "UPDATE bookmarks SET paragraph_index = ?3, start_offset = 0,
                         chapter_id = (SELECT id FROM chapters WHERE book_id = ?4 AND chapter_index = ?2) WHERE id = ?1",
                    params![id, c, block, book_id],
                )?;
            }
        }
        tx.execute("DELETE FROM chapters WHERE book_id = ?1 AND chapter_index >= ?2", params![book_id, count as i64])?;
        tx.execute("UPDATE books SET total_chapters = ?2 WHERE id = ?1", params![book_id, count as i64])?;
        tx.commit()?;
        Ok(())
    }

    /// Open for [copy_out]; the copy itself runs without holding the library.
    pub fn open_local(&self, name: &str) -> Result<(std::fs::File, PathBuf)> {
        let rel = format!("Local/{name}");
        let tmp = self.root.join("tmp").join(format!("local-{}", now()));
        Ok((self.at(&rel).open(&rel, Mode::Read)?, tmp))
    }
}

pub fn copy_out(mut from: std::fs::File, to: &Path) -> Result<()> {
    if let Some(dir) = to.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let mut out = std::fs::File::create(to)?;
    io::copy(&mut from, &mut out)?;
    out.flush()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::formats::{PdfLine, PdfPage, parse_pdf};
    use crate::library::Visibility;

    fn pages(n: u32, every: u32) -> Vec<PdfPage> {
        let line = |text: String, right: f32, y: f32| PdfLine { text, left: 50.0, right, top: y + 8.0, bottom: y, em: 10.0 };
        (0..n)
            .map(|p| PdfPage {
                width: 400.0,
                height: 600.0,
                lines: [
                    p.is_multiple_of(every).then(|| line(format!("Chapter {}", p / every + 1), 120.0, 510.0)),
                    Some(line(format!("This is what page {p} says and it goes on right up to the margin"), 350.0, 480.0)),
                    Some(line("here.".into(), 80.0, 466.0)),
                ]
                .into_iter()
                .flatten()
                .collect(),
            })
            .collect()
    }

    fn store() -> (tempfile::TempDir, Store) {
        let d = tempfile::tempdir().unwrap();
        let s = Store::open(d.path().join("data")).unwrap();
        (d, s)
    }

    fn add(d: &tempfile::TempDir, s: &mut Store, n: u32, marks: Vec<PdfMark>) -> i64 {
        let f = d.path().join("picked.pdf");
        std::fs::write(&f, format!("%PDF-1.7 {n}")).unwrap();
        let sha = pdf_sha(&f).unwrap();
        let new = NewPdf { file_name: "My_Book.pdf".into(), title: None, author: Some("A".into()), pages: n, marks, cover: Some((vec![1], "png".into())) };
        s.import_pdf(&f, &sha, new).unwrap()
    }

    fn read_text(s: &mut Store, id: i64, p: Vec<PdfPage>) {
        let (parts, outlined) = s.pdf_layout(id).unwrap();
        s.set_pdf_text(id, parse_pdf(p, &parts, outlined)).unwrap();
    }

    #[test]
    fn opens_before_its_text_and_keeps_the_place_after() {
        let (d, mut s) = store();
        let id = add(&d, &mut s, 60, vec![]);
        assert!(!d.path().join("picked.pdf").exists(), "moved, not copied");
        let b = s.book(id).unwrap().unwrap();
        assert_eq!((b.title.as_str(), b.total_chapters, b.pdf), ("My Book", 3, true));
        let i = s.pdf_info(id).unwrap().unwrap();
        assert_eq!((i.pages, i.state, i.page, i.as_text), (60, WAITING, 0, false));
        assert!(i.path.unwrap().exists());
        assert_eq!(s.pdfs_waiting().unwrap().len(), 1);

        s.save_pdf_page(id, 34).unwrap();
        assert_eq!(s.pdf_info(id).unwrap().unwrap().page, 34);
        let first = s.chapters(id).unwrap()[0].id;
        s.set_chapters_read(&[first], true).unwrap(); // pages 1-20

        let (ch, at) = s.pdf_mark_place(id, 50).unwrap();
        s.add_bookmark(id, ch, at, 0, "Page 51").unwrap();

        read_text(&mut s, id, pages(60, 8));
        assert_eq!(s.pdf_marks(id).unwrap().iter().map(|m| m.1).collect::<Vec<_>>(), [50], "the bookmark stays on its page");
        let i = s.pdf_info(id).unwrap().unwrap();
        assert_eq!((i.state, i.page), (TEXT, 34), "same page after chapters were found");
        let ch = s.chapters(id).unwrap();
        assert_eq!(ch.iter().map(|c| c.title.as_str()).take(2).collect::<Vec<_>>(), ["Chapter 1", "Chapter 2"]);
        assert_eq!((ch.len(), s.book(id).unwrap().unwrap().total_chapters), (8, 8));
        assert_eq!(ch.iter().filter(|c| c.is_read).count(), 2, "pages 1-16 were read; 17-24 only partly");
        assert_eq!(s.progress(id).unwrap().unwrap().chapter_id, ch[4].id);
        assert!(s.pdfs_waiting().unwrap().is_empty());

        // A place saved in Read as Text is found on the page.
        s.set_pdf_as_text(id, true).unwrap();
        s.save_progress(id, ch[2].id, 2, 0, 0.1).unwrap();
        let i = s.pdf_info(id).unwrap().unwrap();
        assert_eq!((i.page, i.as_text), (17, true));
    }

    #[test]
    fn scans_stay_pages() {
        let (d, mut s) = store();
        let id = add(&d, &mut s, 5, vec![PdfMark { title: "One".into(), page: 0, top: None, depth: 0 }, PdfMark { title: "Two".into(), page: 3, top: None, depth: 0 }]);
        read_text(&mut s, id, vec![PdfPage::default(); 5]);
        s.save_pdf_page(id, 4).unwrap();
        s.set_pdf_as_text(id, true).unwrap();
        let i = s.pdf_info(id).unwrap().unwrap();
        assert_eq!((i.state, i.page, i.as_text, i.chapter_pages), (NO_TEXT, 4, false, vec![0, 3]));
        assert_eq!(s.chapters(id).unwrap().len(), 2);
        s.save_pdf_page(id, 99).unwrap();
        assert_eq!(s.pdf_info(id).unwrap().unwrap().page, 4, "never past the end");
    }

    #[test]
    fn a_removed_pdf_comes_back_with_its_chapters_and_place() {
        let (d, mut s) = store();
        let id = add(&d, &mut s, 60, vec![]);
        read_text(&mut s, id, pages(60, 8));
        s.save_pdf_page(id, 40).unwrap();
        let ids: Vec<i64> = s.chapters(id).unwrap().iter().map(|c| c.id).collect();
        s.remove_books(&[id]).unwrap();
        s.purge_removed().unwrap();
        assert!(s.pdf_info(id).unwrap().unwrap().path.is_none());
        assert_eq!(add(&d, &mut s, 60, vec![]), id);
        assert_eq!(s.chapters(id).unwrap().iter().map(|c| c.id).collect::<Vec<_>>(), ids, "notes point at these");
        let i = s.pdf_info(id).unwrap().unwrap();
        assert_eq!((i.state, i.page), (WAITING, 40));
        read_text(&mut s, id, pages(60, 8));
        assert_eq!(s.pdf_info(id).unwrap().unwrap().page, 40);
        assert_eq!(s.books(Visibility::ExcludeHidden, None).unwrap().len(), 1);
        // Added twice: the same book, and the file isn't taken again.
        assert_eq!(add(&d, &mut s, 60, vec![]), id);
        assert_eq!(s.pdf_info(id).unwrap().unwrap().state, TEXT);
    }

    #[test]
    fn a_restored_pdf_takes_its_file_back() {
        let (d, mut s) = store();
        let id = add(&d, &mut s, 60, vec![]);
        read_text(&mut s, id, pages(60, 8));
        s.save_pdf_page(id, 40).unwrap();
        let ids: Vec<i64> = s.chapters(id).unwrap().iter().map(|c| c.id).collect();
        let b = s.backup_now().unwrap();
        let mut new = Store::open(d.path().join("new")).unwrap();
        new.restore_backup(&b.path).unwrap();
        assert_eq!(new.missing_books().unwrap().len(), 1);
        assert_eq!(add(&d, &mut new, 60, vec![]), id);
        assert!(new.missing_books().unwrap().is_empty());
        let i = new.pdf_info(id).unwrap().unwrap();
        assert_eq!((i.state, i.page, i.path.is_some()), (WAITING, 40, true));
        assert_eq!(new.chapters(id).unwrap().iter().map(|c| c.id).collect::<Vec<_>>(), ids);
        assert_eq!(new.pdfs_waiting().unwrap().len(), 1, "its words are read again");
    }

    #[test]
    fn pages_sharing_a_place() {
        let starts = [(0, 0), (0, 3), (0, 3), (0, 3), (1, 0)];
        assert_eq!(page_of(&starts, (0, 3), 2), 2);
        assert_eq!(page_of(&starts, (0, 3), 0), 3);
        assert_eq!(page_of(&starts, (0, 2), 4), 0);
        assert_eq!(page_of(&starts, (7, 0), 0), 4);
    }

    #[test]
    fn local_pdfs_come_in_once() {
        let dir = tempfile::tempdir().unwrap();
        let s = Store::open(dir.path()).unwrap();
        std::fs::create_dir_all(dir.path().join("Local")).unwrap();
        std::fs::write(dir.path().join("Local/A Book.PDF"), b"%PDF-1.4").unwrap();
        let found = s.local_books().unwrap();
        assert_eq!(found, [("A Book.PDF".to_string(), 8)]);
        let (from, to) = s.open_local("A Book.PDF").unwrap();
        copy_out(from, &to).unwrap();
        assert_eq!(std::fs::read(&to).unwrap(), b"%PDF-1.4");
        s.mark_local_seen("A Book.PDF", 8).unwrap();
        assert!(s.local_books().unwrap().is_empty());
    }
}
