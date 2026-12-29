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
    /// "M", "15–21", "J", "2026".
    pub label: String,
    pub seconds: u32,
    /// Holds today.
    pub now: bool,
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
    /// Days with reading, for "Days read" and "Time per reading day".
    pub days_read: u32,
    /// Seconds read on Mondays … Sundays (Figma 7.7 By weekday).
    pub weekdays: Vec<u32>,
    /// Seconds of the range spent listening (TTS).
    pub listened: u32,
    /// Reading Activity (Figma 7.6): seconds a day for the last 52 weeks, from `activity_from` (a Monday) to
    /// this Sunday.
    pub activity: Vec<u32>,
    pub activity_from: i64,
    /// First day of the latest earlier week/month/year that read more than this one so far, when that is older
    /// than the one just before ("your best week since October").
    pub best_since: Option<i64>,
    /// Nothing earlier read more, and there was reading before ("your best week yet").
    pub best_ever: bool,
    /// The last seven days, ending today.
    pub last_days: Vec<StreakDay>,
    /// Seconds a chapter takes you lately; none until there is enough to tell.
    pub pace_seconds: Option<u32>,
    /// Where Your Hours Go: up to four genres, then "Other".
    pub genre_groups: Vec<GenreGroupView>,
}

pub struct GenreNovel {
    pub title: String,
    pub seconds: u32,
}

pub struct GenreGroupView {
    pub name: String,
    pub seconds: u32,
    /// Most read first.
    pub novels: Vec<GenreNovel>,
}

/// Genre Strength: novels of a genre you started, and those you read past chapter 25.
pub struct GenreKeptView {
    pub name: String,
    pub kept: u32,
    pub started: u32,
}

/// The Overall half of the page: seconds a day from `from` (a Monday, 14 weeks), and by hour over the same days.
pub struct OverallView {
    pub from: i64,
    pub today: i64,
    pub days: Vec<u32>,
    pub hours: Vec<u32>,
    pub strength: Vec<GenreKeptView>,
}

pub struct BadgeItem {
    pub id: String,
    pub progress: u32,
    pub target: u32,
    pub earned: bool,
    /// The day it was earned, when known.
    pub day: Option<i64>,
}

/// The Badges page: 30 badges and your records.
pub struct BadgesView {
    pub badges: Vec<BadgeItem>,
    pub biggest_day: Option<RecordDay>,
    pub binge: Option<RecordBinge>,
    pub streak_from: Option<i64>,
    pub streak_to: Option<i64>,
    pub best_streak: u32,
    pub month: Option<RecordMonth>,
}

pub fn stats_overall(offset_minutes: i32) -> Result<OverallView, String> {
    let today = local(bt_core::storage::now(), offset_minutes).0;
    let o = with(|s| s.overall(today))?;
    Ok(OverallView {
        from: o.from,
        today,
        days: o.days,
        hours: o.hours.to_vec(),
        strength: o.strength.into_iter().map(|g| GenreKeptView { name: g.name, kept: g.kept, started: g.started }).collect(),
    })
}

pub fn stats_badges(offset_minutes: i32) -> Result<BadgesView, String> {
    let today = local(bt_core::storage::now(), offset_minutes).0;
    let r = with(|s| s.records(today))?;
    Ok(BadgesView {
        badges: with(|s| s.badges(today))?
            .into_iter()
            .map(|b| BadgeItem { id: b.id.into(), progress: b.progress, target: b.target, earned: b.earned, day: b.day })
            .collect(),
        biggest_day: match r.biggest_day {
            Some((day, seconds, chapters, ids)) => Some(RecordDay { day, seconds, chapters, books: books(ids)? }),
            None => None,
        },
        binge: match r.binge {
            Some((id, chapters, day)) => book_item(id)?.map(|book| RecordBinge { book, chapters, day }),
            None => None,
        },
        streak_from: r.streak.map(|s| s.0),
        streak_to: r.streak.map(|s| s.1),
        best_streak: with(|s| s.streak(today))?.1.best,
        month: match r.month {
            Some((year, month, novels, ids)) => Some(RecordMonth { year, month, novels, books: books(ids)? }),
            None => None,
        },
    })
}

