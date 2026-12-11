//! Browse: sources and online novels (Figma 5.22, 5.37, 2.2).

use bt_core::net::FetchError;
use bt_core::remote::RemoteNovel;
use bt_sources::{NovelItem, Source, SourceError};

use super::library::with;

/// Built-in sources until Extensions (Figma 5.27) installs them from the plugin repo.
// ponytail: plugins compiled in; installable extensions + signed index come with the Extensions screens.
const BUILT_IN: &[&str] = &[include_str!("../../../../plugins/freewebnovel.js")];

pub(crate) fn source(id: &str) -> Result<Source, String> {
    for code in BUILT_IN {
        let s = Source::load(code).map_err(|e| e.to_string())?;
        if s.id == id {
            return Ok(s);
        }
    }
    Err(format!("source {id} is not installed"))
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
            SourceError::ChallengeRequired { url } | SourceError::Fetch(FetchError::ChallengeRequired { url }) => {
                (SourceProblem::Check, Some(url))
            }
            SourceError::Fetch(FetchError::Network(_)) => (SourceProblem::Offline, None),
            SourceError::Fetch(FetchError::Http { url, .. } | FetchError::Timeout { url }) => {
                (SourceProblem::NotResponding, Some(url))
            }
            SourceError::Forbidden { .. } | SourceError::Plugin(_) => (SourceProblem::Broken, None),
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

/// Keep the cookie and User-Agent from a passed browser check (Verify Site, Figma 5.24) for `url`'s host;
/// every later request to that host replays them.
pub fn save_clearance(url: String, cookie: String, user_agent: String) -> Result<(), String> {
    let u = bt_core::net::Url::parse(&url).map_err(|e| e.to_string())?;
    let host = u.host_str().ok_or("no host")?.trim_start_matches("www.").to_owned();
    bt_core::net::set_clearance(&host, &cookie, &user_agent);
    with(|s| s.set_clearance(&host, &cookie, &user_agent))
}

pub struct SourceInfo {
    pub id: String,
    pub name: String,
    pub base_url: String,
    /// Sort & Filter groups (Figma 5.41); empty when the source has none.
    pub filters: Vec<FilterGroup>,
}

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

pub struct FilterChoice {
    pub id: String,
    pub label: String,
}

/// The options picked in one filter group.
pub struct FilterPick {
    pub id: String,
    pub values: Vec<String>,
}

pub fn sources_list() -> Result<Vec<SourceInfo>, String> {
    BUILT_IN
        .iter()
        .map(|code| {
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
            Ok(SourceInfo { id: s.id, name: s.name, base_url: s.base_url, filters })
        })
        .collect()
}

pub struct NovelCard {
    pub title: String,
    pub url: String,
    pub cover: Option<String>,
    pub in_library: bool,
    pub chapters: Option<u32>,
    pub genre: Option<String>,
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
    let src = source(&source_id)?;
    let list = match query.as_deref().map(str::trim).filter(|q| !q.is_empty()) {
        Some(q) => src.search(q, page),
        None if picked.is_empty() => src.popular(page),
        None => src.browse(page, &picked.into_iter().map(|p| (p.id, p.values)).collect()),
    }?;
    Ok(NovelCards { novels: cards(&source_id, list.novels)?, has_next: list.has_next })
}

pub struct NovelInfo {
    /// Saved book id: Start Reading opens it, Add to Library adds it.
    pub book_id: i64,
    pub in_library: bool,
    pub title: String,
    pub author: Option<String>,
    pub cover: Option<String>,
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
    let in_library = with(|s| s.remote_books(&source_id, &[url]))?.into_values().any(|v| v.1);
    Ok(NovelInfo {
        book_id,
        in_library,
        title: d.title,
        author: d.author,
        cover: d.cover,
        summary: d.summary,
        status: d.status,
        genres: d.genres,
        source_name: src.name,
        more_chapters: d.more_chapters,
        first_page,
        chapter_count: d.chapter_count,
        similar: cards(&source_id, d.similar)?,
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
