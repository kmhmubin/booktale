//! Library + reader data for the UI. One `Store` per process, opened once at startup.

use std::sync::{Mutex, MutexGuard};

use bt_core::library::Visibility;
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
pub(crate) fn with<T>(f: impl FnOnce(&mut Store) -> bt_core::storage::Result<T>) -> Result<T, String> {
    f(store()?.as_mut().unwrap()).map_err(|e| e.to_string())
}

/// Open the library unless this process already has it (background worker next to a running app).
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // jni_updates only
pub(crate) fn ensure_open(data_dir: String) -> Result<(), String> {
    // Held while opening: a library opened in between must not be replaced by this one.
    let mut guard = STORE.lock().unwrap_or_else(|p| p.into_inner());
    if guard.is_none() {
        *guard = Some(open_store(data_dir)?);
        drop(guard);
        forget_prefs();
        read_old_genres();
    }
    Ok(())
}

/// Open the library in the app data directory. Returns the path of a damaged database
/// that was moved aside, so the UI can tell the user.
pub fn library_open(data_dir: String) -> Result<Option<String>, String> {
    let store = open_store(data_dir)?;
    let quarantined = store.quarantined.as_ref().map(|p| p.display().to_string());
    *STORE.lock().unwrap_or_else(|p| p.into_inner()) = Some(store);
    forget_prefs();
    read_old_genres();
    Ok(quarantined)
}

/// Genres of EPUBs added before the app read them, once each; the library is free between files.
fn read_old_genres() {
    std::thread::spawn(|| {
        for (id, path) in with(|s| s.epubs_without_genres()).unwrap_or_default() {
            let Ok(file) = std::fs::File::open(path) else { continue };
            let genres = bt_core::formats::epub_genres(file);
            let _ = with(|s| s.set_file_genres(id, &genres));
        }
    });
}

fn open_store(data_dir: String) -> Result<Store, String> {
    let mut store = Store::open(data_dir).map_err(|e| e.to_string())?;
    store.set_folder(super::folder::picked());
    store.prune_logs();
    store.purge_removed().map_err(|e| e.to_string())?;
    for (host, (cookie, ua)) in store.clearances().map_err(|e| e.to_string())? {
        bt_core::net::set_clearance(&host, &cookie, &ua);
    }
    Ok(store)
}

/// Import an EPUB or TXT file's bytes; `file_name` is the fallback title. Returns the book id.
pub fn import_book(file_name: String, bytes: Vec<u8>) -> Result<i64, String> {
    let sha = bt_core::storage::file_sha(&bytes);
    if let Some(id) = with(|s| s.has_file(&sha))? {
        return Ok(id);
    }
    let book = bt_core::storage::read_book(&bytes).map_err(|e| e.to_string())?;
    with(|s| s.import_read(&file_name, &sha, &bytes, book))
}

/// Add the EPUB, FB2, Kindle or TXT file at `path`, which is taken (moved), so it must be ours: a picker's copy, never
/// the person's original. Read a piece at a time, and without the library, so the app can use it meanwhile.
pub fn import_book_file(file_name: String, path: String) -> Result<i64, String> {
    let path = std::path::Path::new(&path);
    add_file(&file_name, path, |tmp| bt_core::import::read_file(path, &file_name, tmp))
}

fn add_file(
    file_name: &str,
    path: &std::path::Path,
    read: impl FnOnce(&std::path::Path) -> bt_core::storage::Result<bt_core::import::Staged>,
) -> Result<i64, String> {
    let sha = bt_core::pdf::pdf_sha(path).map_err(|e| e.to_string())?;
    if let Some(id) = with(|s| s.has_file(&sha))? {
        let _ = std::fs::remove_file(path);
        return Ok(id);
    }
    let tmp = with(|s| Ok(s.staging_dir()))?;
    let staged = read(&tmp).map_err(|e| e.to_string())?;
    with(|s| s.import_staged(file_name, &sha, path, staged))
}

/// Text File — Find Chapters (Figma 1.52): how a TXT file splits with the chosen options.
pub struct TxtPreview {
    pub count: u32,
    /// The first few chapter titles.
    pub first: Vec<String>,
    /// "Chapter 1" when split by headings and some were found.
    pub heading: Option<String>,
    /// The encoding used, and the one detection picks.
    pub encoding: String,
    pub found_encoding: String,
    /// From the file name: "moonlit-sword-v1.txt" → "moonlit sword v1".
    pub title: String,
}

