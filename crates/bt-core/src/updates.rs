//! Update checks and the Recent tab (spec §9.8, Figma 4.1, 4.19). Fetching is the caller's job; this is the
//! bookkeeping: which novels to check, which chapters are new, and what Recent > New and History list.

use std::collections::HashSet;

use rusqlite::params;

use crate::settings::UpdatePrefs;
use crate::storage::{Result, Store, now};

/// A library novel from a source, to check for new chapters.
#[derive(Debug, Clone, PartialEq)]
pub struct UpdateTarget {
    pub book_id: i64,
    pub source_id: String,
    pub url: String,
    pub title: String,
    /// Chapters on the device now.
    pub total_chapters: u32,
}

/// A chapter a check found (Recent > New).
#[derive(Debug, Clone, PartialEq)]
pub struct NewChapter {
    pub chapter_id: i64,
    pub book_id: i64,
    pub chapter_index: u32,
    pub title: String,
    pub first_seen_at: i64,
    pub is_read: bool,
    pub downloaded: bool,
    pub bookmarked: bool,
    pub url: Option<String>,
    /// Its row in the download queue: queued, done or failed (Figma 4.18).
    pub download: Option<String>,
}

/// A novel whose last update check failed (Update Problems, Figma 4.31).
#[derive(Debug, Clone, PartialEq)]
pub struct UpdateProblem {
    pub book_id: i64,
    /// The failure kind, as the app names it (e.g. "notResponding").
    pub problem: String,
    /// Page to verify in a browser, for site checks.
    pub url: Option<String>,
    /// When it started failing this way (unix s).
    pub since: i64,
}

/// The last place read in a book (Recent > History).
#[derive(Debug, Clone, PartialEq)]
pub struct HistoryEntry {
    pub book_id: i64,
    pub chapter_id: i64,
    pub chapter_index: u32,
    pub chapter_title: String,
    pub is_read: bool,
    /// How far into that chapter, 0–1.
    pub fraction: f64,
    pub read_at: i64,
}

const SHOWN: &str = "b.in_library = 1 AND b.hidden_at IS NULL AND b.deleted_at IS NULL";

impl Store {
    /// Library novels from sources that Update Settings lets through (hidden ones too: their chapters are
    /// found, never shown), and how many library novels from sources there are in all.
    pub fn update_targets(&self, prefs: &UpdatePrefs) -> Result<(Vec<UpdateTarget>, u32)> {
        const ONLINE: &str =
            "in_library = 1 AND deleted_at IS NULL AND source_id IS NOT NULL AND remote_id IS NOT NULL";
        let total: u32 = self.conn.query_row(&format!("SELECT count(*) FROM books WHERE {ONLINE}"), [], |r| r.get(0))?;
        let mut st = self.conn.prepare(&format!(
            "SELECT id, source_id, remote_id, title, total_chapters FROM books b
             WHERE {ONLINE}
               AND (?1 IS NULL OR EXISTS(SELECT 1 FROM book_shelves s WHERE s.book_id = b.id AND s.shelf_id = ?1))
               AND NOT (?2 AND EXISTS(SELECT 1 FROM novel_meta m WHERE m.book_id = b.id AND lower(m.status) LIKE 'complete%'))
               AND NOT (?3 AND NOT EXISTS(SELECT 1 FROM reading_progress p WHERE p.book_id = b.id))
             ORDER BY title COLLATE NOCASE"
        ))?;
        let rows = st.query_map(params![prefs.shelf, prefs.skip_completed, prefs.skip_unstarted], |r| {
            Ok(UpdateTarget {
                book_id: r.get(0)?,
                source_id: r.get(1)?,
                url: r.get(2)?,
                title: r.get(3)?,
                total_chapters: r.get(4)?,
            })
        })?;
        let mut out: Vec<UpdateTarget> = rows.collect::<rusqlite::Result<_>>()?;
        // Novel Settings › Check for new chapters off (2.51).
        out.retain(|t| self.novel_prefs(t.book_id).map_or(true, |p| !p.skip_updates));
        Ok((out, total))
    }

