//! Move to New Source (Figma 2.11–2.14): carry a novel's place and everything the user added over to the same
//! novel saved from another source.

use rusqlite::params;

use crate::storage::{Result, Store, now};

/// What [Store::move_book] carried over.
#[derive(Debug, Clone, PartialEq)]
pub struct Moved {
    /// Downloaded chapters queued again on the new source.
    pub queued: u32,
    /// Chapter the reader continues at (0-based), if the old one had a place.
    pub continue_at: Option<u32>,
}

/// Move Options (Figma 1.45b) › Bring along and After moving.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MoveOptions {
    /// Read and bookmarked chapters, and the place in the book.
    pub progress: bool,
    pub shelves: bool,
    /// Highlights, notes and bookmarks.
    pub notes: bool,
    /// A cover the user picked (Choose a Photo, 2.42).
    pub cover: bool,
    /// Tracker links (2.24): the new copy keeps updating the same lists.
    pub tracking: bool,
    /// Drop the downloads instead of downloading them again from the new source.
    pub delete_old: bool,
}

impl Default for MoveOptions {
    fn default() -> Self {
        Self { progress: true, shelves: true, notes: true, cover: true, tracking: true, delete_old: false }
    }
}

impl Store {
    /// Library novels' tags (novel genres), most used first: (tag, book ids). Same tag in any case counts once.
    pub fn library_tags(&self) -> Result<Vec<(String, Vec<i64>)>> {
        let rows: Vec<(i64, String)> = {
            let mut st = self.conn.prepare(
                "SELECT m.book_id, m.genres FROM novel_meta m JOIN books b ON b.id = m.book_id
                 WHERE b.in_library = 1 AND b.deleted_at IS NULL AND b.hidden_at IS NULL",
            )?;
            st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?
        };
        let mut tags: Vec<(String, Vec<i64>)> = Vec::new();
        for (id, json) in rows {
            for g in serde_json::from_str::<Vec<String>>(&json).unwrap_or_default() {
                match tags.iter_mut().find(|(t, _)| t.eq_ignore_ascii_case(&g)) {
                    Some((_, ids)) => ids.push(id),
                    None => tags.push((g, vec![id])),
                }
            }
        }
        tags.sort_by(|a, b| b.1.len().cmp(&a.1.len()).then_with(|| a.0.cmp(&b.0)));
        Ok(tags)
    }

