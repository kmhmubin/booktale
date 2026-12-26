//! Browse: sources and online novels (Figma 5.22, 5.37, 2.2).

use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};
use std::time::{Duration, Instant};

use bt_core::net::FetchError;
use bt_core::remote::{NovelMeta, RemoteNovel};
use bt_sources::{NovelItem, Source, SourceError};

use super::library::with;

/// Installed extensions that are turned on (Figma 5.27); the rest wait for review (5.36).
fn installed_code() -> Result<Vec<String>, String> {
    Ok(super::extensions::state()?.installed.into_values().filter(|i| i.trusted).map(|i| i.code).collect())
}

pub(crate) fn source(id: &str) -> Result<Source, String> {
    let i = super::extensions::state()?.installed.remove(id).filter(|i| i.trusted);
    let s = Source::load(&i.ok_or_else(|| format!("source {id} is not installed"))?.code).map_err(|e| e.to_string())?;
    if let Ok(u) = bt_core::net::Url::parse(&s.base_url) {
        let host = u.host_str().unwrap_or_default();
        if let Some(ms) = s.rate {
            bt_core::net::set_rate(host, ms);
        }
        bt_core::net::set_moved(host, source_website(s.id.clone()).as_deref());
    }
    Ok(s)
}

/// The address a source moved to (Source Settings › Website, Figma 5.30), or None for the plugin's own.
#[flutter_rust_bridge::frb(sync)]
pub fn source_website(id: String) -> Option<String> {
    super::library::app_pref(format!("source.{id}.website")).filter(|w| !w.is_empty())
}

/// Send the source's requests to a new website (`novelbin.com` or `https://…`); empty goes back to the
/// plugin's own. Saved novels keep working: only where requests go changes.
// ponytail: covers the library already saved stay on the old address until the novel is refreshed.
pub fn set_source_website(id: String, url: String) -> Result<(), String> {
    let url = url.trim();
    let origin = if url.is_empty() {
        String::new()
    } else {
        let full = if url.contains("://") { url.to_owned() } else { format!("https://{url}") };
        match bt_core::net::Url::parse(&full) {
            Ok(u) if matches!(u.scheme(), "http" | "https") && u.host_str().is_some_and(|h| h.contains('.')) => {
                u.origin().ascii_serialization()
            }
            _ => return Err("That isn't a website address.".into()),
        }
    };
    super::library::set_app_pref(format!("source.{id}.website"), origin)?;
    forget_lists(&id);
    source(&id).map(|_| ())
}

/// Drop every source's cached list pages (after a restore).
pub(crate) fn forget_all_lists() {
    LISTS.lock().unwrap_or_else(|e| e.into_inner()).clear();
}

/// Drop the source's cached list pages (Clear Saved Pages, Figma 5.32).
pub(crate) fn forget_lists(id: &str) {
    LISTS.lock().unwrap_or_else(|e| e.into_inner()).retain(|k, _| !k.starts_with(&format!("{id}|")));
}

/// What went wrong with a source, so the UI can pick its screen (Figma 5.53, 5.54, 5.20, 5.46).
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum SourceProblem {
    /// The site wants a browser check (Cloudflare): Verify in Browser, then retry. `url` is the page to open.
    Check,
    /// No connection.
    Offline,
    /// The site is down, slow or refusing us.
    NotResponding,
    /// The source no longer understands the site (or another internal error).
    Broken,
    /// The site answered "not found" (404, 410): the novel or chapter was taken down or moved.
    Gone,
    /// The novel's source isn't installed, or is off until reviewed. Only in Update Problems.
    Removed,
    /// The page needs the reader signed in to the site (WTR-LAB past chapter 10, paid chapters): Sign In, then retry.
    SignIn,
}

#[derive(Debug)]
pub struct SourceFailure {
    pub problem: SourceProblem,
    pub url: Option<String>,
    pub message: String,
}

impl From<SourceError> for SourceFailure {
    fn from(e: SourceError) -> Self {
        let message = e.to_string();
        let (problem, url) = match e {
            SourceError::ChallengeRequired { url }
            | SourceError::RenderRequired { url, .. }
            | SourceError::Fetch(FetchError::ChallengeRequired { url }) => (SourceProblem::Check, Some(url)),
            SourceError::Fetch(FetchError::Network(_)) => (SourceProblem::Offline, None),
            SourceError::Fetch(FetchError::Http { url, status: 404 | 410 }) => (SourceProblem::Gone, Some(url)),
            SourceError::Fetch(FetchError::Http { url, .. } | FetchError::Timeout { url }) => {
                (SourceProblem::NotResponding, Some(url))
            }
            SourceError::Forbidden { .. } | SourceError::Plugin(_) => (SourceProblem::Broken, None),
            SourceError::SignInRequired(_) => (SourceProblem::SignIn, None),
        };
        Self { problem, url, message }
    }
}