/// Achievements (Figma 7.8).
pub struct AchievementsView {
    pub biggest_day: Option<RecordDay>,
    pub binge: Option<RecordBinge>,
    pub streak_from: Option<i64>,
    pub streak_to: Option<i64>,
    pub best_streak: u32,
    pub month: Option<RecordMonth>,
    pub milestones: Vec<MilestoneItem>,
    pub awards: Vec<AwardItem>,
}

pub struct RecordDay {
    pub day: i64,
    pub seconds: u32,
    pub chapters: u32,
    pub books: Vec<BookItem>,
}

pub struct RecordBinge {
    pub book: BookItem,
    pub chapters: u32,
    pub day: i64,
}

pub struct RecordMonth {
    pub year: i32,
    pub month: u32,
    pub novels: u32,
    pub books: Vec<BookItem>,
}

/// "10th novel" or "1,000th chapter": reached on `day` with `book`, or `count` of `target` so far.
pub struct MilestoneItem {
    pub novel: bool,
    pub target: u32,
    pub count: u32,
    pub day: Option<i64>,
    pub book: Option<BookItem>,
}

fn books(ids: Vec<i64>) -> Result<Vec<BookItem>, String> {
    let mut out = Vec::new();
    for id in ids {
        out.extend(book_item(id)?);
    }
    Ok(out)
}

pub fn stats_achievements(offset_minutes: i32) -> Result<AchievementsView, String> {
    let today = local(bt_core::storage::now(), offset_minutes).0;
    let r = with(|s| s.records(today))?;
    let mut milestones = Vec::new();
    for m in with(|s| s.milestones())? {
        let book = match m.book {
            Some(id) => book_item(id)?,
            None => None,
        };
        milestones.push(MilestoneItem { novel: m.novel, target: m.target, count: m.count, day: m.day, book });
    }
    let binge = match r.binge {
        Some((id, chapters, day)) => book_item(id)?.map(|book| RecordBinge { book, chapters, day }),
        None => None,
    };
    Ok(AchievementsView {
        biggest_day: match r.biggest_day {
            Some((day, seconds, chapters, ids)) => Some(RecordDay { day, seconds, chapters, books: books(ids)? }),
            None => None,
        },
        binge,
        streak_from: r.streak.map(|s| s.0),
        streak_to: r.streak.map(|s| s.1),
        best_streak: with(|s| s.streak(today))?.1.best,
        month: match r.month {
            Some((year, month, novels, ids)) => Some(RecordMonth { year, month, novels, books: books(ids)? }),
            None => None,
        },
        milestones,
        awards: awards(today)?,
    })
}

