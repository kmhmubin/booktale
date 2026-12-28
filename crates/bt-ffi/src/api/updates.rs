//! Update checks and the Recent tab (spec §9.8, Figma 4.1–4.8, 4.19).

use std::collections::HashMap;

use bt_core::settings::UpdatePrefs;

use super::library::{BookItem, item, with};
use super::sources::{SourceFailure, SourceProblem, source_chapter_page, source_novel};

/// A library novel to check, so the app can say "Checking 12 of 86…".
pub struct UpdateTarget {
    pub book_id: i64,
    pub title: String,
}

/// The novels Update Settings lets through.
pub fn update_targets() -> Result<Vec<UpdateTarget>, String> {
    let (targets, _) = with(|s| s.update_targets(&s.update_prefs()?))?;
    Ok(targets.into_iter().map(|t| UpdateTarget { book_id: t.book_id, title: t.title }).collect())
}

/// Every library novel from a source, whatever Update Settings skips, for Refresh Novel Details.
pub fn refresh_targets() -> Result<Vec<UpdateTarget>, String> {
    let books = with(|s| s.online_books())?;
    Ok(books.into_iter().map(|(book_id, title)| UpdateTarget { book_id, title }).collect())
}

/// Load a novel's details and cover from its source again. Details and covers the user edited stay, as they do on
/// every load; new chapters found here still count as new at the next check.
pub fn refresh_details(book_id: i64) -> Result<(), SourceFailure> {
    let b = with(|s| s.book(book_id))?;
    let Some((source_id, url)) = b.and_then(|b| Some((b.source_id?, b.remote_url?))) else {
        return Err(SourceFailure::from(format!("book {book_id} is not a novel from a source")));
    };
    let info = source_novel(source_id, url)?;
    if let Some(cover) = info.cover.filter(|_| !with(|s| s.book_edited(book_id)).unwrap_or(true)) {
        let _ = super::sources::fetch_cover(book_id, &cover); // the old cover stays when the image won't load
    }
    Ok(())
}

/// Update Settings (Figma 4.10). `interval_hours` 0 = never.
pub struct UpdateSettings {
    pub interval_hours: u32,
    pub wifi_only: bool,
    pub charging_only: bool,
    /// Only novels on this shelf; `None` = all.
    pub shelf: Option<i64>,
    pub skip_completed: bool,
    pub skip_unstarted: bool,
    pub notify: bool,
    pub notify_problems: bool,
}

impl From<UpdatePrefs> for UpdateSettings {
    fn from(p: UpdatePrefs) -> Self {
        UpdateSettings {
            interval_hours: p.interval_hours,
            wifi_only: p.wifi_only,
            charging_only: p.charging_only,
            shelf: p.shelf,
            skip_completed: p.skip_completed,
            skip_unstarted: p.skip_unstarted,
            notify: p.notify,
            notify_problems: p.notify_problems,
        }
    }
}

impl From<&UpdateSettings> for UpdatePrefs {
    fn from(s: &UpdateSettings) -> Self {
        UpdatePrefs {
            checked: None,
            interval_hours: s.interval_hours,
            wifi_only: s.wifi_only,
            charging_only: s.charging_only,
            shelf: s.shelf,
            skip_completed: s.skip_completed,
            skip_unstarted: s.skip_unstarted,
            notify: s.notify,
            notify_problems: s.notify_problems,
            muted: Vec::new(),
        }
    }
}

pub fn update_settings() -> Result<UpdateSettings, String> {
    Ok(with(|s| s.update_prefs())?.into())
}

pub fn set_update_settings(settings: UpdateSettings) -> Result<(), String> {
    with(|s| {
        let mut p: UpdatePrefs = (&settings).into();
        p.muted = s.update_prefs()?.muted; // per-novel choices (2.52) aren't on this sheet
        s.set_update_prefs(&p)
    })
}

/// "86 of 92 novels are checked" with these (unsaved) settings: (checked, all library novels from sources).
pub fn update_counts(settings: UpdateSettings) -> Result<(u32, u32), String> {
    let (targets, total) = with(|s| s.update_targets(&(&settings).into()))?;
    Ok((targets.len() as u32, total))
}

