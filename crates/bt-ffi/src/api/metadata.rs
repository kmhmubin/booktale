//! Metadata lookup for local imported books. Network work runs outside the library lock.

use bt_core::local_meta::LocalMetaApply;
use bt_core::metadata::{self, Candidate};

use super::library::with;

#[derive(Debug, Clone)]
pub struct MetaCandidate {
    pub provider: String,
    pub provider_id: String,
    pub title: String,
    pub author: Option<String>,
    pub description: Option<String>,
    pub tags: Vec<String>,
    pub cover_url: Option<String>,
    pub year: Option<i32>,
}

impl From<Candidate> for MetaCandidate {
    fn from(c: Candidate) -> Self {
        Self {
            provider: c.provider,
            provider_id: c.provider_id,
            title: c.title,
            author: c.author,
            description: c.description,
            tags: c.tags,
            cover_url: c.cover_url,
            year: c.year,
        }
    }
}

impl From<MetaCandidate> for Candidate {
    fn from(c: MetaCandidate) -> Self {
        Self {
            provider: c.provider,
            provider_id: c.provider_id,
            title: c.title,
            author: c.author,
            description: c.description,
            tags: c.tags,
            cover_url: c.cover_url,
            year: c.year,
        }
    }
}

pub struct MetaSearch {
    pub candidates: Vec<MetaCandidate>,
    /// Providers that could not be reached.
    pub failed: Vec<String>,
}

/// Which fields of a candidate to write.
pub struct MetaFields {
    pub title: bool,
    pub author: bool,
    pub description: bool,
    pub tags: bool,
    pub cover: bool,
}

pub struct LocalBookDetails {
    pub title: String,
    pub author: Option<String>,
    pub synopsis: Option<String>,
    pub tags: Vec<String>,
    pub cover_path: Option<String>,
    pub has_originals: bool,
}

pub fn local_meta_search(title: String, author: Option<String>) -> MetaSearch {
    let r = metadata::search(&title, author.as_deref());
    MetaSearch { candidates: r.candidates.into_iter().map(Into::into).collect(), failed: r.failed }
}

pub fn local_meta_detail(candidate: MetaCandidate) -> MetaCandidate {
    metadata::detail(candidate.into()).into()
}

fn require_local(book_id: i64) -> Result<(), String> {
    if with(|s| s.is_local(book_id))? { Ok(()) } else { Err("not a local book".into()) }
}

pub fn local_meta_apply(book_id: i64, candidate: MetaCandidate, fields: MetaFields) -> Result<(), String> {
    require_local(book_id)?;
    let cover = match (&candidate.cover_url, fields.cover) {
        (Some(url), true) => Some(metadata::fetch_cover(url).map_err(|e| e.to_string())?),
        _ => None,
    };
    let apply = LocalMetaApply {
        title: fields.title.then_some(candidate.title),
        author: candidate.author.filter(|_| fields.author),
        synopsis: candidate.description.filter(|_| fields.description),
        tags: (fields.tags && !candidate.tags.is_empty()).then_some(candidate.tags),
        cover,
        provider: candidate.provider,
        provider_id: candidate.provider_id,
    };
    with(|s| s.apply_local_meta(book_id, &apply))
}

pub fn local_meta_reset(book_id: i64) -> Result<(), String> {
    require_local(book_id)?;
    with(|s| s.reset_local_meta(book_id))
}

pub fn local_book_details(book_id: i64) -> Result<LocalBookDetails, String> {
    with(|s| {
        let d = s.local_details(book_id)?;
        Ok(LocalBookDetails {
            title: d.title,
            author: d.author,
            synopsis: d.synopsis,
            tags: d.tags,
            cover_path: d.cover_rel_path.map(|rel| s.path(&rel).display().to_string()),
            has_originals: s.has_local_originals(book_id)?,
        })
    })
}