/// Storage and lookup errors.
impl From<String> for SourceFailure {
    fn from(message: String) -> Self {
        Self { problem: SourceProblem::Broken, url: None, message }
    }
}

/// A page the app's browser rendered for a plugin that asked (`bt.http.render`); its retry reads it once.
pub fn provide_rendered(url: String, html: String) {
    bt_core::net::set_rendered(&url, &html);
}

/// A page the app's browser fetched because the site refuses plain requests; the retried call reads it.
pub fn provide_fetched(url: String, html: String) {
    bt_core::net::set_fetched(&url, &html);
}

/// Keep the cookie and User-Agent from a passed browser check (Verify Site, Figma 5.24) for `url`'s host;
/// every later request to that host replays them.
pub fn save_clearance(url: String, cookie: String, user_agent: String) -> Result<(), String> {
    let u = bt_core::net::Url::parse(&bt_core::net::moved(&url)).map_err(|e| e.to_string())?;
    let host = u.host_str().ok_or("no host")?.trim_start_matches("www.").to_owned();
    bt_core::net::set_clearance(&host, &cookie, &user_agent);
    with(|s| s.set_clearance(&host, &cookie, &user_agent))
}

#[derive(Clone)]
pub struct SourceInfo {
    pub id: String,
    pub name: String,
    pub base_url: String,
    /// Language code; Browse groups sources by it (Figma 5.22).
    pub lang: String,
    /// Sort & Filter groups (Figma 5.41); empty when the source has none.
    pub filters: Vec<FilterGroup>,
    /// Pinned to the top of Browse > Sources (Figma 5.22).
    pub pinned: bool,
    /// When the source was last opened (unix seconds).
    pub last_used: Option<i64>,
    /// The site's sign-in page when some chapters need an account (Figma 5.62); None: no banner.
    pub sign_in_url: Option<String>,
    /// Mostly adult fiction: the 18+ label.
    pub nsfw: bool,
    /// It can list an author's novels ([`source_author`]).
    pub by_author: bool,
}

#[derive(Clone)]
pub struct FilterGroup {
    pub id: String,
    pub label: String,
    /// `chips` (pick one), `segments` (pick one) or `multi` (pick any).
    pub kind: String,
    /// Nothing picked is allowed; otherwise the first option is the default.
    pub optional: bool,
    /// Filters that, when set away from their default, make this one not apply.
    pub disabled_by: Vec<String>,
    pub options: Vec<FilterChoice>,
}

#[derive(Clone)]
pub struct FilterChoice {
    pub id: String,
    pub label: String,
}

/// The options picked in one filter group.
pub struct FilterPick {
    pub id: String,
    pub values: Vec<String>,
}

/// Browse a source as a list (Figma 5.40); kept across runs.
pub fn browse_list_view() -> Result<bool, String> {
    Ok(with(|s| s.source_prefs())?.list_view)
}

pub fn set_browse_list_view(on: bool) -> Result<(), String> {
    with(|s| s.set_browse_list_view(on))
}

/// Plugin code hash → its info (pin state filled in per call). Never pruned: a handful of plugins.
static INFO: LazyLock<Mutex<HashMap<u64, SourceInfo>>> = LazyLock::new(Mutex::default);