    /// A library novel from another source with the same title (case and spaces ignored): (id, source, url).
    pub fn library_title_match(&self, title: &str, source_id: &str) -> Result<Option<(i64, String, String)>> {
        use rusqlite::OptionalExtension;
        Ok(self
            .conn
            .query_row(
                "SELECT id, source_id, remote_id FROM books
                 WHERE in_library = 1 AND deleted_at IS NULL AND source_id IS NOT NULL AND source_id != ?2
                   AND remote_id IS NOT NULL AND lower(trim(title)) = lower(trim(?1))
                 ORDER BY last_read_at DESC LIMIT 1",
                params![title, source_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()?)
    }

    /// Move `from` onto `to` (already saved with its chapter list): library state, shelves, place, read and
    /// bookmarked chapters, highlights, bookmarks, reading time, novel settings. Chapters are matched by the
    /// number in their title, or by position where a title has none. The chapters `from` had downloaded are
    /// queued on `to` (unless [MoveOptions::delete_old]); `from` leaves the library and its text is deleted.
    pub fn move_book(&self, from: i64, to: i64) -> Result<Moved> {
        self.move_book_with(from, to, MoveOptions::default())
    }

    /// [Store::move_book], bringing along only what `opt` says.
    pub fn move_book_with(&self, from: i64, to: i64, opt: MoveOptions) -> Result<Moved> {
        if from == to {
            return Ok(Moved { queued: 0, continue_at: None });
        }
        let old = self.chapters(from)?;
        let new = self.chapters(to)?;
        let pairs = match_chapters(
            &old.iter().map(|c| c.title.as_str()).collect::<Vec<_>>(),
            &new.iter().map(|c| c.title.as_str()).collect::<Vec<_>>(),
        );
        let map = |id: i64| -> Option<i64> {
            let i = old.iter().position(|c| c.id == id)?;
            pairs[i].map(|j| new[j].id)
        };
        let tx = self.conn.unchecked_transaction()?;
        tx.execute(
            "UPDATE books SET (in_library, hidden_at, added_at, last_read_at) =
                (SELECT in_library, hidden_at, added_at, last_read_at FROM books WHERE id = ?1),
                updated_at = ?3
             WHERE id = ?2",
            params![from, to, now()],
        )?;
        tx.execute("UPDATE books SET in_library = 0, hidden_at = NULL, updated_at = ?2 WHERE id = ?1", params![from, now()])?;
        if opt.shelves {
            tx.execute(
                "INSERT OR IGNORE INTO book_shelves(book_id, shelf_id, added_at) SELECT ?2, shelf_id, added_at FROM book_shelves WHERE book_id = ?1",
                params![from, to],
            )?;
        }
        tx.execute("DELETE FROM book_shelves WHERE book_id = ?1", [from])?;
        // The old copy's link wins over one the new copy already had for the same service (Komikku: ON CONFLICT
        // REPLACE), so the place on the list isn't lost; either way `from` keeps none, so nothing syncs twice.
        if opt.tracking {
            tx.execute(
                "INSERT OR REPLACE INTO book_tracks(book_id, service, remote_id, entry_id, title, url, status, chapter,
                     total, score, started, finished, private, dirty, not_before, synced_at, problem, undo)
                 SELECT ?2, service, remote_id, entry_id, title, url, status, chapter,
                     total, score, started, finished, private, dirty, not_before, synced_at, problem, undo
                 FROM book_tracks WHERE book_id = ?1",
                params![from, to],
            )?;
        }
        tx.execute("DELETE FROM book_tracks WHERE book_id = ?1", [from])?;

        for (i, c) in old.iter().enumerate() {
            let Some(n) = pairs[i].map(|j| &new[j]) else { continue };
            tx.execute(
                "UPDATE chapters SET is_read = ?2, bookmarked = ?3, read_at = (SELECT read_at FROM chapters WHERE id = ?4)
                 WHERE id = ?1",
                params![n.id, opt.progress && c.is_read, opt.notes && c.bookmarked, c.id],
            )?;
        }

        // The place: same position, same paragraph.
        let place: Option<(i64, u32, u32, u32, f64, i64)> = tx
            .query_row(
                "SELECT chapter_id, furthest_chapter_index, paragraph_index, char_offset, fraction, updated_at
                 FROM reading_progress WHERE book_id = ?1",
                [from],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?)),
            )
            .ok();
        let mut continue_at = None;
        if opt.progress
            && let Some((ch, furthest, para, off, frac, at)) = place
            && let Some(n) = map(ch)
        {
            tx.execute(
                "INSERT OR REPLACE INTO reading_progress(book_id, chapter_id, furthest_chapter_index, paragraph_index,
                    char_offset, fraction, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
                params![to, n, furthest.min(new.len().saturating_sub(1) as u32), para, off, frac, at],
            )?;
            continue_at = new.iter().position(|c| c.id == n).map(|i| i as u32);
        }

