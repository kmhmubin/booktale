//! Book files into the library without holding them in memory or keeping the library busy: a file is read piece by
//! piece into a staging folder (chapters packed, pictures shrunk), and adding it is then only renames and rows.

use std::fs;
use std::io::{BufReader, Read, Seek, Write};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::sync_channel;

use sha2::{Digest, Sha256};

use crate::formats::{self, BadBook, EpubError, ParsedBook};
use crate::model::ChapterDoc;
use crate::storage::{Error, FileSource, Result, Store, hex};

/// Files the library takes, by the end of their name (PDF and DjVu through [Store::import_pdf]), and what each is
/// called.
const KINDS: &[(&str, &str)] = &[
    (".epub", "EPUB"),
    (".azw3", "AZW3"),
    (".azw", "AZW3"),
    (".mobi", "MOBI"),
    (".prc", "MOBI"),
    (".fb2.zip", "FB2"),
    (".fb2", "FB2"),
    (".pdf", "PDF"),
    (".djvu", "DJVU"),
    (".djv", "DJVU"),
    (".txt", "TXT"),
];

/// The format a file name says, and the name without its end; `None` for files Booktale doesn't open.
pub fn format_of(name: &str) -> Option<(&str, &'static str)> {
    let low = name.to_ascii_lowercase();
    KINDS.iter().find(|(end, _)| low.ends_with(end)).map(|(end, format)| (&name[..name.len() - end.len()], *format))
}

/// Which file to offer first when a book comes in several: text that fits the screen before printed pages.
pub fn format_rank(format: &str) -> usize {
    ["EPUB", "AZW3", "FB2", "MOBI", "PDF", "DJVU", "TXT"].iter().position(|f| *f == format).unwrap_or(9)
}

/// A book read into `dir`: chapter i's packed text is `c/<i>`, pictures are under `img/`.
pub struct Staged {
    dir: PathBuf,
    pub(crate) book: ParsedBook,
    /// Each chapter file's SHA-256 and size.
    pub(crate) chapters: Vec<(String, u64)>,
    pub(crate) pictures: Vec<String>,
}

impl Drop for Staged {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.dir);
    }
}

impl Staged {
    pub(crate) fn chapter(&self, i: usize) -> PathBuf {
        self.dir.join("c").join(i.to_string())
    }

    pub(crate) fn picture(&self, name: &str) -> PathBuf {
        self.dir.join(name)
    }
}

/// Where one [sync] waits for every file, files aren't synced one by one: at some 7 ms each on a phone that was most of
/// the time a long book took.
const ONE_SYNC: bool = cfg!(any(target_os = "linux", target_os = "android"));

fn write(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let mut f = fs::File::create(path)?;
    f.write_all(bytes)?;
    if ONE_SYNC { Ok(()) } else { f.sync_all() }
}

/// Everything written is on the disk before the library points at it.
fn sync() {
    // `sync`, not `syncfs`: an older Android kills an app for a call it doesn't know.
    #[cfg(any(target_os = "linux", target_os = "android"))]
    rustix::fs::sync();
}