/// Installed sources; pinned ones in pin order first, then the rest by name.
pub fn sources_list() -> Result<Vec<SourceInfo>, String> {
    let prefs = with(|s| s.source_prefs())?;
    let mut all = installed_code()?
        .iter()
        .map(|code| {
            // Two QuickJS runtimes per plugin (load + filters) on every Browse visit was the slowest thing
            // on an entry-level phone; a plugin's info only changes with its code.
            let key = {
                use std::hash::{Hash, Hasher};
                let mut h = std::collections::hash_map::DefaultHasher::new();
                code.hash(&mut h);
                h.finish()
            };
            if let Some(i) = INFO.lock().unwrap_or_else(|p| p.into_inner()).get(&key) {
                return Ok(SourceInfo { pinned: prefs.pinned.contains(&i.id), last_used: prefs.last_used.get(&i.id).copied(), ..i.clone() });
            }
            let s = Source::load(code).map_err(|e| e.to_string())?;
            let filters = s
                .filters()
                .map_err(|e| e.to_string())?
                .into_iter()
                .map(|f| FilterGroup {
                    id: f.id,
                    label: f.label,
                    kind: f.kind,
                    optional: f.optional,
                    disabled_by: f.disabled_by,
                    options: f.options.into_iter().map(|o| FilterChoice { id: o.id, label: o.label }).collect(),
                })
                .collect();
            Ok(SourceInfo {
                pinned: prefs.pinned.contains(&s.id),
                last_used: prefs.last_used.get(&s.id).copied(),
                id: s.id,
                name: s.name,
                base_url: s.base_url,
                lang: s.lang,
                sign_in_url: s.sign_in_url,
                nsfw: s.nsfw,
                by_author: s.by_author,
                filters,
            })
            .inspect(|i: &SourceInfo| {
                INFO.lock().unwrap_or_else(|p| p.into_inner()).insert(key, i.clone());
            })
        })
        .collect::<Result<Vec<_>, String>>()?;
    let pin = |s: &SourceInfo| prefs.pinned.iter().position(|p| *p == s.id).unwrap_or(usize::MAX);
    all.sort_by(|a, b| pin(a).cmp(&pin(b)).then_with(|| a.name.cmp(&b.name)));
    Ok(all)
}

/// Pin or unpin a source (Figma 5.23).
pub fn source_pin(source_id: String, pinned: bool) -> Result<(), String> {
    with(|s| s.set_source_pinned(&source_id, pinned))
}

/// Note that the source was opened now ("Last used today").
pub fn source_opened(source_id: String) -> Result<(), String> {
    with(|s| s.source_used(&source_id))
}

pub struct NovelCard {
    pub title: String,
    pub url: String,
    pub cover: Option<String>,
    pub in_library: bool,
    pub chapters: Option<u32>,
    pub genre: Option<String>,
    pub author: Option<String>,
}

/// Cards for `novels`, marking the ones in the library.
fn cards(source_id: &str, novels: Vec<NovelItem>) -> Result<Vec<NovelCard>, String> {
    let urls: Vec<String> = novels.iter().map(|n| n.url.clone()).collect();
    let saved = with(|s| s.remote_books(source_id, &urls))?;
    Ok(novels
        .into_iter()
        .map(|n| NovelCard {
            in_library: saved.get(&n.url).is_some_and(|v| v.1),
            title: n.title,
            url: n.url,
            cover: n.cover,
            chapters: n.chapters,
            genre: n.genre,
            author: n.author,
        })
        .collect())
}

pub struct NovelCards {
    pub novels: Vec<NovelCard>,
    pub has_next: bool,
}

/// A page of the source's novels: search results when `query` is set, else the `picked` filters (Popular when
/// none).
pub fn source_novels(
    source_id: String,
    query: Option<String>,
    picked: Vec<FilterPick>,
    page: u32,
) -> Result<NovelCards, SourceFailure> {
    let query = query.as_deref().map(str::trim).filter(|q| !q.is_empty()).map(str::to_owned);
    let key = format!(
        "{source_id}|{query:?}|{}|{page}",
        picked.iter().map(|p| format!("{}={}", p.id, p.values.join(","))).collect::<Vec<_>>().join("&")
    );
    let hit = LISTS.lock().unwrap_or_else(|e| e.into_inner()).get(&key).filter(|(t, _)| t.elapsed() < LIST_TTL).cloned();
    let list = match hit {
        Some((_, list)) => list,
        None => {
            let src = source(&source_id)?;
            let list = match &query {
                Some(q) => src.search(q, page),
                None if picked.is_empty() => src.popular(page),
                None => src.browse(page, &picked.into_iter().map(|p| (p.id, p.values)).collect()),
            }?;
            LISTS.lock().unwrap_or_else(|e| e.into_inner()).insert(key, (Instant::now(), list.clone()));
            list
        }
    };
    // In Library badges come from the device every time, so a cached page is never stale on that.
    Ok(NovelCards { novels: cards(&source_id, list.novels)?, has_next: list.has_next })
}