        // Highlights, notes and bookmarks follow their chapter; ones past the new list's end stay behind.
        for table in if opt.notes { &["marks", "bookmarks"][..] } else { &[] } {
            let rows: Vec<(i64, i64)> = {
                let mut st = tx.prepare(&format!("SELECT id, chapter_id FROM {table} WHERE book_id = ?1"))?;
                st.query_map([from], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?
            };
            for (id, ch) in rows {
                if let Some(n) = map(ch) {
                    tx.execute(&format!("UPDATE {table} SET book_id = ?2, chapter_id = ?3 WHERE id = ?1"), params![id, to, n])?;
                }
            }
        }

        // Statistics stay with the novel.
        tx.execute(
            "INSERT INTO reading_time(src, day, hour, book_id, seconds)
             SELECT src, day, hour, ?2, seconds FROM reading_time WHERE book_id = ?1
             ON CONFLICT(src, day, hour, book_id) DO UPDATE SET seconds = seconds + excluded.seconds",
            params![from, to],
        )?;
        tx.execute("DELETE FROM reading_time WHERE book_id = ?1", [from])?;
        let reads: Vec<(i64, String)> = {
            let mut st = tx.prepare("SELECT chapter_id, day FROM chapter_reads WHERE book_id = ?1")?;
            st.query_map([from], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?
        };
        for (ch, day) in reads {
            if let Some(n) = map(ch) {
                tx.execute("INSERT OR IGNORE INTO chapter_reads(chapter_id, book_id, day) VALUES (?1, ?2, ?3)", params![n, to, day])?;
            }
        }
        tx.execute("DELETE FROM chapter_reads WHERE book_id = ?1", [from])?;
        tx.execute("DELETE FROM downloads WHERE book_id = ?1", [from])?;
        tx.commit()?;

        // A picked cover (covers/<id>-<time>.<ext>) comes along as a copy; the source's own cover doesn't.
        if opt.cover
            && let Some(rel) = self.book(from)?.and_then(|b| b.cover_rel_path)
            && rel.starts_with(&format!("covers/{from}-"))
            && let Ok(bytes) = std::fs::read(self.path(&rel))
        {
            let ext = rel.rsplit('.').next().unwrap_or("jpg");
            self.set_user_cover(to, &bytes, ext)?;
        }

        // Novel Settings and the per-novel notify choice.
        let prefs = self.novel_prefs(from)?;
        self.set_novel_prefs(to, &prefs)?;
        let rules = self.novel_rules(from)?;
        if !rules.is_empty() {
            self.set_novel_rules(to, &rules)?;
        }
        let mut up = self.update_prefs()?;
        if up.muted.contains(&from) {
            up.muted.retain(|&b| b != from);
            up.muted.push(to);
            self.set_update_prefs(&up)?;
        }

        // Downloads come again from the new source; the old text goes.
        let had: Vec<usize> = old.iter().enumerate().filter(|(_, c)| c.downloaded).map(|(i, _)| i).collect();
        let want: Vec<i64> =
            had.iter().filter_map(|&i| pairs[i].map(|j| &new[j])).filter(|c| !c.downloaded).map(|c| c.id).collect();
        let queued = if opt.delete_old { 0 } else { self.enqueue_downloads(&want)? };
        let old_ids: Vec<i64> = old.iter().filter(|c| c.downloaded).map(|c| c.id).collect();
        self.delete_chapter_text(&old_ids)?;
        Ok(Moved { queued, continue_at })
    }
}

/// The chapter number in a title: after "Chapter", "Ch.", "Episode" or "Ep.", or leading the title
/// ("12 - Title", "12.5"). None for titles like "Prologue".
fn title_number(title: &str) -> Option<f64> {
    let low = title.to_lowercase();
    let after = ["chapter", "ch.", "ch ", "episode", "ep.", "ep "]
        .iter()
        .find_map(|k| low.find(k).map(|i| &low[i + k.len()..]))
        .unwrap_or(&low)
        .trim_start_matches([' ', '#', ':', '-']);
    let end = after.find(|c: char| !(c.is_ascii_digit() || c == '.')).unwrap_or(after.len());
    after[..end].trim_end_matches('.').parse().ok()
}

/// For each old chapter, the new chapter it becomes. By title number when both lists number their chapters
/// uniquely (so a source that skips or splits chapters doesn't shift everything after); else by position.
fn match_chapters(old: &[&str], new: &[&str]) -> Vec<Option<usize>> {
    let numbers = |titles: &[&str]| -> Option<std::collections::HashMap<u64, usize>> {
        let mut m = std::collections::HashMap::new();
        for (i, t) in titles.iter().enumerate() {
            if let Some(n) = title_number(t)
                && m.insert(n.to_bits(), i).is_some()
            {
                return None; // repeats (volumes restart at 1): numbers can't be trusted
            }
        }
        Some(m)
    };
    let by_number = numbers(old).zip(numbers(new)).filter(|(o, n)| !o.is_empty() && !n.is_empty());
    (0..old.len())
        .map(|i| match &by_number {
            Some((_, new_n)) => match title_number(old[i]) {
                Some(n) => new_n.get(&n.to_bits()).copied(),
                None => (i < new.len()).then_some(i),
            },
            None => (i < new.len()).then_some(i),
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use crate::remote::RemoteNovel;
    use crate::settings::NovelPrefs;
    use crate::storage::Store;

    fn novel(store: &Store, source: &str, n: usize) -> i64 {
        store
            .save_remote(&RemoteNovel {
                source_id: source.into(),
                url: format!("https://{source}.example/n"),
                title: "N".into(),
                author: None,
                synopsis: None,
                cover_url: None,
                chapters: (1..=n).map(|i| (format!("Chapter {i}"), format!("https://{source}.example/n/{i}"))).collect(),
            })
            .unwrap()
    }

    #[test]
    fn chapters_match_by_number() {
        use super::{match_chapters, title_number};
        assert_eq!(title_number("Chapter 12: Raid"), Some(12.0));
        assert_eq!(title_number("Ch. 7.5 - Extra"), Some(7.5));
        assert_eq!(title_number("3 - The Strings of Fate"), Some(3.0));
        assert_eq!(title_number("Prologue"), None);
        // The new source skips chapter 2: 3 still lands on 3.
        let old = ["Prologue", "Chapter 1", "Chapter 2", "Chapter 3"];
        let new = ["Prologue", "Chapter 1", "Chapter 3"];
        assert_eq!(match_chapters(&old, &new), [Some(0), Some(1), None, Some(2)]);
        // Repeated numbers (volumes) fall back to position.
        let vols = ["Chapter 1", "Chapter 2", "Chapter 1"];
        assert_eq!(match_chapters(&vols, &new), [Some(0), Some(1), Some(2)]);
    }

    #[test]
    fn move_carries_place_marks_shelves_and_downloads() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let a = novel(&store, "a", 4);
        let b = novel(&store, "b", 3);
        let ac = store.chapters(a).unwrap();
        store.restore_books(&[a]).unwrap();
        let shelf = store.create_shelf("Webnovels").unwrap();
        store.set_book_shelves(a, &[shelf]).unwrap();
        store.set_chapters_read(&[ac[0].id], true).unwrap();
        store.set_chapters_bookmarked(&[ac[1].id], true).unwrap();
        store.save_chapter_text(ac[1].id, vec![(false, "x".into())]).unwrap();
        store.save_progress(a, ac[1].id, 3, 0, 0.5).unwrap();
        store.set_novel_prefs(a, &NovelPrefs { numbers_only: true, ..Default::default() }).unwrap();
        let rule = crate::replace::Rule { find: "Lin".into(), replace: "Rin".into() };
        store.set_novel_rules(a, std::slice::from_ref(&rule)).unwrap();

        store.edit_book(a, "N", None, None, &["Fantasy".into(), "System".into()]).unwrap();
        assert_eq!(store.library_tags().unwrap()[0], ("Fantasy".into(), vec![a]));
        assert_eq!(store.library_title_match(" n ", "b").unwrap().map(|m| m.0), Some(a));
        assert_eq!(store.library_title_match("N", "a").unwrap(), None, "same source is not another copy");
        let moved = store.move_book(a, b).unwrap();
        assert_eq!((moved.queued, moved.continue_at), (1, Some(1)));
        let bc = store.chapters(b).unwrap();
        assert_eq!([bc[0].is_read, bc[1].bookmarked, bc[1].downloaded], [true, true, false]);
        assert_eq!(store.book_shelf_ids(b).unwrap(), [shelf]);
        assert!(store.book_shelf_ids(a).unwrap().is_empty());
        assert_eq!(store.progress(b).unwrap().unwrap().chapter_id, bc[1].id);
        assert!(store.novel_prefs(b).unwrap().numbers_only);
        assert_eq!(store.novel_rules(b).unwrap(), [rule]);
        let lib: Vec<i64> = store.books(crate::library::Visibility::ExcludeHidden, None).unwrap().iter().map(|x| x.id).collect();
        assert_eq!(lib, [b]);
        assert!(!store.chapters(a).unwrap()[1].downloaded, "old text deleted");
        assert_eq!(store.download_queue().unwrap()[0].book_id, b);
    }

    #[test]
    fn move_carries_tracker_links() {
        use crate::trackers::{Status, Track};
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let (a, b) = (novel(&store, "a", 3), novel(&store, "b", 3));
        store.restore_books(&[a]).unwrap();
        let t = |service: &str, remote: &str, chapter: f64| Track {
            service: service.into(),
            remote_id: remote.into(),
            status: Status::Reading,
            chapter,
            ..Default::default()
        };
        store.put_book_track(a, &t("anilist", "1", 2.0), false, 0).unwrap();
        store.put_book_track(a, &t("myanimelist", "7", 2.0), true, 0).unwrap();
        // The new copy was already linked (say, opened and tracked before): the old link replaces it.
        store.put_book_track(b, &t("anilist", "99", 0.0), false, 0).unwrap();
        store.move_book(a, b).unwrap();
        let got: Vec<_> = store.book_tracks(b).unwrap().into_iter().map(|x| (x.track.service, x.track.remote_id, x.track.chapter, x.dirty)).collect();
        assert_eq!(got, [("anilist".into(), "1".into(), 2.0, false), ("myanimelist".into(), "7".into(), 2.0, true)]);
        assert!(store.book_tracks(a).unwrap().is_empty(), "no orphan left on the old copy");
    }

    #[test]
    fn move_options_leave_things_behind() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let (a, b) = (novel(&store, "a", 2), novel(&store, "b", 2));
        store.restore_books(&[a]).unwrap();
        let ac = store.chapters(a).unwrap();
        let shelf = store.create_shelf("Webnovels").unwrap();
        store.set_book_shelves(a, &[shelf]).unwrap();
        store.set_chapters_read(&[ac[0].id], true).unwrap();
        store.save_chapter_text(ac[1].id, vec![(false, "x".into())]).unwrap();
        store.save_progress(a, ac[1].id, 3, 0, 0.5).unwrap();
        store.set_user_cover(a, b"img", "png").unwrap();
        let opt = super::MoveOptions { progress: false, shelves: false, notes: false, cover: true, tracking: false, delete_old: true };
        let moved = store.move_book_with(a, b, opt).unwrap();
        assert_eq!((moved.queued, moved.continue_at), (0, None));
        assert!(!store.chapters(b).unwrap()[0].is_read);
        assert!(store.book_shelf_ids(b).unwrap().is_empty());
        let cover = store.book(b).unwrap().unwrap().cover_rel_path.unwrap();
        assert_eq!(std::fs::read(store.path(&cover)).unwrap(), b"img", "picked cover copied");
    }
}
