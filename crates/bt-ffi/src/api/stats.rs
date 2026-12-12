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

/// Week, Month or Year (Figma 7.3, 7.4, 7.5 segments).
pub enum StatsRange {
    Week,
    Month,
    Year,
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
    })
}
