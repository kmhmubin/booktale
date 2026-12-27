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
    /// Unread chapters after the furthest one read (all of them if none is read). Opening a chapter doesn't count,
    /// so a mistaken tap on chapter 300 changes nothing; reading to its end does.
    pub unread: u32,
    /// Every chapter's text is on the device.
    pub downloaded: bool,
    /// A PDF: it opens in Original Pages, or in the reader when Read as Text was used last.
    pub pdf: bool,
    pub pdf_as_text: bool,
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
    pub bookmarked: bool,
    /// The chapter's page on the source site (online books), for Share (Figma 2.21).
    pub url: Option<String>,
    /// When the chapter was found by an update check, or downloaded (unix s); none for older ones.
    pub date: Option<i64>,
}

/// Chapters the numbering skips ("1,322 Chapters · 3 missing", Figma 2.1): gaps between the first and last
/// chapter number in the titles. 0 when too few titles carry a number or the numbers jump around.
// ponytail: first number in each title; a "Volume 2 Chapter 5" naming scheme reads as 2 and gives 0 here.
pub fn missing_chapters<'a>(titles: impl IntoIterator<Item = &'a str>) -> u32 {
    let nums: Vec<u64> = titles
        .into_iter()
        .filter_map(|t| {
            let d: String = t.chars().skip_while(|c| !c.is_ascii_digit()).take_while(char::is_ascii_digit).collect();
            d.parse().ok()
        })
        .collect();
    if nums.len() < 10 {
        return 0;
    }
    let back = nums.windows(2).filter(|w| w[1] < w[0]).count();
    if back * 10 > nums.len() {
        return 0;
    }
    let mut seen = nums.clone();
    seen.sort_unstable();
    seen.dedup();
    let span = seen[seen.len() - 1] - seen[0] + 1;
    let gaps = span - seen.len() as u64;
    if gaps > seen.len() as u64 / 4 { 0 } else { gaps as u32 }
}

#[cfg(test)]
mod tests {
    use super::missing_chapters;

    #[test]
    fn missing_counts_gaps() {
        let mut t: Vec<String> = (1..=20).filter(|n| ![5, 9].contains(n)).map(|n| format!("Chapter {n}")).collect();
        assert_eq!(missing_chapters(t.iter().map(String::as_str)), 2);
        t.push("21 · Sea of Despair (1)".into());
        t.push("21 · Sea of Despair (2)".into());
        assert_eq!(missing_chapters(t.iter().map(String::as_str)), 2, "parts share a number");
        let words: Vec<String> = (0..20).map(|i| format!("Prologue {}", ["a", "b"][i % 2])).collect();
        assert_eq!(missing_chapters(words.iter().map(String::as_str)), 0);
        let wild: Vec<String> = [1, 500, 3, 900, 2, 7, 8, 1000, 4, 6, 11].iter().map(|n| format!("Ch {n}")).collect();
        assert_eq!(missing_chapters(wild.iter().map(String::as_str)), 0);
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Progress {
    pub chapter_id: i64,
    /// The highest chapter marked read (0 if none): from read marks, so opening a chapter by mistake doesn't move it
    /// and every synced device agrees (read marks merge chapter by chapter).
    pub furthest_chapter_index: u32,
    /// Index into the chapter's `ReaderBlock`s: where the reader re-anchors (never jump by scroll offset).
    pub paragraph_index: u32,
    pub char_offset: u32,
    pub fraction: f64,
}