/// `split`: "headings", "blank", "lines:N" (every N lines), "pattern:<regex>" (your own headings) or "whole". `encoding`: a label such as "gbk";
/// None = detect.
fn txt_split(split: &str) -> bt_core::formats::TxtSplit {
    use bt_core::formats::TxtSplit;
    match split.split_once(':') {
        Some(("lines", n)) => TxtSplit::Lines(n.parse().unwrap_or(200).max(1)),
        Some(("pattern", p)) if !p.trim().is_empty() => TxtSplit::Pattern(bt_core::formats::heading_pattern(p.trim())),
        _ => match split {
            "blank" => TxtSplit::BlankLines,
            "whole" => TxtSplit::Whole,
            _ => TxtSplit::Headings,
        },
    }
}

pub fn txt_preview(file_name: String, path: String, split: String, encoding: Option<String>) -> Result<TxtPreview, String> {
    let bytes = std::fs::read(path).map_err(|e| e.to_string())?;
    let p = bt_core::formats::parse_txt_with(&bytes, txt_split(&split), encoding.as_deref());
    let stem = std::path::Path::new(&file_name).file_stem().map_or_else(|| "Untitled".into(), |s| s.to_string_lossy().replace(['_', '-'], " "));
    Ok(TxtPreview {
        count: p.chapters.len() as u32,
        first: p.chapters.iter().take(3).map(|c| c.title.clone()).collect(),
        heading: p.heading,
        encoding: p.encoding.to_owned(),
        found_encoding: bt_core::text::detect_encoding(&bytes).name().to_owned(),
        title: stem.trim().to_owned(),
    })
}

/// Add a TXT file as Find Chapters shows it; the file at `path` is taken. Returns the book id.
pub fn import_txt(file_name: String, path: String, title: String, split: String, encoding: Option<String>) -> Result<i64, String> {
    let path = std::path::Path::new(&path);
    add_file(&file_name, path, |tmp| {
        let chapters = bt_core::formats::parse_txt_with(&std::fs::read(path)?, txt_split(&split), encoding.as_deref()).chapters;
        bt_core::import::stage(tmp, |_| Ok(bt_core::import::txt_book(Some(title), chapters)))
    })
}

pub struct BookItem {
    pub id: i64,
    pub title: String,
    pub author: Option<String>,
    pub total_chapters: u32,
    pub current_chapter_index: Option<u32>,
    /// Absolute path of the cover image file, if the book has one.
    pub cover_path: Option<String>,
    /// Online novels: the source's cover image URL.
    pub cover_url: Option<String>,
    /// Online novels: source id and the novel's URL there; tapping opens the novel page.
    pub source_id: Option<String>,
    pub remote_url: Option<String>,
    pub added_at: i64,
    pub latest_chapter_at: i64,
    pub last_read_at: Option<i64>,
    pub unread: u32,
    pub downloaded: bool,
    /// A PDF; `pdf_as_text`: it opens in the reader instead of Original Pages.
    pub pdf: bool,
    pub pdf_as_text: bool,
}

/// Books on the library page. `hidden` = the Hidden Shelf; `shelf_id` narrows to a shelf (None = All).
pub fn library_books(hidden: bool, shelf_id: Option<i64>) -> Result<Vec<BookItem>, String> {
    let vis = if hidden { Visibility::OnlyHidden } else { Visibility::ExcludeHidden };
    with(|s| Ok((s.books(vis, shelf_id)?, s.path("")))).map(|(books, root)| books.into_iter().map(|b| item(b, &root)).collect())
}

/// One book, in the library or not (an online novel opened from Browse).
pub fn book_item(book_id: i64) -> Result<Option<BookItem>, String> {
    with(|s| Ok((s.book(book_id)?, s.path("")))).map(|(b, root)| b.map(|b| item(b, &root)))
}