/// A page of `author`'s novels on the source (More by, for sources with `by_author`).
pub fn source_author(source_id: String, author: String, page: u32) -> Result<NovelCards, SourceFailure> {
    let list = source(&source_id)?.by_author(author.trim(), page)?;
    Ok(NovelCards { novels: cards(&source_id, list.novels)?, has_next: list.has_next })
}

/// List pages seen in the last few minutes: back to the grid, or the same filters again, shows at once (slice 6).
// ponytail: in memory, unbounded within a run; a session browses tens of pages. Evict by age if that grows.
static LISTS: LazyLock<Mutex<HashMap<String, (Instant, bt_sources::NovelPage)>>> = LazyLock::new(Mutex::default);
const LIST_TTL: Duration = Duration::from_secs(5 * 60);

/// A saved novel For You learns from (Figma 5.3): library novels and online ones only opened.
pub struct TasteBook {
    pub book_id: i64,
    pub title: String,
    pub author: Option<String>,
    pub source_id: Option<String>,
    pub url: Option<String>,
    pub cover: Option<String>,
    /// The cover kept on the device, shown before `cover`.
    pub cover_path: Option<String>,
    pub in_library: bool,
    pub genres: Vec<String>,
    pub rating: Option<f32>,
    /// Chapters marked read.
    pub read: u32,
    /// When the reading position last moved (unix s).
    pub last_read: Option<i64>,
    /// The source's related novels ("More Like", 5.3), with In Library marks.
    pub similar: Vec<NovelCard>,
}

/// Everything For You builds picks from, without the network (Figma 5.3, 5.12, 5.17).
pub fn for_you_seed() -> Result<Vec<TasteBook>, String> {
    let (rows, root) = with(|s| Ok((s.taste_rows()?, s.path(""))))?;
    rows.into_iter()
        .map(|r| {
            let similar = match &r.source_id {
                Some(src) if r.in_library => {
                    cards(src, serde_json::from_str::<Vec<NovelItem>>(&r.similar).unwrap_or_default())?
                }
                _ => Vec::new(),
            };
            Ok(TasteBook {
                book_id: r.book_id,
                title: r.title,
                author: r.author,
                source_id: r.source_id,
                url: r.url,
                cover: r.cover_url,
                cover_path: r.cover_rel_path.map(|rel| root.join(rel).display().to_string()),
                in_library: r.in_library,
                genres: r.genres,
                rating: r.rating,
                read: r.read,
                last_read: r.last_read,
                similar,
            })
        })
        .collect()
}

pub struct NovelInfo {
    /// Saved book id: Start Reading opens it, Add to Library adds it.
    pub book_id: i64,
    pub in_library: bool,
    pub title: String,
    pub author: Option<String>,
    pub cover: Option<String>,
    /// The cover kept on the device (library novels), shown before `cover`.
    pub cover_path: Option<String>,
    pub summary: Option<String>,
    pub status: Option<String>,
    pub genres: Vec<String>,
    pub source_name: String,
    /// The chapter list continues: call `source_chapter_page` from page 2, from chapter `first_page`.
    pub more_chapters: bool,
    /// Chapters on the first page of the list.
    pub first_page: u32,
    /// Total chapters when the site says, before the whole list has loaded.
    pub chapter_count: Option<u32>,
    /// The site's related novels.
    pub similar: Vec<NovelCard>,
    /// Stars out of 5 on the source, and how many rated (Figma 2.15).
    pub rating: Option<f32>,
    pub rating_count: Option<u32>,
    /// This is the copy saved on the device, not a fresh load (Figma: instant reopen).
    pub saved: bool,
}

/// The novel page as the device last saw it, shown at once while `source_novel` refreshes it. None if the novel
/// was never opened.
pub fn source_novel_saved(source_id: String, url: String) -> Result<Option<NovelInfo>, String> {
    let Some((n, root)) = with(|s| Ok((s.saved_novel(&source_id, &url)?, s.path(""))))
        .map(|(n, root)| n.map(|n| (n, root)))?
    else {
        return Ok(None);
    };
    let meta = n.meta.unwrap_or_default();
    let similar: Vec<NovelItem> = serde_json::from_str(&meta.similar).unwrap_or_default();
    let name = super::extensions::state()?.installed.get(&source_id).map_or_else(|| source_id.clone(), |i| i.entry.name.clone());
    Ok(Some(NovelInfo {
        book_id: n.book_id,
        in_library: n.in_library,
        title: n.title,
        author: n.author,
        cover: n.cover_url,
        cover_path: n.cover_rel_path.map(|rel| root.join(rel).display().to_string()),
        summary: n.synopsis,
        status: meta.status,
        genres: meta.genres,
        source_name: name,
        more_chapters: meta.more_chapters,
        first_page: 0,
        chapter_count: meta.chapter_count,
        similar: cards(&source_id, similar)?,
        rating: meta.rating,
        rating_count: meta.rating_count,
        saved: true,
    }))
}

