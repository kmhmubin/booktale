//! Local books' details (fetched from a provider or typed by hand). The first change saves what the file itself
//! said in `local_meta`, so "Reset to file info" and removing the book can put it back.

use std::fs;

use rusqlite::{OptionalExtension, params};

use crate::storage::{Result, Store, now};

/// What to write to a local book. `None` keeps the current value; `cover` is the image bytes and an extension.
pub struct LocalMetaApply {
    pub title: Option<String>,
    pub author: Option<String>,
    pub synopsis: Option<String>,
    pub tags: Option<Vec<String>>,
    pub cover: Option<(Vec<u8>, String)>,
    pub provider: String,
    pub provider_id: String,
}

#[derive(Debug, Clone, PartialEq)]
pub struct LocalDetails {
    pub title: String,
    pub author: Option<String>,
    pub synopsis: Option<String>,
    pub tags: Vec<String>,
    pub cover_rel_path: Option<String>,
}

impl Store {
    pub fn is_local(&self, book_id: i64) -> Result<bool> {
        Ok(self
            .conn
            .query_row("SELECT book_key LIKE 'local:%' FROM books WHERE id = ?1", [book_id], |r| r.get(0))
            .optional()?
            .unwrap_or(false))
    }

    /// Keep the file's own details the first time they change; later changes never overwrite them.
    pub(crate) fn save_originals(&self, book_id: i64) -> Result<()> {
        if !self.is_local(book_id)? {
            return Ok(());
        }
        self.conn.execute(
            "INSERT OR IGNORE INTO local_meta(book_id, title, author, synopsis, tags, cover_rel_path)
             SELECT b.id, b.title, b.author, b.synopsis, coalesce(m.genres, '[]'), b.cover_rel_path
             FROM books b LEFT JOIN novel_meta m ON m.book_id = b.id WHERE b.id = ?1",
            [book_id],
        )?;
        Ok(())
    }

