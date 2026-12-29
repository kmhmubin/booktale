//! Reading statistics, daily goal and streaks (Figma 7.3–7.15, spec Phase 5).
//!
//! Time is kept per local day and hour as the phone saw it when you read (`2026-11-28`, 21): the app passes its
//! UTC offset with every record, so flying across timezones never moves or splits a day already read.

use std::collections::HashMap;

use rusqlite::params;
use serde::{Deserialize, Serialize};

use crate::storage::{Result, Store, now};

/// Settings › Statistics: the daily goal (Figma 7.12 Set Goal).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct StatsPrefs {
    pub goal_minutes: u32,
    /// Streak goal in days (Figma 7.12: 7, 14 or 30).
    pub streak_goal: u32,
    /// Last day the "Yesterday was a rest day" sheet (7.15) was shown.
    pub rest_notice_day: Option<i64>,
}

impl Default for StatsPrefs {
    fn default() -> Self {
        StatsPrefs { goal_minutes: 30, streak_goal: 7, rest_notice_day: None }
    }
}

/// Free rest days per calendar month (Figma 7.11): a missed day uses one so the streak stays.
pub const REST_DAYS: u32 = 2;

/// A day in the streak (Figma 7.3 dots, 7.11 calendar).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DayMark {
    /// Met the goal.
    Done,
    /// Missed, covered by a rest day.
    Rest,
    /// Missed and the streak broke (or before you started).
    Missed,
    /// Today, goal not met yet; or a day still to come.
    Open,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Streak {
    pub current: u32,
    pub best: u32,
    /// Rest days used this month.
    pub rest_used: u32,
}

/// Days since 1970-01-01 -> (year, month, day). Howard Hinnant's civil_from_days.
pub fn civil(days: i64) -> (i32, u32, u32) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    ((yoe + era * 400 + i64::from(m <= 2)) as i32, m, d)
}

