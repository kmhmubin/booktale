//! Library + reader data for the UI. One `Store` per process, opened once at startup.

use std::sync::{Mutex, MutexGuard};

use bt_core::model::ReaderBlock;
use bt_core::storage::Store;

static STORE: Mutex<Option<Store>> = Mutex::new(None);

fn store() -> Result<MutexGuard<'static, Option<Store>>, String> {
    let guard = STORE.lock().unwrap_or_else(|p| p.into_inner());
    if guard.is_none() {
        return Err("library not opened".into());
    }
    Ok(guard)
}

/// Run `f` on the open store, turning core errors into messages for the UI.
fn with<T>(f: impl FnOnce(&mut Store) -> bt_core::storage::Result<T>) -> Result<T, String> {
    f(store()?.as_mut().unwrap()).map_err(|e| e.to_string())
}

/// Open the library in the app data directory. Returns the path of a damaged database
/// that was moved aside, so the UI can tell the user.
pub fn library_open(data_dir: String) -> Result<Option<String>, String> {
    let store = Store::open(data_dir).map_err(|e| e.to_string())?;
    let quarantined = store.quarantined.as_ref().map(|p| p.display().to_string());
    *STORE.lock().unwrap_or_else(|p| p.into_inner()) = Some(store);
    Ok(quarantined)
}

/// Import an EPUB or TXT file's bytes; `file_name` is the fallback title. Returns the book id.
pub fn import_book(file_name: String, bytes: Vec<u8>) -> Result<i64, String> {
    with(|s| s.import_bytes(&file_name, &bytes))
}

pub struct BookItem {
    pub id: i64,
    pub title: String,
    pub author: Option<String>,
    pub total_chapters: u32,
    pub current_chapter_index: Option<u32>,
    /// Absolute path of the cover image file, if the book has one.
    pub cover_path: Option<String>,
}

pub fn library_books() -> Result<Vec<BookItem>, String> {
    with(|s| Ok((s.books()?, s.path("")))).map(|(books, root)| {
        books
            .into_iter()
            .map(|b| BookItem {
                id: b.id,
                title: b.title,
                author: b.author,
                total_chapters: b.total_chapters,
                current_chapter_index: b.current_chapter_index,
                cover_path: b.cover_rel_path.map(|rel| root.join(rel).display().to_string()),
            })
            .collect()
    })
}

pub struct ChapterItem {
    pub id: i64,
    pub index: u32,
    pub title: String,
    pub is_read: bool,
}

pub fn book_chapters(book_id: i64) -> Result<Vec<ChapterItem>, String> {
    with(|s| s.chapters(book_id)).map(|chapters| {
        chapters
            .into_iter()
            .map(|c| ChapterItem { id: c.id, index: c.chapter_index, title: c.title, is_read: c.is_read })
            .collect()
    })
}

/// One reader block. `heading` blocks have `start == end == 0`.
// ponytail: flat struct instead of a Dart sealed class; becomes an enum when Image/AuthorNote blocks arrive.
pub struct Block {
    pub heading: bool,
    pub text: String,
    pub start: u32,
    pub end: u32,
}

pub fn chapter_blocks(chapter_id: i64) -> Result<Vec<Block>, String> {
    with(|s| s.chapter_blocks(chapter_id)).map(|blocks| {
        blocks
            .into_iter()
            .map(|b| match b {
                ReaderBlock::Heading { text } => Block { heading: true, text, start: 0, end: 0 },
                ReaderBlock::Paragraph { text, original_start, original_end } => {
                    Block { heading: false, text, start: original_start, end: original_end }
                }
            })
            .collect()
    })
}

pub struct ReadingPosition {
    pub chapter_id: i64,
    pub paragraph_index: u32,
}

pub fn reading_position(book_id: i64) -> Result<Option<ReadingPosition>, String> {
    with(|s| s.progress(book_id))
        .map(|p| p.map(|p| ReadingPosition { chapter_id: p.chapter_id, paragraph_index: p.paragraph_index }))
}

pub fn save_reading_position(
    book_id: i64,
    chapter_id: i64,
    paragraph_index: u32,
    char_offset: u32,
    fraction: f64,
) -> Result<(), String> {
    with(|s| s.save_progress(book_id, chapter_id, paragraph_index, char_offset, fraction))
}
