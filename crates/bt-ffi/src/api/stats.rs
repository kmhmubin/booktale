//! Statistics, daily goal and streak (Figma 7.3–7.15). The app passes its UTC offset in minutes
//! (`DateTime.now().timeZoneOffset`) so days are the phone's local days.

pub use bt_core::stats::StatsPrefs;
use bt_core::stats::{DayMark, civil, days_from_civil, local};
use flutter_rust_bridge::frb;

use super::library::{BookItem, book_item, with};

#[frb(mirror(StatsPrefs))]
pub struct _StatsPrefs {
    pub goal_minutes: u32,
    pub streak_goal: u32,
    pub rest_notice_day: Option<i64>,
}

/// Week, Month, Year or All Time (Figma 7.3, 7.4, 7.5, 7.5b segments).
pub enum StatsRange {
    Week,
    Month,
    Year,
    All,
}

/// A streak day: `done`, `rest`, `missed` or `open` (today not met yet, or still to come).
pub struct StreakDay {
    /// Unix day number (days since 1970-01-01, local).
    pub day: i64,
    pub mark: String,
}

pub struct StatsBar {
    /// "M", "W2", "Jan".
    pub label: String,
    pub seconds: u32,
}

pub struct MostRead {
    pub book: BookItem,
    pub seconds: u32,
}

pub struct AwardItem {
    pub id: String,
    pub title: String,
    pub goal: String,
    pub progress: u32,
    pub target: u32,
}

/// Everything on the Statistics page for one range.
pub struct StatsView {
    pub today: i64,
    /// First and last day of the range (day numbers), for "Nov 23 – 29" under the total.
    pub from: i64,
    pub to: i64,
    /// Your Library tiles: in library, started, finished, tracked.
    pub library_counts: Vec<u32>,
    pub today_seconds: u32,
    pub goal_minutes: u32,
    pub streak: u32,
    pub best_streak: u32,
    pub rest_used: u32,
    /// Monday to Sunday of this week.
    pub week: Vec<StreakDay>,
    pub bars: Vec<StatsBar>,
    pub seconds: u32,
    /// Same length of time just before (last week, last month, last year), for "↑ 38% vs last week".
    pub previous_seconds: u32,
    /// Days of the range so far, for "Avg 53 min a day".
    pub days_so_far: u32,
    pub chapters: u32,
    pub novels: u32,
    pub words: u64,
    pub parts_of_day: Vec<u32>,
    pub top_hour: Option<u32>,
    pub most_read: Vec<MostRead>,
    pub awards: Vec<AwardItem>,
    /// Top genres (Figma 7.6): `(name, seconds)`, most first.
    pub genres: Vec<GenreShare>,
}

pub struct GenreShare {
    pub name: String,
    pub seconds: u32,
}

/// Reading Recap (Figma 7.10).
pub struct RecapView {
    pub year: i32,
    /// 1–12.
    pub month: u32,
    pub chapters: u32,
    pub previous_chapters: u32,
    pub seconds: u32,
    pub finished: u32,
    pub longest_streak: u32,
    pub top_genre: Option<String>,
    pub most_read: Option<MostRead>,
    pub most_read_chapters: u32,
    pub weeks: Vec<u32>,
}

