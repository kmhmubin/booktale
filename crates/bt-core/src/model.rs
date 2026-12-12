//! Data types shared by storage, formats and the UI bridge. No I/O here.

use serde::{Deserialize, Serialize};

/// One displayable piece of a chapter. Online HTML, EPUB and TXT all become these (spec §9.2).
///
/// Offsets are character offsets into the chapter's canonical text: the source paragraphs
/// (headings included) joined with `\n`. Highlights, bookmarks and TTS positions use them,
/// so they survive re-chunking and display-time term replacement.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "t")]
pub enum ReaderBlock {
    Heading { text: String },
    Paragraph { text: String, original_start: u32, original_end: u32 },
    /// An illustration (Figma 3.58). Stored relative to the book's content folder (`img/<hash>.<ext>`);
    /// [crate::storage::Store::chapter_blocks] hands it out as an absolute path.
    Image { path: String },
}

/// What is stored per chapter in `content/<book_id>/<chapter_id>.zst` (zstd JSON).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ChapterDoc {
    pub v: u32,
    pub blocks: Vec<ReaderBlock>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Book {
    pub id: i64,
    pub book_key: String,
    pub title: String,
    pub author: Option<String>,
    pub total_chapters: u32,
    pub last_read_at: Option<i64>,
    /// Chapter the reader is in, if the book was opened.
    pub current_chapter_index: Option<u32>,
    /// Relative to the data directory (`Store::path`).
    pub cover_rel_path: Option<String>,
    /// Online novels: the source's cover image.
    pub cover_url: Option<String>,
    /// Online novels: the source and the novel's page there (`None` for own books).
    pub source_id: Option<String>,
    pub remote_url: Option<String>,
    pub added_at: i64,
    /// When the newest chapter arrived (own books: when added).
    pub latest_chapter_at: i64,
    /// Chapters after the furthest one read (all of them if never opened).
    pub unread: u32,
    /// Every chapter's text is on the device.
    pub downloaded: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Chapter {
    pub id: i64,
    pub book_id: i64,
    pub chapter_index: u32,
    pub title: String,
    pub word_count: u32,
    pub is_read: bool,
    /// Text is on the device (always, for imported books).
    pub downloaded: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Progress {
    pub chapter_id: i64,
    pub furthest_chapter_index: u32,
    /// Index into the chapter's `ReaderBlock`s: where the reader re-anchors (never jump by scroll offset).
    pub paragraph_index: u32,
    pub char_offset: u32,
    pub fraction: f64,
}