/// Check one novel: load its page and the chapter-list pages past what the device has, then stamp the new
/// chapters. Returns how many are new (0 the first time: that check only sets the baseline). A failure is kept
/// for Update Problems until a check works again; being offline is not the site's problem and is not kept.
pub fn update_book(book_id: i64) -> Result<u32, SourceFailure> {
    let source = with(|s| s.book(book_id))?.and_then(|b| b.source_id);
    if let Some(id) = source.filter(|id| !super::extensions::installed_on(id).unwrap_or(true)) {
        return Err(SourceFailure::from(format!("source {id} is not installed"))); // nothing to record: it shows as removed
    }
    let result = fetch_updates(book_id);
    match &result {
        Ok(_) => with(|s| s.clear_update_problem(book_id))?,
        Err(f) if f.problem != SourceProblem::Offline => {
            with(|s| s.set_update_problem(book_id, problem_name(f.problem), f.url.as_deref()))?
        }
        Err(_) => {}
    }
    result
}

fn problem_name(p: SourceProblem) -> &'static str {
    match p {
        SourceProblem::Check => "check",
        SourceProblem::Offline => "offline",
        SourceProblem::NotResponding => "notResponding",
        SourceProblem::Broken => "broken",
        SourceProblem::Gone => "gone",
        SourceProblem::Removed => "removed",
        SourceProblem::SignIn => "signIn",
    }
}

fn problem_kind(name: &str) -> SourceProblem {
    match name {
        "check" => SourceProblem::Check,
        "offline" => SourceProblem::Offline,
        "notResponding" => SourceProblem::NotResponding,
        "gone" => SourceProblem::Gone,
        "removed" => SourceProblem::Removed,
        "signIn" => SourceProblem::SignIn,
        _ => SourceProblem::Broken,
    }
}

/// A novel whose last check failed (Figma 4.31 row): "Novel Bin · since Monday".
pub struct UpdateProblemItem {
    pub book: BookItem,
    pub problem: SourceProblem,
    pub source_name: String,
    /// Page to verify in a browser (site checks).
    pub url: Option<String>,
    pub since: i64,
}

/// Update Problems (Figma 4.31), oldest first; the app groups them by problem (and source).
pub fn update_problems() -> Result<Vec<UpdateProblemItem>, String> {
    let ext = super::extensions::state()?;
    let on = ext.installed.iter().filter(|(_, i)| i.trusted).map(|(id, _)| id.clone()).collect();
    let (problems, root) = with(|s| {
        let mut out = Vec::new();
        for p in s.update_problems(&on)? {
            if let Some(b) = s.book(p.book_id)? {
                out.push((p, b));
            }
        }
        Ok((out, s.path("")))
    })?;
    let mut names: HashMap<String, String> = HashMap::new();
    Ok(problems
        .into_iter()
        .map(|(p, b)| {
            let id = b.source_id.clone().unwrap_or_default();
            let source_name = names
                .entry(id.clone())
                .or_insert_with(|| super::extensions::name_of(&ext, &id))
                .clone();
            UpdateProblemItem { book: item(b, &root), problem: problem_kind(&p.problem), source_name, url: p.url, since: p.since }
        })
        .collect())
}

