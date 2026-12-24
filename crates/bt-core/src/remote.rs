//! Online novels (Phase 2): a novel from a source is saved like any book, keyed by source and URL. Chapters
//! carry their `remote_url`; their text is fetched the first time they are read and kept as usual.
//! Fetching is the caller's job (bt-sources sits above bt-core), so nothing here touches the network.

use std::collections::HashMap;

use rusqlite::{OptionalExtension, params};
use sha2::{Digest, Sha256};

use crate::formats;
use crate::model::ChapterDoc;
use crate::storage::{Result, Store, hex, now};

#[derive(Debug, Clone, PartialEq)]
pub struct RemoteNovel {
    pub source_id: String,
    pub url: String,
    pub title: String,
    pub author: Option<String>,
    pub synopsis: Option<String>,
    pub cover_url: Option<String>,
    /// `(title, url)` in reading order.
    pub chapters: Vec<(String, String)>,
}

/// What a source said about a novel beyond the book row (table `novel_meta`). `similar` is the source's JSON
/// list of related novels, kept as-is (bt-core doesn't know the source types).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct NovelMeta {
    pub status: Option<String>,
    pub genres: Vec<String>,
    pub chapter_count: Option<u32>,
    pub more_chapters: bool,
    pub similar: String,
    /// Stars out of 5 and how many rated (Figma 2.15).
    pub rating: Option<f32>,
    pub rating_count: Option<u32>,
}

/// A saved online novel as the device has it, for showing its page before (or without) the network.
#[derive(Debug, Clone, PartialEq)]
pub struct SavedNovel {
    pub book_id: i64,
    pub in_library: bool,
    pub title: String,
    pub author: Option<String>,
    pub synopsis: Option<String>,
    pub cover_url: Option<String>,
    pub cover_rel_path: Option<String>,
    pub meta: Option<NovelMeta>,
}

/// A saved novel as For You sees it (Figma 5.3): what the reader's taste and picks are built from.
#[derive(Debug, Clone, PartialEq)]
pub struct TasteRow {
    pub book_id: i64,
    pub title: String,
    pub author: Option<String>,
    pub source_id: Option<String>,
    pub url: Option<String>,
    pub cover_url: Option<String>,
    pub cover_rel_path: Option<String>,
    pub in_library: bool,
    pub genres: Vec<String>,
    /// The source's related novels, JSON as saved (see [NovelMeta::similar]).
    pub similar: String,
    pub rating: Option<f32>,
    /// Chapters marked read.
    pub read: u32,
    /// Last time the reading position moved (unix s).
    pub last_read: Option<i64>,
}

fn key(source_id: &str, url: &str) -> String {
    format!("src:{source_id}:{url}")
}