pub(crate) fn item(b: bt_core::model::Book, root: &std::path::Path) -> BookItem {
    BookItem {
        id: b.id,
        title: b.title,
        author: b.author,
        total_chapters: b.total_chapters,
        current_chapter_index: b.current_chapter_index,
        cover_path: b.cover_rel_path.map(|rel| root.join(rel).display().to_string()),
        cover_url: b.cover_url,
        source_id: b.source_id,
        remote_url: b.remote_url,
        added_at: b.added_at,
        latest_chapter_at: b.latest_chapter_at,
        last_read_at: b.last_read_at,
        unread: b.unread,
        downloaded: b.downloaded,
        pdf: b.pdf,
        pdf_as_text: b.pdf_as_text,
    }
}

pub struct ShelfItem {
    pub id: i64,
    pub name: String,
    pub book_count: u32,
}

pub fn library_shelves() -> Result<Vec<ShelfItem>, String> {
    with(|s| s.shelves()).map(|v| v.into_iter().map(|x| ShelfItem { id: x.id, name: x.name, book_count: x.book_count }).collect())
}

pub fn hidden_count() -> Result<u32, String> {
    with(|s| s.hidden_count())
}

/// Move books onto or off the Hidden Shelf (also Undo).
/// Returns the chapters that changed; pass them to `set_chapters_read` to undo.
pub fn mark_books_read(book_ids: Vec<i64>, read: bool) -> Result<Vec<i64>, String> {
    with(|s| s.mark_books_read(&book_ids, read))
}

pub fn set_chapters_read(chapter_ids: Vec<i64>, read: bool) -> Result<(), String> {
    with(|s| s.set_chapters_read(&chapter_ids, read))
}

/// Remove from the library; Booktale's copy of the text is deleted at the next launch (Figma 1.23, 1.30).
pub fn remove_books(book_ids: Vec<i64>) -> Result<(), String> {
    with(|s| s.remove_books(&book_ids))
}

/// Undo of Remove.
pub fn restore_books(book_ids: Vec<i64>) -> Result<(), String> {
    with(|s| s.restore_books(&book_ids))
}

pub fn set_hidden(book_ids: Vec<i64>, hidden: bool) -> Result<(), String> {
    with(|s| s.set_hidden(&book_ids, hidden))
}

/// Returns the new shelf's id. Errors are user-facing ("You already have a shelf named …").
pub fn create_shelf(name: String) -> Result<i64, String> {
    with(|s| s.create_shelf(&name))
}

pub fn rename_shelf(id: i64, name: String) -> Result<(), String> {
    with(|s| s.rename_shelf(id, &name))
}

pub fn delete_shelf(id: i64) -> Result<(), String> {
    with(|s| s.delete_shelf(id))
}

pub fn reorder_shelves(ids: Vec<i64>) -> Result<(), String> {
    with(|s| s.reorder_shelves(&ids))
}

pub fn book_shelf_ids(book_id: i64) -> Result<Vec<i64>, String> {
    with(|s| s.book_shelf_ids(book_id))
}

pub fn set_book_shelves(book_id: i64, shelf_ids: Vec<i64>) -> Result<(), String> {
    with(|s| s.set_book_shelves(book_id, &shelf_ids))
}

pub struct ChapterItem {
    pub id: i64,
    pub index: u32,
    pub title: String,
    pub is_read: bool,
    pub downloaded: bool,
    /// 0 until the text is on the device.
    pub words: u32,
    pub bookmarked: bool,
    /// Found by an update check or downloaded (unix s), for "9h ago" (Figma 2.1).
    pub date: Option<i64>,
    pub url: Option<String>,
}

/// Chapters the numbering skips ("· 3 missing", Figma 2.1).
pub fn missing_chapters(book_id: i64) -> Result<u32, String> {
    let chapters = with(|s| s.chapters(book_id))?;
    Ok(bt_core::model::missing_chapters(chapters.iter().map(|c| c.title.as_str())))
}

/// Bookmark chapters (Figma 2.21, 2.22, Bookmarked filter 2.18).
pub fn set_chapters_bookmarked(chapter_ids: Vec<i64>, on: bool) -> Result<(), String> {
    with(|s| s.set_chapters_bookmarked(&chapter_ids, on))
}

pub fn book_chapters(book_id: i64) -> Result<Vec<ChapterItem>, String> {
    with(|s| s.chapters(book_id)).map(|chapters| {
        chapters
            .into_iter()
            .map(|c| ChapterItem {
                id: c.id,
                index: c.chapter_index,
                title: c.title,
                is_read: c.is_read,
                downloaded: c.downloaded,
                words: c.word_count,
                bookmarked: c.bookmarked,
                date: c.date,
                url: c.url,
            })
            .collect()
    })
}