/// The month before this one (`previous`) or this month so far.
pub fn stats_recap(previous: bool, offset_minutes: i32) -> Result<RecapView, String> {
    let today = local(bt_core::storage::now(), offset_minutes).0;
    let (y, m, _) = civil(today);
    let (y, m) = if !previous { (y, m) } else if m == 1 { (y - 1, 12) } else { (y, m - 1) };
    let first = days_from_civil(y, m, 1);
    let (ny, nm) = if m == 12 { (y + 1, 1) } else { (y, m + 1) };
    let (py, pm) = if m == 1 { (y - 1, 12) } else { (y, m - 1) };
    let r = with(|s| s.recap(first, days_from_civil(ny, nm, 1) - 1, days_from_civil(py, pm, 1)))?;
    let mut most_read = None;
    let mut most_read_chapters = 0;
    if let Some((id, chapters, seconds)) = r.most_read {
        most_read = book_item(id)?.map(|book| MostRead { book, seconds });
        most_read_chapters = chapters;
    }
    Ok(RecapView {
        year: y,
        month: m,
        chapters: r.chapters,
        previous_chapters: r.previous_chapters,
        seconds: r.seconds,
        finished: r.finished,
        longest_streak: r.longest_streak,
        top_genre: r.top_genre,
        most_read,
        most_read_chapters,
        weeks: r.weeks.to_vec(),
    })
}

fn mark(m: DayMark) -> String {
    match m {
        DayMark::Done => "done",
        DayMark::Rest => "rest",
        DayMark::Missed => "missed",
        DayMark::Open => "open",
    }
    .into()
}

/// Add reading time (the reader sends it every half minute of active reading and when it closes). Returns the
/// streak when this met today's goal, for Day Complete (7.13).
pub fn stats_record(book_id: i64, seconds: u32, offset_minutes: i32) -> Result<Option<u32>, String> {
    if !with(|s| s.record_reading(book_id, seconds, offset_minutes))? {
        return Ok(None);
    }
    let today = local(bt_core::storage::now(), offset_minutes).0;
    Ok(Some(with(|s| s.streak(today))?.1.current))
}

/// Reading time from another app's backup: `seconds` read in `book_id` on the day holding unix time `at`.
pub fn stats_import(book_id: i64, at: i64, seconds: u32, offset_minutes: i32) -> Result<(), String> {
    with(|s| s.import_reading(at, book_id, seconds, offset_minutes))
}

/// "Yesterday was a rest day" (7.15): shown once, on the first open of the day after a rest day.
pub struct RestNotice {
    pub streak: u32,
    pub rest_left: u32,
}

pub fn rest_day_notice(offset_minutes: i32) -> Result<Option<RestNotice>, String> {
    let today = local(bt_core::storage::now(), offset_minutes).0;
    Ok(with(|s| s.rest_day_notice(today))?.map(|(streak, rest_left)| RestNotice { streak, rest_left }))
}

/// The reader passed the end of a chapter.
pub fn stats_chapter_read(chapter_id: i64, offset_minutes: i32) -> Result<(), String> {
    with(|s| s.record_chapter_read(chapter_id, offset_minutes))
}

pub fn stats_prefs() -> Result<StatsPrefs, String> {
    with(|s| s.stats_prefs())
}

pub fn set_stats_prefs(prefs: StatsPrefs) -> Result<(), String> {
    with(|s| s.set_stats_prefs(prefs))
}

/// Day marks from the first read day up to today, for the streak calendar (7.11).
pub fn streak_days(offset_minutes: i32) -> Result<Vec<StreakDay>, String> {
    let today = local(bt_core::storage::now(), offset_minutes).0;
    Ok(with(|s| s.streak(today))?.0.into_iter().map(|(day, m)| StreakDay { day, mark: mark(m) }).collect())
}

pub fn stats_view(range: StatsRange, offset_minutes: i32) -> Result<StatsView, String> {
    let today = local(bt_core::storage::now(), offset_minutes).0;
    stats_view_on(range, today)
}