    /// Every library novel from a source: (id, title).
    pub fn online_books(&self) -> Result<Vec<(i64, String)>> {
        let mut st = self.conn.prepare(
            "SELECT id, title FROM books WHERE in_library = 1 AND deleted_at IS NULL AND source_id IS NOT NULL
               AND remote_id IS NOT NULL ORDER BY title COLLATE NOCASE",
        )?;
        let rows = st.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// After a check saved the whole chapter list: chapters past the last check's count are new (stamped now).
    /// The first check only sets the baseline. Returns how many are new.
    pub fn mark_new_chapters(&self, book_id: i64) -> Result<u32> {
        let tx = self.conn.unchecked_transaction()?;
        let synced: Option<i64> = tx.query_row("SELECT chapters_synced FROM books WHERE id = ?1", [book_id], |r| r.get(0))?;
        let new = match synced {
            Some(n) => tx.execute(
                "UPDATE chapters SET first_seen_at = ?3 WHERE book_id = ?1 AND chapter_index >= ?2 AND first_seen_at IS NULL",
                params![book_id, n, now()],
            )?,
            None => 0,
        };
        tx.execute("UPDATE books SET chapters_synced = total_chapters WHERE id = ?1", [book_id])?;
        tx.commit()?;
        Ok(new as u32)
    }

    /// Chapters found by checks since `since` (unix s), newest first, for library novels that are not hidden.
    pub fn new_chapters(&self, since: i64) -> Result<Vec<NewChapter>> {
        let mut st = self.conn.prepare(&format!(
            "SELECT c.id, c.book_id, c.chapter_index, c.title, c.first_seen_at, c.is_read,
                    c.content_rel_path IS NOT NULL, c.bookmarked, c.remote_url,
                    (SELECT state FROM downloads d WHERE d.chapter_id = c.id)
             FROM chapters c JOIN books b ON b.id = c.book_id
             WHERE c.first_seen_at >= ?1 AND c.first_seen_at > COALESCE(b.recent_hidden_at, 0) AND {SHOWN}
             ORDER BY c.first_seen_at DESC, c.book_id, c.chapter_index"
        ))?;
        let rows = st.query_map([since], |r| {
            Ok(NewChapter {
                chapter_id: r.get(0)?,
                book_id: r.get(1)?,
                chapter_index: r.get(2)?,
                title: r.get(3)?,
                first_seen_at: r.get(4)?,
                is_read: r.get(5)?,
                downloaded: r.get(6)?,
                bookmarked: r.get(7)?,
                url: r.get(8)?,
                download: r.get(9)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Record a failed check. `since` stays put while the novel keeps failing the same way.
    pub fn set_update_problem(&self, book_id: i64, problem: &str, url: Option<&str>) -> Result<()> {
        self.conn.execute(
            "INSERT INTO update_problems(book_id, problem, url, since) VALUES(?1, ?2, ?3, ?4)
             ON CONFLICT(book_id) DO UPDATE SET url = excluded.url,
                 since = CASE WHEN problem = excluded.problem THEN since ELSE excluded.since END,
                 problem = excluded.problem",
            params![book_id, problem, url, now()],
        )?;
        Ok(())
    }

    /// Hide a novel's current new chapters from Recent (4.11); `at` None shows them again (Undo).
    /// Returns the previous value, for Undo.
    pub fn set_recent_hidden(&self, book_id: i64, at: Option<i64>) -> Result<Option<i64>> {
        let old = self.conn.query_row("SELECT recent_hidden_at FROM books WHERE id = ?1", [book_id], |r| r.get(0))?;
        self.conn.execute("UPDATE books SET recent_hidden_at = ?2 WHERE id = ?1", params![book_id, at])?;
        Ok(old)
    }

    pub fn clear_update_problem(&self, book_id: i64) -> Result<()> {
        self.conn.execute("DELETE FROM update_problems WHERE book_id = ?1", [book_id])?;
        Ok(())
    }

    /// Library novels that can't update and are not hidden: first those whose source isn't among the `installed`
    /// ones ("removed", by source), then failed checks, oldest problem first.
    pub fn update_problems(&self, installed: &HashSet<String>) -> Result<Vec<UpdateProblem>> {
        let mut out = Vec::new();
        {
            let mut st = self.conn.prepare(&format!(
                "SELECT b.id, b.source_id FROM books b WHERE {SHOWN} AND b.source_id IS NOT NULL
                 ORDER BY b.source_id, b.title COLLATE NOCASE"
            ))?;
            let mut rows = st.query([])?;
            while let Some(r) = rows.next()? {
                if !installed.contains(&r.get::<_, String>(1)?) {
                    out.push(UpdateProblem { book_id: r.get(0)?, problem: "removed".into(), url: None, since: 0 });
                }
            }
        }
        let removed: HashSet<i64> = out.iter().map(|p| p.book_id).collect();
        let mut st = self.conn.prepare(&format!(
            "SELECT p.book_id, p.problem, p.url, p.since FROM update_problems p JOIN books b ON b.id = p.book_id
             WHERE {SHOWN} ORDER BY p.since, b.title COLLATE NOCASE"
        ))?;
        let rows = st.query_map([], |r| {
            Ok(UpdateProblem { book_id: r.get(0)?, problem: r.get(1)?, url: r.get(2)?, since: r.get(3)? })
        })?;
        for p in rows {
            let p = p?;
            if !removed.contains(&p.book_id) {
                out.push(p);
            }
        }
        Ok(out)
    }

    /// Remove from History (Figma 4.22–4.24), or every book when `book_id` is None (Clear History, 4.26). Returns
    /// the old marks for Undo.
    pub fn clear_history(&self, book_id: Option<i64>) -> Result<Vec<(i64, Option<i64>)>> {
        let mut st = self.conn.prepare("SELECT id, history_cleared_at FROM books WHERE ?1 IS NULL OR id = ?1")?;
        let old = st.query_map([book_id], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<Vec<_>>>()?;
        self.conn.execute("UPDATE books SET history_cleared_at = ?2 WHERE ?1 IS NULL OR id = ?1", params![book_id, now()])?;
        Ok(old)
    }

    /// Undo of [`Store::clear_history`].
    pub fn restore_history(&self, marks: &[(i64, Option<i64>)]) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        for (id, at) in marks {
            tx.execute("UPDATE books SET history_cleared_at = ?2 WHERE id = ?1", params![id, at])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// When each of the book's chapters was first found by a check (unix s), since `from`.
    pub fn release_times(&self, book_id: i64, from: i64) -> Result<Vec<i64>> {
        let mut st = self.conn.prepare(
            "SELECT first_seen_at FROM chapters WHERE book_id = ?1 AND first_seen_at >= ?2 ORDER BY first_seen_at",
        )?;
        let rows = st.query_map(params![book_id, from], |r| r.get(0))?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Books read, newest first, with where reading stopped. Hidden books never appear (spec §5).
    pub fn history(&self, limit: u32) -> Result<Vec<HistoryEntry>> {
        let mut st = self.conn.prepare(
            "SELECT b.id, c.chapter_index, p.fraction, b.last_read_at, c.title, c.id, c.is_read
             FROM books b JOIN reading_progress p ON p.book_id = b.id JOIN chapters c ON c.id = p.chapter_id
             WHERE b.last_read_at > COALESCE(b.history_cleared_at, 0) AND b.hidden_at IS NULL AND b.deleted_at IS NULL
             ORDER BY b.last_read_at DESC LIMIT ?1",
        )?;
        let rows = st.query_map([limit], |r| {
            Ok(HistoryEntry {
                book_id: r.get(0)?,
                chapter_index: r.get(1)?,
                fraction: r.get(2)?,
                read_at: r.get(3)?,
                chapter_title: r.get(4)?,
                chapter_id: r.get(5)?,
                is_read: r.get(6)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }
}

const DAY: i64 = 86_400;
pub const PATTERN_WEEKS: i64 = 8;

/// When a novel usually gets chapters (New Chapter Pattern, Figma 2.52). Days are local day numbers (days since
/// 1970-01-01 in the user's time zone).
#[derive(Debug, Clone, PartialEq)]
pub struct Pattern {
    /// Usual release weekdays, 0 = Monday; empty when releases don't follow the week.
    pub weekdays: Vec<u8>,
    pub per_week: f64,
    /// Chapters found in each of the last 8 weeks, oldest first; week i starts on `first_week + 7 * i`.
    pub weeks: Vec<u32>,
    pub first_week: i64,
    pub today: i64,
    pub next: i64,
}

/// Guess the pattern from when chapters were found (`times`, unix s) up to `now`; `tz` is the UTC offset in
/// seconds. None until there are releases on 3+ days over 2+ weeks.
// ponytail: weekday frequency, top days covering 75% of release days (at most 3); no time-of-day or
// biweekly rhythms yet.
pub fn pattern(times: &[i64], now: i64, tz: i64) -> Option<Pattern> {
    let day = |t: i64| (t + tz).div_euclid(DAY);
    let today = day(now);
    let first_week = today - 7 * PATTERN_WEEKS + 1;
    let days: Vec<i64> = times.iter().map(|&t| day(t)).filter(|&d| d >= first_week && d <= today).collect();
    let mut release: Vec<i64> = days.clone();
    release.dedup();
    let (&first, &last) = (release.first()?, release.last()?);
    if release.len() < 3 || today - first < 14 {
        return None;
    }
    let weekday = |d: i64| (d + 3).rem_euclid(7) as u8; // 1970-01-01 was a Thursday
    let mut by_day = [0usize; 7];
    for &d in &release {
        by_day[weekday(d) as usize] += 1;
    }
    let mut order: Vec<u8> = (0..7).collect();
    order.sort_by_key(|&w| std::cmp::Reverse(by_day[w as usize]));
    let mut weekdays = Vec::new();
    let mut covered = 0;
    for w in order.into_iter().take(3) {
        if covered * 4 >= release.len() * 3 {
            break;
        }
        covered += by_day[w as usize];
        weekdays.push(w);
    }
    if covered * 4 < release.len() * 3 {
        weekdays.clear();
    }
    weekdays.sort();
    let mut weeks = vec![0u32; PATTERN_WEEKS as usize];
    for &d in &days {
        weeks[((d - first_week) / 7) as usize] += 1;
    }
    let spanned = ((today - first + 7) / 7).clamp(1, PATTERN_WEEKS);
    let next = if weekdays.is_empty() {
        let gap = ((last - first) as f64 / (release.len() - 1) as f64).round() as i64;
        (last + gap.max(1)).max(today + 1)
    } else {
        (today + 1..=today + 7).find(|&d| weekdays.contains(&weekday(d))).unwrap_or(today + 1)
    };
    Some(Pattern { weekdays, per_week: days.len() as f64 / spanned as f64, weeks, first_week, today, next })
}

#[cfg(test)]
mod tests {
    use std::collections::HashSet;

    use super::{DAY, pattern};
    use crate::remote::RemoteNovel;
    use crate::settings::UpdatePrefs;
    use crate::storage::Store;

    fn novel(chapters: usize) -> RemoteNovel {
        RemoteNovel {
            source_id: "s".into(),
            url: "https://x.example/n".into(),
            title: "N".into(),
            author: None,
            synopsis: None,
            cover_url: None,
            chapters: (1..=chapters).map(|i| (format!("Chapter {i}"), format!("https://x.example/n/{i}"))).collect(),
        }
    }

    #[test]
    fn history_remove_undo_clear_and_pause() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let id = store.save_remote(&novel(3)).unwrap();
        let ch: i64 = store.conn.query_row("SELECT id FROM chapters WHERE book_id = ?1 LIMIT 1", [id], |r| r.get(0)).unwrap();
        store.save_progress(id, ch, 0, 0, 0.2).unwrap();
        let listed = store.history(10).unwrap();
        assert_eq!((listed.len(), listed[0].chapter_title.as_str()), (1, "Chapter 1"));
        assert!(!listed[0].is_read, "opened, not finished");
        store.finish_chapter(ch, 0).unwrap();
        assert!(store.history(10).unwrap()[0].is_read, "read to the end");
        store.set_chapters_read(&[listed[0].chapter_id], false).unwrap();
        assert!(!store.history(10).unwrap()[0].is_read, "Mark as Unread");
        let undo = store.clear_history(Some(id)).unwrap();
        assert!(store.history(10).unwrap().is_empty(), "removed");
        assert!(store.progress(id).unwrap().is_some(), "place kept");
        store.restore_history(&undo).unwrap();
        assert_eq!(store.history(10).unwrap().len(), 1, "undo");
        store.clear_history(None).unwrap();
        assert!(store.history(10).unwrap().is_empty(), "cleared");
        store.set_history_paused(true).unwrap();
        std::thread::sleep(std::time::Duration::from_millis(1100));
        store.save_progress(id, ch, 1, 0, 0.5).unwrap();
        assert!(store.history(10).unwrap().is_empty(), "paused reads aren't listed");
        assert_eq!(store.progress(id).unwrap().unwrap().fraction, 0.5);
        store.set_history_paused(false).unwrap();
        store.save_progress(id, ch, 1, 0, 0.6).unwrap();
        assert_eq!(store.history(10).unwrap().len(), 1, "listed again after Resume");
    }

    #[test]
    fn pattern_finds_usual_weekdays() {
        // Day 0 = Thu 1 Jan 1970. Tuesdays and Fridays for 6 weeks (days 5, 8, 12, 15, …), 10:00 UTC.
        let tue_fri: Vec<i64> = (0..6).flat_map(|w| [5 + 7 * w, 8 + 7 * w]).map(|d| d * DAY + 36_000).collect();
        let now = 48 * DAY + 3_600; // Thu, day 48
        let p = pattern(&tue_fri, now, 0).unwrap();
        assert_eq!(p.weekdays, [1, 4], "Tuesday and Friday");
        assert_eq!(p.next, 50, "the coming Friday");
        assert!((p.per_week - 2.0).abs() < 0.3, "{}", p.per_week);
        assert_eq!(p.weeks.iter().sum::<u32>(), 12);
        // Too little history: nothing.
        assert!(pattern(&tue_fri[..2], now, 0).is_none());
        // Every day of the week: no usual days, next = after the average gap.
        let daily: Vec<i64> = (20..48).map(|d| d * DAY).collect();
        let p = pattern(&daily, now, 0).unwrap();
        assert!(p.weekdays.is_empty());
        assert_eq!(p.next, 49);
    }

    #[test]
    fn first_check_is_the_baseline_then_later_chapters_are_new() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let id = store.save_remote(&novel(3)).unwrap();
        let all = UpdatePrefs::default();
        assert!(store.update_targets(&all).unwrap().0.is_empty(), "only library novels are checked");
        store.restore_books(&[id]).unwrap();
        assert_eq!(store.update_targets(&all).unwrap().0[0].book_id, id);
        let unstarted = UpdatePrefs { skip_unstarted: true, ..all.clone() };
        assert_eq!(store.update_targets(&unstarted).unwrap(), (vec![], 1), "never opened: skipped, still counted");
        let shelf = UpdatePrefs { shelf: Some(99), ..all };
        assert!(store.update_targets(&shelf).unwrap().0.is_empty());

        assert_eq!(store.mark_new_chapters(id).unwrap(), 0, "a novel's backlog is not new");
        store.save_remote(&novel(5)).unwrap();
        assert_eq!(store.mark_new_chapters(id).unwrap(), 2);
        assert_eq!(store.mark_new_chapters(id).unwrap(), 0, "stamped once");
        let new = store.new_chapters(0).unwrap();
        assert_eq!(new.iter().map(|c| c.chapter_index).collect::<Vec<_>>(), [3, 4]);
        assert_eq!(store.set_recent_hidden(id, Some(crate::storage::now())).unwrap(), None);
        assert!(store.new_chapters(0).unwrap().is_empty(), "hidden from Recent");
        store.set_recent_hidden(id, None).unwrap();
        assert_eq!(store.new_chapters(0).unwrap().len(), 2, "Undo");

        let on: HashSet<String> = [store.book(id).unwrap().unwrap().source_id.unwrap()].into();
        store.set_update_problem(id, "notResponding", None).unwrap();
        let since = store.update_problems(&on).unwrap()[0].since;
        store.set_update_problem(id, "notResponding", None).unwrap();
        assert_eq!(store.update_problems(&on).unwrap()[0].since, since, "same problem keeps its start");
        store.clear_update_problem(id).unwrap();
        assert!(store.update_problems(&on).unwrap().is_empty());
        store.set_update_problem(id, "broken", None).unwrap();

        let gone = store.update_problems(&HashSet::new()).unwrap();
        assert_eq!((gone.len(), gone[0].problem.as_str()), (1, "removed"), "no source: that is the problem, once");

        store.set_hidden(&[id], true).unwrap();
        assert!(store.new_chapters(0).unwrap().is_empty(), "hidden books never show");
        assert!(store.update_problems(&on).unwrap().is_empty(), "hidden books never show");
        assert!(store.update_problems(&HashSet::new()).unwrap().is_empty(), "also without a source");
    }
}
