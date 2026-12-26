//! What the home-screen widgets show (Figma 8.1–8.4, spec §9.9), as one small JSON file in the library folder. The
//! widgets only read that file, so drawing one never starts the app or this library.

use rusqlite::OptionalExtension;
use serde::Serialize;

use crate::stats::{DayMark, REST_DAYS, civil};
use crate::storage::{Result, Store, now};

/// New chapters stay on the widget this long.
const NEWS_DAYS: i64 = 14;
/// Rows the widget has room for.
const NEWS_ROWS: usize = 3;

#[derive(Debug, Serialize)]
pub struct WidgetState {
    /// The local day this was written for: minutes and streak are worked out from it on later days.
    pub day: i64,
    /// Names, covers and book ids are left out of the file altogether.
    pub incognito: bool,
    pub reading: Option<WidgetBook>,
    pub news: Vec<WidgetBook>,
    pub news_chapters: u32,
    pub news_novels: u32,
    /// When the last update check finished (unix s).
    pub checked_at: Option<i64>,
    pub streak: u32,
    /// The last day the streak still stands if nothing more is read (free rest days counted).
    pub streak_until: i64,
    /// The Monday of `week_chapters`.
    pub week: i64,
    pub week_chapters: u32,
    /// Daily goal in minutes; 0: no goal.
    pub goal: u32,
    pub minutes: u32,
}

#[derive(Debug, Serialize)]
pub struct WidgetBook {
    pub id: i64,
    pub title: String,
    pub cover: Option<String>,
    /// Continue Reading: chapter being read (from 1), how many there are, and how far into it.
    pub chapter: u32,
    pub total: u32,
    pub fraction: f64,
    /// Unread chapters (Continue Reading) or new ones (New Chapters).
    pub count: u32,
}

impl Store {
    pub fn widget_state(&self, today: i64) -> Result<WidgetState> {
        let incognito = self.history_paused()?;
        let cover = |rel: Option<String>| rel.map(|r| self.path(&r).display().to_string());
        let reading = match self.history(1)?.pop() {
            Some(h) if !incognito => self
                .conn
                .query_row(
                    "SELECT b.title, b.cover_rel_path, COUNT(c.id), COALESCE(SUM(c.is_read = 0), 0)
                     FROM books b JOIN chapters c ON c.book_id = b.id WHERE b.id = ?1 GROUP BY b.id",
                    [h.book_id],
                    |r| {
                        Ok(WidgetBook {
                            id: h.book_id,
                            title: r.get(0)?,
                            cover: cover(r.get(1)?),
                            chapter: h.chapter_index + 1,
                            total: r.get(2)?,
                            fraction: h.fraction.into(),
                            count: r.get(3)?,
                        })
                    },
                )
                .optional()?,
            _ => None,
        };

        let mut news: Vec<(i64, u32)> = Vec::new(); // newest first, like Recent
        for c in self.new_chapters(now() - NEWS_DAYS * 86_400)?.into_iter().filter(|c| !c.is_read) {
            match news.iter_mut().find(|(b, _)| *b == c.book_id) {
                Some((_, n)) => *n += 1,
                None => news.push((c.book_id, 1)),
            }
        }
        let (news_novels, news_chapters) = (news.len() as u32, news.iter().map(|(_, n)| n).sum());
        let news = if incognito { Vec::new() } else { news };
        let news = news
            .into_iter()
            .take(NEWS_ROWS)
            .map(|(id, count)| {
                let (title, rel) =
                    self.conn.query_row("SELECT title, cover_rel_path FROM books WHERE id = ?1", [id], |r| Ok((r.get(0)?, r.get(1)?)))?;
                Ok(WidgetBook { id, title, cover: cover(rel), chapter: 0, total: 0, fraction: 0.0, count })
            })
            .collect::<Result<Vec<_>>>()?;

        let (marks, streak) = self.streak(today)?;
        let week = today - (today + 3).rem_euclid(7); // day 0 was a Thursday
        Ok(WidgetState {
            day: today,
            incognito,
            reading,
            news,
            news_chapters,
            news_novels,
            checked_at: self.updates_checked()?,
            streak: streak.current,
            streak_until: streak_until(today, marks.last().is_some_and(|m| m.1 == DayMark::Done), streak.rest_used),
            week,
            week_chapters: self.period(week, today)?.chapters,
            goal: self.stats_prefs()?.goal_minutes,
            minutes: self.seconds_by_day(today, today)?[0] / 60,
        })
    }

    /// Write `widget_state.json`, whole or not at all: a widget may read it at any moment.
    pub fn write_widget_state(&self, today: i64) -> Result<()> {
        let json = serde_json::to_vec(&self.widget_state(today)?).map_err(|e| crate::storage::Error::Invalid(e.to_string()))?;
        let (tmp, file) = (self.path("widget_state.json.tmp"), self.path("widget_state.json"));
        std::fs::write(&tmp, json)?;
        std::fs::rename(tmp, file)?;
        Ok(())
    }
}

/// The last day a streak lives on with no more reading: each missed day takes one of the month's rest days.
fn streak_until(today: i64, done: bool, rest_used: u32) -> i64 {
    let month = |d| {
        let (y, m, _) = civil(d);
        (y, m)
    };
    let (mut day, mut rest) = (if done { today + 1 } else { today }, rest_used);
    loop {
        // `day` is still open; it goes by unread.
        if day > today && month(day) != month(day - 1) {
            rest = 0;
        }
        if rest == REST_DAYS {
            return day;
        }
        rest += 1;
        day += 1;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::remote::RemoteNovel;
    use crate::stats::days_from_civil;

    #[test]
    fn a_streak_outlives_only_its_rest_days() {
        let d = days_from_civil(2026, 12, 10);
        assert_eq!(streak_until(d, true, 2), d + 1, "no rest days left: tomorrow must be read");
        assert_eq!(streak_until(d, false, 2), d);
        assert_eq!(streak_until(d, false, 0), d + 2);
        let last = days_from_civil(2026, 12, 31);
        assert_eq!(streak_until(last, true, 2), last + 3, "a new month brings two more");
    }

    #[test]
    fn incognito_and_hidden_novels_stay_off_the_home_screen() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(dir.path()).unwrap();
        let novel = RemoteNovel {
            source_id: "s".into(),
            url: "https://x.example/n".into(),
            title: "Secret Garden".into(),
            author: None,
            synopsis: None,
            cover_url: None,
            chapters: (1..=4).map(|i| (format!("Chapter {i}"), format!("https://x.example/n/{i}"))).collect(),
        };
        let id = store.save_remote(&novel).unwrap();
        let ch: i64 = store.conn.query_row("SELECT id FROM chapters WHERE book_id = ?1 AND chapter_index = 1", [id], |r| r.get(0)).unwrap();
        store.save_progress(id, ch, 0, 0, 0.25).unwrap();
        let today = now() / 86_400;
        let read = |s: &Store| {
            s.write_widget_state(today).unwrap();
            std::fs::read_to_string(dir.path().join("widget_state.json")).unwrap()
        };
        let r = store.widget_state(today).unwrap().reading.unwrap();
        assert_eq!((r.title.as_str(), r.chapter, r.total, r.fraction), ("Secret Garden", 2, 4, 0.25));
        assert!(read(&store).contains("Secret Garden"));

        store.set_history_paused(true).unwrap();
        assert!(!read(&store).contains("Secret"), "incognito");
        store.set_history_paused(false).unwrap();
        store.set_hidden(&[id], true).unwrap();
        assert!(!read(&store).contains("Secret"), "hidden shelf");
    }
}