/// (year, month, day) -> days since 1970-01-01.
pub fn days_from_civil(y: i32, m: u32, d: u32) -> i64 {
    let y = i64::from(y) - i64::from(m <= 2);
    let era = y.div_euclid(400);
    let yoe = y.rem_euclid(400);
    let mp = (i64::from(m) + 9) % 12;
    let doy = (153 * mp + 2) / 5 + i64::from(d) - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

pub fn day_name(days: i64) -> String {
    let (y, m, d) = civil(days);
    format!("{y:04}-{m:02}-{d:02}")
}

pub fn day_number(name: &str) -> Option<i64> {
    let mut p = name.split('-').map(|s| s.parse::<i64>().ok());
    let (y, m, d) = (p.next()??, p.next()??, p.next()??);
    Some(days_from_civil(y as i32, m as u32, d as u32))
}

/// Local (day number, hour) of unix time `t` at `offset_minutes` east of UTC.
pub fn local(t: i64, offset_minutes: i32) -> (i64, u32) {
    let s = t + i64::from(offset_minutes) * 60;
    (s.div_euclid(86_400), (s.rem_euclid(86_400) / 3600) as u32)
}

const PREFS: &str = "stats";

impl Store {
    pub fn stats_prefs(&self) -> Result<StatsPrefs> {
        self.group(PREFS)
    }

    pub fn set_stats_prefs(&self, mut p: StatsPrefs) -> Result<()> {
        // 0 is No Goal: any reading keeps the streak.
        if p.goal_minutes != 0 {
            p.goal_minutes = p.goal_minutes.clamp(5, 240);
        }
        p.streak_goal = p.streak_goal.clamp(2, 365);
        self.set_group(PREFS, &p)
    }

    /// Add `seconds` of reading `book_id`, ending now. Nothing is kept while History is paused (Incognito, 7.2).
    /// Returns true when this record met today's goal (Day Complete, 7.13).
    pub fn record_reading(&self, book_id: i64, seconds: u32, offset_minutes: i32) -> Result<bool> {
        self.record_reading_at(now(), book_id, seconds, offset_minutes)
    }

    pub fn record_reading_at(&self, t: i64, book_id: i64, seconds: u32, offset_minutes: i32) -> Result<bool> {
        if seconds == 0 || self.history_paused()? {
            return Ok(false);
        }
        let (day, hour) = local(t, offset_minutes);
        let goal = self.stats_prefs()?.goal_minutes * 60;
        let before = self.seconds_by_day(day, day)?[0];
        self.conn.execute(
            "INSERT INTO reading_time(day, hour, book_id, seconds) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT(src, day, hour, book_id) DO UPDATE SET seconds = seconds + excluded.seconds",
            params![day_name(day), hour, book_id, seconds],
        )?;
        Ok(before < goal && before + seconds >= goal)
    }

    /// Of reading already recorded with [Store::record_reading_at], `seconds` were spent listening (TTS), at `t`.
    // ponytail: listened seconds stay on this device; sync carries reading time only.
    pub fn record_listened_at(&self, t: i64, book_id: i64, seconds: u32, offset_minutes: i32) -> Result<()> {
        if seconds == 0 || self.history_paused()? {
            return Ok(());
        }
        let (day, hour) = local(t, offset_minutes);
        self.conn.execute(
            "UPDATE reading_time SET listened = listened + ?4 WHERE src = '' AND day = ?1 AND hour = ?2 AND book_id = ?3",
            params![day_name(day), hour, book_id, seconds],
        )?;
        Ok(())
    }

    /// Reading reminder (Settings › Notifications): `(title, text)` for the notification, or `None` when today's
    /// goal is met already (any reading, with No Goal). Hidden books are never named.
    pub fn reminder(&self, today: i64) -> Result<Option<(String, String)>> {
        let goal = (self.stats_prefs()?.goal_minutes * 60).max(1);
        let read = self.seconds_by_day(today, today)?[0];
        if read >= goal {
            return Ok(None);
        }
        let last = self.books(crate::library::Visibility::ExcludeHidden, None)?.into_iter().find(|b| b.last_read_at.is_some());
        let title = match &last {
            Some(b) => match b.current_chapter_index {
                Some(i) => format!("Chapter {} of {}", i + 1, b.title),
                None => b.title.clone(),
            },
            None => "Time to read".into(),
        };
        let streak = self.streak(today)?.1.current;
        let text = if read > 0 {
            format!("{} more minutes reaches today's goal.", (goal - read).div_ceil(60))
        } else if streak > 1 {
            format!("Read today to keep your {streak}-day streak.")
        } else if last.is_some() {
            "Pick up where you left off.".into()
        } else {
            "Your library is open where you left off.".into()
        };
        Ok(Some((title, text)))
    }

    /// Reading time from another app's backup (Kothagolp's per-novel days), at unix time `t`. Importing the same
    /// day again keeps the larger figure instead of adding, so a backup can be brought in twice.
    pub fn import_reading(&self, t: i64, book_id: i64, seconds: u32, offset_minutes: i32) -> Result<()> {
        if seconds == 0 {
            return Ok(());
        }
        let (day, hour) = local(t, offset_minutes);
        self.conn.execute(
            "INSERT INTO reading_time(day, hour, book_id, seconds) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT(src, day, hour, book_id) DO UPDATE SET seconds = max(seconds, excluded.seconds)",
            params![day_name(day), hour, book_id, seconds],
        )?;
        Ok(())
    }

    /// "Yesterday was a rest day" (7.15), once: `(streak, rest days left this month)` if yesterday used one.
    pub fn rest_day_notice(&self, today: i64) -> Result<Option<(u32, u32)>> {
        let mut p = self.stats_prefs()?;
        if p.rest_notice_day == Some(today) {
            return Ok(None);
        }
        let (marks, s) = self.streak(today)?;
        let rested = marks.iter().any(|(d, m)| *d == today - 1 && *m == DayMark::Rest);
        if !rested {
            return Ok(None);
        }
        p.rest_notice_day = Some(today);
        self.set_stats_prefs(p)?;
        Ok(Some((s.current, REST_DAYS.saturating_sub(s.rest_used))))
    }

    /// You read to the end of a chapter: counts once ever toward chapters and words read (7.4 tiles, awards).
    pub fn record_chapter_read(&self, chapter_id: i64, offset_minutes: i32) -> Result<()> {
        self.record_chapter_read_at(now(), chapter_id, offset_minutes)
    }

    pub fn record_chapter_read_at(&self, t: i64, chapter_id: i64, offset_minutes: i32) -> Result<()> {
        if self.history_paused()? {
            return Ok(());
        }
        self.conn.execute(
            "INSERT OR IGNORE INTO chapter_reads(chapter_id, book_id, day) SELECT id, book_id, ?2 FROM chapters WHERE id = ?1",
            params![chapter_id, day_name(local(t, offset_minutes).0)],
        )?;
        Ok(())
    }

    /// Seconds read per day from `from` to `to` (day numbers, inclusive), index 0 = `from`.
    pub fn seconds_by_day(&self, from: i64, to: i64) -> Result<Vec<u32>> {
        let mut out = vec![0u32; (to - from + 1).max(0) as usize];
        let mut st = self.conn.prepare("SELECT day, SUM(seconds) FROM reading_time WHERE day BETWEEN ?1 AND ?2 GROUP BY day")?;
        let rows = st.query_map(params![day_name(from), day_name(to)], |r| Ok((r.get::<_, String>(0)?, r.get::<_, u32>(1)?)))?;
        for row in rows {
            let (day, s) = row?;
            if let Some(n) = day_number(&day) {
                out[(n - from) as usize] = s;
            }
        }
        Ok(out)
    }

    /// Every day from the first day you read to `today`, marked (oldest first), and the streak.
    // ponytail: walks the whole history on each call; fine for years of days (365 rows/year).
    pub fn streak(&self, today: i64) -> Result<(Vec<(i64, DayMark)>, Streak)> {
        // No Goal (0, Figma 7.9): any reading counts.
        let goal = (self.stats_prefs()?.goal_minutes * 60).max(1);
        let Some(first) = self.first_reading_day()? else {
            return Ok((Vec::new(), Streak { current: 0, best: 0, rest_used: 0 }));
        };
        let first = first.min(today);
        let secs = self.seconds_by_day(first, today)?;
        let (mut run, mut best, mut month, mut rest) = (0u32, 0u32, (0, 0), 0u32);
        let mut marks = Vec::with_capacity(secs.len());
        for (i, s) in secs.iter().enumerate() {
            let day = first + i as i64;
            let (y, m, _) = civil(day);
            if (y, m) != month {
                month = (y, m);
                rest = 0;
            }
            let mark = if *s >= goal {
                run += 1;
                DayMark::Done
            } else if day == today {
                DayMark::Open
            } else if run > 0 && rest < REST_DAYS {
                rest += 1;
                DayMark::Rest
            } else {
                run = 0;
                DayMark::Missed
            };
            best = best.max(run);
            marks.push((day, mark));
        }
        let (ty, tm, _) = civil(today);
        let rest_used = if month == (ty, tm) { rest } else { 0 };
        Ok((marks, Streak { current: run, best, rest_used }))
    }
}

/// What you read between two days (Figma 7.3–7.6, below the bar chart).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Period {
    pub seconds: u32,
    pub chapters: u32,
    /// Novels those chapters came from.
    pub novels: u32,
    pub words: u64,
    /// Seconds read in the morning (6–12), afternoon (12–17), evening (17–22) and night (22–6) (Figma 7.7).
    pub parts_of_day: [u32; 4],
    /// Seconds read on Mondays … Sundays (Figma 7.7 By weekday).
    pub weekdays: [u32; 7],
    /// Days with any reading.
    pub days_read: u32,
    /// Seconds of `seconds` spent listening (TTS).
    pub listened: u32,
    /// The hour you read most, 0–23.
    pub top_hour: Option<u32>,
    /// `(book id, seconds)`, most first, hidden novels left out.
    pub most_read: Vec<(i64, u32)>,
    /// `(genre, seconds)`, most first: each novel's time split evenly over its genres (Figma 7.6 Top Genres).
    pub genres: Vec<(String, u32)>,
}

/// A month in reading (Figma 7.10 Reading Recap).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Recap {
    pub chapters: u32,
    /// Chapters the month before.
    pub previous_chapters: u32,
    pub seconds: u32,
    /// Novels whose last chapter was read this month.
    pub finished: u32,
    /// Most days in a row this month that met the goal.
    pub longest_streak: u32,
    pub top_genre: Option<String>,
    /// `(book id, chapters, seconds)` of the novel read longest.
    pub most_read: Option<(i64, u32, u32)>,
    /// The three novels read longest, for the banner's covers (Figma 7.3).
    pub top_books: Vec<i64>,
    /// Chapters in days 1–7, 8–14, 15–21 and 22 to the end.
    pub weeks: [u32; 4],
}

/// An award (Figma 7.6 Awards, 7.7, 7.8): `progress` of `target`; earned when they meet.
#[derive(Debug, Clone, PartialEq)]
pub struct Award {
    pub id: &'static str,
    pub title: &'static str,
    /// "7 days in a row".
    pub goal: String,
    pub progress: u32,
    pub target: u32,
}