/// One reader block. `heading` blocks have `start == end == 0`.
// ponytail: flat struct instead of a Dart sealed class (image blocks set `image`); an enum if more kinds arrive.
pub struct Block {
    pub heading: bool,
    pub text: String,
    pub start: u32,
    pub end: u32,
    /// An illustration (Figma 3.58): absolute path of the image file; `text` is empty.
    pub image: Option<String>,
    /// A repeated chapter title or a credit line; not shown when `hide_bloat` is on.
    pub bloat: bool,
}

/// The chapter's blocks. An online chapter not yet on the device is fetched from its source first
/// (outside the store lock) and kept.
/// Fetch an online chapter's text from its source unless it is already on the device (Figma 2.23 Download).
pub fn download_chapter(chapter_id: i64) -> Result<(), String> {
    if let Some((source_id, url)) = with(|s| s.chapter_source(chapter_id))? {
        let paras = super::sources::source(&source_id)?.chapter(&url).map_err(|e| e.to_string())?;
        let paras = keep_images(chapter_id, paras)?;
        with(|s| s.save_chapter_text(chapter_id, paras))?;
    }
    Ok(())
}

/// Fetch an online chapter's illustrations (Figma 3.58) onto the device and point its image paragraphs at them,
/// so the chapter reads offline. One that can't be fetched is left out rather than failing the chapter.
pub(crate) fn keep_images(chapter_id: i64, paras: Vec<(bool, String)>) -> Result<Vec<(bool, String)>, String> {
    let image = bt_core::formats::IMAGE;
    let images = paras.iter().filter(|(_, p)| p.starts_with(image)).count() as u64;
    let mut fetched = 0;
    let mut out = Vec::with_capacity(paras.len());
    for (h, p) in paras {
        let Some(url) = p.strip_prefix(image) else {
            out.push((h, p));
            continue;
        };
        // A downloading chapter's images fill the rest of its percentage after the page (4.18).
        fetched += 1;
        let bytes = bt_core::net::get_bytes(url, bt_core::net::DEFAULT_USER_AGENT);
        bt_core::net::report(bt_core::net::PAGE_SHARE + (100 - bt_core::net::PAGE_SHARE) * fetched / images);
        let Ok(bytes) = bytes else { continue };
        let ext = match url.rsplit('.').next().map(|e| e.split(['?', '#']).next().unwrap_or(e).to_ascii_lowercase()) {
            Some(e) if ["png", "webp", "gif", "jpeg", "jpg"].contains(&e.as_str()) => e,
            _ => "jpg".to_owned(),
        };
        let name = with(|s| s.save_chapter_image(chapter_id, &bytes, &ext))?;
        out.push((false, format!("{image}{name}")));
    }
    Ok(out)
}

/// Delete Download for online chapters (Figma 2.20b, 2.21). Imported chapters are left alone.
pub fn delete_chapter_downloads(chapter_ids: Vec<i64>) -> Result<(), String> {
    with(|s| s.delete_chapter_text(&chapter_ids))
}