/// Read a book with `parse`, which hands over pictures as it meets them. `tmp` is the library's own temporary folder.
pub fn stage(tmp: &Path, parse: impl FnOnce(&mut formats::Keep) -> Result<ParsedBook>) -> Result<Staged> {
    static N: AtomicU64 = AtomicU64::new(0);
    let dir = tmp.join(format!("book-{}-{}", std::process::id(), N.fetch_add(1, Ordering::Relaxed)));
    let empty = ParsedBook { title: None, author: None, language: None, cover: None, images: Vec::new(), chapters: Vec::new() };
    // Made first, so the folder goes again whatever happens next.
    let mut staged = Staged { dir, book: empty, chapters: Vec::new(), pictures: Vec::new() };
    fs::create_dir_all(staged.dir.join("img"))?;
    fs::create_dir_all(staged.dir.join("c"))?;

    let failed: Mutex<Option<std::io::Error>> = Mutex::new(None);
    let check = |r: std::io::Result<()>| {
        if let Err(e) = r {
            failed.lock().unwrap().get_or_insert(e);
        }
    };
    let mut pictures = Vec::new();
    // Three workers and two waiting: with the one being read, six pictures in memory at most.
    let (send, take) = sync_channel::<(String, Vec<u8>)>(2);
    let take = Mutex::new(take);
    let dir = &staged.dir;
    let mut book = std::thread::scope(|s| {
        for _ in 0..3 {
            s.spawn(|| {
                loop {
                    let next = take.lock().unwrap().recv();
                    let Ok((name, bytes)) = next else { break };
                    let small = crate::picture::shrink(&bytes).map(|(b, _)| b);
                    check(write(&dir.join(name), small.as_ref().unwrap_or(&bytes)));
                }
            });
        }
        let mut keep = |name: String, bytes: Vec<u8>| {
            pictures.push(name.clone());
            let _ = send.send((name, bytes));
        };
        let book = parse(&mut keep).map(|mut b| {
            for (name, bytes) in std::mem::take(&mut b.images) {
                keep(name, bytes);
            }
            b
        });
        drop(send);
        book
    })?;

    let count = book.chapters.len();
    let sums = Mutex::new(vec![(String::new(), 0); count]);
    let queue = Mutex::new(book.chapters.iter_mut().enumerate());
    std::thread::scope(|s| {
        for _ in 0..4 {
            s.spawn(|| {
                loop {
                    let next = queue.lock().unwrap().next();
                    let Some((i, ch)) = next else { break };
                    let blocks = std::mem::take(&mut ch.blocks);
                    let packed = serde_json::to_vec(&ChapterDoc { v: 1, blocks }).map_err(Into::into).and_then(|j| zstd::encode_all(&j[..], 3));
                    check(packed.and_then(|z| {
                        sums.lock().unwrap()[i] = (hex(&Sha256::digest(&z)), z.len() as u64);
                        write(&dir.join("c").join(i.to_string()), &z)
                    }));
                }
            });
        }
    });
    let failed = failed.lock().unwrap().take();
    if let Some(e) = failed {
        return Err(e.into());
    }
    sync();
    staged.chapters = sums.into_inner().unwrap();
    staged.pictures = pictures;
    staged.book = book;
    Ok(staged)
}

fn unreadable(e: impl std::fmt::Display) -> Error {
    Error::Format(e.to_string())
}

/// Read the book file at `path`, told apart by its bytes; only a `.txt` is taken as plain text.
pub fn read_file(path: &Path, name: &str, tmp: &Path) -> Result<Staged> {
    let mut file = fs::File::open(path)?;
    let mut head = Vec::new();
    (&mut file).take(4096).read_to_end(&mut head)?;
    file.rewind()?;
    if head.is_empty() {
        return Err(Error::Empty);
    }
    let file = BufReader::with_capacity(1 << 16, file);
    stage(tmp, |keep| {
        if head.starts_with(b"PK\x03\x04") {
            return match formats::read_epub(file, keep) {
                // Not an EPUB: perhaps a zipped FB2.
                Err(EpubError::NotEpub) => {
                    let xml = formats::zipped_fb2(fs::File::open(path)?).ok_or_else(|| unreadable(EpubError::NotEpub))?;
                    formats::read_fb2(xml, keep).map_err(unreadable)
                }
                r => r.map_err(unreadable),
            };
        }
        if formats::is_mobi(&head) {
            return formats::read_mobi(file, keep).map_err(unreadable);
        }
        if formats::is_fb2(&head) {
            return formats::read_fb2(fs::read(path)?, keep).map_err(unreadable);
        }
        if !name.to_lowercase().ends_with(".txt") {
            return Err(unreadable(BadBook::NotBook));
        }
        Ok(txt_book(None, formats::parse_txt(&fs::read(path)?)))
    })
}

/// A TXT file's chapters as a book, with the pictures it links to fetched.
pub fn txt_book(title: Option<String>, chapters: Vec<formats::ParsedChapter>) -> ParsedBook {
    let mut images = Vec::new();
    let chapters = crate::storage::fetch_txt_images(chapters, &mut images);
    ParsedBook { title, author: None, language: None, cover: None, images, chapters }
}

impl Store {
    /// For [stage]: same disk as the library, so adding is a rename.
    pub fn staging_dir(&self) -> PathBuf {
        self.root.join("tmp")
    }

