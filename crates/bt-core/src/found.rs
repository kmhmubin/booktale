//! Books in the folder the person chose, outside Booktale's own: looking through it, and remembering what was taken
//! or left out so nothing comes back by itself.
//!
//! The record is `found.json` beside the database, not in it: a restored backup would forget recent choices.

use std::collections::{HashMap, HashSet};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::folder::{Folder, Mode, SHARED};
use crate::import::{format_of, format_rank};
use crate::pdf::sha_of;
use crate::storage::{MissingBook, Result, Store, hex};

/// Folders inside folders that are looked into.
const DEPTH: usize = 8;
const RECORD: &str = "found.json";

/// A book file in the folder; `rel` is its path there.
#[derive(Debug, Clone, PartialEq)]
pub struct Found {
    pub rel: String,
    /// Its name without the ending.
    pub title: String,
    pub format: &'static str,
    pub size: u64,
}

/// A file waiting to be added; `auto` when nobody ticked it.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Waiting {
    pub rel: String,
    pub auto: bool,
}

#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(default)]
struct Record {
    /// Add new books from the folder by itself.
    on: bool,
    /// Seen, as folder and name without the ending: a book changed in Calibre, or in another format, is the same.
    names: Vec<String>,
    /// SHA-256 of files taken, which hold when one is moved or renamed.
    shas: Vec<String>,
    /// The SHA-256 of each one taken from this folder, by its name.
    taken: HashMap<String, String>,
    queue: Vec<Waiting>,
}

/// Every book file under `root`, by folder and name; `count` hears the number so far. Left out: hidden files and
/// folders, and the Booktale folder (or its parts, when that is the folder that was picked).
pub fn files(root: &dyn Folder, count: &dyn Fn(u32)) -> Vec<Found> {
    let top = root.list("").unwrap_or_default();
    let inside = !top.iter().any(|e| e.dir && e.name.eq_ignore_ascii_case("Booktale"));
    let ours = |name: &str| name.eq_ignore_ascii_case("Booktale") || (inside && SHARED.contains(&name));
    let mut out = Vec::new();
    let mut next: Vec<(String, usize)> = Vec::new();
    let mut entries = top.into_iter().filter(|e| !(e.dir && ours(&e.name))).collect::<Vec<_>>();
    let mut at = (String::new(), 0);
    loop {
        for e in entries {
            if e.name.starts_with('.') {
                continue;
            }
            let rel = if at.0.is_empty() { e.name.clone() } else { format!("{}/{}", at.0, e.name) };
            if e.dir {
                if at.1 < DEPTH {
                    next.push((rel, at.1 + 1));
                }
            } else if let Some((title, format)) = format_of(&e.name) {
                out.push(Found { title: title.into(), rel, format, size: e.size });
                count(out.len() as u32);
            }
        }
        let Some(dir) = next.pop() else { break };
        entries = root.list(&dir.0).unwrap_or_default();
        at = dir;
    }
    out.sort_by_cached_key(|f| f.rel.to_lowercase());
    out
}

/// Copy an opened one to `to`, and its SHA-256: both in one reading.
pub fn copy(mut from: std::fs::File, to: &std::path::Path) -> std::io::Result<String> {
    use std::io::{Read, Write};
    let mut out = std::fs::File::create(to)?;
    let mut h = Sha256::new();
    let mut buf = vec![0u8; 1 << 18];
    loop {
        match from.read(&mut buf)? {
            0 => break,
            n => {
                h.update(&buf[..n]);
                out.write_all(&buf[..n])?;
            }
        }
    }
    Ok(hex(&h.finalize()))
}

/// The path without its ending, which is what a book is remembered by.
fn name_of(rel: &str) -> &str {
    format_of(rel).map_or(rel, |(name, _)| name)
}

/// One file per book: of several with the same folder and name, the format that reads best.
pub fn one_each(files: Vec<Found>) -> Vec<Found> {
    let mut at: HashMap<String, usize> = HashMap::new();
    let mut out: Vec<Found> = Vec::new();
    for f in files {
        match at.get(name_of(&f.rel)) {
            Some(&i) if format_rank(f.format) < format_rank(out[i].format) => out[i] = f,
            Some(_) => {}
            None => {
                at.insert(name_of(&f.rel).to_string(), out.len());
                out.push(f);
            }
        }
    }
    out
}