/// Export as EPUB (Figma 2.48): downloaded chapters of `chapter_ids` into `exports/<title>.epub`; returns the file
/// and how many chapters went in. The app copies it to Downloads (2.49).
pub fn export_epub(book_id: i64, chapter_ids: Vec<i64>, cover: bool, notes: bool) -> Result<(String, u32), String> {
    with(|s| {
        let title = s.book(book_id)?.map_or_else(|| "Book".to_owned(), |b| b.title);
        let name: String = title.chars().map(|c| if r#"/\:*?"<>|"#.contains(c) || c.is_control() { '_' } else { c }).collect();
        let dir = s.path("exports");
        std::fs::create_dir_all(&dir)?;
        let out = dir.join(format!("{}.epub", name.trim()));
        let n = s.export_epub(book_id, &chapter_ids, cover, notes, &out)?;
        Ok((out.display().to_string(), n))
    })
}

pub fn chapter_blocks(chapter_id: i64) -> Result<Vec<Block>, String> {
    download_chapter(chapter_id)?;
    with(|s| Ok((s.chapter_blocks(chapter_id)?, s.chapter_title(chapter_id)?, s.chapter_rules(chapter_id)?))).map(|(mut blocks, title, rules)| {
        let bloat = bt_core::bloat::flags(&blocks, &title);
        rules.apply(&mut blocks);
        blocks
            .into_iter()
            .zip(bloat)
            .map(|(b, bloat)| match b {
                ReaderBlock::Heading { text } => Block { heading: true, text, start: 0, end: 0, image: None, bloat },
                ReaderBlock::Paragraph { text, original_start, original_end } => {
                    Block { heading: false, text, start: original_start, end: original_end, image: None, bloat }
                }
                ReaderBlock::Image { path } => Block { heading: false, text: String::new(), start: 0, end: 0, image: Some(path), bloat },
            })
            .collect()
    })
}

/// Chapter Overview cards (Figma 3.90): the start of each chapter's text, '' when it isn't on the device.
/// Never fetches.
pub fn chapter_previews(chapter_ids: Vec<i64>) -> Result<Vec<String>, String> {
    with(|s| {
        Ok(chapter_ids
            .iter()
            .map(|&id| {
                let mut blocks = s.chapter_blocks(id).unwrap_or_default();
                if let Ok(rules) = s.chapter_rules(id) {
                    rules.apply(&mut blocks);
                }
                let text = blocks
                    .iter()
                    .filter_map(|b| match b {
                        ReaderBlock::Paragraph { text, .. } => Some(text.as_str()),
                        _ => None,
                    })
                    .collect::<Vec<_>>()
                    .join(" ");
                text.chars().take(240).collect()
            })
            .collect())
    })
}

pub struct ReadingPosition {
    pub chapter_id: i64,
    pub paragraph_index: u32,
    /// How far into the chapter, 0–1.
    pub fraction: f64,
}

pub fn reading_position(book_id: i64) -> Result<Option<ReadingPosition>, String> {
    with(|s| s.progress(book_id))
        .map(|p| {
        p.map(|p| ReadingPosition { chapter_id: p.chapter_id, paragraph_index: p.paragraph_index, fraction: p.fraction })
    })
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

// Reader appearance settings: bt-core types, mirrored for Dart.
pub use bt_core::settings::ReaderSettings;
use flutter_rust_bridge::frb;

#[frb(mirror(ReaderSettings))]
pub struct _ReaderSettings {
    pub theme: String,
    pub night_in_dark_mode: bool,
    pub font: String,
    pub text_scale: f64,
    pub line_spacing: f64,
    pub margins: f64,
    pub justify: bool,
    pub bold: bool,
    pub paragraph_spacing: f64,
    pub letter_spacing: f64,
    pub word_spacing: f64,
    pub keep_screen_on: bool,
    pub volume_keys: bool,
    pub tap_edges: bool,
    pub show_progress: bool,
    pub hide_status_bar: bool,
    pub paged: bool,
    pub page_turn: String,
    pub warmth: f64,
    pub orientation: String,
    pub hide_bloat: bool,
}

pub use bt_core::settings::LibrarySettings;

#[frb(mirror(LibrarySettings))]
pub struct _LibrarySettings {
    pub layout: String,
    pub sort: String,
    pub newest_first: bool,
    pub filter: String,
    pub badge: String,
    pub cover_size: String,
}

pub fn library_settings() -> Result<LibrarySettings, String> {
    with(|s| s.library_settings())
}

/// Save; returns the stored value (unknown options replaced by defaults).
pub fn set_library_settings(settings: LibrarySettings) -> Result<LibrarySettings, String> {
    with(|s| s.set_library_settings(settings))
}

/// App-wide string choice (theme, light/dark, Search In); None until set.
/// Kept in memory: the UI reads these synchronously while it builds, and waiting for the store lock there held
/// up frames for as long as a big query ran on another thread (loading 12,000 chapters: 22 ms).
#[flutter_rust_bridge::frb(sync)]
pub fn app_pref(key: String) -> Option<String> {
    if let Some(m) = PREFS.lock().unwrap_or_else(|p| p.into_inner()).as_ref() {
        return m.get(&key).cloned();
    }
    let m = with(|s| s.app_prefs()).ok()?;
    let v = m.get(&key).cloned();
    *PREFS.lock().unwrap_or_else(|p| p.into_inner()) = Some(m);
    v
}

pub fn set_app_pref(key: String, value: String) -> Result<(), String> {
    with(|s| s.set_app_pref(&key, &value))?;
    if let Some(m) = PREFS.lock().unwrap_or_else(|p| p.into_inner()).as_mut() {
        m.insert(key, value);
    }
    Ok(())
}

static PREFS: Mutex<Option<std::collections::HashMap<String, String>>> = Mutex::new(None);

/// After the database is replaced (open, restore): read the choices again.
pub(crate) fn forget_prefs() {
    *PREFS.lock().unwrap_or_else(|p| p.into_inner()) = None;
}

/// The app's reader settings, or those a novel opens with (its own look, Figma 2.51).
pub fn reader_settings(book_id: Option<i64>) -> Result<ReaderSettings, String> {
    with(|s| match book_id {
        Some(b) => s.book_reader_settings(b),
        None => s.reader_settings(),
    })
}

/// Save; returns the stored value (theme checked, text size clamped by Rust). With `book_id`, a novel with its
/// own look keeps the change to itself.
pub fn set_reader_settings(book_id: Option<i64>, settings: ReaderSettings) -> Result<ReaderSettings, String> {
    with(|s| match book_id {
        Some(b) => s.set_book_reader_settings(b, settings),
        None => s.set_reader_settings(settings),
    })
}

pub struct BookmarkItem {
    pub id: i64,
    pub chapter_id: i64,
    pub paragraph_index: u32,
    pub excerpt: String,
    /// Unix seconds.
    pub created_at: i64,
}

/// Bookmark a paragraph; the same paragraph twice gives the same id.
pub fn add_bookmark(book_id: i64, chapter_id: i64, paragraph_index: u32, char_offset: u32, text: String) -> Result<i64, String> {
    with(|s| s.add_bookmark(book_id, chapter_id, paragraph_index, char_offset, &text))
}

pub fn delete_bookmark(id: i64) -> Result<(), String> {
    with(|s| s.delete_bookmark(id))
}

pub fn restore_bookmark(id: i64) -> Result<(), String> {
    with(|s| s.restore_bookmark(id))
}

/// Newest first.
pub fn book_bookmarks(book_id: i64) -> Result<Vec<BookmarkItem>, String> {
    with(|s| s.bookmarks(book_id)).map(|list| {
        list.into_iter()
            .map(|b| BookmarkItem {
                id: b.id,
                chapter_id: b.chapter_id,
                paragraph_index: b.paragraph_index,
                excerpt: b.excerpt,
                created_at: b.created_at,
            })
            .collect()
    })
}

pub struct MarkItem {
    pub id: i64,
    pub chapter_id: i64,
    /// Position in the book's chapter list.
    pub chapter_index: u32,
    pub paragraph_index: u32,
    /// Character offsets into the paragraph, `start..end`.
    pub start_offset: u32,
    pub end_offset: u32,
    /// 0 gold, 1 rust, 2 green, 3 blue.
    pub colour: u8,
    pub note: String,
    pub text: String,
    /// Voice note or scribble as JSON; '' for a plain highlight.
    pub media: String,
    /// Unix seconds.
    pub created_at: i64,
}

/// Highlight `start..end` of a paragraph, with an optional note.
#[allow(clippy::too_many_arguments)]
pub fn add_mark(
    book_id: i64,
    chapter_id: i64,
    paragraph_index: u32,
    start: u32,
    end: u32,
    colour: u8,
    note: String,
    text: String,
    media: String,
) -> Result<i64, String> {
    with(|s| {
        let (start, end) = s.saved_range(chapter_id, paragraph_index, start, end)?;
        s.add_mark(book_id, chapter_id, paragraph_index, start, end, colour, &note, &text, &media)
    })
}

pub fn update_mark(id: i64, colour: u8, note: String) -> Result<(), String> {
    with(|s| s.update_mark(id, colour, &note))
}

pub fn delete_mark(id: i64) -> Result<(), String> {
    with(|s| s.delete_mark(id))
}

pub fn restore_mark(id: i64) -> Result<(), String> {
    with(|s| s.restore_mark(id))
}

/// Find & Replace: one rule of a novel (exact text, case-sensitive; an empty `replace` removes it).
pub struct ReplaceRule {
    pub find: String,
    pub replace: String,
}

pub fn novel_rules(book_id: i64) -> Result<Vec<ReplaceRule>, String> {
    with(|s| s.novel_rules(book_id)).map(|l| l.into_iter().map(|r| ReplaceRule { find: r.find, replace: r.replace }).collect())
}

pub fn set_novel_rules(book_id: i64, rules: Vec<ReplaceRule>) -> Result<(), String> {
    let rules: Vec<_> = rules.into_iter().map(|r| bt_core::replace::Rule { find: r.find, replace: r.replace }).collect();
    with(|s| s.set_novel_rules(book_id, &rules))
}

/// A novel with highlights (Figma 7.22 Notes & Highlights).
pub struct MarkedBook {
    pub book: BookItem,
    pub count: u32,
}

/// Novels with highlights, most recently marked first.
pub fn marked_books() -> Result<Vec<MarkedBook>, String> {
    let mut out = Vec::new();
    for (id, count) in with(|s| s.marked_books())? {
        if let Some(book) = book_item(id)? {
            out.push(MarkedBook { book, count });
        }
    }
    Ok(out)
}

/// Settings › Storage: the person's own books, files and text.
pub fn own_bytes() -> Result<u64, String> {
    with(|s| s.own_bytes())
}

/// Settings › Cached Pages (Figma 7.42): text kept for online novels that aren't in the library.
pub fn cached_bytes() -> Result<u64, String> {
    with(|s| s.cached_bytes())
}

/// Clear it (7.43); returns the bytes freed.
pub fn clear_cached() -> Result<u64, String> {
    super::sources::forget_all_lists();
    with(|s| s.clear_cached())
}

/// Erase All Data (Figma 7.44): delete the whole library folder and start a fresh, empty one.
pub fn erase_all_data() -> Result<(), String> {
    let root = {
        let mut guard = store()?;
        let root = guard.as_ref().unwrap().path("");
        *guard = None; // close the database before its files go
        root
    };
    let erase = || -> Result<(), String> {
        for entry in std::fs::read_dir(&root).map_err(|e| e.to_string())? {
            let path = entry.map_err(|e| e.to_string())?.path();
            let gone = if path.is_dir() { std::fs::remove_dir_all(&path) } else { std::fs::remove_file(&path) };
            gone.map_err(|e| format!("{}: {e}", path.display()))?;
        }
        Ok(())
    };
    let erased = erase();
    super::sources::forget_all_lists();
    // Opened again whatever happened: without a library the app can't go on.
    library_open(root.display().to_string())?;
    erased
}

/// Reading order.
pub fn book_marks(book_id: i64) -> Result<Vec<MarkItem>, String> {
    with(|s| s.shown_marks(book_id)).map(|list| {
        list.into_iter()
            .map(|m| MarkItem {
                id: m.id,
                chapter_id: m.chapter_id,
                chapter_index: m.chapter_index,
                paragraph_index: m.paragraph_index,
                start_offset: m.start_offset,
                end_offset: m.end_offset,
                colour: m.colour,
                note: m.note,
                text: m.text,
                media: m.media,
                created_at: m.created_at,
            })
            .collect()
    })
}

/// A search match (Figma 3.19): `block` indexes the chapter's reader blocks; `start..end` (UTF-16) is the
/// match in `text`, the block's whole text.
pub struct SearchHit {
    pub chapter_id: i64,
    pub chapter_index: u32,
    pub block: u32,
    pub heading: bool,
    pub text: String,
    pub start: u32,
    pub end: u32,
}

/// Case-insensitive search in one chapter, or every downloaded chapter when `chapter_id` is None.
pub fn search_book(book_id: i64, query: String, chapter_id: Option<i64>) -> Result<Vec<SearchHit>, String> {
    with(|s| s.search_book(book_id, &query, chapter_id, 500)).map(|hits| {
        hits.into_iter()
            .map(|h| SearchHit {
                chapter_id: h.chapter_id,
                chapter_index: h.chapter_index,
                block: h.block,
                heading: h.heading,
                text: h.text,
                start: h.start,
                end: h.end,
            })
            .collect()
    })
}