fn fetch_updates(book_id: i64) -> Result<u32, SourceFailure> {
    let b = with(|s| s.book(book_id))?;
    let Some((b, source_id, url)) = b.and_then(|b| Some((b.clone(), b.source_id?, b.remote_url?))) else {
        return Err(SourceFailure::from(format!("book {book_id} is not a novel from a source")));
    };
    let t = bt_core::updates::UpdateTarget { book_id, source_id, url, title: b.title, total_chapters: b.total_chapters };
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
    /// Notify About New Chapters is on.
    pub notify: bool,
    /// Update Problems notification is on.
    pub notify_problems: bool,
    /// Novels that started failing in this check, and why the first one did ("Novel Bin isn't answering").
    pub new_problems: u32,
    pub problem_text: Option<String>,
    pub novels: Vec<NovelNews>,
    /// The notified chapters, for the notification's Mark Read and Download (Figma 4.35).
    pub chapter_ids: Vec<i64>,
    /// Source of the first new problem, for "Turn Off for Novel Bin"; with its name.
    pub problem_source: Option<String>,
    pub problem_source_name: Option<String>,
    pub failed: u32,
    /// New chapters queued for download (Settings › Download new chapters): the worker starts downloads.
    pub queued: u32,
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
/// Sources are checked side by side (spec §9.8), each source's novels one after another; `net` paces every host.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // jni_updates only
pub(crate) fn check_all() -> Result<CheckSummary, String> {
    let started = bt_core::storage::now();
    let prefs = with(|s| s.update_prefs())?;
    let mut by_source: std::collections::HashMap<String, Vec<i64>> = std::collections::HashMap::new();
    for t in with(|s| s.update_targets(&prefs))?.0 {
        by_source.entry(t.source_id).or_default().push(t.book_id);
    }
    let failed: u32 = std::thread::scope(|scope| {
        let checks: Vec<_> = by_source
            .into_values()
            .map(|books| scope.spawn(move || books.into_iter().filter(|&id| update_book(id).is_err()).count() as u32))
            .collect();
        checks.into_iter().map(|c| c.join().unwrap_or(0)).sum()
    });
    with(|s| s.set_updates_checked(bt_core::storage::now()))?;
    let mut novels: Vec<NovelNews> = Vec::new();
    let mut chapter_ids = Vec::new();
    let groups = recent_new(started)?;
    let fresh_chapters: Vec<(i64, i64)> =
        groups.iter().flat_map(|g| g.chapters.iter().map(|c| (g.book.id, c.chapter_id))).collect();
    let queued = super::downloads::queue_new(&fresh_chapters)?;
    for g in groups.into_iter().filter(|g| !prefs.muted.contains(&g.book.id)) {
        let idx: Vec<u32> = g.chapters.iter().map(|c| c.chapter_index + 1).collect();
        chapter_ids.extend(g.chapters.iter().map(|c| c.chapter_id));
        novels.push(NovelNews {
            title: g.book.title,
            count: idx.len() as u32,
            first: idx.iter().copied().min().unwrap_or(0),
            last: idx.iter().copied().max().unwrap_or(0),
        });
    }
    let fresh: Vec<UpdateProblemItem> = update_problems()?.into_iter().filter(|p| p.since >= started).collect();
    let problem_text = fresh.first().map(|p| match p.problem {
        SourceProblem::Check => format!("{} asks for a quick check", p.source_name),
        SourceProblem::NotResponding => format!("{} isn’t answering", p.source_name),
        SourceProblem::Gone => format!("{} isn’t on {} any more", p.book.title, p.source_name),
        _ => format!("{} couldn’t be read", p.source_name),
    });
    Ok(CheckSummary {
        notify: prefs.notify,
        notify_problems: prefs.notify_problems,
        new_problems: fresh.len() as u32, problem_text,
        novels,
        chapter_ids,
        problem_source: fresh.first().and_then(|p| p.book.source_id.clone()),
        problem_source_name: fresh.first().map(|p| p.source_name.clone()),
        failed,
        queued,
    })
}

/// A notification button (Figma 4.35), run without the Flutter engine: `read` or `download` the chapters
/// (comma-separated ids), or `off`: stop checking every library novel from the source `arg`. Returns how many
/// chapters were queued.
#[cfg_attr(not(target_os = "android"), allow(dead_code))] // jni_updates only
pub(crate) fn notification_action(action: &str, arg: &str) -> Result<u32, String> {
    let ids: Vec<i64> = arg.split(',').filter_map(|x| x.parse().ok()).collect();
    match action {
        "read" => with(|s| s.set_chapters_read(&ids, true)).map(|_| 0),
        "download" => super::downloads::downloads_enqueue(ids),
        "off" => {
            let mut books = super::library::library_books(false, None)?;
            books.extend(super::library::library_books(true, None)?);
            with(|s| {
                for b in books.iter().filter(|b| b.source_id.as_deref() == Some(arg)) {
                    let mut p = s.novel_prefs(b.id)?;
                    p.skip_updates = true;
                    s.set_novel_prefs(b.id, &p)?;
                }
                Ok(0)
            })
        }
        _ => Err(format!("unknown action {action}")),
    }
}

/// New Chapter Pattern (Figma 2.52). Days are local day numbers (days since 1970-01-01 in the user's zone).
pub struct ChapterPattern {
    /// Usual weekdays, 0 = Monday; empty when releases don't follow the week.
    pub weekdays: Vec<u8>,
    pub per_week: f64,
    /// Chapters found per week, last 8 weeks, oldest first; week i starts on day `first_week + 7 * i`.
    pub weeks: Vec<u32>,
    pub first_week: i64,
    pub today: i64,
    pub next: i64,
    /// "Notify me when it arrives".
    pub notify: bool,
}

/// The novel's release pattern, or None until there is enough history. `tz_offset` = local UTC offset (s).
pub fn chapter_pattern(book_id: i64, tz_offset: i64) -> Result<Option<ChapterPattern>, String> {
    let now = bt_core::storage::now();
    let from = now - bt_core::updates::PATTERN_WEEKS * 7 * 86_400 - 86_400;
    let (times, prefs) = with(|s| Ok((s.release_times(book_id, from)?, s.update_prefs()?)))?;
    Ok(bt_core::updates::pattern(&times, now, tz_offset).map(|p| ChapterPattern {
        weekdays: p.weekdays,
        per_week: p.per_week,
        weeks: p.weeks,
        first_week: p.first_week,
        today: p.today,
        next: p.next,
        notify: prefs.notify && !prefs.muted.contains(&book_id),
    }))
}

/// "Notify me when it arrives" for one novel (2.52).
pub fn set_novel_notify(book_id: i64, on: bool) -> Result<(), String> {
    with(|s| {
        let mut p = s.update_prefs()?;
        p.muted.retain(|&b| b != book_id);
        if !on {
            p.muted.push(book_id);
        }
        s.set_update_prefs(&p)
    })
}

/// Novel Settings (Figma 2.51), as they apply to this novel (its own choice, else the app setting).
pub struct NovelSettings {
    pub check_updates: bool,
    pub notify: bool,
    pub auto_download: bool,
    pub delete_read: bool,
    pub numbers_only: bool,
    pub newest_first: bool,
    /// Reader "Just for this novel".
    pub own_reader: bool,
}

pub fn novel_settings(book_id: i64) -> Result<NovelSettings, String> {
    with(|s| {
        let (p, d) = (s.novel_prefs(book_id)?, s.download_prefs()?);
        let auto_shelf = d.auto_shelf.map_or(Ok(true), |shelf| s.book_shelf_ids(book_id).map(|v| v.contains(&shelf)))?;
        Ok(NovelSettings {
            check_updates: !p.skip_updates,
            notify: !s.update_prefs()?.muted.contains(&book_id),
            auto_download: p.auto_download.unwrap_or(d.auto_new && auto_shelf),
            delete_read: p.delete_read.unwrap_or(d.delete_read),
            numbers_only: p.numbers_only,
            newest_first: p.newest_first.map_or_else(|| s.novels_newest_first(), Ok)?,
            own_reader: p.reader.is_some(),
        })
    })
}

/// Save Novel Settings; a value that differs from the app setting becomes this novel's own.
pub fn set_novel_settings(book_id: i64, settings: NovelSettings) -> Result<(), String> {
    let now = novel_settings(book_id)?;
    with(|s| {
        let mut p = s.novel_prefs(book_id)?;
        p.skip_updates = !settings.check_updates;
        p.numbers_only = settings.numbers_only;
        if settings.auto_download != now.auto_download {
            p.auto_download = Some(settings.auto_download);
        }
        if settings.delete_read != now.delete_read {
            p.delete_read = Some(settings.delete_read);
        }
        if settings.newest_first != now.newest_first {
            p.newest_first = Some(settings.newest_first);
        }
        if settings.own_reader != now.own_reader {
            // Starts from the look every novel has now.
            p.reader = if settings.own_reader { Some(s.reader_settings()?) } else { None };
        }
        s.set_novel_prefs(book_id, &p)
    })?;
    if settings.notify != now.notify {
        set_novel_notify(book_id, settings.notify)?;
    }
    Ok(())
}

/// "Use this sort for all novels" (2.51).
pub fn set_novels_newest_first(on: bool) -> Result<(), String> {
    with(|s| s.set_novels_newest_first(on))
}

/// Reset to Defaults (2.51): the novel follows the app settings again.
pub fn reset_novel_settings(book_id: i64) -> Result<(), String> {
    with(|s| s.set_novel_prefs(book_id, &Default::default()))?;
    set_novel_notify(book_id, true)
}

/// When the library was last checked (unix s).
pub fn updates_checked() -> Result<Option<i64>, String> {
    with(|s| s.updates_checked())
}

/// Hide from Recent (Figma 4.11): hides the novel's new chapters so far; returns the old mark for Undo.
pub fn hide_from_recent(book_id: i64) -> Result<Option<i64>, String> {
    with(|s| s.set_recent_hidden(book_id, Some(bt_core::storage::now())))
}

/// Undo of [hide_from_recent].
pub fn set_recent_hidden(book_id: i64, at: Option<i64>) -> Result<(), String> {
    with(|s| s.set_recent_hidden(book_id, at).map(|_| ()))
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
    pub downloaded: bool,
    pub bookmarked: bool,
    pub url: Option<String>,
    /// queued, done or failed while in the download queue (Figma 4.18).
    pub download: Option<String>,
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
            downloaded: c.downloaded,
            bookmarked: c.bookmarked,
            url: c.url,
            download: c.download,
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
    pub chapter_title: String,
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
                    chapter_title: h.chapter_title,
                    fraction: h.fraction,
                    read_at: h.read_at,
                });
            }
        }
        Ok(out)
    })
}