/// Edit Novel (Figma 2.42): the user's details; updates from the source never overwrite them.
pub fn edit_novel(book_id: i64, title: String, author: Option<String>, synopsis: Option<String>, tags: Vec<String>) -> Result<(), String> {
    with(|s| s.edit_book(book_id, &title, author.as_deref(), synopsis.as_deref(), &tags))
}

/// Whether the novel has the user's details (shows Reset to Source Info).
pub fn novel_edited(book_id: i64) -> Result<bool, String> {
    with(|s| s.book_edited(book_id))
}

/// Reset to Source Info: the next load from the source replaces title, author, description, tags.
pub fn novel_reset_info(book_id: i64) -> Result<(), String> {
    with(|s| {
        s.reset_book_info(book_id)?;
        s.forget_cover(book_id)
    })?;
    source_keep_cover(book_id)
}

/// Choose a Photo: a picture file the user picked becomes the cover.
pub fn novel_set_cover(book_id: i64, path: String) -> Result<(), String> {
    let bytes = std::fs::read(&path).map_err(|e| e.to_string())?;
    let ext = match path.rsplit('.').next().map(str::to_ascii_lowercase) {
        Some(e) if ["png", "webp", "gif", "jpeg", "jpg"].contains(&e.as_str()) => e,
        _ => "jpg".to_owned(),
    };
    with(|s| s.set_user_cover(book_id, &bytes, &ext))
}

/// Use Source Cover: fetch the source's cover again.
pub fn novel_use_source_cover(book_id: i64) -> Result<(), String> {
    with(|s| s.forget_cover(book_id))?;
    source_keep_cover(book_id)
}

/// Move to New Source (Figma 2.14): `to` is the same novel saved from the other source with its whole chapter
/// list. Returns the downloads queued again and the chapter to continue at.
pub fn move_novel(from: i64, to: i64) -> Result<MoveResult, String> {
    move_novel_with(from, to, MoveChoices { progress: true, shelves: true, notes: true, cover: true, tracking: true, delete_old: false })
}

/// Move Options (Figma 1.45b) › Bring along and After moving.
pub struct MoveChoices {
    pub progress: bool,
    pub shelves: bool,
    pub notes: bool,
    pub cover: bool,
    /// Tracker links follow the novel.
    pub tracking: bool,
    pub delete_old: bool,
}

/// [move_novel] bringing along only what Move Options says (library-wide Move, 1.47).
pub fn move_novel_with(from: i64, to: i64, choices: MoveChoices) -> Result<MoveResult, String> {
    let MoveChoices { progress, shelves, notes, cover, tracking, delete_old } = choices;
    let opt = bt_core::migrate::MoveOptions { progress, shelves, notes, cover, tracking, delete_old };
    let m = with(|s| s.move_book_with(from, to, opt))?;
    if with(|s| s.book(to))?.is_some_and(|b| b.cover_rel_path.is_none()) {
        std::thread::spawn(move || source_keep_cover(to));
    }
    Ok(MoveResult { queued: m.queued, continue_at: m.continue_at })
}

pub struct MoveResult {
    pub queued: u32,
    pub continue_at: Option<u32>,
}

/// A library novel with this title from another source (Already in Your Library, Figma 5.52).
pub struct LibraryMatch {
    pub book_id: i64,
    pub source_id: String,
    pub url: String,
    pub source_name: String,
}

pub fn library_match(title: String, source_id: String) -> Result<Option<LibraryMatch>, String> {
    let Some((book_id, src, url)) = with(|s| s.library_title_match(&title, &source_id))? else { return Ok(None) };
    let source_name = super::extensions::state()?.installed.get(&src).map_or_else(|| src.clone(), |i| i.entry.name.clone());
    Ok(Some(LibraryMatch { book_id, source_id: src, url, source_name }))
}

/// Download a library novel's cover once, so the shelf shows it offline. Call after adding to the library.
pub fn source_keep_cover(book_id: i64) -> Result<(), String> {
    match with(|s| s.cover_to_fetch(book_id))? {
        Some(url) => fetch_cover(book_id, &url),
        None => Ok(()),
    }
}