/// Records (Figma 7.8): bests over all your reading. Book ids leave out hidden novels.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Records {
    /// `(day, seconds, chapters, two books read longest that day)`.
    pub biggest_day: Option<(i64, u32, u32, Vec<i64>)>,
    /// Most chapters of one novel in a day: `(book, chapters, day)`.
    pub binge: Option<(i64, u32, i64)>,
    /// Longest streak, first and last day.
    pub streak: Option<(i64, i64)>,
    /// Most novels read in a month: `(year, month, novels, three books with most chapters)`.
    pub month: Option<(i32, u32, u32, Vec<i64>)>,
}

/// Milestone targets (Figma 7.8): the 10th novel started, the 1,000th chapter read…
pub const NOVEL_MILESTONES: [u32; 5] = [10, 25, 50, 100, 250];
pub const CHAPTER_MILESTONES: [u32; 5] = [1_000, 5_000, 10_000, 25_000, 50_000];

/// A milestone: reached on `day` with `book` (unless it's hidden), or `count` of `target` so far.
#[derive(Debug, Clone, PartialEq)]
pub struct Milestone {
    pub novel: bool,
    pub target: u32,
    pub count: u32,
    pub day: Option<i64>,
    pub book: Option<i64>,
}

/// Reading time of a genre and its novels, most first. Each novel counts under one genre ([Store::main_genres]).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct GenreGroup {
    pub name: String,
    pub seconds: u32,
    /// `(title, seconds)`.
    pub novels: Vec<(String, u32)>,
}

/// Smaller genres and novels without tags.
pub const OTHER: &str = "Other";

/// How many novels of a genre you started, and how many of those you read past chapter 25.
#[derive(Debug, Clone, PartialEq)]
pub struct GenreKept {
    pub name: String,
    pub kept: u32,
    pub started: u32,
}

/// The Overall half of Statistics: the last 14 weeks, and Genre Strength over everything.
#[derive(Debug, Clone, PartialEq)]
pub struct Overall {
    /// A Monday; `days` runs from it to this Sunday.
    pub from: i64,
    pub days: Vec<u32>,
    /// Seconds by hour of the day over the same days.
    pub hours: [u32; 24],
    pub strength: Vec<GenreKept>,
}

const VISIBLE: &str = "b.hidden_at IS NULL AND b.deleted_at IS NULL";

/// A novel's tags from its JSON list: trimmed, no blanks, each once.
fn tags(json: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for g in serde_json::from_str::<Vec<String>>(json).unwrap_or_default() {
        let g = g.trim();
        if !g.is_empty() && !out.iter().any(|x| x.to_lowercase() == g.to_lowercase()) {
            out.push(g.into());
        }
    }
    out
}