impl Store {
    /// Save or refresh an online novel and its chapter list. A new one starts outside the library
    /// (`in_library = 0`) until the user adds it; an existing one keeps its state, marks and progress.
    pub fn save_remote(&self, n: &RemoteNovel) -> Result<i64> {
        let tx = self.conn.unchecked_transaction()?;
        let t = now();
        let id: i64 = tx.query_row(
            "INSERT INTO books(book_key, source_id, remote_id, title, author, synopsis, cover_url, in_library,
                               total_chapters, added_at, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, 0, ?8, ?9, ?9)
             ON CONFLICT(book_key) DO UPDATE SET
                title = CASE WHEN books.edited THEN books.title ELSE excluded.title END,
                author = CASE WHEN books.edited THEN books.author ELSE excluded.author END,
                synopsis = CASE WHEN books.edited THEN books.synopsis ELSE excluded.synopsis END,
                cover_url = excluded.cover_url,
                total_chapters = max(total_chapters, excluded.total_chapters), updated_at = excluded.updated_at
             RETURNING id",
            params![key(&n.source_id, &n.url), n.source_id, n.url, n.title, n.author, n.synopsis, n.cover_url,
                    n.chapters.len() as i64, t],
            |r| r.get(0),
        )?;
        for (i, (title, url)) in n.chapters.iter().enumerate() {
            // ponytail: matched by position; a site that reorders its list keeps stale text until re-read.
            tx.execute(
                "INSERT INTO chapters(book_id, chapter_index, title, remote_url) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(book_id, chapter_index) DO UPDATE SET title = excluded.title, remote_url = excluded.remote_url",
                params![id, i as i64, title, url],
            )?;
        }
        tx.commit()?;
        Ok(id)
    }

    /// Append a later page of a novel's chapter list, starting at chapter `from` (0-based).
    pub fn add_remote_chapters(&self, book_id: i64, from: u32, chapters: &[(String, String)]) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        for (i, (title, url)) in chapters.iter().enumerate() {
            tx.execute(
                "INSERT INTO chapters(book_id, chapter_index, title, remote_url) VALUES (?1, ?2, ?3, ?4)
                 ON CONFLICT(book_id, chapter_index) DO UPDATE SET title = excluded.title, remote_url = excluded.remote_url",
                params![book_id, from as i64 + i as i64, title, url],
            )?;
        }
        tx.execute(
            "UPDATE books SET total_chapters = max(total_chapters, ?2) WHERE id = ?1",
            params![book_id, from as i64 + chapters.len() as i64],
        )?;
        tx.commit()?;
        Ok(())
    }

    pub fn save_meta(&self, book_id: i64, m: &NovelMeta) -> Result<()> {
        // An edited novel keeps its own tags (Edit Novel, Figma 2.42).
        self.conn.execute(
            "INSERT INTO novel_meta(book_id, status, genres, chapter_count, more_chapters, similar, fetched_at, rating,
                                    rating_count)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
             ON CONFLICT(book_id) DO UPDATE SET status = excluded.status,
                genres = CASE WHEN (SELECT edited FROM books WHERE id = ?1) THEN genres ELSE excluded.genres END,
                chapter_count = excluded.chapter_count, more_chapters = excluded.more_chapters,
                similar = excluded.similar, fetched_at = excluded.fetched_at, rating = excluded.rating,
                rating_count = excluded.rating_count",
            params![book_id, m.status, serde_json::to_string(&m.genres)?, m.chapter_count, m.more_chapters,
                    m.similar, now(), m.rating, m.rating_count],
        )?;
        Ok(())
    }

    /// Novels from `source_id` in the library (Extension Detail, Figma 5.29).
    pub fn source_library_count(&self, source_id: &str) -> Result<u32> {
        Ok(self.conn.query_row(
            "SELECT count(*) FROM books WHERE book_key LIKE ?1 AND in_library = 1 AND deleted_at IS NULL",
            [format!("src:{source_id}:%")],
            |r| r.get(0),
        )?)
    }

    /// Drop the saved novel pages (status, genres, similar) of `source_id`; returns the bytes freed (Figma 5.32).
    pub fn clear_source_pages(&self, source_id: &str) -> Result<u64> {
        let pat = format!("src:{source_id}:%");
        let freed: i64 = self.conn.query_row(
            "SELECT COALESCE(SUM(length(COALESCE(m.status,'')) + length(m.genres) + length(COALESCE(m.similar,''))), 0)
             FROM novel_meta m JOIN books b ON b.id = m.book_id WHERE b.book_key LIKE ?1",
            [&pat],
            |r| r.get(0),
        )?;
        self.conn.execute(
            "DELETE FROM novel_meta WHERE book_id IN (SELECT id FROM books WHERE book_key LIKE ?1)",
            [&pat],
        )?;
        Ok(freed as u64)
    }

    /// The saved copy of a source novel, if it was ever opened.
    pub fn saved_novel(&self, source_id: &str, url: &str) -> Result<Option<SavedNovel>> {
        let row = self
            .conn
            .query_row(
                "SELECT b.id, b.in_library, b.title, b.author, b.synopsis, b.cover_url, b.cover_rel_path,
                        m.book_id IS NOT NULL, m.status, m.genres, m.chapter_count, m.more_chapters, m.similar,
                        m.rating, m.rating_count
                 FROM books b LEFT JOIN novel_meta m ON m.book_id = b.id
                 WHERE b.book_key = ?1 AND b.deleted_at IS NULL",
                [key(source_id, url)],
                |r| {
                    let meta = match r.get::<_, bool>(7)? {
                        true => Some((r.get(8)?, r.get::<_, String>(9)?, r.get(10)?, r.get(11)?, r.get(12)?, r.get(13)?, r.get(14)?)),
                        false => None,
                    };
                    Ok((
                        SavedNovel {
                            book_id: r.get(0)?,
                            in_library: r.get(1)?,
                            title: r.get(2)?,
                            author: r.get(3)?,
                            synopsis: r.get(4)?,
                            cover_url: r.get(5)?,
                            cover_rel_path: r.get(6)?,
                            meta: None,
                        },
                        meta,
                    ))
                },
            )
            .optional()?;
        let Some((mut n, meta)) = row else { return Ok(None) };
        if let Some((status, genres, chapter_count, more_chapters, similar, rating, rating_count)) = meta {
            let genres = serde_json::from_str(&genres)?;
            n.meta = Some(NovelMeta { status, genres, chapter_count, more_chapters, similar, rating, rating_count });
        }
        Ok(Some(n))
    }

    /// Every saved novel that isn't hidden (library ones and online ones only opened), for For You (Figma 5.3).
    pub fn taste_rows(&self) -> Result<Vec<TasteRow>> {
        let mut st = self.conn.prepare(
            "SELECT b.id, b.title, b.author, b.source_id, b.remote_id, b.cover_url, b.cover_rel_path, b.in_library,
                    COALESCE(m.genres, '[]'), COALESCE(m.similar, '[]'), m.rating,
                    (SELECT count(*) FROM chapters c WHERE c.book_id = b.id AND c.is_read = 1), p.updated_at
             FROM books b LEFT JOIN novel_meta m ON m.book_id = b.id LEFT JOIN reading_progress p ON p.book_id = b.id
             WHERE b.deleted_at IS NULL AND b.hidden_at IS NULL",
        )?;
        let rows = st.query_map([], |r| {
            Ok(TasteRow {
                book_id: r.get(0)?,
                title: r.get(1)?,
                author: r.get(2)?,
                source_id: r.get(3)?,
                url: r.get(4)?,
                cover_url: r.get(5)?,
                cover_rel_path: r.get(6)?,
                in_library: r.get(7)?,
                genres: serde_json::from_str(&r.get::<_, String>(8)?).unwrap_or_default(),
                similar: r.get(9)?,
                rating: r.get(10)?,
                read: r.get(11)?,
                last_read: r.get(12)?,
            })
        })?;
        Ok(rows.collect::<std::result::Result<_, _>>()?)
    }

    /// Edit Novel (Figma 2.42): the user's details replace the source's until [Store::reset_book_info].
    pub fn edit_book(&self, book_id: i64, title: &str, author: Option<&str>, synopsis: Option<&str>, tags: &[String]) -> Result<()> {
        self.save_originals(book_id)?;
        let title = title.trim();
        if title.is_empty() {
            return Err(crate::storage::Error::Invalid("title is empty".into()));
        }
        let tx = self.conn.unchecked_transaction()?;
        tx.execute(
            "UPDATE books SET title = ?2, author = ?3, synopsis = ?4, edited = 1, updated_at = ?5 WHERE id = ?1",
            params![book_id, title, author.map(str::trim).filter(|a| !a.is_empty()),
                    synopsis.map(str::trim).filter(|a| !a.is_empty()), now()],
        )?;
        let tags = serde_json::to_string(&tags.iter().map(|t| t.trim()).filter(|t| !t.is_empty()).collect::<Vec<_>>())?;
        tx.execute(
            "INSERT INTO novel_meta(book_id, genres, fetched_at) VALUES (?1, ?2, 0)
             ON CONFLICT(book_id) DO UPDATE SET genres = excluded.genres",
            params![book_id, tags],
        )?;
        tx.commit()?;
        Ok(())
    }

    /// Reset to Source Info (2.42): the next load from the source replaces the details again.
    pub fn reset_book_info(&self, book_id: i64) -> Result<()> {
        self.conn.execute("UPDATE books SET edited = 0 WHERE id = ?1", [book_id])?;
        Ok(())
    }

    /// Use Source Cover (2.42): forget the kept cover so the source's is fetched again.
    pub fn forget_cover(&self, book_id: i64) -> Result<()> {
        self.conn.execute("UPDATE books SET cover_rel_path = NULL WHERE id = ?1", [book_id])?;
        Ok(())
    }

    /// Choose a Photo (2.42): the user's picture becomes the cover. A new name each time, so the app's image
    /// cache never shows the old one.
    // ponytail: earlier picked covers stay in covers/ until the book is deleted; prune if it grows.
    pub fn set_user_cover(&self, book_id: i64, bytes: &[u8], ext: &str) -> Result<()> {
        self.save_originals(book_id)?;
        let rel = format!("covers/{book_id}-{}.{ext}", now());
        self.write_atomic(&rel, bytes)?;
        self.conn.execute("UPDATE books SET cover_rel_path = ?1, edited = 1 WHERE id = ?2", params![rel, book_id])?;
        Ok(())
    }

    pub fn book_edited(&self, book_id: i64) -> Result<bool> {
        Ok(self.conn.query_row("SELECT edited FROM books WHERE id = ?1", [book_id], |r| r.get(0))?)
    }

    /// A novel's cover URL while the device has no copy of the image yet.
    pub fn cover_to_fetch(&self, book_id: i64) -> Result<Option<String>> {
        Ok(self
            .conn
            .query_row(
                "SELECT cover_url FROM books WHERE id = ?1 AND cover_rel_path IS NULL AND cover_url IS NOT NULL",
                [book_id],
                |r| r.get(0),
            )
            .optional()?)
    }

    /// Keep a downloaded cover with the book (`covers/<id>.<ext>`), so the library shows it offline.
    pub fn save_cover(&self, book_id: i64, bytes: &[u8], ext: &str) -> Result<()> {
        let rel = format!("covers/{book_id}.{ext}");
        self.write_atomic(&rel, bytes)?;
        self.conn.execute("UPDATE books SET cover_rel_path = ?1 WHERE id = ?2", params![rel, book_id])?;
        Ok(())
    }

    /// Saved novels of a source among `urls`: URL → (book id, in library).
    pub fn remote_books(&self, source_id: &str, urls: &[String]) -> Result<HashMap<String, (i64, bool)>> {
        let mut st = self.conn.prepare("SELECT id, in_library FROM books WHERE book_key = ?1 AND deleted_at IS NULL")?;
        let mut out = HashMap::new();
        for u in urls {
            if let Some(v) = st.query_row([key(source_id, u)], |r| Ok((r.get(0)?, r.get(1)?))).optional()? {
                out.insert(u.clone(), v);
            }
        }
        Ok(out)
    }

    /// Where to fetch a chapter whose text is not on the device: `(source id, chapter url)`.
    pub fn chapter_source(&self, chapter_id: i64) -> Result<Option<(String, String)>> {
        Ok(self
            .conn
            .query_row(
                "SELECT b.source_id, c.remote_url FROM chapters c JOIN books b ON b.id = c.book_id
                 WHERE c.id = ?1 AND c.content_rel_path IS NULL AND b.source_id IS NOT NULL AND c.remote_url IS NOT NULL",
                [chapter_id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?)
    }

    /// Store a fetched chapter's `(is_heading, text)` paragraphs, like an imported chapter.
    pub fn save_chapter_text(&self, chapter_id: i64, paras: Vec<(bool, String)>) -> Result<()> {
        let (book_id, index, title): (i64, i64, String) = self.conn.query_row(
            "SELECT book_id, chapter_index, title FROM chapters WHERE id = ?1",
            [chapter_id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )?;
        let rel = format!("{}/{}", self.download_dir(book_id)?, crate::folder::chapter_file(index, &title));
        let ch = formats::chapter(title, paras);
        let zst = zstd::encode_all(&serde_json::to_vec(&ChapterDoc { v: 1, blocks: ch.blocks })?[..], 3)?;
        self.write_atomic(&rel, &zst)?;
        self.conn.execute(
            "UPDATE chapters SET content_rel_path = ?1, content_sha256 = ?2, byte_size = ?3, fetched_at = ?4, word_count = ?5
             WHERE id = ?6",
            params![rel, hex(&Sha256::digest(&zst)), zst.len() as i64, now(), ch.word_count, chapter_id],
        )?;
        Ok(())
    }

    /// Keep an online chapter's illustration (Figma 3.58) with the book's chapters; returns the name the
    /// chapter's Image block points at.
    pub fn save_chapter_image(&self, chapter_id: i64, bytes: &[u8], ext: &str) -> Result<String> {
        let book_id: i64 = self.conn.query_row("SELECT book_id FROM chapters WHERE id = ?1", [chapter_id], |r| r.get(0))?;
        let small = crate::picture::shrink(bytes);
        let (bytes, ext) = small.as_ref().map_or((bytes, ext), |(b, e)| (&b[..], *e));
        let name = format!("img/{}.{ext}", &hex(&Sha256::digest(bytes))[..16]);
        self.write_atomic(&format!("{}/{name}", self.download_dir(book_id)?), bytes)?;
        Ok(name)
    }

    /// Delete Download (Figma 2.20b, 2.21): drop the stored text of online chapters; the next read fetches it
    /// again. Imported chapters (no `remote_url`) are never touched: their text exists nowhere else.
    pub fn delete_chapter_text(&self, chapter_ids: &[i64]) -> Result<()> {
        for id in chapter_ids {
            let rel: Option<String> = self
                .conn
                .query_row(
                    "SELECT content_rel_path FROM chapters WHERE id = ?1 AND remote_url IS NOT NULL",
                    [id],
                    |r| r.get(0),
                )
                .optional()?
                .flatten();
            let Some(rel) = rel else { continue };
            self.conn.execute(
                "UPDATE chapters SET content_rel_path = NULL, content_sha256 = NULL, byte_size = NULL, fetched_at = NULL
                 WHERE id = ?1",
                [id],
            )?;
            self.remove_rel(&rel); // already gone is fine
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::library::Visibility;

    fn novel(chapters: usize) -> RemoteNovel {
        RemoteNovel {
            source_id: "freewebnovel".into(),
            url: "https://x.example/novel/a".into(),
            title: "A".into(),
            author: Some("Ann".into()),
            synopsis: None,
            cover_url: Some("https://x.example/a.jpg".into()),
            chapters: (1..=chapters).map(|i| (format!("Chapter {i}"), format!("https://x.example/a/{i}"))).collect(),
        }
    }

    #[test]
    fn taste_rows_carry_genres_reads_and_similar() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let id = store.save_remote(&novel(3)).unwrap();
        let meta = NovelMeta { genres: vec!["Mystery".into()], similar: r#"[{"title":"B","url":"u"}]"#.into(), ..Default::default() };
        store.save_meta(id, &meta).unwrap();
        store.conn.execute("UPDATE chapters SET is_read = 1 WHERE book_id = ?1 AND chapter_index < 2", [id]).unwrap();
        let rows = store.taste_rows().unwrap();
        assert_eq!(rows.len(), 1);
        let r = &rows[0];
        assert_eq!((r.book_id, r.in_library, r.read, r.author.as_deref()), (id, false, 2, Some("Ann")));
        assert_eq!((r.genres.clone(), r.similar.as_str()), (vec!["Mystery".to_owned()], meta.similar.as_str()));
        store.conn.execute("UPDATE books SET hidden_at = 1 WHERE id = ?1", [id]).unwrap();
        assert!(store.taste_rows().unwrap().is_empty(), "Hidden Shelf novels stay out of For You");
    }

    #[test]
    fn keeps_metadata_and_cover_on_the_device() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let n = novel(2);
        assert_eq!(store.saved_novel(&n.source_id, &n.url).unwrap(), None);
        let id = store.save_remote(&n).unwrap();
        let first = store.saved_novel(&n.source_id, &n.url).unwrap().unwrap();
        assert_eq!((first.book_id, first.title.as_str(), first.meta.is_none()), (id, "A", true));

        let meta = NovelMeta {
            status: Some("Ongoing".into()),
            genres: vec!["Fantasy".into(), "Action".into()],
            chapter_count: Some(1204),
            more_chapters: true,
            similar: r#"[{"title":"B","url":"u"}]"#.into(),
            rating: Some(4.5),
            rating_count: Some(312),
        };
        store.save_meta(id, &meta).unwrap();
        assert_eq!(store.saved_novel(&n.source_id, &n.url).unwrap().unwrap().meta, Some(meta));

        assert_eq!(store.cover_to_fetch(id).unwrap().as_deref(), Some("https://x.example/a.jpg"));
        store.save_cover(id, b"jpeg", "jpg").unwrap();
        assert_eq!(store.cover_to_fetch(id).unwrap(), None, "fetched once");
        let saved = store.saved_novel(&n.source_id, &n.url).unwrap().unwrap();
        assert_eq!(std::fs::read(dir.path().join(saved.cover_rel_path.unwrap())).unwrap(), b"jpeg");
        store.save_remote(&n).unwrap();
        assert!(store.cover_to_fetch(id).unwrap().is_none(), "a refresh keeps the local cover");
    }

    #[test]
    fn edited_details_survive_source_refresh() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let n = novel(2);
        let id = store.save_remote(&n).unwrap();
        let meta = NovelMeta { genres: vec!["Fantasy".into()], ..Default::default() };
        store.save_meta(id, &meta).unwrap();
        store.edit_book(id, "  My Title ", Some(""), Some("Mine"), &["Cozy".into(), " ".into()]).unwrap();
        store.save_remote(&n).unwrap();
        store.save_meta(id, &meta).unwrap();
        let s = store.saved_novel(&n.source_id, &n.url).unwrap().unwrap();
        assert_eq!((s.title.as_str(), s.author, s.synopsis.as_deref()), ("My Title", None, Some("Mine")));
        assert_eq!(s.meta.unwrap().genres, ["Cozy"]);
        assert!(store.edit_book(id, " ", None, None, &[]).is_err());

        store.reset_book_info(id).unwrap();
        store.save_remote(&n).unwrap();
        store.save_meta(id, &meta).unwrap();
        let s = store.saved_novel(&n.source_id, &n.url).unwrap().unwrap();
        assert_eq!((s.title.as_str(), s.meta.unwrap().genres), ("A", vec!["Fantasy".to_string()]));
    }

    #[test]
    fn save_browse_add_and_read_online() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let id = store.save_remote(&novel(3)).unwrap();
        assert!(store.books(Visibility::ExcludeHidden, None).unwrap().is_empty(), "browsing does not add");
        let b = store.book(id).unwrap().unwrap();
        assert_eq!((b.total_chapters, b.cover_url.as_deref()), (3, Some("https://x.example/a.jpg")));

        let urls = vec!["https://x.example/novel/a".to_string(), "https://x.example/novel/b".to_string()];
        assert_eq!(store.remote_books("freewebnovel", &urls).unwrap().get(&urls[0]), Some(&(id, false)));
        store.restore_books(&[id]).unwrap();
        assert_eq!(store.books(Visibility::ExcludeHidden, None).unwrap().len(), 1);

        let ch = store.chapters(id).unwrap();
        assert_eq!(store.chapter_source(ch[0].id).unwrap(), Some(("freewebnovel".into(), "https://x.example/a/1".into())));
        assert!(!ch[0].downloaded);
        store.save_chapter_text(ch[0].id, vec![(true, "Chapter 1".into()), (false, "Once upon a time.".into())]).unwrap();
        assert!(store.chapters(id).unwrap()[0].downloaded, "fetched text counts as downloaded");
        store.delete_chapter_text(&[ch[0].id]).unwrap();
        assert!(!store.chapters(id).unwrap()[0].downloaded, "Delete Download");
        assert!(store.chapter_source(ch[0].id).unwrap().is_some(), "the next read fetches it again");
        store.save_chapter_text(ch[0].id, vec![(true, "Chapter 1".into()), (false, "Once upon a time.".into())]).unwrap();
        assert_eq!(store.chapter_source(ch[0].id).unwrap(), None, "fetched once");
        assert_eq!(store.chapter_blocks(ch[0].id).unwrap().len(), 2);

        store.add_remote_chapters(id, 3, &[("Chapter 4".into(), "https://x.example/a/4".into())]).unwrap();
        assert_eq!(store.book(id).unwrap().unwrap().total_chapters, 4, "later pages append");
        assert_eq!(store.save_remote(&novel(2)).unwrap(), id, "refresh keeps the same book");
        assert_eq!(store.chapters(id).unwrap().len(), 4, "a first page does not drop later pages");

        assert_eq!(store.books(Visibility::ExcludeHidden, None).unwrap().len(), 1, "still in the library");
    }
}
