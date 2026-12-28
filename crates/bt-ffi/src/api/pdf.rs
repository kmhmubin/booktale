//! PDF books. PDFium runs in Dart (features/reader/pdf_import.dart); the file, its chapters and its text live here.
//! Hashing, copying and text parsing run without holding the library, so a huge file never stalls the app.

use std::path::Path;
use std::sync::Mutex;

use bt_core::formats::{PdfMark, PdfPage, parse_pdf, pdf_lines};
use bt_core::pdf::{NewPdf, copy_out, pdf_sha};

use super::library::with;

pub struct PdfCheck {
    pub sha: String,
    /// The library already has this file.
    pub book_id: Option<i64>,
}

/// Fingerprint a picked file and look for it in the library.
pub fn pdf_check(path: String) -> Result<PdfCheck, String> {
    let sha = pdf_sha(Path::new(&path)).map_err(|e| e.to_string())?;
    let book_id = with(|s| s.book_with_sha(&sha))?;
    Ok(PdfCheck { sha, book_id })
}

/// An entry of the PDF's contents list; `page` from 0, `top` in PDF points.
pub struct PdfEntry {
    pub title: String,
    pub page: u32,
    pub top: Option<f64>,
    pub depth: u32,
}

/// Add a PDF. The file at `path` is taken (moved), so it must be ours: a picker's copy, never the person's original.
#[allow(clippy::too_many_arguments)]
pub fn pdf_import(
    path: String,
    sha: String,
    file_name: String,
    title: Option<String>,
    author: Option<String>,
    pages: u32,
    entries: Vec<PdfEntry>,
    cover: Option<Vec<u8>>,
) -> Result<i64, String> {
    let marks = entries.into_iter().map(|e| PdfMark { title: e.title, page: e.page, top: e.top.map(|t| t as f32), depth: e.depth }).collect();
    let pdf = NewPdf { file_name, title, author, pages, marks, cover: cover.map(|c| (c, "png".into())) };
    with(|s| s.import_pdf(Path::new(&path), &sha, pdf))
}

pub struct PdfView {
    /// `None`: the file isn't on this device.
    pub path: Option<String>,
    pub pages: u32,
    /// 0 text not read yet, 1 text ready, 2 no usable text (a scan).
    pub state: u32,
    pub as_text: bool,
    /// Where reading is, from 0.
    pub page: u32,
    /// First page of each chapter.
    pub chapter_pages: Vec<u32>,
}

/// `None`: not a PDF.
pub fn pdf_view(book_id: i64) -> Result<Option<PdfView>, String> {
    with(|s| s.pdf_info(book_id)).map(|i| {
        i.map(|i| PdfView {
            path: i.path.map(|p| p.display().to_string()),
            pages: i.pages,
            state: i.state,
            as_text: i.as_text,
            page: i.page,
            chapter_pages: i.chapter_pages,
        })
    })
}

pub fn pdf_save_page(book_id: i64, page: u32) -> Result<(), String> {
    with(|s| s.save_pdf_page(book_id, page))
}

/// Remember Read as Text (or Original Pages) as this book's view.
pub fn pdf_set_as_text(book_id: i64, on: bool) -> Result<(), String> {
    with(|s| s.set_pdf_as_text(book_id, on))
}

/// Where a bookmark on `page` belongs, for `add_bookmark`.
pub struct PdfPlace {
    pub chapter_id: i64,
    pub block: u32,
}

pub fn pdf_mark_place(book_id: i64, page: u32) -> Result<PdfPlace, String> {
    with(|s| s.pdf_mark_place(book_id, page)).map(|(chapter_id, block)| PdfPlace { chapter_id, block })
}

pub struct PdfMarkPage {
    pub id: i64,
    pub page: u32,
}

/// The page of each of the book's bookmarks.
pub fn pdf_mark_pages(book_id: i64) -> Result<Vec<PdfMarkPage>, String> {
    with(|s| s.pdf_marks(book_id)).map(|v| v.into_iter().map(|(id, page)| PdfMarkPage { id, page }).collect())
}

pub struct PdfJob {
    pub book_id: i64,
    pub path: String,
}

/// PDFs whose text hasn't been read yet, newest first.
pub fn pdf_waiting() -> Result<Vec<PdfJob>, String> {
    with(|s| s.pdfs_waiting()).map(|v| v.into_iter().map(|(book_id, p)| PdfJob { book_id, path: p.display().to_string() }).collect())
}

/// The pages of the PDF being read, until [pdf_text_done].
static READING: Mutex<(i64, Vec<PdfPage>)> = Mutex::new((0, Vec::new()));

/// One page's characters, in page order; page 0 starts over. `boxes`: left, top, right, bottom of each character.
pub fn pdf_text_add(book_id: i64, page: u32, width: f64, height: f64, text: String, boxes: Vec<f32>) -> Result<(), String> {
    let page_lines = PdfPage { width: width as f32, height: height as f32, lines: pdf_lines(&text, &boxes) };
    let mut r = READING.lock().unwrap_or_else(|p| p.into_inner());
    if page == 0 {
        *r = (book_id, Vec::new());
    }
    if r.0 != book_id || r.1.len() != page as usize {
        return Err("PDF pages out of order".into());
    }
    r.1.push(page_lines);
    Ok(())
}

/// Every page is in: turn them into chapters. False when the PDF has no usable text.
pub fn pdf_text_done(book_id: i64) -> Result<bool, String> {
    let (id, pages) = std::mem::take(&mut *READING.lock().unwrap_or_else(|p| p.into_inner()));
    if id != book_id {
        return Err("no PDF text to save".into());
    }
    let (parts, outlined) = with(|s| s.pdf_layout(book_id))?;
    let text = parse_pdf(pages, &parts, outlined);
    let ok = text.is_some();
    with(|s| s.set_pdf_text(book_id, text))?;
    Ok(ok)
}

/// The file can't be read for text (damaged pages): it stays readable as pages.
pub fn pdf_text_failed(book_id: i64) -> Result<(), String> {
    with(|s| s.set_pdf_text(book_id, None))
}

pub struct LocalBook {
    pub name: String,
    pub size: u64,
}

/// Book files in Booktale/Local that weren't brought in before.
pub fn local_books() -> Result<Vec<LocalBook>, String> {
    with(|s| s.local_books()).map(|v| v.into_iter().map(|(name, size)| LocalBook { name, size }).collect())
}

/// Copy one where it can be opened by path; returns the copy.
pub fn local_book_copy(name: String) -> Result<String, String> {
    let (from, to) = with(|s| s.open_local(&name))?;
    copy_out(from, &to).map_err(|e| e.to_string())?;
    Ok(to.display().to_string())
}

/// Don't bring this one in again.
pub fn local_book_seen(name: String, size: u64) -> Result<(), String> {
    with(|s| s.mark_local_seen(&name, size))
}