    /// Add a staged book. `file` is taken (moved), so it must be ours.
    pub fn import_staged(&mut self, file_name: &str, sha: &str, file: &Path, mut staged: Staged) -> Result<i64> {
        let title = staged.book.title.clone();
        let chapters = std::mem::take(&mut staged.book.chapters);
        let book = ParsedBook { cover: staged.book.cover.take(), author: staged.book.author.clone(), language: None, title, images: Vec::new(), chapters };
        self.import_with(file_name, sha, &FileSource::Staged(file, &staged), book)
    }

    /// Books in Booktale/Local that weren't brought in before: (name, size). [Store::mark_local_seen] keeps one from
    /// coming in twice.
    pub fn local_books(&self) -> Result<Vec<(String, u64)>> {
        let seen = self.local_seen_keys()?;
        Ok(self
            .list_rel("Local")
            .into_iter()
            .filter(|e| !e.dir && format_of(&e.name).is_some() && !seen.contains(&format!("{}:{}", e.name, e.size)))
            .map(|e| (e.name, e.size))
            .collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::ReaderBlock;

    #[test]
    fn a_file_comes_in_with_its_pictures_and_leaves_nothing_behind() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path().join("lib")).unwrap();
        let path = dir.path().join("picked");
        let bytes = crate::formats::epub_tests::sample_epub3();
        fs::write(&path, &bytes).unwrap();
        let sha = crate::pdf::pdf_sha(&path).unwrap();
        assert_eq!(sha, crate::storage::file_sha(&bytes));
        let staged = read_file(&path, "a.epub", &store.staging_dir()).unwrap();
        let id = store.import_staged("a.epub", &sha, &path, staged).unwrap();
        assert_eq!(store.has_file(&sha).unwrap(), Some(id));
        assert_eq!(store.book(id).unwrap().unwrap().title, "The Test Novel");
        let ch = store.chapters(id).unwrap();
        let blocks = store.chapter_blocks(ch[1].id).unwrap();
        let ReaderBlock::Image { path: pic } = &blocks[2] else { panic!("{blocks:?}") };
        assert_eq!(fs::read(pic).unwrap(), b"\x89PNGfig");
        assert!(!path.exists() && store.path(&format!("books/{id}/a.epub")).exists());
        assert_eq!(fs::read_dir(store.staging_dir()).unwrap().count(), 0);

        // The same through memory gives the same book.
        let mut other = Store::open(dir.path().join("lib2")).unwrap();
        let id2 = other.import_bytes("a.epub", &bytes).unwrap();
        let ch2 = other.chapters(id2).unwrap();
        assert_eq!(other.chapter_blocks(ch2[0].id).unwrap(), store.chapter_blocks(ch[0].id).unwrap());

        for (name, bytes) in [("x.mobi", &b"not a book"[..]), ("x.epub", b""), ("x.epub", b"PK\x03\x04junk")] {
            fs::write(&path, bytes).unwrap();
            assert!(read_file(&path, name, &store.staging_dir()).is_err(), "{name}");
        }
        assert_eq!(fs::read_dir(store.staging_dir()).unwrap().count(), 0);
        assert_eq!(format_of("A.FB2.zip"), Some(("A", "FB2")));
        assert_eq!((format_of("é.AZW3"), format_of("c.zip")), (Some(("é", "AZW3")), None));
    }

    /// `BOOK=<file> cargo test -p bt-core stage_book -- --ignored --nocapture`
    #[test]
    #[ignore = "needs a file"]
    fn stage_book() {
        let path = PathBuf::from(std::env::var("BOOK").unwrap());
        let dir = tempfile::tempdir_in(path.parent().unwrap()).unwrap();
        let t = std::time::Instant::now();
        match read_file(&path, path.file_name().unwrap().to_str().unwrap(), dir.path()) {
            Ok(s) => println!(
                "{:?} by {:?}, {} chapters, {} pictures, cover {}, {:?}",
                s.book.title,
                s.book.author,
                s.chapters.len(),
                s.pictures.len(),
                s.book.cover.is_some(),
                t.elapsed()
            ),
            Err(e) => println!("{e}, {:?}", t.elapsed()),
        }
    }
}
