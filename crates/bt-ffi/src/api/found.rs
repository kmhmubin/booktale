//! Books in the folder the person chose, outside Booktale's own: looking through it and what waits to be added. The
//! adding itself is in Dart (`folder_books.dart`), since PDFs are opened there.

use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};

use bt_core::folder::{Dir, Folder, Mode};
use bt_core::found::{self, Found};
use flutter_rust_bridge::frb;

use super::library::with;

/// A folder by path instead of the picked one: computers, and tests.
static DIR: Mutex<Option<PathBuf>> = Mutex::new(None);
static COUNT: AtomicU32 = AtomicU32::new(0);

fn source() -> Option<Arc<dyn Folder>> {
    if let Some(d) = DIR.lock().unwrap().clone() {
        return Some(Arc::new(Dir(d)));
    }
    #[cfg(target_os = "android")]
    return crate::jni_folder::source();
    #[cfg(not(target_os = "android"))]
    None
}

pub fn found_dir(path: Option<String>) {
    *DIR.lock().unwrap() = path.map(PathBuf::from);
}

pub struct FoundBook {
    /// Its path in the folder.
    pub rel: String,
    /// The file name without its ending.
    pub title: String,
    /// "EPUB", "PDF"…
    pub format: String,
    pub size: u64,
    /// Left out before, or added and then removed from the library.
    pub before: bool,
}

pub struct FoundCopy {
    pub path: String,
    pub sha: String,
}

/// Whether new books in the folder are added by themselves.
#[frb(sync)]
pub fn found_on() -> bool {
    with(|s| Ok(s.found_on())).unwrap_or(false)
}

pub fn set_found_on(watch: bool) -> Result<(), String> {
    with(|s| s.set_found_on(watch))
}

/// How many [found_scan] has found so far.
#[frb(sync)]
pub fn found_count() -> u32 {
    COUNT.load(Ordering::Relaxed)
}

/// Looks without holding the library: a big folder takes a while.
fn look() -> Vec<Found> {
    COUNT.store(0, Ordering::Relaxed);
    let Some(root) = source() else { return Vec::new() };
    found::one_each(found::files(&*root, &|n| COUNT.store(n, Ordering::Relaxed)))
}

/// The folder's books that aren't in the library, one file each.
pub fn found_scan() -> Result<Vec<FoundBook>, String> {
    let mut all = look();
    all.sort_by_cached_key(|f| f.title.to_lowercase());
    Ok(with(|s| s.found_over(all))?
        .into_iter()
        .map(|(f, before)| FoundBook { rel: f.rel, title: f.title, format: f.format.into(), size: f.size, before })
        .collect())
}

/// The person went over what was found. From now on new books come in by themselves.
pub fn found_confirm(add: Vec<String>, leave: Vec<String>) -> Result<(), String> {
    with(|s| s.found_confirm(&add, &leave))
}

/// Another folder is in use: start over with it.
pub fn found_moved() -> Result<(), String> {
    with(|s| s.found_moved())
}

/// New books in a watched folder are put in line. Returns how many.
pub fn found_look() -> Result<u32, String> {
    if !found_on() {
        return Ok(0);
    }
    let all = look();
    let new: Vec<String> = with(|s| s.found_unknown(all, false))?.into_iter().map(|f| f.rel).collect();
    with(|s| s.found_queue(&new, true))?;
    Ok(new.len() as u32)
}

pub struct FoundWaiting {
    pub rel: String,
    /// It came by itself; nobody ticked it.
    pub auto: bool,
}

/// The files still to add, in order.
pub fn found_waiting() -> Result<Vec<FoundWaiting>, String> {
    Ok(with(|s| s.found_waiting())?.into_iter().map(|w| FoundWaiting { rel: w.rel, auto: w.auto }).collect())
}

/// Copy one to where it can be opened by path. `None`: it is gone, or came by itself and was taken before under another
/// name; it no longer waits. An error: it can't be read now, and still waits.
pub fn found_copy(rel: String, auto: bool) -> Result<Option<FoundCopy>, String> {
    let root = source().ok_or("The folder can’t be opened.")?;
    let Some(file) = found::open(&*root, &rel).map_err(|e| e.to_string())? else {
        with(|s| s.found_done(&[(rel, None)]))?;
        return Ok(None);
    };
    static N: AtomicU32 = AtomicU32::new(0);
    let to = with(|s| Ok(s.staging_dir()))?.join(format!("found-{}-{}", std::process::id(), N.fetch_add(1, Ordering::Relaxed)));
    let sha = found::copy(file, &to).map_err(|e| {
        let _ = std::fs::remove_file(&to);
        e.to_string()
    })?;
    if auto && with(|s| s.found_taken(&sha))? {
        let _ = std::fs::remove_file(&to);
        with(|s| s.found_done(&[(rel, None)]))?;
        return Ok(None);
    }
    Ok(Some(FoundCopy { path: to.display().to_string(), sha }))
}

/// Added, or can't be, each with its SHA-256: don't bring them again.
pub fn found_done(done: Vec<(String, String)>) -> Result<(), String> {
    let done: Vec<_> = done.into_iter().map(|(rel, sha)| (rel, Some(sha))).collect();
    with(|s| s.found_done(&done))
}

/// The cover of an EPUB in the folder.
pub fn found_cover(rel: String) -> Option<Vec<u8>> {
    if !rel.to_ascii_lowercase().ends_with(".epub") {
        return None;
    }
    let file = source()?.open(&rel, Mode::Read).ok()?;
    bt_core::formats::epub_cover(std::io::BufReader::new(file))
}

/// The person's own books that are in the library without their file, as after a restore.
pub fn missing_count() -> Result<u32, String> {
    with(|s| Ok(s.missing_books()?.len() as u32))
}

/// Look for those in the folder and put them in line. Returns how many turned up.
pub fn found_missing() -> Result<u32, String> {
    let missing = with(|s| s.missing_books())?;
    let Some(root) = source() else { return Ok(0) };
    let rels: Vec<String> = found::matching(&*root, &found::files(&*root, &|_| ()), &missing).into_iter().map(|f| f.rel).collect();
    with(|s| s.found_queue(&rels, false))?;
    Ok(rels.len() as u32)
}