/// The files that are these missing books, told by their bytes. Those with a missing book's file name are read
/// first, and reading stops when every book has turned up.
pub fn matching(root: &dyn Folder, files: &[Found], missing: &[MissingBook]) -> Vec<Found> {
    let mut left: Vec<&MissingBook> = missing.iter().collect();
    let named = |f: &&Found| missing.iter().any(|m| f.rel.rsplit('/').next() == Some(m.file_name.as_str()));
    let (first, rest): (Vec<&Found>, Vec<&Found>) = files.iter().partition(named);
    let mut out = Vec::new();
    for f in first.into_iter().chain(rest) {
        if left.is_empty() {
            break;
        }
        let Ok(sha) = root.open(&f.rel, Mode::Read).map_err(Into::into).and_then(sha_of) else { continue };
        if let Some(i) = left.iter().position(|m| sha.starts_with(&m.key)) {
            left.swap_remove(i);
            out.push(f.clone());
        }
    }
    out
}

/// Open one to read. `None`: it isn't there any more. An error: the folder can't be reached now (an SD card taken
/// out, access taken back), which says nothing about the file.
pub fn open(root: &dyn Folder, rel: &str) -> std::io::Result<Option<std::fs::File>> {
    match root.open(rel, Mode::Read) {
        Ok(f) => Ok(Some(f)),
        // A folder out of reach lists as empty; this one can't be, the file was seen in it.
        Err(e) if e.kind() == std::io::ErrorKind::NotFound && !root.list("")?.is_empty() => Ok(None),
        Err(e) => Err(e),
    }
}

impl Store {
    fn found(&self) -> Record {
        std::fs::read(self.path(RECORD)).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }

    fn set_found(&self, change: impl FnOnce(&mut Record)) -> Result<()> {
        let mut r = self.found();
        change(&mut r);
        self.write_atomic(RECORD, &serde_json::to_vec(&r)?)
    }

    /// Whether new books in the folder are added by themselves.
    pub fn found_on(&self) -> bool {
        self.found().on
    }

    pub fn set_found_on(&self, on: bool) -> Result<()> {
        self.set_found(|r| r.on = on)
    }

    /// The person went over what was found: `add` waits to be added, `leave` is left out for good, and from now on
    /// new books come in by themselves.
    pub fn found_confirm(&self, add: &[String], leave: &[String]) -> Result<()> {
        self.set_found(|r| {
            r.on = true;
            r.wait(add, false);
            r.remember(leave);
        })
    }

    /// Those not taken or left out before. Without `text`, TXT is passed over: often notes, not books.
    pub fn found_unknown(&self, books: Vec<Found>, text: bool) -> Result<Vec<Found>> {
        let known: HashSet<String> = self.found().names.into_iter().collect();
        Ok(books.into_iter().filter(|f| (text || f.format != "TXT") && !known.contains(name_of(&f.rel))).collect())
    }

    /// Put a watched folder's new books in line; how many. Checked and done at once: watching may have been turned off,
    /// or the folder changed, while it was looked through.
    pub fn found_take_new(&self, books: Vec<Found>) -> Result<u32> {
        if !self.found_on() {
            return Ok(0);
        }
        let new: Vec<String> = self.found_unknown(books, false)?.into_iter().map(|f| f.rel).collect();
        self.found_queue(&new, true)?;
        Ok(new.len() as u32)
    }

    /// What to show when the person goes over the folder: everything not in the library or waiting, and whether it was
    /// left out, or taken and removed, before.
    pub fn found_over(&self, books: Vec<Found>) -> Result<Vec<(Found, bool)>> {
        let r = self.found();
        let known: HashSet<&str> = r.names.iter().map(String::as_str).collect();
        let waiting: HashSet<&str> = r.queue.iter().map(|w| name_of(&w.rel)).collect();
        let here = self.own_keys()?;
        Ok(books
            .into_iter()
            .filter(|f| {
                let name = name_of(&f.rel);
                !waiting.contains(name) && !r.taken.get(name).is_some_and(|sha| here.contains(&sha[..16.min(sha.len())]))
            })
            .map(|f| {
                let before = known.contains(name_of(&f.rel));
                (f, before)
            })
            .collect())
    }

    pub fn found_queue(&self, rels: &[String], auto: bool) -> Result<()> {
        if rels.is_empty() {
            return Ok(());
        }
        self.set_found(|r| r.wait(rels, auto))
    }

    pub fn found_waiting(&self) -> Result<Vec<Waiting>> {
        Ok(self.found().queue)
    }

