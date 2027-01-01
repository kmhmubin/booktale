//! Cloud & Catalogues (Browse › Sources): book servers over OPDS, and the reader's own Dropbox or OneDrive.

use bt_core::catalog::{self, CatalogError};
use bt_core::cloud_books;
use bt_core::drive::CloudError;

/// What went wrong with a place, so the UI can say it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum PlaceProblem {
    /// It wants a name and password (or signing in again).
    SignIn,
    NoAnswer,
    /// Something answered, but not with a catalogue.
    NotCatalogue,
    /// The server had a problem of its own.
    Server,
}

impl From<CatalogError> for PlaceProblem {
    fn from(e: CatalogError) -> Self {
        match e {
            CatalogError::SignIn => Self::SignIn,
            CatalogError::NoAnswer => Self::NoAnswer,
            CatalogError::NotCatalogue => Self::NotCatalogue,
            CatalogError::Http(_) => Self::Server,
        }
    }
}

impl From<CloudError> for PlaceProblem {
    fn from(e: CloudError) -> Self {
        match e {
            CloudError::SignIn => Self::SignIn,
            CloudError::Net(_) => Self::NoAnswer,
            CloudError::Full | CloudError::Busy(_) => Self::Server,
        }
    }
}

pub struct PlaceFile {
    /// "EPUB", "AZW3", "FB2", "MOBI", "PDF", "DJVU" or "TXT".
    pub format: String,
    pub url: String,
    pub size: Option<u64>,
}

/// A book (`files` has some) or a way deeper (`href`).
pub struct PlaceEntry {
    pub id: String,
    pub title: String,
    pub author: Option<String>,
    pub about: String,
    pub cover: Option<String>,
    pub href: Option<String>,
    pub count: Option<u32>,
    pub files: Vec<PlaceFile>,
    pub series: Option<String>,
    /// Its place in the series: "3", "2.5".
    pub number: Option<String>,
    pub tags: Vec<String>,
}

pub struct PlacePage {
    pub title: String,
    pub entries: Vec<PlaceEntry>,
    pub next: Option<String>,
    pub total: Option<u32>,
}

pub struct PlaceFacet {
    /// "Authors", "Series" or "Tags".
    pub label: String,
    pub href: String,
    pub count: Option<u32>,
}

pub struct PlaceHome {
    pub title: String,
    pub total: Option<u32>,
    pub facets: Vec<PlaceFacet>,
    pub fresh: PlacePage,
    pub all: PlacePage,
    pub rows: Vec<PlaceEntry>,
    pub search: Option<String>,
}

pub struct PlaceFound {
    pub address: String,
    pub title: String,
}

fn entry(e: catalog::Entry) -> PlaceEntry {
    PlaceEntry {
        id: e.id,
        title: e.title,
        author: e.author,
        about: e.about,
        cover: e.cover,
        href: e.href,
        count: e.count,
        files: e.files.into_iter().map(|f| PlaceFile { format: f.format, url: f.url, size: f.size }).collect(),
        series: e.series,
        number: e.number,
        tags: e.tags,
    }
}

fn page(f: catalog::Feed) -> PlacePage {
    PlacePage { title: f.title, entries: f.entries.into_iter().map(entry).collect(), next: f.next, total: f.total }
}

/// Find the catalogue at a typed address. On success its server is signed in to for this run.
pub fn place_connect(kind: String, address: String, user: String, pass: String) -> Result<PlaceFound, PlaceProblem> {
    let (address, title) = catalog::connect(&kind, &address, &user, &pass)?;
    Ok(PlaceFound { address, title })
}

/// Sign in to a kept place's server for this run; an empty name forgets it.
#[flutter_rust_bridge::frb(sync)]
pub fn place_login(address: String, user: String, pass: String) {
    catalog::set_login(&address, &user, &pass);
}

pub fn place_home(address: String) -> Result<PlaceHome, PlaceProblem> {
    let h = catalog::home(&address)?;
    Ok(PlaceHome {
        title: h.title,
        total: h.total,
        facets: h.facets.into_iter().map(|f| PlaceFacet { label: f.label, href: f.href, count: f.count }).collect(),
        fresh: page(h.fresh),
        all: page(h.all),
        rows: h.rows.into_iter().map(entry).collect(),
        search: h.search,
    })
}

pub fn place_page(url: String) -> Result<PlacePage, PlaceProblem> {
    Ok(page(catalog::page(&url)?))
}

/// Every author, series or tag.
pub fn place_groups(href: String) -> Result<Vec<PlaceEntry>, PlaceProblem> {
    Ok(catalog::groups(&href)?.into_iter().map(entry).collect())
}

pub fn place_search(search: String, words: String) -> Result<PlacePage, PlaceProblem> {
    Ok(page(catalog::search(&search, &words)?))
}

pub fn place_download(url: String, size: Option<u64>, to: String) -> Result<(), PlaceProblem> {
    Ok(catalog::download(&url, size, to.as_ref())?)
}

/// Percent done of the download of this address (or cloud file id).
#[flutter_rust_bridge::frb(sync)]
pub fn place_progress(id: String) -> Option<u32> {
    catalog::progress(&id)
}

pub struct CloudEntry {
    pub id: String,
    pub name: String,
    pub folder: bool,
    pub format: String,
    pub size: u64,
    pub count: Option<u32>,
}

pub struct CloudPass {
    pub access: String,
    /// Keep this one from now on.
    pub refresh: String,
}

/// `service`: "dropbox" or "onedrive". Returns the refresh token to keep sealed.
pub fn cloud_connect(service: String, key: String, code: String, verifier: String, redirect: String) -> Result<String, PlaceProblem> {
    Ok(cloud_books::connect(&service, &key, &code, &verifier, &redirect)?)
}

pub fn cloud_access(service: String, key: String, refresh: String) -> Result<CloudPass, PlaceProblem> {
    let (access, refresh) = cloud_books::access(&service, &key, &refresh)?;
    Ok(CloudPass { access, refresh })
}

pub fn cloud_list(service: String, access: String, folder: String) -> Result<Vec<CloudEntry>, PlaceProblem> {
    let all = cloud_books::list(&service, &access, &folder)?;
    Ok(all
        .into_iter()
        .map(|i| CloudEntry { id: i.id, name: i.name, folder: i.folder, format: i.format, size: i.size, count: i.count })
        .collect())
}

pub fn cloud_download(service: String, access: String, id: String, size: u64, to: String) -> Result<(), PlaceProblem> {
    Ok(cloud_books::download(&service, &access, &id, size, to.as_ref())?)
}