pub(crate) fn fetch_cover(book_id: i64, url: &str) -> Result<(), String> {
    let bytes = bt_core::net::get_bytes(url, bt_core::net::DEFAULT_USER_AGENT).map_err(|e| e.to_string())?;
    let ext = match url.rsplit('.').next().map(|e| e.split(['?', '#']).next().unwrap_or(e).to_ascii_lowercase()) {
        Some(e) if ["png", "webp", "gif", "jpeg"].contains(&e.as_str()) => e,
        _ => "jpg".to_owned(),
    };
    with(|s| s.save_cover(book_id, &bytes, &ext))
}

/// The saved book of a source novel, if it was ever opened or added.
pub fn source_book_id(source_id: String, url: String) -> Result<Option<i64>, String> {
    Ok(with(|s| s.remote_books(&source_id, &[url]))?.into_values().next().map(|v| v.0))
}

/// Load a novel page from its source and save it (outside the library), so its chapters can be read.
pub fn source_novel(source_id: String, url: String) -> Result<NovelInfo, SourceFailure> {
    let src = source(&source_id)?;
    let d = src.novel(&url)?;
    let n = RemoteNovel {
        source_id: source_id.clone(),
        url: url.clone(),
        title: d.title.clone(),
        author: d.author.clone(),
        synopsis: d.summary.clone(),
        cover_url: d.cover.clone(),
        chapters: d.chapters.into_iter().map(|c| (c.title, c.url)).collect(),
    };
    let first_page = n.chapters.len() as u32;
    let book_id = with(|s| s.save_remote(&n))?;
    // Everything the page shows stays on the device: the next open (and offline) starts from it.
    let meta = NovelMeta {
        status: d.status.clone(),
        genres: d.genres.clone(),
        chapter_count: d.chapter_count,
        more_chapters: d.more_chapters,
        similar: serde_json::to_string(&d.similar).unwrap_or_else(|_| "[]".into()),
        rating: d.rating,
        rating_count: d.rating_count,
    };
    with(|s| s.save_meta(book_id, &meta))?;
    let saved = with(|s| s.saved_novel(&source_id, &url))?.ok_or_else(|| SourceFailure::from("novel not saved".to_owned()))?;
    let in_library = saved.in_library;
    let cover_path = saved.cover_rel_path.as_ref().map(|rel| with(|s| Ok(s.path(rel)))).transpose()?;
    if in_library && cover_path.is_none() {
        std::thread::spawn(move || source_keep_cover(book_id)); // a library novel that predates kept covers
    }
    Ok(NovelInfo {
        book_id,
        in_library,
        // As saved: an edited novel (Figma 2.42) keeps the user's details.
        title: saved.title,
        author: saved.author,
        cover: d.cover,
        cover_path: cover_path.map(|p| p.display().to_string()),
        summary: saved.synopsis,
        status: d.status,
        genres: saved.meta.map_or(d.genres, |m| m.genres),
        source_name: src.name,
        more_chapters: d.more_chapters,
        first_page,
        chapter_count: d.chapter_count,
        similar: cards(&source_id, d.similar)?,
        rating: d.rating,
        rating_count: d.rating_count,
        saved: false,
    })
}

pub struct ChapterPageResult {
    pub added: u32,
    pub has_next: bool,
}

/// Load page `page` of the chapter list and save it from chapter `from` on (the chapters on earlier pages).
pub fn source_chapter_page(
    source_id: String,
    book_id: i64,
    url: String,
    page: u32,
    from: u32,
) -> Result<ChapterPageResult, SourceFailure> {
    let p = source(&source_id)?.chapter_page(&url, page)?;
    let chapters: Vec<(String, String)> = p.chapters.into_iter().map(|c| (c.title, c.url)).collect();
    with(|s| s.add_remote_chapters(book_id, from, &chapters))?;
    Ok(ChapterPageResult { added: chapters.len() as u32, has_next: p.has_next && !chapters.is_empty() })
}

#[cfg(test)]
mod failure_tests {
    use super::*;

    #[test]
    fn not_found_is_gone_not_down() {
        let http = |status| SourceFailure::from(SourceError::Fetch(FetchError::Http { url: "u".into(), status })).problem;
        assert_eq!(http(404), SourceProblem::Gone);
        assert_eq!(http(410), SourceProblem::Gone);
        assert_eq!(http(502), SourceProblem::NotResponding);
    }
}