    /// Whether a file with these bytes was taken before, under any name.
    pub fn found_taken(&self, sha: &str) -> Result<bool> {
        Ok(self.found().shas.iter().any(|s| s == sha))
    }

    /// These no longer wait: each was added, or can't be. With its SHA-256 when it was read. Many at once: with
    /// thousands waiting, writing the record for each took most of the time.
    pub fn found_done(&self, done: &[(String, Option<String>)]) -> Result<()> {
        if done.is_empty() {
            return Ok(());
        }
        self.set_found(|r| {
            let gone: HashSet<&str> = done.iter().map(|d| d.0.as_str()).collect();
            r.queue.retain(|w| !gone.contains(w.rel.as_str()));
            for (rel, sha) in done {
                let Some(sha) = sha else { continue };
                r.taken.insert(name_of(rel).into(), sha.clone());
                if !r.shas.contains(sha) {
                    r.shas.push(sha.clone());
                }
            }
        })
    }

    /// The folder changed: names there mean nothing here, and nothing is added until the person has looked.
    pub fn found_moved(&self) -> Result<()> {
        self.set_found(|r| *r = Record { shas: std::mem::take(&mut r.shas), ..Record::default() })
    }
}

impl Record {
    fn wait(&mut self, rels: &[String], auto: bool) {
        let waiting: HashSet<String> = self.queue.iter().map(|w| w.rel.clone()).collect();
        self.queue.extend(rels.iter().filter(|r| !waiting.contains(*r)).map(|rel| Waiting { rel: rel.clone(), auto }));
        self.remember(rels);
    }

    fn remember(&mut self, rels: &[String]) {
        let known: HashSet<String> = self.names.iter().cloned().collect();
        self.names.extend(rels.iter().map(|rel| name_of(rel)).filter(|n| !known.contains(*n)).map(String::from));
    }
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;
    use std::fs;
    use std::io;
    use std::path::Path;
    use std::sync::atomic::{AtomicU32, Ordering};

    use super::*;
    use crate::folder::{Dir, Entry};

    fn put(root: &Path, rel: &str) {
        fs::create_dir_all(root.join(rel).parent().unwrap()).unwrap();
        fs::write(root.join(rel), rel).unwrap();
    }

    fn rels(f: &[Found]) -> Vec<&str> {
        let mut v: Vec<&str> = f.iter().map(|f| f.rel.as_str()).collect();
        v.sort();
        v
    }

