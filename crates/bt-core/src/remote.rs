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
             ON CONFLICT(book_key) DO UPDATE SET title = excluded.title, author = excluded.author,
                synopsis = excluded.synopsis, cover_url = excluded.cover_url,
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
        let (book_id, title): (i64, String) =
            self.conn.query_row("SELECT book_id, title FROM chapters WHERE id = ?1", [chapter_id], |r| Ok((r.get(0)?, r.get(1)?)))?;
        let ch = formats::chapter(title, paras);
        let rel = format!("content/{book_id}/{chapter_id}.zst");
        let zst = zstd::encode_all(&serde_json::to_vec(&ChapterDoc { v: 1, blocks: ch.blocks })?[..], 3)?;
        self.write_atomic(&rel, &zst)?;
        self.conn.execute(
            "UPDATE chapters SET content_rel_path = ?1, content_sha256 = ?2, byte_size = ?3, fetched_at = ?4, word_count = ?5
             WHERE id = ?6",
            params![rel, hex(&Sha256::digest(&zst)), zst.len() as i64, now(), ch.word_count, chapter_id],
        )?;
        Ok(())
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
            let _ = std::fs::remove_file(self.path(&rel)); // already gone is fine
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