fn awards(today: i64) -> Result<Vec<AwardItem>, String> {
    Ok(with(|s| s.awards(today))?
        .into_iter()
        .map(|a| AwardItem { id: a.id.into(), title: a.title.into(), goal: a.goal, progress: a.progress, target: a.target })
        .collect())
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
    /// The three novels read longest (Figma 7.3 banner).
    pub covers: Vec<BookItem>,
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
        covers: books(r.top_books)?,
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

/// Add reading time (the reader sends it every half minute of active reading and when it closes), `listened` of
/// it with TTS playing. Returns the streak when this met today's goal, for Day Complete (7.13).
pub fn stats_record(book_id: i64, seconds: u32, listened: u32, offset_minutes: i32) -> Result<Option<u32>, String> {
    let t = bt_core::storage::now();
    let met = with(|s| s.record_reading_at(t, book_id, seconds, offset_minutes))?;
    with(|s| s.record_listened_at(t, book_id, listened.min(seconds), offset_minutes))?;
    if !met {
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
            .enumerate()
            .map(|(i, (l, s))| StatsBar { label: (*l).into(), seconds: *s, now: from + i as i64 == today })
            .collect(),
        StatsRange::Month => days
            .chunks(7)
            .enumerate()
            .map(|(i, c)| {
                let (a, b) = (i * 7 + 1, i * 7 + c.len());
                StatsBar {
                    label: if a == b { a.to_string() } else { format!("{a}–{b}") },
                    seconds: c.iter().sum(),
                    now: (a..=b).contains(&(civil(today).2 as usize)),
                }
            })
            .collect(),
        StatsRange::Year => {
            const NAMES: [&str; 12] = ["J", "F", "M", "A", "M", "J", "J", "A", "S", "O", "N", "D"];
            (1..=12)
                .map(|mo| {
                    let a = (days_from_civil(y, mo, 1) - from) as usize;
                    let b = if mo == 12 { days.len() } else { (days_from_civil(y, mo + 1, 1) - from) as usize };
                    StatsBar { label: NAMES[mo as usize - 1].into(), seconds: days[a..b].iter().sum(), now: mo == m }
                })
                .collect()
        }
        // One bar a year since you started.
        StatsRange::All => (civil(from).0..=y)
            .map(|yr| {
                let a = (days_from_civil(yr, 1, 1) - from).max(0) as usize;
                let b = ((days_from_civil(yr + 1, 1, 1) - from) as usize).min(days.len());
                StatsBar { label: yr.to_string(), seconds: days[a..b].iter().sum(), now: yr == y }
            })
            .collect(),
    };
    // Earlier stretches of the same kind, newest first: (first day, seconds).
    let first = with(|s| s.first_reading_day())?.unwrap_or(today);
    let mut best_since = None;
    let mut best_ever = false;
    let seconds: u32 = days.iter().sum();
    if !matches!(range, StatsRange::All) && first < from && seconds > 0 {
        let past = with(|s| s.seconds_by_day(first, from - 1))?;
        let total = |a: i64, b: i64| -> u32 { past[(a.max(first) - first) as usize..=(b - first) as usize].iter().sum() };
        let mut end = from - 1;
        let mut k = 0;
        best_ever = true;
        while end >= first {
            let start = match range {
                StatsRange::Week => end - 6,
                StatsRange::Month => {
                    let (y, m, _) = civil(end);
                    days_from_civil(y, m, 1)
                }
                _ => days_from_civil(civil(end).0, 1, 1),
            };
            if total(start, end) >= seconds {
                best_ever = false;
                if k > 0 {
                    best_since = Some(start);
                }
                break;
            }
            k += 1;
            end = start - 1;
        }
    }
    let activity_from = monday - 7 * 51;
    let activity = with(|s| s.seconds_by_day(activity_from, monday + 6))?;
    let p = with(|s| s.period(from, to))?;
    let mut most_read = Vec::new();
    for (id, seconds) in p.most_read {
        if let Some(book) = book_item(id)? {
            most_read.push(MostRead { book, seconds });
        }
    }
    let marked = |d: i64| StreakDay {
        day: d,
        mark: marks.iter().rev().find(|(x, _)| *x == d).map_or_else(
            || if d < today { "missed".into() } else { "open".into() },
            |(_, m)| mark(*m),
        ),
    };
    let genre_groups = with(|s| s.genre_groups(from, to))?
        .into_iter()
        .map(|g| GenreGroupView {
            name: g.name,
            seconds: g.seconds,
            novels: g.novels.into_iter().map(|(title, seconds)| GenreNovel { title, seconds }).collect(),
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
        week: (monday..monday + 7).map(marked).collect(),
        bars,
        seconds,
        previous_seconds,
        days_so_far: so_far as u32,
        chapters: p.chapters,
        novels: p.novels,
        words: p.words,
        parts_of_day: p.parts_of_day.to_vec(),
        top_hour: p.top_hour,
        most_read,
        awards: awards(today)?,
        genres: p.genres.into_iter().map(|(name, seconds)| GenreShare { name, seconds }).collect(),
        days_read: p.days_read,
        weekdays: p.weekdays.to_vec(),
        listened: p.listened,
        activity,
        activity_from,
        best_since,
        best_ever,
        last_days: (today - 6..=today).map(marked).collect(),
        pace_seconds: with(|s| s.pace(today))?,
        genre_groups,
    })
}