/// A book's History mark before Remove / Clear, for Undo.
pub struct HistoryMark {
    pub book_id: i64,
    pub at: Option<i64>,
}

/// Remove from History (Figma 4.22–4.24); every book when `book_id` is None (Clear History, 4.26). The place
/// in each novel is kept.
pub fn history_remove(book_id: Option<i64>) -> Result<Vec<HistoryMark>, String> {
    Ok(with(|s| s.clear_history(book_id))?.into_iter().map(|(book_id, at)| HistoryMark { book_id, at }).collect())
}

/// Undo of [history_remove].
pub fn history_restore(marks: Vec<HistoryMark>) -> Result<(), String> {
    with(|s| s.restore_history(&marks.iter().map(|m| (m.book_id, m.at)).collect::<Vec<_>>()))
}

/// Pause History (Figma 4.20, 4.25): reading still saves the place, but isn't listed.
pub fn history_paused() -> Result<bool, String> {
    with(|s| s.history_paused())
}

pub fn set_history_paused(on: bool) -> Result<(), String> {
    with(|s| s.set_history_paused(on))
}

/// Recent searches (Figma 6.1–6.4), newest first.
pub fn search_recents() -> Result<Vec<String>, String> {
    with(|s| s.search_recents())
}

/// Incognito (History paused, Figma 6.5) keeps no searches.
pub fn search_remember(query: String) -> Result<(), String> {
    with(|s| if s.history_paused()? { Ok(()) } else { s.search_remember(&query) })
}

/// Your Tags (Figma 6.2): library novels' tags, most used first, with the novels that have each.
pub struct LibraryTag {
    pub tag: String,
    pub book_ids: Vec<i64>,
}

pub fn library_tags() -> Result<Vec<LibraryTag>, String> {
    with(|s| s.library_tags()).map(|tags| tags.into_iter().map(|(tag, book_ids)| LibraryTag { tag, book_ids }).collect())
}

/// One search, or all when `query` is None.
pub fn search_forget(query: Option<String>) -> Result<(), String> {
    with(|s| s.search_forget(query.as_deref()))
}

/// Mark as Unread (Figma 4.22–4.23): the chapter History shows for the book; returns its id for Undo.
pub fn history_mark_unread(book_id: i64) -> Result<Option<i64>, String> {
    with(|s| {
        let Some(p) = s.progress(book_id)? else { return Ok(None) };
        s.set_chapters_read(&[p.chapter_id], false)?;
        Ok(Some(p.chapter_id))
    })
}