impl Store {
    /// The one genre each visible novel you read counts under: whichever of its tags you read most overall (sources
    /// often list tags alphabetically, so the first one means nothing). Novels without tags are absent.
    pub(crate) fn main_genres(&self) -> Result<HashMap<i64, String>> {
        let mut st = self.conn.prepare(&format!(
            "SELECT t.book_id, SUM(t.seconds), m.genres FROM reading_time t JOIN books b ON b.id = t.book_id
             JOIN novel_meta m ON m.book_id = t.book_id WHERE {VISIBLE} GROUP BY t.book_id ORDER BY t.book_id"
        ))?;
        let novels: Vec<(i64, f64, Vec<String>)> = st
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?, tags(&r.get::<_, String>(2)?))))?
            .collect::<rusqlite::Result<_>>()?;
        // Lowercase tag -> (as first spelled, its share of the time).
        let mut total: HashMap<String, (String, f64)> = HashMap::new();
        for (_, secs, tags) in &novels {
            for g in tags {
                total.entry(g.to_lowercase()).or_insert_with(|| (g.clone(), 0.0)).1 += secs / tags.len() as f64;
            }
        }
        Ok(novels
            .into_iter()
            .filter_map(|(id, _, tags)| {
                let best = tags.iter().map(|g| &total[&g.to_lowercase()]).min_by(|a, b| b.1.total_cmp(&a.1).then_with(|| a.0.cmp(&b.0)))?;
                Some((id, best.0.clone()))
            })
            .collect())
    }

    /// Where the hours between two days went: the four most read genres, then Other.
    pub fn genre_groups(&self, from: i64, to: i64) -> Result<Vec<GenreGroup>> {
        let main = self.main_genres()?;
        let mut st = self.conn.prepare(&format!(
            "SELECT t.book_id, b.title, SUM(t.seconds) s FROM reading_time t JOIN books b ON b.id = t.book_id
             WHERE t.day BETWEEN ?1 AND ?2 AND {VISIBLE} GROUP BY t.book_id HAVING s > 0 ORDER BY s DESC, b.title"
        ))?;
        let rows = st.query_map(params![day_name(from), day_name(to)], |r| Ok((r.get::<_, i64>(0)?, r.get(1)?, r.get(2)?)))?;
        let mut groups: Vec<GenreGroup> = Vec::new();
        let mut other = GenreGroup { name: OTHER.into(), ..Default::default() };
        for row in rows {
            let (id, title, secs): (i64, String, u32) = row?;
            let group = match main.get(&id).filter(|g| !g.eq_ignore_ascii_case(OTHER)) {
                None => &mut other,
                Some(name) => {
                    let i = groups.iter().position(|g| g.name == *name).unwrap_or_else(|| {
                        groups.push(GenreGroup { name: name.clone(), ..Default::default() });
                        groups.len() - 1
                    });
                    &mut groups[i]
                }
            };
            group.seconds += secs;
            group.novels.push((title, secs));
        }
        groups.sort_by(|a, b| b.seconds.cmp(&a.seconds).then_with(|| a.name.cmp(&b.name)));
        for g in groups.split_off(groups.len().min(4)) {
            other.seconds += g.seconds;
            other.novels.extend(g.novels);
        }
        other.novels.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        if other.seconds > 0 {
            groups.push(other);
        }
        Ok(groups)
    }

    pub fn overall(&self, today: i64) -> Result<Overall> {
        let monday = today - (today + 3).rem_euclid(7); // 1970-01-01 was a Thursday
        let (from, to) = (monday - 7 * 13, monday + 6);
        let mut hours = [0u32; 24];
        let mut st = self.conn.prepare("SELECT hour, SUM(seconds) FROM reading_time WHERE day BETWEEN ?1 AND ?2 GROUP BY hour")?;
        for row in st.query_map(params![day_name(from), day_name(to)], |r| Ok((r.get::<_, u32>(0)?, r.get::<_, u32>(1)?)))? {
            let (h, s) = row?;
            hours[h as usize % 24] += s;
        }
        // Genre Strength: a novel counts under each of its tags. Up to 25 chapters it can't pass chapter 25.
        let mut st = self.conn.prepare(&format!(
            "SELECT m.genres, MAX(c.chapter_index) >= 25 FROM chapter_reads r JOIN chapters c ON c.id = r.chapter_id
             JOIN books b ON b.id = r.book_id JOIN novel_meta m ON m.book_id = r.book_id
             WHERE {VISIBLE} AND b.total_chapters > 25 GROUP BY r.book_id ORDER BY r.book_id"
        ))?;
        let mut strength: Vec<GenreKept> = Vec::new();
        for row in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, bool>(1)?)))? {
            let (json, kept) = row?;
            for name in tags(&json) {
                let i = strength.iter().position(|g| g.name.to_lowercase() == name.to_lowercase()).unwrap_or_else(|| {
                    strength.push(GenreKept { name, kept: 0, started: 0 });
                    strength.len() - 1
                });
                strength[i].started += 1;
                strength[i].kept += u32::from(kept);
            }
        }
        strength.retain(|g| g.started >= 3);
        strength.sort_by(|a, b| b.started.cmp(&a.started).then_with(|| a.name.cmp(&b.name)));
        strength.truncate(6);
        Ok(Overall { from, days: self.seconds_by_day(from, to)?, hours, strength })
    }

    /// Seconds a chapter takes you, over the last 28 days; `None` under five chapters.
    pub fn pace(&self, today: i64) -> Result<Option<u32>> {
        let chapters: u32 = self.conn.query_row(
            "SELECT COUNT(*) FROM chapter_reads WHERE day BETWEEN ?1 AND ?2",
            params![day_name(today - 27), day_name(today)],
            |r| r.get(0),
        )?;
        let seconds: u32 = self.seconds_by_day(today - 27, today)?.iter().sum();
        Ok((chapters >= 5 && seconds > 0).then(|| (seconds / chapters).max(1)))
    }

    /// Visible books of `ids`, in order.
    fn visible(&self, ids: Vec<i64>) -> Result<Vec<i64>> {
        let mut out = Vec::new();
        for id in ids {
            let ok: bool = self.conn.query_row(
                "SELECT COUNT(*) FROM books WHERE id = ?1 AND hidden_at IS NULL AND deleted_at IS NULL",
                [id],
                |r| r.get(0),
            )?;
            if ok {
                out.push(id);
            }
        }
        Ok(out)
    }

    fn ids(&self, sql: &str, p: impl rusqlite::Params) -> Result<Vec<i64>> {
        let mut st = self.conn.prepare(sql)?;
        let ids = st.query_map(p, |r| r.get(0))?.collect::<rusqlite::Result<Vec<i64>>>()?;
        self.visible(ids)
    }

    pub fn records(&self, today: i64) -> Result<Records> {
        let mut r = Records::default();
        let day: Option<(String, u32)> = self
            .conn
            .query_row("SELECT day, SUM(seconds) s FROM reading_time GROUP BY day ORDER BY s DESC, day DESC LIMIT 1", [], |x| {
                Ok((x.get(0)?, x.get(1)?))
            })
            .ok();
        if let Some((d, secs)) = day {
            let chapters = self.conn.query_row("SELECT COUNT(*) FROM chapter_reads WHERE day = ?1", [&d], |x| x.get(0))?;
            let books = self.ids("SELECT book_id FROM reading_time WHERE day = ?1 GROUP BY book_id ORDER BY SUM(seconds) DESC", [&d])?;
            r.biggest_day = day_number(&d).map(|n| (n, secs, chapters, books.into_iter().take(2).collect()));
        }
        r.binge = self
            .conn
            .query_row(
                "SELECT r.book_id, COUNT(*) c, r.day FROM chapter_reads r JOIN books b ON b.id = r.book_id
                 WHERE b.hidden_at IS NULL AND b.deleted_at IS NULL GROUP BY r.book_id, r.day ORDER BY c DESC, r.day DESC LIMIT 1",
                [],
                |x| Ok((x.get(0)?, x.get(1)?, x.get::<_, String>(2)?)),
            )
            .ok()
            .and_then(|(b, c, d)| day_number(&d).map(|d| (b, c, d)));
        // The streak walk again (a rest day keeps a run going), remembering where the longest one ran.
        let (marks, _) = self.streak(today)?;
        let (mut run, mut start, mut best) = (0u32, 0i64, 0u32);
        for (d, m) in marks {
            match m {
                DayMark::Done => {
                    if run == 0 {
                        start = d;
                    }
                    run += 1;
                    if run > best {
                        best = run;
                        r.streak = Some((start, d));
                    }
                }
                DayMark::Missed => run = 0,
                DayMark::Rest | DayMark::Open => {}
            }
        }
        let month: Option<(String, u32)> = self
            .conn
            .query_row(
                "SELECT substr(day, 1, 7) m, COUNT(DISTINCT book_id) n FROM chapter_reads GROUP BY m ORDER BY n DESC, m DESC LIMIT 1",
                [],
                |x| Ok((x.get(0)?, x.get(1)?)),
            )
            .ok();
        if let Some((m, n)) = month {
            let books = self.ids(
                "SELECT book_id FROM chapter_reads WHERE substr(day, 1, 7) = ?1 GROUP BY book_id ORDER BY COUNT(*) DESC",
                [&m],
            )?;
            if let Some(first) = day_number(&format!("{m}-01")) {
                let (y, mo, _) = civil(first);
                r.month = Some((y, mo, n, books.into_iter().take(3).collect()));
            }
        }
        Ok(r)
    }

    /// Every milestone, novels first, with the day and book that reached it.
    pub fn milestones(&self) -> Result<Vec<Milestone>> {
        let novels: u32 = self.conn.query_row("SELECT COUNT(DISTINCT book_id) FROM chapter_reads", [], |r| r.get(0))?;
        let chapters: u32 = self.conn.query_row("SELECT COUNT(*) FROM chapter_reads", [], |r| r.get(0))?;
        let mut out = Vec::new();
        for (novel, targets, count) in [(true, NOVEL_MILESTONES, novels), (false, CHAPTER_MILESTONES, chapters)] {
            for target in targets {
                let (mut day, mut book) = (None, None);
                if count >= target {
                    // The nth novel by the first day any of it was read; the nth chapter read.
                    let sql = if novel {
                        "SELECT book_id, MIN(day) d FROM chapter_reads GROUP BY book_id ORDER BY d, MIN(rowid) LIMIT 1 OFFSET ?1"
                    } else {
                        "SELECT book_id, day FROM chapter_reads ORDER BY day, rowid LIMIT 1 OFFSET ?1"
                    };
                    let (b, d): (i64, String) = self.conn.query_row(sql, [target - 1], |r| Ok((r.get(0)?, r.get(1)?)))?;
                    day = day_number(&d);
                    book = self.visible(vec![b])?.pop();
                }
                out.push(Milestone { novel, target, count, day, book });
            }
        }
        Ok(out)
    }

    pub fn period(&self, from: i64, to: i64) -> Result<Period> {
        let (a, b) = (day_name(from), day_name(to));
        let mut p = Period::default();
        let mut hours = [0u32; 24];
        let mut st = self.conn.prepare("SELECT hour, SUM(seconds) FROM reading_time WHERE day BETWEEN ?1 AND ?2 GROUP BY hour")?;
        for row in st.query_map(params![a, b], |r| Ok((r.get::<_, u32>(0)?, r.get::<_, u32>(1)?)))? {
            let (h, s) = row?;
            hours[h as usize % 24] += s;
            p.seconds += s;
            p.parts_of_day[match h {
                6..=11 => 0,
                12..=16 => 1,
                17..=21 => 2,
                _ => 3,
            }] += s;
        }
        let mut st =
            self.conn.prepare("SELECT day, SUM(seconds), SUM(listened) FROM reading_time WHERE day BETWEEN ?1 AND ?2 GROUP BY day")?;
        for row in st.query_map(params![a, b], |r| Ok((r.get::<_, String>(0)?, r.get::<_, u32>(1)?, r.get::<_, u32>(2)?)))? {
            let (day, secs, listened) = row?;
            let Some(n) = day_number(&day) else { continue };
            p.weekdays[(n + 3).rem_euclid(7) as usize] += secs; // 1970-01-01 was a Thursday
            p.days_read += u32::from(secs > 0);
            p.listened += listened;
        }
        p.top_hour = (0..24).filter(|h| hours[*h as usize] > 0).max_by_key(|h| hours[*h as usize]);
        (p.chapters, p.novels, p.words) = self.conn.query_row(
            "SELECT COUNT(*), COUNT(DISTINCT r.book_id), COALESCE(SUM(c.word_count), 0)
             FROM chapter_reads r JOIN chapters c ON c.id = r.chapter_id WHERE r.day BETWEEN ?1 AND ?2",
            params![a, b],
            |r| Ok((r.get(0)?, r.get(1)?, r.get::<_, i64>(2)? as u64)),
        )?;
        let mut st = self.conn.prepare(
            "SELECT t.book_id, SUM(t.seconds) FROM reading_time t JOIN books b ON b.id = t.book_id
             WHERE t.day BETWEEN ?1 AND ?2 AND b.hidden_at IS NULL AND b.deleted_at IS NULL
             GROUP BY t.book_id ORDER BY 2 DESC LIMIT 100",
        )?;
        p.most_read = st.query_map(params![a, b], |r| Ok((r.get(0)?, r.get(1)?)))?.collect::<rusqlite::Result<_>>()?;
        let mut st = self.conn.prepare(
            "SELECT COALESCE(m.genres, '[]'), SUM(t.seconds) FROM reading_time t JOIN books b ON b.id = t.book_id
             LEFT JOIN novel_meta m ON m.book_id = t.book_id
             WHERE t.day BETWEEN ?1 AND ?2 AND b.hidden_at IS NULL GROUP BY t.book_id",
        )?;
        let mut genres: Vec<(String, u32)> = Vec::new();
        for row in st.query_map(params![a, b], |r| Ok((r.get::<_, String>(0)?, r.get::<_, u32>(1)?)))? {
            let (json, secs) = row?;
            let list: Vec<String> = serde_json::from_str(&json).unwrap_or_default();
            let list: Vec<&str> = list.iter().map(|g| g.trim()).filter(|g| !g.is_empty()).collect();
            for g in &list {
                let share = secs / list.len() as u32;
                match genres.iter_mut().find(|(n, _)| n.eq_ignore_ascii_case(g)) {
                    Some((_, s)) => *s += share,
                    None => genres.push(((*g).to_string(), share)),
                }
            }
        }
        genres.sort_by(|x, y| y.1.cmp(&x.1).then_with(|| x.0.cmp(&y.0)));
        p.genres = genres;
        Ok(p)
    }

    /// The month `from..=to` against `prev_from..from` (Figma 7.10).
    pub fn recap(&self, from: i64, to: i64, prev_from: i64) -> Result<Recap> {
        let chapters_between = |a: i64, b: i64| -> Result<u32> {
            Ok(self.conn.query_row(
                "SELECT COUNT(*) FROM chapter_reads WHERE day BETWEEN ?1 AND ?2",
                params![day_name(a), day_name(b)],
                |r| r.get(0),
            )?)
        };
        let p = self.period(from, to)?;
        let goal = (self.stats_prefs()?.goal_minutes * 60).max(1);
        let (mut run, mut longest) = (0u32, 0u32);
        for s in self.seconds_by_day(from, to)? {
            run = if s >= goal { run + 1 } else { 0 };
            longest = longest.max(run);
        }
        let (a, b) = (day_name(from), day_name(to));
        let finished = self.conn.query_row(
            "SELECT COUNT(DISTINCT b.id) FROM chapter_reads r JOIN chapters c ON c.id = r.chapter_id
             JOIN books b ON b.id = r.book_id
             WHERE r.day BETWEEN ?1 AND ?2 AND b.total_chapters > 0 AND c.chapter_index = b.total_chapters - 1",
            params![a, b],
            |r| r.get(0),
        )?;
        let most_read = match p.most_read.first() {
            Some(&(book, secs)) => Some((
                book,
                self.conn.query_row(
                    "SELECT COUNT(*) FROM chapter_reads WHERE book_id = ?1 AND day BETWEEN ?2 AND ?3",
                    params![book, a, b],
                    |r| r.get(0),
                )?,
                secs,
            )),
            None => None,
        };
        let mut weeks = [0u32; 4];
        for (i, w) in weeks.iter_mut().enumerate() {
            let start = from + 7 * i as i64;
            let end = if i == 3 { to } else { start + 6 };
            *w = chapters_between(start, end)?;
        }
        Ok(Recap {
            chapters: p.chapters,
            previous_chapters: chapters_between(prev_from, from - 1)?,
            seconds: p.seconds,
            finished,
            longest_streak: longest,
            top_genre: self.genre_groups(from, to)?.into_iter().find(|g| g.name != OTHER).map(|g| g.name),
            most_read,
            top_books: p.most_read.iter().take(3).map(|m| m.0).collect(),
            weeks,
        })
    }

    /// The first day you read, if any.
    pub fn first_reading_day(&self) -> Result<Option<i64>> {
        let first: Option<String> = self.conn.query_row("SELECT MIN(day) FROM reading_time", [], |r| r.get(0))?;
        Ok(first.as_deref().and_then(day_number))
    }

    /// Your Library tiles (Figma 7.3): `[in library, started, finished, tracked]`.
    pub fn library_counts(&self) -> Result<[u32; 4]> {
        let q = |sql: &str| -> Result<u32> { Ok(self.conn.query_row(sql, [], |r| r.get(0))?) };
        const LIVE: &str = "b.in_library = 1 AND b.hidden_at IS NULL AND b.deleted_at IS NULL";
        Ok([
            q(&format!("SELECT COUNT(*) FROM books b WHERE {LIVE}"))?,
            q(&format!(
                "SELECT COUNT(*) FROM books b WHERE {LIVE} AND (EXISTS (SELECT 1 FROM chapter_reads r WHERE r.book_id = b.id)
                 OR EXISTS (SELECT 1 FROM reading_time t WHERE t.book_id = b.id))"
            ))?,
            q(&format!(
                "SELECT COUNT(*) FROM books b WHERE {LIVE} AND b.total_chapters > 0 AND EXISTS (SELECT 1 FROM chapter_reads r
                 JOIN chapters c ON c.id = r.chapter_id WHERE r.book_id = b.id AND c.chapter_index = b.total_chapters - 1)"
            ))?,
            q(&format!("SELECT COUNT(*) FROM books b WHERE {LIVE} AND EXISTS (SELECT 1 FROM book_tracks t WHERE t.book_id = b.id)"))?,
        ])
    }

    /// All awards with progress. Just for fun: nothing expires or is taken away.
    pub fn awards(&self, today: i64) -> Result<Vec<Award>> {
        let (_, streak) = self.streak(today)?;
        let q = |sql: &str| -> Result<u32> { Ok(self.conn.query_row(sql, [], |r| r.get(0))?) };
        let chapters = q("SELECT COUNT(*) FROM chapter_reads")?;
        let late = q("SELECT COUNT(DISTINCT day) FROM reading_time WHERE hour >= 23 OR hour < 4")?;
        let early = q("SELECT COUNT(DISTINCT day) FROM reading_time WHERE hour BETWEEN 4 AND 6")?;
        let marathon = q("SELECT COALESCE(MAX(s), 0) FROM (SELECT SUM(seconds) s FROM reading_time GROUP BY day)")? / 60;
        let finished = q("SELECT COUNT(*) FROM books b WHERE b.total_chapters > 0 AND EXISTS (SELECT 1 FROM chapter_reads r
                          JOIN chapters c ON c.id = r.chapter_id WHERE r.book_id = b.id AND c.chapter_index = b.total_chapters - 1)")?;
        let a = |id, title, goal: &str, progress: u32, target| Award { id, title, goal: goal.into(), progress: progress.min(target), target };
        Ok(vec![
            a("first-week", "First Week", "7 days in a row", streak.best, 7),
            a("bookworm", "Bookworm", "100 chapters", chapters, 100),
            a("night-owl", "Night Owl", "20 late nights", late, 20),
            a("finisher", "Finisher", "10 novels", finished, 10),
            a("early-bird", "Early Bird", "20 early mornings", early, 20),
            a("marathon", "Marathon", "3 hours in a day", marathon, 180),
            a("month", "Month Strong", "30 days in a row", streak.best, 30),
            a("library", "Library Card", "1,000 chapters", chapters, 1000),
        ])
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::storage::Store;

    const DAY: i64 = 86_400;

    #[test]
    fn calendar_round_trip() {
        assert_eq!(civil(0), (1970, 1, 1));
        assert_eq!(day_name(days_from_civil(2026, 11, 28)), "2026-11-28");
        assert_eq!(day_number("2024-02-29").map(civil), Some((2024, 2, 29)));
        for d in [-1000, 0, 11_000, 20_500, 60_000] {
            let (y, m, dd) = civil(d);
            assert_eq!(days_from_civil(y, m, dd), d);
        }
        assert_eq!(local(23 * 3600 + 1800, 60), (1, 0), "23:30 UTC is 00:30 next day at UTC+1");
        assert_eq!(local(30 * 60, -300), (-1, 19));
    }

    #[test]
    fn reminder_skips_days_already_read() {
        let (_d, store, book) = store();
        let today = days_from_civil(2026, 12, 21);
        let at = today * DAY + 10 * 3600;
        let (t, x) = store.reminder(today).unwrap().unwrap();
        assert_eq!((t.as_str(), x.as_str()), ("Time to read", "Your library is open where you left off."));
        store.conn.execute("UPDATE books SET last_read_at = 1 WHERE id = ?1", [book]).unwrap();
        assert_eq!(store.reminder(today).unwrap().unwrap(), ("Walk".into(), "Pick up where you left off.".into()));
        store.record_reading_at(at, book, 600, 0).unwrap();
        assert_eq!(store.reminder(today).unwrap().unwrap().1, "20 more minutes reaches today's goal.");
        store.record_reading_at(at, book, 1200, 0).unwrap();
        assert_eq!(store.reminder(today).unwrap(), None, "goal met: no reminder");
        assert!(store.reminder(today + 1).unwrap().is_some());
    }

    #[test]
    fn imported_reading_counts_once() {
        let (_d, store, book) = store();
        let day = days_from_civil(2026, 3, 4);
        for _ in 0..2 {
            store.import_reading(day * DAY + 12 * 3600, book, 1800, 0).unwrap();
        }
        assert_eq!(store.seconds_by_day(day, day).unwrap(), [1800]);
    }

    /// A TXT novel of `chapters` chapters with these tags (JSON).
    fn tagged(store: &mut Store, name: &str, chapters: usize, genres: &str) -> i64 {
        let text: String = (1..=chapters).map(|i| format!("Chapter {i}\n\n{name} says {i}.\n\n")).collect();
        let id = store.import_bytes(&format!("{name}.txt"), text.as_bytes()).unwrap();
        store.conn.execute("INSERT INTO novel_meta(book_id, genres, fetched_at) VALUES (?1, ?2, 0)", params![id, genres]).unwrap();
        id
    }

    #[test]
    fn each_novel_counts_under_its_most_read_genre() {
        let (_d, mut store, _) = store();
        let day = days_from_civil(2026, 12, 1);
        let a = tagged(&mut store, "A", 2, r#"["Action","Fantasy"]"#);
        let b = tagged(&mut store, "B", 2, r#"["fantasy"]"#);
        let c = tagged(&mut store, "C", 2, "[]");
        for (id, secs) in [(a, 900), (b, 1800), (c, 600)] {
            store.record_reading_at(day * DAY, id, secs, 0).unwrap();
        }
        let g = store.genre_groups(day, day).unwrap();
        assert_eq!(g.iter().map(|g| (g.name.as_str(), g.seconds)).collect::<Vec<_>>(), [("Fantasy", 2700), ("Other", 600)]);
        assert_eq!(g[0].novels, [("B".to_string(), 1800), ("A".to_string(), 900)]);
        assert_eq!(store.recap(day, day + 30, day - 30).unwrap().top_genre.as_deref(), Some("Fantasy"), "the recap agrees");
        store.conn.execute("UPDATE books SET hidden_at = 1 WHERE id = ?1", [b]).unwrap();
        let g = store.genre_groups(day, day).unwrap();
        assert_eq!((g[0].name.as_str(), g[0].seconds), ("Action", 900), "a tie goes by name; hidden novels stay out");
    }

    #[test]
    fn small_genres_fold_into_other_last() {
        let (_d, mut store, _) = store();
        let day = days_from_civil(2026, 12, 1);
        for (i, g) in ["Drama", "Comedy", "Horror", "Mystery", "Romance", "Other"].iter().enumerate() {
            let id = tagged(&mut store, g, 1, &format!("[\"{g}\"]"));
            store.record_reading_at(day * DAY, id, 600 - 100 * i as u32, 0).unwrap();
        }
        let g = store.genre_groups(day, day).unwrap();
        assert_eq!(g.len(), 5);
        assert_eq!((g[0].name.as_str(), g[4].name.as_str(), g[4].seconds, g[4].novels.len()), ("Drama", "Other", 300, 2));
    }

    #[test]
    fn overall_covers_fourteen_weeks_and_strength_ignores_short_novels() {
        let (_d, mut store, book) = store();
        let today = days_from_civil(2026, 12, 29);
        let outside = days_from_civil(2026, 9, 27);
        store.record_reading_at(today * DAY + 21 * 3600, book, 600, 0).unwrap();
        store.record_reading_at(outside * DAY + 21 * 3600, book, 600, 0).unwrap();
        for (name, chapters, upto) in [("A", 30, 26), ("B", 30, 25), ("C", 30, 1), ("D", 10, 10)] {
            let id = tagged(&mut store, name, chapters, r#"["Fantasy","Rare"]"#);
            for c in store.chapters(id).unwrap().iter().take(upto) {
                store.record_chapter_read_at(today * DAY, c.id, 0).unwrap();
            }
            if name != "A" {
                store.conn.execute(r#"UPDATE novel_meta SET genres = '["fantasy"]' WHERE book_id = ?1"#, [id]).unwrap();
            }
        }
        let o = store.overall(today).unwrap();
        assert_eq!((o.from, o.days.len()), (days_from_civil(2026, 9, 28), 98));
        assert_eq!((o.days.iter().sum::<u32>(), o.hours[21]), (600, 600));
        assert_eq!(o.strength, [GenreKept { name: "Fantasy".into(), kept: 1, started: 3 }]);
    }

    #[test]
    fn pace_needs_five_chapters_in_28_days() {
        let (_d, mut store, _) = store();
        let today = days_from_civil(2026, 12, 29);
        let id = tagged(&mut store, "A", 6, "[]");
        let ch = store.chapters(id).unwrap();
        store.record_chapter_read_at((today - 28) * DAY, ch[5].id, 0).unwrap(); // too long ago
        store.record_reading_at(today * DAY, id, 2400, 0).unwrap();
        for c in &ch[..4] {
            store.record_chapter_read_at(today * DAY, c.id, 0).unwrap();
        }
        assert_eq!(store.pace(today).unwrap(), None);
        store.record_chapter_read_at((today - 27) * DAY, ch[4].id, 0).unwrap();
        store.record_reading_at((today - 27) * DAY, id, 600, 0).unwrap();
        assert_eq!(store.pace(today).unwrap(), Some(600));
    }

    #[test]
    fn no_goal_is_kept_and_any_reading_counts() {
        let (_d, store, book) = store();
        let day = days_from_civil(2026, 12, 1);
        store.set_stats_prefs(StatsPrefs { goal_minutes: 0, ..Default::default() }).unwrap();
        assert_eq!(store.stats_prefs().unwrap().goal_minutes, 0);
        store.record_reading_at(day * DAY, book, 40, 0).unwrap();
        assert_eq!(store.streak(day).unwrap().1.current, 1);
        assert_eq!(store.reminder(day).unwrap(), None);
        store.set_stats_prefs(StatsPrefs { goal_minutes: 2, ..Default::default() }).unwrap();
        assert_eq!(store.stats_prefs().unwrap().goal_minutes, 5);
    }

    fn store() -> (tempfile::TempDir, Store, i64) {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path()).unwrap();
        let id = store.import_bytes("Walk.txt", b"Chapter 1\n\nA.\n\nChapter 2\n\nB.").unwrap();
        (dir, store, id)
    }

    #[test]
    fn streak_with_rest_days_and_timezone_change() {
        let (_d, store, book) = store();
        let nov1 = days_from_civil(2026, 11, 1);
        let at = |day: i64, hour: i64| day * DAY + hour * 3600;
        // Nov 1–3 read 30 min at 21:00 in Dhaka (UTC+6).
        for d in 0..3 {
            store.record_reading_at(at(nov1 + d, 15), book, 1800, 360).unwrap();
        }
        // Flew to New York (UTC-5): Nov 4, 20:00 local is Nov 5 01:00 UTC; still Nov 4 for the streak.
        store.record_reading_at(at(nov1 + 4, 1), book, 1800, -300).unwrap();
        // Nov 5, 6 missed (two rest days), Nov 7 read, Nov 8 missed (no rest left), Nov 9 read.
        store.record_reading_at(at(nov1 + 6, 18), book, 1800, -300).unwrap();
        store.record_reading_at(at(nov1 + 8, 18), book, 1800, -300).unwrap();
        // Short day doesn't count.
        store.record_reading_at(at(nov1 + 9, 18), book, 600, -300).unwrap();

        let (marks, s) = store.streak(nov1 + 8).unwrap();
        let m: Vec<DayMark> = marks.iter().map(|(_, m)| *m).collect();
        use DayMark::*;
        assert_eq!(m, [Done, Done, Done, Done, Rest, Rest, Done, Missed, Done]);
        assert_eq!((s.current, s.best, s.rest_used), (1, 5, 2));

        // "Yesterday was a rest day" (7.15): on Nov 7 (yesterday Nov 6 rested), once; not on Nov 8.
        assert_eq!(store.rest_day_notice(nov1 + 7).unwrap(), None);
        assert_eq!(store.rest_day_notice(nov1 + 6).unwrap(), Some((5, 0)));
        assert_eq!(store.rest_day_notice(nov1 + 6).unwrap(), None, "once a day");
        // Today (Nov 10) only 10 minutes so far: still open, streak not broken.
        let (marks, s) = store.streak(nov1 + 9).unwrap();
        assert_eq!(marks.last().unwrap().1, Open);
        assert_eq!(s.current, 1);

        // A new month brings new rest days.
        let dec1 = days_from_civil(2026, 12, 1);
        store.record_reading_at(at(dec1 - 1, 18), book, 1800, 0).unwrap(); // Nov 30
        store.record_reading_at(at(dec1 + 1, 18), book, 1800, 0).unwrap(); // Dec 2
        let (_, s) = store.streak(dec1 + 1).unwrap();
        assert_eq!((s.current, s.rest_used), (2, 1));
    }

    #[test]
    fn library_counts_and_first_day() {
        let (_d, store, book) = store();
        assert_eq!(store.first_reading_day().unwrap(), None);
        assert_eq!(store.library_counts().unwrap(), [1, 0, 0, 0]);
        store.record_reading_at(9 * DAY, book, 60, 0).unwrap();
        assert_eq!(store.library_counts().unwrap(), [1, 1, 0, 0], "reading time alone counts as started");
        let ch = store.chapters(book).unwrap();
        store.record_chapter_read_at(DAY, ch[0].id, 0).unwrap();
        assert_eq!(store.library_counts().unwrap(), [1, 1, 0, 0]);
        store.record_chapter_read_at(DAY, ch[1].id, 0).unwrap();
        store.record_reading_at(5 * DAY, book, 600, 0).unwrap();
        assert_eq!(store.library_counts().unwrap(), [1, 1, 1, 0]);
        assert_eq!(store.first_reading_day().unwrap(), Some(5), "earliest day wins");
    }

    #[test]
    fn insights_records_and_milestones() {
        let (_d, mut store, book) = store();
        let mon = days_from_civil(2026, 11, 23);
        let ch = store.chapters(book).unwrap();
        // Monday 21:00 30 min (10 listened), Saturday 07:00 20 min; both chapters on Saturday.
        store.record_reading_at(mon * DAY + 21 * 3600, book, 1800, 0).unwrap();
        store.record_listened_at(mon * DAY + 21 * 3600, book, 600, 0).unwrap();
        store.record_reading_at((mon + 5) * DAY + 7 * 3600, book, 1200, 0).unwrap();
        for c in &ch {
            store.record_chapter_read_at((mon + 5) * DAY, c.id, 0).unwrap();
        }
        let p = store.period(mon, mon + 6).unwrap();
        assert_eq!((p.days_read, p.listened, p.weekdays), (2, 600, [1800, 0, 0, 0, 0, 1200, 0]));
        assert_eq!(p.parts_of_day, [1200, 0, 1800, 0], "21:00 is evening, 07:00 morning");

        let r = store.records(mon + 6).unwrap();
        assert_eq!(r.biggest_day, Some((mon, 1800, 0, vec![book])));
        assert_eq!(r.binge, Some((book, 2, mon + 5)));
        assert_eq!(r.month, Some((2026, 11, 1, vec![book])));
        assert_eq!(r.streak, Some((mon, mon)), "a 30-minute goal: Saturday's 20 minutes don't count");

        // The 10th novel: ten books, one chapter each, a day apart.
        let mut ids = vec![book];
        for i in 0..9 {
            ids.push(store.import_bytes(&format!("B{i}.txt"), format!("Chapter 1\n\nBook {i}.\n\nChapter 2\n\nB.").as_bytes()).unwrap());
        }
        for (i, id) in ids.iter().enumerate().skip(1) {
            let c = store.chapters(*id).unwrap()[0].id;
            store.record_chapter_read_at((mon + 10 + i as i64) * DAY, c, 0).unwrap();
        }
        let m = store.milestones().unwrap();
        assert_eq!(m.len(), 10);
        assert_eq!((m[0].target, m[0].count, m[0].day, m[0].book), (10, 10, Some(mon + 19), Some(ids[9])));
        assert_eq!((m[1].count, m[1].day), (10, None));
        assert_eq!((m[5].novel, m[5].target, m[5].count), (false, 1000, 11));
        store.conn.execute("UPDATE books SET hidden_at = 1 WHERE id = ?1", [ids[9]]).unwrap();
        assert_eq!(store.milestones().unwrap()[0].book, None, "a hidden novel's cover stays out");
    }

    #[test]
    fn incognito_keeps_nothing_and_chapters_count_once() {
        let (_d, store, book) = store();
        let ch = store.chapters(book).unwrap();
        store.record_chapter_read_at(DAY, ch[0].id, 0).unwrap();
        store.record_chapter_read_at(3 * DAY, ch[0].id, 0).unwrap();
        let n: u32 = store.conn.query_row("SELECT COUNT(*) FROM chapter_reads", [], |r| r.get(0)).unwrap();
        assert_eq!(n, 1);
        store.record_reading_at(DAY + 23 * 3600, book, 600, 0).unwrap();
        store.record_reading_at(DAY + 9 * 3600, book, 300, 0).unwrap();
        let p = store.period(1, 3).unwrap();
        assert_eq!((p.seconds, p.chapters, p.novels, p.top_hour), (900, 1, 1, Some(23)));
        assert_eq!(p.parts_of_day, [300, 0, 0, 600]);
        assert_eq!(p.most_read, [(book, 900)]);
        assert!(p.genres.is_empty(), "an imported TXT has no genres");
        store.conn.execute("INSERT INTO novel_meta(book_id, genres, fetched_at) VALUES (?1, '[\"Fantasy\",\"Action\"]', 0)", [book]).unwrap();
        assert_eq!(store.period(1, 3).unwrap().genres, [("Action".to_string(), 450), ("Fantasy".to_string(), 450)]);
        let r = store.recap(0, 6, -7).unwrap();
        assert_eq!((r.chapters, r.seconds, r.weeks, r.most_read), (1, 900, [1, 0, 0, 0], Some((book, 1, 900))));
        let night = store.awards(3).unwrap().into_iter().find(|a| a.id == "night-owl").unwrap();
        assert_eq!((night.progress, night.target), (1, 20));
        store.set_history_paused(true).unwrap();
        store.record_reading_at(DAY, book, 600, 0).unwrap();
        assert_eq!(store.seconds_by_day(1, 1).unwrap(), [900]);
    }
}
