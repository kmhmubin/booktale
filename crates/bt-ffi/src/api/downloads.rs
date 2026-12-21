//! Downloads (Figma 7.16–7.21, 7.50): the queue the Android worker runs, and what is on the device.

use std::time::{Duration, Instant};

use flutter_rust_bridge::frb;

use super::library::with;
pub use bt_core::downloads::{DeviceBook, DownloadPrefs, QueueRow};

#[frb(mirror(DownloadPrefs))]
pub struct _DownloadPrefs {
    pub paused_all: bool,
    pub paused: Vec<i64>,
    pub wifi_only: bool,
    pub parallel: u32,
    pub delete_read: bool,
    pub auto_new: bool,
    pub auto_shelf: Option<i64>,
    pub notify_done: bool,
}

#[frb(mirror(QueueRow))]
pub struct _QueueRow {
    pub book_id: i64,
    pub title: String,
    pub cover_path: Option<String>,
    pub cover_url: Option<String>,
    pub done: u32,
    pub total: u32,
    pub next_chapter: Option<u32>,
    pub failed_chapter: Option<u32>,
    pub retrying: bool,
    pub paused: bool,
    pub percent: Option<u32>,
}

#[frb(mirror(DeviceBook))]
pub struct _DeviceBook {
    pub book_id: i64,
    pub title: String,
    pub cover_path: Option<String>,
    pub cover_url: Option<String>,
    pub chapters: u32,
    pub bytes: u64,
}

/// A downloaded chapter of one novel (7.19).
pub struct DownloadedChapter {
    pub chapter_id: i64,
    pub number: u32,
    pub title: String,
    pub bytes: u64,
}

/// Queue chapters (2.23 Download, 2.20b, Recent swipe). Returns how many were added; the app then starts the worker.
pub fn downloads_enqueue(chapter_ids: Vec<i64>) -> Result<u32, String> {
    with(|s| s.enqueue_downloads(&chapter_ids))
}

pub fn download_queue() -> Result<Vec<QueueRow>, String> {
    with(|s| s.download_queue())
}

pub fn device_books() -> Result<Vec<DeviceBook>, String> {
    with(|s| s.device_books())
}

pub fn book_downloads(book_id: i64) -> Result<Vec<DownloadedChapter>, String> {
    Ok(with(|s| s.book_downloads(book_id))?
        .into_iter()
        .map(|(chapter_id, number, title, bytes)| DownloadedChapter { chapter_id, number, title, bytes })
        .collect())
}

/// Pause or resume one novel, or all (`None`).
pub fn downloads_pause(book_id: Option<i64>, paused: bool) -> Result<(), String> {
    with(|s| s.pause_downloads(book_id, paused))
}

pub fn downloads_retry(book_id: i64) -> Result<(), String> {
    with(|s| s.retry_downloads(book_id))
}

/// Stop one novel's downloads, or all (`None`).
pub fn downloads_cancel(book_id: Option<i64>) -> Result<(), String> {
    with(|s| s.cancel_downloads(book_id))
}

pub fn download_prefs() -> Result<DownloadPrefs, String> {
    with(|s| s.download_prefs())
}

pub fn set_download_prefs(prefs: DownloadPrefs) -> Result<(), String> {
    with(|s| s.set_download_prefs(prefs))
}

/// Chapters that may download now: the app starts the worker when this is above 0.
pub fn downloads_waiting() -> Result<u32, String> {
    with(|s| s.downloads_waiting())
}

/// What one worker run did, for the Finished downloads notification.
#[flutter_rust_bridge::frb(ignore)]
#[derive(serde::Serialize, Default)]
pub struct RunSummary {
    pub done: u32,
    /// Novels that finished in this run.
    pub finished: Vec<String>,
    /// Still to fetch (the worker runs again).
    pub waiting: u32,
    pub failed: u32,
    pub notify: bool,
}

/// Fetch queued chapters for up to `budget`, a few novels at a time (Settings › At the same time). Each fetch
/// happens outside the store lock; per-host pacing in `net` keeps a source from being hammered.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // jni_downloads only
pub(crate) fn run(budget: Duration) -> Result<RunSummary, String> {
    let started = Instant::now();
    let mut out = RunSummary::default();
    let before: Vec<(i64, String)> = with(|s| s.download_queue())?.into_iter().map(|r| (r.book_id, r.title)).collect();
    while started.elapsed() < budget {
        let prefs = with(|s| s.download_prefs())?;
        let next = with(|s| s.next_downloads(prefs.parallel))?;
        if next.is_empty() {
            break;
        }
        let results: Vec<(i64, Result<Vec<(bool, String)>, String>)> = std::thread::scope(|scope| {
            let jobs: Vec<_> = next.iter().map(|&id| scope.spawn(move || (id, fetch(id)))).collect();
            jobs.into_iter().filter_map(|j| j.join().ok()).collect()
        });
        for (id, r) in results {
            match r.and_then(|paras| with(|s| s.save_chapter_text(id, paras))) {
                Ok(()) => {
                    with(|s| s.download_done(id))?;
                    out.done += 1;
                }
                Err(e) => {
                    with(|s| s.download_failed(id, &e))?;
                    out.failed += 1;
                }
            }
        }
    }
    let prefs = with(|s| s.download_prefs())?;
    with(|s| s.delete_read_downloads(prefs.delete_read))?;
    let still: Vec<i64> = with(|s| s.download_queue())?.into_iter().map(|r| r.book_id).collect();
    out.finished = before.into_iter().filter(|(b, _)| !still.contains(b)).map(|(_, t)| t).collect();
    out.waiting = with(|s| s.downloads_waiting())?;
    out.notify = prefs.notify_done;
    Ok(out)
}

/// A chapter's paragraphs from its source; an already-saved chapter gives an error the queue just drops.
fn fetch(chapter_id: i64) -> Result<Vec<(bool, String)>, String> {
    bt_core::net::track(Some(chapter_id)); // "Downloading · 40%" in Recent (4.18)
    let r = (|| {
        let (source_id, url) = with(|s| s.chapter_source(chapter_id))?.ok_or("already on the device")?;
        let paras = super::sources::source(&source_id)?.chapter(&url).map_err(|e| e.to_string())?;
        super::library::keep_images(chapter_id, paras)
    })();
    bt_core::net::track(None);
    r
}

/// Download new chapters (7.50): queue what the update check just found, for novels on the chosen shelf.
#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn queue_new(chapters: &[(i64, i64)]) -> Result<u32, String> {
    let prefs = with(|s| s.download_prefs())?;
    let mut ids = Vec::new();
    for &(book_id, chapter_id) in chapters {
        let on_shelf = prefs.auto_new
            && match prefs.auto_shelf {
                None => true,
                Some(shelf) => with(|s| s.book_shelf_ids(book_id))?.contains(&shelf),
            };
        // Novel Settings › Download them automatically (2.51) wins over the app setting.
        if with(|s| s.novel_prefs(book_id))?.auto_download.unwrap_or(on_shelf) {
            ids.push(chapter_id);
        }
    }
    with(|s| s.enqueue_downloads(&ids))
}

/// Settings › Downloads › Save to (Figma 7.50): the folder downloaded chapters are in; `None` = the phone.
pub fn content_dir() -> Result<Option<String>, String> {
    with(|s| Ok(s.content_dir().map(|p| p.display().to_string())))
}

/// Move downloaded chapters to `dir` (the SD card's app folder) or back to the phone (`None`).
pub fn set_content_dir(dir: Option<String>) -> Result<(), String> {
    with(|s| s.set_content_dir(dir.map(std::path::PathBuf::from)))
}