    fn strings(v: &[&str]) -> Vec<String> {
        v.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn finds_books_and_leaves_the_rest() {
        let d = tempfile::tempdir().unwrap();
        let all = ["a.epub", "b.PDF", "1/2/3/4/5/6/7/8/deep.fb2.zip", "50%: день 📚.epub", "x/Same.epub", "y/Same.epub"];
        let not = ["notes.jpg", ".hidden/c.epub", ".trashed.epub", "Booktale/Local/d.epub", "1/2/3/4/5/6/7/8/9/deeper.epub"];
        for f in all.iter().chain(&not) {
            put(d.path(), f);
        }
        let counts = RefCell::new(Vec::new());
        let found = files(&Dir(d.path().into()), &|n| counts.borrow_mut().push(n));
        let mut want = all.to_vec();
        want.sort();
        assert_eq!(rels(&found), want);
        assert_eq!(counts.borrow().last(), Some(&6));
        let deep = found.iter().find(|f| f.rel.ends_with("zip")).unwrap();
        assert_eq!((deep.title.as_str(), deep.format, deep.size), ("deep", "FB2", 28));
    }

    #[test]
    fn a_booktale_folder_picked_itself_leaves_out_its_own_files() {
        let d = tempfile::tempdir().unwrap();
        for f in ["Downloads/x.epub", "Backups/b.txt", "Logs/l.txt", "Local/y.epub", "z.epub", "More/Local/w.epub"] {
            put(d.path(), f);
        }
        assert_eq!(rels(&files(&Dir(d.path().into()), &|_| ())), ["More/Local/w.epub", "z.epub"]);
    }

    #[test]
    fn several_kinds_are_one_book() {
        let d = tempfile::tempdir().unwrap();
        for f in ["Dune/Dune.pdf", "Dune/Dune.mobi", "Dune/Dune.epub", "Other/Dune.pdf"] {
            put(d.path(), f);
        }
        assert_eq!(rels(&one_each(files(&Dir(d.path().into()), &|_| ()))), ["Dune/Dune.epub", "Other/Dune.pdf"]);
    }

    fn found(rel: &str, size: u64) -> Found {
        let (name, format) = format_of(rel.rsplit('/').next().unwrap()).unwrap();
        Found { rel: rel.into(), title: name.into(), format, size }
    }

    fn store() -> (tempfile::TempDir, Store) {
        let d = tempfile::tempdir().unwrap();
        let s = Store::open(d.path().join("data")).unwrap();
        (d, s)
    }

    #[test]
    fn a_file_that_is_gone_is_not_a_folder_that_is_gone() {
        let d = tempfile::tempdir().unwrap();
        put(d.path(), "in/a.epub");
        let root = Dir(d.path().join("in"));
        let to = d.path().join("copy");
        let sha = copy(open(&root, "a.epub").unwrap().unwrap(), &to).unwrap();
        assert_eq!((fs::read(&to).unwrap(), sha), (b"in/a.epub".to_vec(), crate::storage::file_sha(b"in/a.epub")));
        assert!(open(&root, "b.epub").unwrap().is_none());
        fs::rename(d.path().join("in"), d.path().join("out")).unwrap();
        assert!(open(&root, "a.epub").is_err());
    }

    #[test]
    fn nothing_is_watched_until_confirmed() {
        let (_d, s) = store();
        assert!(!s.found_on());
        s.found_confirm(&[], &[]).unwrap();
        assert!(s.found_on());
        s.set_found_on(false).unwrap();
        assert!(!s.found_on());
    }

    #[test]
    fn left_out_and_removed_books_stay_away() {
        let (_d, s) = store();
        s.found_confirm(&strings(&["a.epub"]), &strings(&["x/b.epub"])).unwrap();
        assert_eq!(s.found_waiting().unwrap(), [Waiting { rel: "a.epub".into(), auto: false }]);
        let now = vec![found("a.epub", 1), found("a.pdf", 1), found("x/b.epub", 999), found("b.epub", 1), found("c.txt", 1)];
        assert_eq!(rels(&s.found_unknown(now.clone(), true).unwrap()), ["b.epub", "c.txt"]);
        assert_eq!(rels(&s.found_unknown(now, false).unwrap()), ["b.epub"]);

        s.found_done(&[("a.epub".into(), Some("abc".into()))]).unwrap();
        assert!(s.found_waiting().unwrap().is_empty());
        assert!(s.found_taken("abc").unwrap() && !s.found_taken("abd").unwrap());
        s.found_queue(&strings(&["b.epub"]), true).unwrap();
        s.found_queue(&strings(&["b.epub"]), true).unwrap();
        assert_eq!(s.found_waiting().unwrap(), [Waiting { rel: "b.epub".into(), auto: true }], "waiting once");
        assert!(s.found_unknown(vec![found("b.epub", 1)], true).unwrap().is_empty());
    }

    #[test]
    fn going_over_the_folder_again_shows_what_is_not_in_the_library() {
        let (_d, mut s) = store();
        let bytes = b"Chapter 1\n\nWords.";
        let sha = crate::storage::file_sha(bytes);
        let id = s.import_bytes("here.txt", bytes).unwrap();
        s.found_confirm(&strings(&["here.epub", "waits.epub", "removed.epub"]), &strings(&["left.epub"])).unwrap();
        s.found_done(&[("here.epub".into(), Some(sha)), ("removed.epub".into(), Some("another sha, not in the library".into()))]).unwrap();
        let all = ["here.epub", "waits.epub", "removed.epub", "left.epub", "new.epub"].map(|r| found(r, 1)).to_vec();
        let over = |s: &Store| -> Vec<(String, bool)> {
            s.found_over(all.clone()).unwrap().into_iter().map(|(f, known)| (f.rel, known)).collect()
        };
        let want = |v: &[(&str, bool)]| v.iter().map(|(r, k)| (r.to_string(), *k)).collect::<Vec<_>>();
        assert_eq!(over(&s), want(&[("removed.epub", true), ("left.epub", true), ("new.epub", false)]));
        s.remove_books(&[id]).unwrap();
        assert_eq!(over(&s), want(&[("here.epub", true), ("removed.epub", true), ("left.epub", true), ("new.epub", false)]));
    }

    #[test]
    fn a_look_that_ends_after_it_was_turned_off_adds_nothing() {
        let (_d, s) = store();
        let new = || vec![found("a.epub", 1), found("b.txt", 1)];
        assert_eq!(s.found_take_new(new()).unwrap(), 0, "not confirmed yet");
        s.found_confirm(&[], &[]).unwrap();
        s.found_moved().unwrap(); // meanwhile, another folder
        assert_eq!(s.found_take_new(new()).unwrap(), 0);
        assert!(s.found_waiting().unwrap().is_empty());
        s.set_found_on(true).unwrap();
        assert_eq!(s.found_take_new(new()).unwrap(), 1, "never text by itself");
        assert_eq!(s.found_waiting().unwrap(), [Waiting { rel: "a.epub".into(), auto: true }]);
    }

    #[test]
    fn a_restored_book_without_its_file_is_shown_again() {
        let (d, mut s) = store();
        let bytes = b"Chapter 1\n\nWords.";
        s.import_bytes("a.txt", bytes).unwrap();
        s.found_confirm(&strings(&["a.epub"]), &[]).unwrap();
        s.found_done(&[("a.epub".into(), Some(crate::storage::file_sha(bytes)))]).unwrap();
        assert!(s.found_over(vec![found("a.epub", 1)]).unwrap().is_empty());
        let b = s.backup_now().unwrap();
        fs::remove_dir_all(d.path().join("data/content")).unwrap();
        s.restore_backup(&b.path).unwrap();
        assert_eq!(s.missing_books().unwrap().len(), 1);
        assert_eq!(s.found_over(vec![found("a.epub", 1)]).unwrap().len(), 1);
    }

    #[test]
    fn another_folder_starts_over_but_knows_contents() {
        let (_d, s) = store();
        s.found_confirm(&strings(&["a.epub", "b.epub"]), &[]).unwrap();
        s.found_done(&[("a.epub".into(), Some("abc".into()))]).unwrap();
        s.found_moved().unwrap();
        assert!(!s.found_on() && s.found_waiting().unwrap().is_empty());
        assert_eq!(s.found_unknown(vec![found("a.epub", 1)], true).unwrap().len(), 1);
        assert!(s.found_taken("abc").unwrap());
    }

    #[test]
    fn a_restore_leaves_the_record_alone() {
        let (d, mut s) = store();
        let b = s.backup_now().unwrap();
        s.found_confirm(&[], &strings(&["a.epub"])).unwrap();
        s.restore_backup(&b.path).unwrap();
        assert!(s.found_on());
        assert!(s.found_unknown(vec![found("a.epub", 1)], true).unwrap().is_empty());
        // A damaged record counts as none.
        fs::write(d.path().join("data/found.json"), "{").unwrap();
        assert!(!s.found_on());
    }

    /// Counts the files opened.
    struct Counting(Dir, AtomicU32);
    impl Folder for Counting {
        fn open(&self, rel: &str, mode: Mode) -> io::Result<fs::File> {
            self.1.fetch_add(1, Ordering::Relaxed);
            self.0.open(rel, mode)
        }
        fn remove(&self, rel: &str) -> io::Result<()> {
            self.0.remove(rel)
        }
        fn list(&self, rel: &str) -> io::Result<Vec<Entry>> {
            self.0.list(rel)
        }
    }

    #[test]
    fn matching_reads_only_what_it_must() {
        let d = tempfile::tempdir().unwrap();
        for f in ["a.epub", "b.epub", "c/Mine.epub", "c/Mine.pdf", "c/Renamed.epub"] {
            put(d.path(), f);
        }
        let key = |rel: &str| crate::storage::file_sha(rel.as_bytes())[..16].to_string();
        let miss = |id, rel: &str, name: &str| MissingBook { id, key: key(rel), file_name: name.into() };
        let root = Counting(Dir(d.path().into()), AtomicU32::new(0));
        let all = files(&root, &|_| ());
        assert_eq!(rels(&matching(&root, &all, &[miss(1, "c/Mine.epub", "Mine.epub")])), ["c/Mine.epub"]);
        assert_eq!(root.1.load(Ordering::Relaxed), 1, "the one with its name was enough");
        // Renamed since: every file is read until it turns up.
        assert_eq!(rels(&matching(&root, &all, &[miss(1, "c/Renamed.epub", "Old.epub")])), ["c/Renamed.epub"]);
        assert!(matching(&root, &all, &[miss(1, "gone", "Gone.epub")]).is_empty());
        assert!(matching(&root, &all, &[]).is_empty());
    }
}