fn stats_view_on(range: StatsRange, today: i64) -> Result<StatsView, String> {
    let (y, m, _) = civil(today);
    let monday = today - (today + 3).rem_euclid(7); // 1970-01-01 was a Thursday
    let (from, to, prev_from) = match range {
        StatsRange::Week => (monday, monday + 6, monday - 7),
        StatsRange::Month => {
            let first = days_from_civil(y, m, 1);
            let (ny, nm) = if m == 12 { (y + 1, 1) } else { (y, m + 1) };
            let (py, pm) = if m == 1 { (y - 1, 12) } else { (y, m - 1) };
            (first, days_from_civil(ny, nm, 1) - 1, days_from_civil(py, pm, 1))
        }
        StatsRange::Year => (days_from_civil(y, 1, 1), days_from_civil(y, 12, 31), days_from_civil(y - 1, 1, 1)),
        // Nothing before it to compare with: prev is an empty range.
        StatsRange::All => {
            let first = with(|s| s.first_reading_day())?.unwrap_or(today).min(today);
            (first, today, first)
        }
    };
    let goal = with(|s| s.stats_prefs())?.goal_minutes;
    let (marks, streak) = with(|s| s.streak(today))?;
    let days = with(|s| s.seconds_by_day(from, to))?;
    let prev = with(|s| s.seconds_by_day(prev_from, from - 1))?;
    // Compare the same stretch: this range so far against the start of the previous one.
    let so_far = (today - from + 1).clamp(1, to - from + 1) as usize;
    let previous_seconds = prev.iter().take(so_far).sum();
    let bars = match range {
        StatsRange::Week => ["M", "T", "W", "T", "F", "S", "S"]
            .iter()
            .zip(&days)
            .map(|(l, s)| StatsBar { label: (*l).into(), seconds: *s })
            .collect(),
        StatsRange::Month => days
            .chunks(7)
            .enumerate()
            .map(|(i, c)| StatsBar { label: format!("W{}", i + 1), seconds: c.iter().sum() })
            .collect(),
        StatsRange::Year => {
            const NAMES: [&str; 12] = ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"];
            (1..=12)
                .map(|mo| {
                    let a = (days_from_civil(y, mo, 1) - from) as usize;
                    let b = if mo == 12 { days.len() } else { (days_from_civil(y, mo + 1, 1) - from) as usize };
                    StatsBar { label: NAMES[mo as usize - 1].into(), seconds: days[a..b].iter().sum() }
                })
                .collect()
        }
        // One bar a year since you started.
        StatsRange::All => (civil(from).0..=y)
            .map(|yr| {
                let a = (days_from_civil(yr, 1, 1) - from).max(0) as usize;
                let b = ((days_from_civil(yr + 1, 1, 1) - from) as usize).min(days.len());
                StatsBar { label: yr.to_string(), seconds: days[a..b].iter().sum() }
            })
            .collect(),
    };
    let p = with(|s| s.period(from, to))?;
    let mut most_read = Vec::new();
    for (id, seconds) in p.most_read {
        if let Some(book) = book_item(id)? {
            most_read.push(MostRead { book, seconds });
        }
    }
    let week = (monday..monday + 7)
        .map(|d| StreakDay {
            day: d,
            mark: marks.iter().find(|(x, _)| *x == d).map_or_else(
                || if d < today { "missed".into() } else { "open".into() },
                |(_, m)| mark(*m),
            ),
        })
        .collect();
    Ok(StatsView {
        today,
        from,
        to,
        library_counts: with(|s| s.library_counts())?.to_vec(),
        today_seconds: with(|s| s.seconds_by_day(today, today))?[0],
        goal_minutes: goal,
        streak: streak.current,
        best_streak: streak.best,
        rest_used: streak.rest_used,
        week,
        bars,
        seconds: days.iter().sum(),
        previous_seconds,
        days_so_far: so_far as u32,
        chapters: p.chapters,
        novels: p.novels,
        words: p.words,
        parts_of_day: p.parts_of_day.to_vec(),
        top_hour: p.top_hour,
        most_read,
        awards: with(|s| s.awards(today))?
            .into_iter()
            .map(|a| AwardItem { id: a.id.into(), title: a.title.into(), goal: a.goal, progress: a.progress, target: a.target })
            .collect(),
        genres: p.genres.into_iter().map(|(name, seconds)| GenreShare { name, seconds }).collect(),
    })
}