    /// EPUBs added before the app read genres from them: `(book, file)`. Yours to clear, so not one you edited.
    pub fn epubs_without_genres(&self) -> Result<Vec<(i64, std::path::PathBuf)>> {
        let mut st = self.conn.prepare(
            "SELECT b.id, b.file_rel_path FROM books b LEFT JOIN novel_meta m ON m.book_id = b.id
             WHERE m.book_id IS NULL AND b.edited = 0 AND b.file_rel_path LIKE '%.epub'",
        )?;
        let rows = st.query_map([], |r| Ok((r.get(0)?, self.path(&r.get::<_, String>(1)?))))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// The genres a book's file names, unless the book has some already. None is kept too: a file is read once.
    pub fn set_file_genres(&self, book_id: i64, genres: &[String]) -> Result<()> {
        self.conn.execute(
            "INSERT OR IGNORE INTO novel_meta(book_id, genres, fetched_at) VALUES (?1, ?2, 0)",
            params![book_id, serde_json::to_string(genres)?],
        )?;
        Ok(())
    }

    pub fn has_local_originals(&self, book_id: i64) -> Result<bool> {
        Ok(self.conn.query_row("SELECT count(*) FROM local_meta WHERE book_id = ?1", [book_id], |r| r.get::<_, i64>(0))? > 0)
    }

    pub fn local_details(&self, book_id: i64) -> Result<LocalDetails> {
        Ok(self.conn.query_row(
            "SELECT b.title, b.author, b.synopsis, coalesce(m.genres, '[]'), b.cover_rel_path
             FROM books b LEFT JOIN novel_meta m ON m.book_id = b.id WHERE b.id = ?1",
            [book_id],
            |r| {
                Ok(LocalDetails {
                    title: r.get(0)?,
                    author: r.get(1)?,
                    synopsis: r.get(2)?,
                    tags: serde_json::from_str(&r.get::<_, String>(3)?).unwrap_or_default(),
                    cover_rel_path: r.get(4)?,
                })
            },
        )?)
    }

    /// Write the chosen fields (same trimming as `edit_book`, which saves the originals first).
    // ponytail: text, cover and provider are three writes, not one transaction; a crash between them leaves a
    // half-applied book that Reset still undoes.
    pub fn apply_local_meta(&self, book_id: i64, a: &LocalMetaApply) -> Result<()> {
        let cur = self.local_details(book_id)?;
        self.edit_book(
            book_id,
            a.title.as_deref().unwrap_or(&cur.title),
            a.author.as_deref().or(cur.author.as_deref()),
            a.synopsis.as_deref().or(cur.synopsis.as_deref()),
            a.tags.as_deref().unwrap_or(&cur.tags),
        )?;
        if let Some((bytes, ext)) = &a.cover {
            self.set_user_cover(book_id, bytes, ext)?;
        }
        self.conn.execute(
            "UPDATE local_meta SET provider = ?2, provider_id = ?3, fetched_at = ?4 WHERE book_id = ?1",
            params![book_id, a.provider, a.provider_id, now()],
        )?;
        Ok(())
    }

    /// Put the file's own details back and drop what was fetched or typed.
    pub fn reset_local_meta(&self, book_id: i64) -> Result<()> {
        let orig = self
            .conn
            .query_row(
                "SELECT title, author, synopsis, tags, cover_rel_path FROM local_meta WHERE book_id = ?1",
                [book_id],
                |r| Ok((r.get::<_, String>(0)?, r.get::<_, Option<String>>(1)?, r.get::<_, Option<String>>(2)?,
                        r.get::<_, String>(3)?, r.get::<_, Option<String>>(4)?)),
            )
            .optional()?;
        let Some((title, author, synopsis, tags, cover)) = orig else { return Ok(()) };
        let tx = self.conn.unchecked_transaction()?;
        tx.execute(
            "UPDATE books SET title = ?2, author = ?3, synopsis = ?4, cover_rel_path = ?5, edited = 0, updated_at = ?6
             WHERE id = ?1",
            params![book_id, title, author, synopsis, cover, now()],
        )?;
        tx.execute(
            "INSERT INTO novel_meta(book_id, genres, fetched_at) VALUES (?1, ?2, 0)
             ON CONFLICT(book_id) DO UPDATE SET genres = excluded.genres",
            params![book_id, tags],
        )?;
        tx.execute("DELETE FROM local_meta WHERE book_id = ?1", [book_id])?;
        tx.commit()?;
        let prefix = format!("{book_id}-");
        if let Ok(dir) = fs::read_dir(self.path("covers")) {
            for f in dir.flatten() {
                let name = f.file_name().to_string_lossy().into_owned();
                if name.starts_with(&prefix) && cover.as_deref() != Some(&format!("covers/{name}")) {
                    let _ = fs::remove_file(f.path());
                }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::remote::RemoteNovel;

    const NOVEL: &str = "Chapter 1\n\nThe quick brown fox jumps.\n\nChapter 2\n\nThe end.";

    fn setup() -> (tempfile::TempDir, Store, i64) {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path().join("data")).unwrap();
        let id = store.import_bytes("my_novel.txt", NOVEL.as_bytes()).unwrap();
        (dir, store, id)
    }

    fn apply(title: Option<&str>) -> LocalMetaApply {
        LocalMetaApply {
            title: title.map(Into::into),
            author: None,
            synopsis: None,
            tags: None,
            cover: None,
            provider: "openlibrary".into(),
            provider_id: "OL1W".into(),
        }
    }

    fn covers(s: &Store, id: i64) -> usize {
        fs::read_dir(s.path("covers")).map_or(0, |d| {
            d.flatten().filter(|f| f.file_name().to_string_lossy().starts_with(&format!("{id}-"))).count()
        })
    }

    #[test]
    fn apply_then_reset_restores_file_details() {
        let (_d, s, id) = setup();
        let a = LocalMetaApply {
            title: Some("Real Title".into()),
            author: Some("A. Writer".into()),
            synopsis: Some("Blurb".into()),
            tags: Some(vec!["Fantasy".into()]),
            cover: Some((vec![1, 2, 3], "jpg".into())),
            ..apply(None)
        };
        s.apply_local_meta(id, &a).unwrap();
        let d = s.local_details(id).unwrap();
        assert_eq!((d.title.as_str(), d.author.as_deref(), d.synopsis.as_deref()), ("Real Title", Some("A. Writer"), Some("Blurb")));
        assert_eq!(d.tags, ["Fantasy"]);
        assert!(d.cover_rel_path.is_some() && covers(&s, id) == 1);
        assert!(s.book_edited(id).unwrap() && s.has_local_originals(id).unwrap());

        s.reset_local_meta(id).unwrap();
        let d = s.local_details(id).unwrap();
        assert_eq!((d.title.as_str(), d.author, d.synopsis, d.cover_rel_path), ("my novel", None, None, None));
        assert!(d.tags.is_empty());
        assert!(!s.book_edited(id).unwrap() && !s.has_local_originals(id).unwrap());
        assert_eq!(covers(&s, id), 0);
    }

    #[test]
    fn removal_purge_wipes_fetched_details() {
        let (_d, s, id) = setup();
        s.apply_local_meta(id, &apply(Some("Fetched"))).unwrap();
        s.remove_books(&[id]).unwrap();
        s.purge_removed().unwrap();
        assert_eq!(s.local_details(id).unwrap().title, "my novel");
        assert!(!s.has_local_originals(id).unwrap());
    }

    #[test]
    fn purge_resets_removed_book_without_file() {
        let (_d, s, id) = setup();
        s.apply_local_meta(id, &apply(Some("Fetched"))).unwrap();
        s.remove_books(&[id]).unwrap();
        s.purge_removed().unwrap();
        s.restore_books(&[id]).unwrap();
        s.apply_local_meta(id, &apply(Some("Again"))).unwrap();
        s.remove_books(&[id]).unwrap();
        s.purge_removed().unwrap();
        assert_eq!(s.local_details(id).unwrap().title, "my novel");
        assert!(!s.has_local_originals(id).unwrap());
    }

    #[test]
    fn reimport_before_purge_shows_file_details() {
        let (_d, mut s, id) = setup();
        s.apply_local_meta(id, &apply(Some("Fetched"))).unwrap();
        s.remove_books(&[id]).unwrap();
        assert_eq!(s.import_bytes("my_novel.txt", NOVEL.as_bytes()).unwrap(), id);
        assert_eq!(s.local_details(id).unwrap().title, "my novel");
        assert!(!s.has_local_originals(id).unwrap());
    }

    #[test]
    fn undo_keeps_fetched_details() {
        let (_d, s, id) = setup();
        s.apply_local_meta(id, &apply(Some("Fetched"))).unwrap();
        s.remove_books(&[id]).unwrap();
        s.restore_books(&[id]).unwrap();
        assert_eq!(s.local_details(id).unwrap().title, "Fetched");
    }

    #[test]
    fn second_apply_keeps_first_originals() {
        let (_d, s, id) = setup();
        s.apply_local_meta(id, &apply(Some("First"))).unwrap();
        s.apply_local_meta(id, &apply(Some("Second"))).unwrap();
        assert_eq!(s.local_details(id).unwrap().title, "Second");
        s.reset_local_meta(id).unwrap();
        assert_eq!(s.local_details(id).unwrap().title, "my novel");
    }

    #[test]
    fn manual_edit_is_resettable_on_local_books_only() {
        let (_d, s, id) = setup();
        s.edit_book(id, "Typed", None, None, &[]).unwrap();
        assert!(s.has_local_originals(id).unwrap());
        s.reset_local_meta(id).unwrap();
        assert_eq!(s.local_details(id).unwrap().title, "my novel");

        let online = s
            .save_remote(&RemoteNovel {
                source_id: "rr".into(),
                url: "u1".into(),
                title: "Novel u1".into(),
                author: None,
                synopsis: None,
                cover_url: None,
                chapters: (0..5).map(|i| (format!("Ch {i}"), format!("u1/{i}"))).collect(),
            })
            .unwrap();
        s.edit_book(online, "Typed", None, None, &[]).unwrap();
        assert!(!s.has_local_originals(online).unwrap());
    }

    #[test]
    fn apply_none_fields_keep_current() {
        let (_d, s, id) = setup();
        s.apply_local_meta(id, &LocalMetaApply { author: Some("X".into()), ..apply(None) }).unwrap();
        let d = s.local_details(id).unwrap();
        assert_eq!((d.title.as_str(), d.author.as_deref()), ("my novel", Some("X")));
    }

    #[test]
    fn an_epub_brings_its_genres() {
        let dir = tempfile::tempdir().unwrap();
        let mut s = Store::open(dir.path()).unwrap();
        let file = |subjects: &[&str]| {
            let subjects: String = subjects.iter().map(|t| format!("<dc:subject>{t}</dc:subject>")).collect();
            let opf = format!(
                r#"<package version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>T</dc:title>{subjects}</metadata>
                <manifest><item id="c" href="c.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c"/></spine></package>"#
            );
            crate::formats::epub_tests::epub(&[("content.opf", opf.as_bytes()), ("c.xhtml", b"<html><body><p>Words.</p></body></html>")])
        };
        let id = s.import_bytes("a.epub", &file(&["Fiction", "Fantasy", "General", "Action &amp; Adventure", "fantasy"])).unwrap();
        assert_eq!(s.local_details(id).unwrap().tags, ["Fantasy", "Action & Adventure"]);
        let b = s.import_bytes("b.epub", &file(&["FICTION / Science Fiction / Space Opera", "Magic, Dragons"])).unwrap();
        assert_eq!(s.local_details(b).unwrap().tags, ["Science Fiction", "Space Opera", "Magic", "Dragons"]);

        // Books added before the app read genres get them once.
        s.conn.execute("DELETE FROM novel_meta", []).unwrap();
        s.edit_book(b, "Mine", None, None, &[]).unwrap();
        s.import_bytes("c.txt", b"Chapter 1\n\nWords.").unwrap();
        let old = s.epubs_without_genres().unwrap();
        assert_eq!(old.iter().map(|o| o.0).collect::<Vec<_>>(), [id], "not a TXT, nor one whose tags you cleared");
        s.set_file_genres(id, &crate::formats::epub_genres(std::fs::File::open(&old[0].1).unwrap())).unwrap();
        assert_eq!(s.local_details(id).unwrap().tags, ["Fantasy", "Action & Adventure"]);
        assert!(s.epubs_without_genres().unwrap().is_empty());
        let c = s.import_bytes("d.epub", &file(&[])).unwrap();
        assert!(s.local_details(c).unwrap().tags.is_empty());
        assert!(s.epubs_without_genres().unwrap().is_empty(), "looked at once, not on every start");
    }
}
