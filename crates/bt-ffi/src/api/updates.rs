//! Update checks and the Recent tab (spec §9.8, Figma 4.1–4.8, 4.19).

use std::collections::HashMap;

use super::library::{BookItem, item, with};
use super::sources::{SourceFailure, source_chapter_page, source_novel};

/// A library novel to check, so the app can say "Checking 12 of 86…".
pub struct UpdateTarget {
    pub book_id: i64,
    pub title: String,
}

pub fn update_targets() -> Result<Vec<UpdateTarget>, String> {
    Ok(with(|s| s.update_targets())?.into_iter().map(|t| UpdateTarget { book_id: t.book_id, title: t.title }).collect())
}

/// Check one novel: load its page and the chapter-list pages past what the device has, then stamp the new
/// chapters. Returns how many are new (0 the first time: that check only sets the baseline).
pub fn update_book(book_id: i64) -> Result<u32, SourceFailure> {
    let t = with(|s| s.update_targets())?
        .into_iter()
        .find(|t| t.book_id == book_id)
        .ok_or_else(|| SourceFailure::from(format!("book {book_id} is not a library novel from a source")))?;
    let info = source_novel(t.source_id.clone(), t.url.clone())?;
    // Nothing new when the site's count matches the device's; else page on from where the device's list ends.
    let unchanged = info.chapter_count.is_some_and(|n| n <= t.total_chapters);
    if info.more_chapters && !unchanged && info.first_page > 0 {
        let size = info.first_page;
        let mut page = (t.total_chapters / size + 1).max(2);
        let mut from = (page - 1) * size;
        loop {
            let p = source_chapter_page(t.source_id.clone(), book_id, t.url.clone(), page, from)?;
            from += p.added;
            if !p.has_next {
                break;
            }
            page += 1;
        }
    }
    Ok(with(|s| s.mark_new_chapters(book_id))?)
}

/// What a background check found, for the New Chapters notification (Figma 4.35).
#[flutter_rust_bridge::frb(ignore)]
#[derive(serde::Serialize)]
pub struct CheckSummary {
    pub novels: Vec<NovelNews>,
    pub failed: u32,
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(serde::Serialize)]
pub struct NovelNews {
    pub title: String,
    pub count: u32,
    /// 1-based chapter numbers, first and last new one.
    pub first: u32,
    pub last: u32,
}

/// Check every library novel (background worker). Hidden novels are checked but left out of the summary.
// ponytail: one novel at a time; per-source concurrency (spec §9.8) when libraries get big.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // jni_updates only
pub(crate) fn check_all() -> Result<CheckSummary, String> {
    let started = bt_core::storage::now();
    let mut failed = 0;
    for t in with(|s| s.update_targets())? {
        if update_book(t.book_id).is_err() {
            failed += 1;
        }
    }
    with(|s| s.set_updates_checked(bt_core::storage::now()))?;
    let mut novels: Vec<NovelNews> = Vec::new();
    for g in recent_new(started)? {
        let idx: Vec<u32> = g.chapters.iter().map(|c| c.chapter_index + 1).collect();
        novels.push(NovelNews {
            title: g.book.title,
            count: idx.len() as u32,
            first: idx.iter().copied().min().unwrap_or(0),
            last: idx.iter().copied().max().unwrap_or(0),
        });
    }
    Ok(CheckSummary { novels, failed })
}

/// When the library was last checked (unix s).
pub fn updates_checked() -> Result<Option<i64>, String> {
    with(|s| s.updates_checked())
}

/// Note that a check of the whole library just finished.
pub fn updates_finished() -> Result<(), String> {
    with(|s| s.set_updates_checked(bt_core::storage::now()))
}

pub struct NewChapterItem {
    pub chapter_id: i64,
    pub chapter_index: u32,
    pub title: String,
    pub first_seen_at: i64,
    pub is_read: bool,
}

/// One novel's new chapters (Figma 4.1 card); the app groups cards by day of `latest`.
pub struct NewGroup {
    pub book: BookItem,
    /// In reading order.
    pub chapters: Vec<NewChapterItem>,
    pub latest: i64,
}

/// Recent > New: chapters found since `since` (unix s), one group per novel, newest group first.
// ponytail: one card per novel over the whole window, not per novel per day; split by day if Figma asks.
pub fn recent_new(since: i64) -> Result<Vec<NewGroup>, String> {
    let (chapters, books, root) = with(|s| {
        let chapters = s.new_chapters(since)?;
        let mut books = HashMap::new();
        for c in &chapters {
            if !books.contains_key(&c.book_id)
                && let Some(b) = s.book(c.book_id)?
            {
                books.insert(c.book_id, b);
            }
        }
        Ok((chapters, books, s.path("")))
    })?;
    let mut groups: Vec<NewGroup> = Vec::new();
    for c in chapters {
        let ch = NewChapterItem {
            chapter_id: c.chapter_id,
            chapter_index: c.chapter_index,
            title: c.title,
            first_seen_at: c.first_seen_at,
            is_read: c.is_read,
        };
        match groups.iter_mut().find(|g| g.book.id == c.book_id) {
            Some(g) => g.chapters.push(ch),
            None => {
                if let Some(b) = books.get(&c.book_id) {
                    groups.push(NewGroup { book: item(b.clone(), &root), chapters: vec![ch], latest: c.first_seen_at });
                }
            }
        }
    }
    for g in &mut groups {
        g.chapters.sort_by_key(|c| c.chapter_index);
    }
    Ok(groups)
}

pub struct HistoryItem {
    pub book: BookItem,
    pub chapter_index: u32,
    pub fraction: f64,
    pub read_at: i64,
}

/// Recent > History (Figma 4.19): the books read, newest first, with where reading stopped.
pub fn recent_history(limit: u32) -> Result<Vec<HistoryItem>, String> {
    with(|s| {
        let root = s.path("");
        let mut out = Vec::new();
        for h in s.history(limit)? {
            if let Some(b) = s.book(h.book_id)? {
                out.push(HistoryItem {
                    book: item(b, &root),
                    chapter_index: h.chapter_index,
                    fraction: h.fraction,
                    read_at: h.read_at,
                });
            }
        }
        Ok(out)
    })
}
