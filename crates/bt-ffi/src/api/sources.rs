//! Browse: sources and online novels (Figma 5.22, 5.37, 2.2).

use bt_core::remote::RemoteNovel;
use bt_sources::Source;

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

pub struct SourceInfo {
    pub id: String,
    pub name: String,
    pub base_url: String,
}

pub fn sources_list() -> Result<Vec<SourceInfo>, String> {
    BUILT_IN
        .iter()
        .map(|code| {
            let s = Source::load(code).map_err(|e| e.to_string())?;
            Ok(SourceInfo { id: s.id, name: s.name, base_url: s.base_url })
        })
        .collect()
}

pub struct NovelCard {
    pub title: String,
    pub url: String,
    pub cover: Option<String>,
    pub in_library: bool,
}

pub struct NovelCards {
    pub novels: Vec<NovelCard>,
    pub has_next: bool,
}

/// A page of the source's popular novels, or of search results when `query` is set.
pub fn source_novels(source_id: String, query: Option<String>, page: u32) -> Result<NovelCards, String> {
    let src = source(&source_id)?;
    let list = match query.as_deref().map(str::trim).filter(|q| !q.is_empty()) {
        Some(q) => src.search(q, page),
        None => src.popular(page),
    }
    .map_err(|e| e.to_string())?;
    let urls: Vec<String> = list.novels.iter().map(|n| n.url.clone()).collect();
    let saved = with(|s| s.remote_books(&source_id, &urls))?;
    Ok(NovelCards {
        novels: list
            .novels
            .into_iter()
            .map(|n| NovelCard { in_library: saved.get(&n.url).is_some_and(|v| v.1), title: n.title, url: n.url, cover: n.cover })
            .collect(),
        has_next: list.has_next,
    })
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
}

/// Load a novel page from its source and save it (outside the library), so its chapters can be read.
pub fn source_novel(source_id: String, url: String) -> Result<NovelInfo, String> {
    let src = source(&source_id)?;
    let d = src.novel(&url).map_err(|e| e.to_string())?;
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
    })
}

pub struct ChapterPageResult {
    pub added: u32,
    pub has_next: bool,
}

/// Load page `page` of the chapter list and save it from chapter `from` on (the chapters on earlier pages).
pub fn source_chapter_page(source_id: String, book_id: i64, url: String, page: u32, from: u32) -> Result<ChapterPageResult, String> {
    let p = source(&source_id)?.chapter_page(&url, page).map_err(|e| e.to_string())?;
    let chapters: Vec<(String, String)> = p.chapters.into_iter().map(|c| (c.title, c.url)).collect();
    with(|s| s.add_remote_chapters(book_id, from, &chapters))?;
    Ok(ChapterPageResult { added: chapters.len() as u32, has_next: p.has_next && !chapters.is_empty() })
}
