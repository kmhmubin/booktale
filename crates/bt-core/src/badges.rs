//! Reading badges: 54 goals worked out from your history. Just for fun: nothing expires or is taken away.
//! The app holds their names, words and drawings (`badges.dart`).

use std::collections::hash_map::Entry;
use std::collections::{BTreeMap, HashMap, HashSet};

use crate::stats::{civil, day_name, day_number};
use crate::storage::{Result, Store};

/// `progress` of `target`: minutes for the time badges, otherwise a count.
#[derive(Debug, Clone, PartialEq)]
pub struct Badge {
    pub id: &'static str,
    pub progress: u32,
    pub target: u32,
    pub earned: bool,
    /// The day it was earned; `None` if that was before the app kept track.
    pub day: Option<i64>,
    /// How often it was earned: more than once only for Top Cat.
    pub times: u32,
}

/// `{badge id: day}`; day 0 = earned, date unknown. The key and eight of the ids come from the older awards.
const EARNED: &str = "awards.earned";
/// Set once badges were worked out for the first time.
const SEEN: &str = "badges.seen";

/// A badge's id, progress, target and how often it was met.
type Count = (&'static str, u32, u32, u32);

/// Badges for something made once, with the time (UTC seconds) of the first one. Deleted ones still count.
const FIRSTS: [(&str, &str); 3] = [
    ("first-find", "SELECT MIN(added_at) FROM books WHERE in_library = 1 AND remote_id IS NOT NULL"),
    ("new-shelf", "SELECT MIN(created_at) FROM shelves"),
    ("first-mark", "SELECT MIN(created_at) FROM marks"),
];

/// Longest run of days in a row in `days` (sorted, each once).
fn longest_run(days: &[i64]) -> u32 {
    let (mut run, mut best) = (0, 0);
    for (i, d) in days.iter().enumerate() {
        run = if i > 0 && days[i - 1] == d - 1 { run + 1 } else { 1 };
        best = best.max(run);
    }
    best
}

/// Longest wait between two days in `days` (sorted).
fn longest_gap(days: &[i64]) -> u32 {
    days.windows(2).map(|w| (w[1] - w[0]) as u32).max().unwrap_or(0)
}

/// Day 0 was a Thursday: 0 = Monday … 6 = Sunday.
fn weekday(day: i64) -> i64 {
    (day + 3).rem_euclid(7)
}

impl Store {
    /// All 54 badges, in the order the Badges page shows them. Remembers the ones earned.
    pub fn badges(&self, today: i64, offset_minutes: i32) -> Result<Vec<Badge>> {
        let mut saved: HashMap<String, i64> =
            self.app_pref(EARNED)?.and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
        let known = saved.len();
        let first_time = self.app_pref(SEEN)?.is_none();
        let mut firsts = [None; 3];
        for (day, (_, sql)) in firsts.iter_mut().zip(FIRSTS) {
            let at: Option<i64> = self.conn.query_row(sql, [], |r| r.get(0))?;
            *day = at.map(|t| (t + i64::from(offset_minutes) * 60).div_euclid(86_400).min(today));
        }
        let all = self.badge_counts(today, &firsts)?;
        // The history up to a day, counted once however many badges ask.
        let mut upto: HashMap<i64, Vec<Count>> = HashMap::new();
        for (i, (id, _, _, times)) in all.iter().enumerate() {
            if *times == 0 || saved.contains_key(*id) {
                continue;
            }
            let day = if first_time { 0 } else { self.day_met(i, today, &firsts, &mut upto)? };
            saved.insert((*id).into(), day);
        }
        if saved.len() != known {
            self.set_app_pref(EARNED, &serde_json::to_string(&saved).unwrap_or_default())?;
        }
        if first_time {
            self.set_app_pref(SEEN, "1")?;
        }
        Ok(all
            .into_iter()
            .map(|(id, progress, target, times)| {
                let day = saved.get(id).copied();
                Badge {
                    id,
                    progress: progress.min(target),
                    target,
                    earned: day.is_some(),
                    day: day.filter(|d| *d != 0),
                    times: times.max(u32::from(day.is_some())),
                }
            })
            .collect())
    }

    /// The day badge `i`, met by `today`, was met: you may look days later, and synced or imported history may be old.
    fn day_met(&self, i: usize, today: i64, firsts: &[Option<i64>; 3], upto: &mut HashMap<i64, Vec<Count>>) -> Result<i64> {
        let first: Option<String> = self.conn.query_row(
            "SELECT MIN(d) FROM (SELECT MIN(day) d FROM reading_time UNION ALL SELECT MIN(day) FROM chapter_reads)",
            [],
            |r| r.get(0),
        )?;
        let first = first.and_then(|d| day_number(&d)).into_iter().chain(firsts.iter().flatten().copied()).min();
        let (mut from, mut to) = (first.unwrap_or(today).min(today), today);
        while from < to {
            let mid = from + (to - from) / 2;
            if let Entry::Vacant(e) = upto.entry(mid) {
                // Temporary views in front of the two history tables, gone when the transaction is dropped.
                let tx = self.conn.unchecked_transaction()?;
                for table in ["reading_time", "chapter_reads"] {
                    let day = day_name(mid);
                    tx.execute_batch(&format!("CREATE TEMP VIEW {table} AS SELECT * FROM main.{table} WHERE day <= '{day}'"))?;
                }
                e.insert(self.badge_counts(mid, firsts)?);
            }
            if upto[&mid][i].3 > 0 { to = mid } else { from = mid + 1 }
        }
        Ok(to)
    }

    /// Where each badge stands.
    fn badge_counts(&self, today: i64, firsts: &[Option<i64>; 3]) -> Result<Vec<Count>> {
        let q = |sql: &str| -> Result<u32> { Ok(self.conn.query_row(sql, [], |r| r.get(0))?) };

        // Reading days: when, how long, which novels.
        let mut minutes_on: BTreeMap<i64, u32> = BTreeMap::new();
        let (mut nights, mut mornings, mut afternoons) = (HashSet::new(), HashSet::new(), HashSet::new());
        let mut at_three = 0;
        let mut st = self.conn.prepare("SELECT day, hour, SUM(seconds) s FROM reading_time GROUP BY day, hour HAVING s > 0")?;
        for row in st.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, u32>(1)?, r.get::<_, u32>(2)?)))? {
            let (day, hour, secs) = row?;
            let Some(day) = day_number(&day) else { continue };
            *minutes_on.entry(day).or_default() += secs; // seconds until every hour is in
            at_three |= u32::from(hour == 3);
            match hour {
                23 | 0..=3 => _ = nights.insert(day),
                4..=6 => _ = mornings.insert(day),
                12..=16 => _ = afternoons.insert(day),
                _ => {}
            }
        }
        let total = minutes_on.values().sum::<u32>() / 60;
        let mut months: BTreeMap<(i32, u32), u32> = BTreeMap::new();
        for (day, secs) in &mut minutes_on {
            let (y, m, _) = civil(*day);
            *months.entry((y, m)).or_default() += *secs;
            *secs /= 60;
        }
        months.values_mut().for_each(|s| *s /= 60);
        let days: Vec<i64> = minutes_on.keys().copied().collect();
        let sundays: Vec<i64> = days.iter().copied().filter(|d| weekday(*d) == 6).collect();
        let weekends = sundays.iter().filter(|d| minutes_on.contains_key(&(*d - 1))).count() as u32;

        let mut novel_days: HashMap<i64, Vec<i64>> = HashMap::new();
        let mut st = self.conn.prepare("SELECT DISTINCT book_id, day FROM reading_time WHERE seconds > 0 ORDER BY book_id, day")?;
        for row in st.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))? {
            let (book, day) = row?;
            novel_days.entry(book).or_default().extend(day_number(&day));
        }
        let of_novels = |f: fn(&[i64]) -> u32| novel_days.values().map(|d| f(d)).max().unwrap_or(0);

        // Novels started: how many in one Monday–Sunday week.
        let mut weeks: HashMap<i64, u32> = HashMap::new();
        let mut st = self.conn.prepare("SELECT MIN(day) FROM chapter_reads GROUP BY book_id")?;
        for day in st.query_map([], |r| r.get::<_, String>(0))? {
            if let Some(d) = day_number(&day?) {
                *weeks.entry(d - weekday(d)).or_default() += 1;
            }
        }
        let started: u32 = weeks.values().sum();

        // Novels finished: the day the last chapter was read.
        let mut st = self.conn.prepare(
            "SELECT b.id, b.total_chapters, r.day, f.day
             FROM chapter_reads r JOIN chapters c ON c.id = r.chapter_id JOIN books b ON b.id = r.book_id
             JOIN (SELECT book_id, MIN(day) day FROM chapter_reads GROUP BY book_id) f ON f.book_id = b.id
             WHERE b.total_chapters > 0 AND c.chapter_index = b.total_chapters - 1",
        )?;
        let (mut finished, mut quick, mut long) = (0, 0, 0);
        let rows = st.query_map([], |r| {
            Ok((r.get::<_, i64>(0)?, r.get::<_, u32>(1)?, r.get::<_, String>(2)?, r.get::<_, String>(3)?))
        })?;
        for row in rows {
            let (book, chapters, last, first) = row?;
            finished += 1;
            long |= u32::from(chapters >= 1_000);
            let opened = novel_days.get(&book).and_then(|d| d.first().copied());
            if let (Some(last), Some(first)) = (day_number(&last), day_number(&first)) {
                let first = opened.map_or(first, |o| o.min(first));
                quick |= u32::from(chapters >= 10 && last - first < 7);
            }
        }

        let genres = self.main_genres()?;
        let mut st = self.conn.prepare("SELECT book_id, SUM(seconds) FROM reading_time GROUP BY book_id")?;
        let mut genre_time: HashMap<&str, u32> = HashMap::new();
        for row in st.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, u32>(1)?)))? {
            let (book, secs) = row?;
            if let Some(g) = genres.get(&book) {
                *genre_time.entry(g).or_default() += secs;
            }
        }

        // Top Cat: a month that beats every month before it, once the best of those is a real one.
        const REAL: u32 = 300;
        let now = civil(today);
        let (mut before, mut goal, mut top_cat) = (0, REAL, 0);
        for (month, minutes) in &months {
            if *month == (now.0, now.1) {
                goal = before.max(REAL);
            }
            top_cat += u32::from(before >= REAL && *minutes > before);
            before = before.max(*minutes);
        }
        let this_month = months.get(&(now.0, now.1)).copied();
        if this_month.is_none() {
            goal = before.max(REAL);
        }

        let streak = self.streak(today)?.1.best;
        let chapters = q("SELECT COUNT(*) FROM chapter_reads")?;
        // Capped at the last goal: a u32 can't hold every lifetime of words.
        let words = q(
            "SELECT MIN(COALESCE(SUM(c.word_count), 0), 25000000) FROM chapter_reads r JOIN chapters c ON c.id = r.chapter_id",
        )?;
        let listened = q("SELECT COALESCE(SUM(listened), 0) FROM reading_time")? / 60;
        let longest = minutes_on.values().copied().max().unwrap_or(0);
        let first = |i: usize| u32::from(firsts[i].is_some_and(|d| d <= today));
        let all = [
            // Getting Started
            ("once-upon-a-time", chapters, 1),
            (FIRSTS[0].0, first(0), 1),
            (FIRSTS[1].0, first(1), 1),
            ("the-end", finished, 1),
            (FIRSTS[2].0, first(2), 1),
            ("good-ears", listened, 10),
            // Streaks
            ("first-page", streak, 3),
            ("first-week", streak, 7),
            ("page-turner", streak, 14),
            ("month", streak, 30),
            ("plot-twist", streak, 50),
            ("slow-burn", streak, 75),
            ("hundred-days", streak, 100),
            ("cliffhanger", streak, 150),
            ("second-volume", streak, 200),
            ("full-circle", streak, 365),
            ("living-legend", streak, 500),
            ("nights", streak, 1_001),
            // Milestones
            ("tiny-nibble", words, 10_000),
            ("snack-cat", words, 100_000),
            ("fat-cat", words, 1_000_000),
            ("chonky-cat", words, 5_000_000),
            ("mega-chonk", words, 10_000_000),
            ("absolute-unit", words, 25_000_000),
            ("bookworm", chapters, 100),
            ("library", chapters, 1_000),
            ("deep-reader", chapters, 10_000),
            ("finisher", finished, 10),
            ("explorer", started, 25),
            ("grand-shelf", started, 100),
            // Habits
            ("night-owl", nights.len() as u32, 20),
            ("early-bird", mornings.len() as u32, 20),
            ("weekender", weekends, 8),
            ("cat-nap", afternoons.len() as u32, 10),
            ("slow-sunday", sundays.len() as u32, 10),
            ("lap-cat", of_novels(longest_run), 7),
            ("no-rush", of_novels(|d| d.len() as u32), 90),
            ("fresh-start", u32::from(days.iter().any(|d| matches!(civil(*d), (_, 1, 1)))), 1),
            ("comeback", longest_gap(&days), 60),
            // Adventures
            ("marathon", longest, 180),
            ("binge", q("SELECT COALESCE(MAX(n), 0) FROM (SELECT COUNT(*) n FROM chapter_reads GROUP BY day)")?, 50),
            ("world-hopper", genre_time.len() as u32, 5),
            ("true-fan", genre_time.values().copied().max().unwrap_or(0) / 60, 6_000),
            ("good-listener", listened, 600),
            ("curious-cat", weeks.values().copied().max().unwrap_or(0), 5),
            ("nine-lives", novel_days.values().filter(|d| longest_gap(d) >= 30).count() as u32, 9),
            ("top-cat", this_month.unwrap_or(0), goal),
            ("big-appetite", total, 6_000),
            ("speedy-bunny", quick, 1),
            (
                "loyal-friend",
                q("SELECT COALESCE(MAX(n), 0) FROM (SELECT COUNT(*) n FROM chapter_reads GROUP BY book_id)")?,
                500,
            ),
            ("long-road", long, 1),
            // Secrets
            ("zoomies", at_three, 1),
            ("cat-loaf", longest, 360),
            ("touched-grass", longest_gap(&days).saturating_sub(1), 3), // full days without reading
        ];

        Ok(all
            .into_iter()
            .map(|(id, progress, target)| {
                (id, progress, target, if id == "top-cat" { top_cat } else { u32::from(progress >= target) })
            })
            .collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::stats::{StatsPrefs, days_from_civil};

    const DAY: i64 = 86_400;

    fn novel(store: &mut Store, name: &str, chapters: usize) -> i64 {
        let text: String = (1..=chapters).map(|i| format!("Chapter {i}\n\n{name} says {i}.\n\n")).collect();
        store.import_bytes(&format!("{name}.txt"), text.as_bytes()).unwrap()
    }

    fn store() -> (tempfile::TempDir, Store, i64) {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path()).unwrap();
        let id = novel(&mut store, "Walk", 2);
        (dir, store, id)
    }

    /// Read `minutes` at `hour` of `day`.
    fn read(s: &Store, book: i64, day: i64, hour: i64, minutes: u32) {
        s.record_reading_at(day * DAY + hour * 3600, book, minutes * 60, 0).unwrap();
    }

    fn get(s: &Store, id: &str, today: i64) -> Badge {
        s.badges(today, 0).unwrap().into_iter().find(|b| b.id == id).unwrap()
    }

    #[test]
    fn fifty_four_badges_with_unique_ids() {
        let (_d, store, _) = store();
        let all = store.badges(20_000, 0).unwrap();
        assert_eq!(all.len(), 54);
        assert_eq!(all.iter().map(|b| b.id).collect::<std::collections::HashSet<_>>().len(), 54);
        assert!(all.iter().all(|b| !b.earned && b.progress == 0 && b.target > 0), "{all:?}");
    }

    #[test]
    fn an_earned_badge_stays() {
        let (_d, store, book) = store();
        let d = days_from_civil(2026, 12, 1);
        store.badges(d, 0).unwrap(); // opened Statistics before
        for i in 0..7 {
            read(&store, book, d + i, 12, 30);
        }
        let b = get(&store, "first-week", d + 6);
        assert!(b.earned && b.day == Some(d + 6), "{b:?}");
        store.set_stats_prefs(StatsPrefs { goal_minutes: 60, ..Default::default() }).unwrap();
        let b = get(&store, "first-week", d + 9);
        assert_eq!((b.earned, b.day, b.progress), (true, Some(d + 6), 0), "a higher goal takes nothing away");
        store.conn.execute("DELETE FROM books", []).unwrap();
        assert!(get(&store, "first-week", d + 9).earned);
    }

    #[test]
    fn badges_from_before_the_update_have_no_date() {
        let (_d, store, book) = store();
        let d = days_from_civil(2026, 11, 2);
        store.set_app_pref("awards.earned", r#"{"bookworm":20000}"#).unwrap();
        for i in 0..20 {
            read(&store, book, d + i, 23, 5);
        }
        let b = get(&store, "bookworm", d + 20);
        assert_eq!((b.earned, b.day), (true, Some(20_000)));
        let b = get(&store, "night-owl", d + 20);
        assert_eq!((b.earned, b.day), (true, None), "met before badges were watched: no made-up date");
        for i in 0..10 {
            read(&store, book, d + 21 + i, 14, 5);
        }
        assert_eq!(get(&store, "cat-nap", d + 31).day, Some(d + 30), "the day it was met, not the day you looked");
        assert_eq!(get(&store, "night-owl", d + 40).day, None);
    }

    #[test]
    fn history_that_arrives_late_keeps_its_dates() {
        let (_d, store, book) = store();
        let today = days_from_civil(2026, 12, 29);
        store.badges(today, 0).unwrap(); // looked before the first sync
        let d = today - 300;
        for i in 0..20 {
            read(&store, book, d + i, 23, 30);
        }
        store.conn.execute("UPDATE reading_time SET src = 'other'", []).unwrap();
        assert_eq!(get(&store, "first-week", today).day, Some(d + 6));
        assert_eq!(get(&store, "night-owl", today).day, Some(d + 19));
        assert_eq!(get(&store, "big-appetite", today).progress, 600, "the whole history still counts");
    }

    #[test]
    fn imported_days_have_no_hour() {
        let (_d, store, book) = store();
        let d = days_from_civil(2026, 12, 7);
        for i in 0..10 {
            store.import_reading((d + i) * DAY + 12 * 3600, book, 1800, 0).unwrap();
        }
        assert_eq!(get(&store, "cat-nap", d + 9).progress, 0);
        assert_eq!(get(&store, "big-appetite", d + 9).progress, 300);
        let o = store.overall(d + 9).unwrap();
        assert_eq!(o.hours.iter().sum::<u32>(), 0);
        assert_eq!(o.days.iter().sum::<u32>(), 18_000);
        // Again, over a day an older version put at noon: still counted once.
        store.conn.execute("UPDATE reading_time SET hour = 12", []).unwrap();
        store.import_reading(d * DAY + 12 * 3600, book, 2400, 0).unwrap();
        assert_eq!(store.overall(d + 9).unwrap().days.iter().sum::<u32>(), 18_600);
    }

    #[test]
    fn gaps_weekends_and_runs() {
        let (_d, store, book) = store();
        let sat = days_from_civil(2026, 5, 2);
        read(&store, book, sat, 10, 1);
        assert_eq!(get(&store, "weekender", sat).progress, 0, "Saturday alone");
        read(&store, book, sat + 1, 23, 1);
        assert_eq!(get(&store, "weekender", sat + 1).progress, 1);
        assert_eq!((get(&store, "slow-sunday", sat + 1).progress, get(&store, "night-owl", sat + 1).progress), (1, 1));
        read(&store, book, sat + 1 + 59, 12, 1);
        assert_eq!(get(&store, "comeback", sat + 60).progress, 59);
        assert_eq!(get(&store, "nine-lives", sat + 60).progress, 1);
        read(&store, book, sat + 60 + 60, 12, 1);
        assert!(get(&store, "comeback", sat + 120).earned);
        let d = sat + 200;
        for i in [0, 1, 2, 3, 4, 5, 7] {
            read(&store, book, d + i, 12, 1);
        }
        assert_eq!(get(&store, "lap-cat", d + 7).progress, 6);
        assert_eq!(get(&store, "nine-lives", d + 7).progress, 1, "one novel, however often you return");
        assert_eq!(get(&store, "no-rush", d + 7).progress, 11);
        read(&store, book, days_from_civil(2027, 1, 1), 12, 1);
        assert!(get(&store, "fresh-start", days_from_civil(2027, 1, 1)).earned);
    }

    #[test]
    fn top_cat_needs_a_real_earlier_month() {
        let (_d, store, book) = store();
        let (oct, nov, dec) = (days_from_civil(2026, 10, 5), days_from_civil(2026, 11, 5), days_from_civil(2026, 12, 5));
        read(&store, book, oct, 12, 2);
        read(&store, book, nov, 12, 5);
        assert!(!get(&store, "top-cat", nov).earned, "beating two minutes is nothing");
        read(&store, book, nov, 13, 295);
        read(&store, book, dec, 12, 300);
        let b = get(&store, "top-cat", dec);
        assert_eq!((b.earned, b.progress, b.target), (false, 300, 300), "a tie is not better");
        read(&store, book, dec, 13, 1);
        assert!(get(&store, "top-cat", dec).earned);
    }

    #[test]
    fn one_novel_with_many_tags_is_one_genre() {
        let (_d, store, book) = store();
        store.conn.execute(r#"INSERT INTO novel_meta(book_id, genres, fetched_at) VALUES (?1, '["A","B","C","D","E"]', 0)"#, [book]).unwrap();
        read(&store, book, 20_000, 12, 120);
        assert_eq!(get(&store, "world-hopper", 20_000).progress, 1);
        assert_eq!(get(&store, "true-fan", 20_000).progress, 120);
    }

    #[test]
    fn chapters_novels_and_a_quick_finish() {
        let (_d, mut store, _) = store();
        let mon = days_from_civil(2026, 11, 2);
        let long = novel(&mut store, "Long", 12);
        read(&store, long, mon, 12, 5);
        let ch = store.chapters(long).unwrap();
        for c in &ch[..11] {
            store.record_chapter_read_at(mon * DAY, c.id, 0).unwrap();
        }
        assert_eq!((get(&store, "binge", mon).progress, get(&store, "loyal-friend", mon).progress), (11, 11));
        assert_eq!((get(&store, "bookworm", mon).progress, get(&store, "explorer", mon).progress), (11, 1));
        assert!(get(&store, "fat-cat", mon).progress > 0);
        assert!(!get(&store, "speedy-bunny", mon).earned);
        store.record_chapter_read_at((mon + 7) * DAY, ch[11].id, 0).unwrap();
        assert!(!get(&store, "speedy-bunny", mon + 7).earned, "the eighth day is too late");
        store.conn.execute("UPDATE chapter_reads SET day = '2026-11-08' WHERE chapter_id = ?1", [ch[11].id]).unwrap();
        assert!(get(&store, "speedy-bunny", mon + 7).earned);
        assert_eq!(get(&store, "finisher", mon + 7).progress, 1);
        let short = novel(&mut store, "Short", 1);
        let c = store.chapters(short).unwrap()[0].id;
        store.record_chapter_read_at((mon + 7) * DAY, c, 0).unwrap();
        assert_eq!(get(&store, "curious-cat", mon + 7).progress, 1, "last Monday and this Monday are two weeks");
        store.record_listened_at(mon * DAY + 12 * 3600, long, 120, 0).unwrap();
        assert_eq!((get(&store, "good-listener", mon).progress, get(&store, "big-appetite", mon).progress), (2, 5));
    }

    #[test]
    fn ladders_count_the_same_thing() {
        let (_d, store, book) = store();
        let d = days_from_civil(2026, 11, 1);
        store.badges(d, 0).unwrap();
        for i in 0..14 {
            read(&store, book, d + i, 12, 30);
        }
        for (id, day) in
            [("first-page", Some(d + 2)), ("first-week", Some(d + 6)), ("page-turner", Some(d + 13)), ("month", None)]
        {
            assert_eq!(get(&store, id, d + 13).day, day, "{id}");
        }
        assert_eq!(get(&store, "nights", d + 13).progress, 14);
        store.record_chapter_read_at(d * DAY, store.chapters(book).unwrap()[0].id, 0).unwrap();
        store.conn.execute("UPDATE chapters SET word_count = 30000000", []).unwrap();
        assert!(["tiny-nibble", "fat-cat", "absolute-unit"].iter().all(|id| get(&store, id, d + 13).earned));
    }

    #[test]
    fn first_shelf_mark_and_source_novel_keep_their_day() {
        let (_d, store, book) = store();
        let d = days_from_civil(2026, 12, 1);
        let ids = ["first-find", "new-shelf", "first-mark"];
        store.badges(d, 0).unwrap();
        store.conn.execute("UPDATE books SET added_at = ?1", [(d - 5) * DAY]).unwrap();
        assert!(ids.iter().all(|id| !get(&store, id, d).earned), "a novel from a file is not a find");
        // 11 pm on December 1 in London is already December 2 in Dhaka. Nothing was read yet.
        let at = d * DAY + 23 * 3600;
        let chapter = store.chapters(book).unwrap()[0].id;
        store.conn.execute("UPDATE books SET source_id = 's', remote_id = 'r', added_at = ?1", [at]).unwrap();
        let shelf = store.create_shelf("Later").unwrap();
        store.conn.execute("UPDATE shelves SET created_at = ?1", [at]).unwrap();
        store
            .conn
            .execute(
                "INSERT INTO marks(book_id, chapter_id, paragraph_index, start_offset, end_offset, colour, selected_text, created_at, updated_at)
                 VALUES (?1, ?2, 0, 0, 4, 0, 'Walk', ?3, ?3)",
                [book, chapter, at],
            )
            .unwrap();
        let all = store.badges(d + 9, 360).unwrap();
        for id in ids {
            let b = all.iter().find(|b| b.id == id).unwrap();
            assert_eq!((b.earned, b.day), (true, Some(d + 1)), "{id}");
        }
        store.delete_shelf(shelf).unwrap();
        assert!(get(&store, "new-shelf", d + 9).earned);
    }

    #[test]
    fn secrets() {
        let (_d, store, book) = store();
        let d = days_from_civil(2026, 12, 1);
        read(&store, book, d, 2, 10);
        read(&store, book, d + 3, 4, 10);
        assert!(!get(&store, "zoomies", d + 3).earned);
        assert!(!get(&store, "touched-grass", d + 3).earned, "two days off");
        read(&store, book, d + 7, 3, 1);
        assert!(get(&store, "zoomies", d + 7).earned);
        assert!(get(&store, "touched-grass", d + 7).earned, "three days off");
        for hour in 8..14 {
            assert!(!get(&store, "cat-loaf", d + 7).earned);
            read(&store, book, d + 7, hour, 60);
        }
        assert!(get(&store, "cat-loaf", d + 7).earned);
    }

    #[test]
    fn top_cat_counts_every_best_month() {
        let (_d, store, book) = store();
        for (month, minutes) in [(8, 300), (9, 400), (10, 350), (11, 500)] {
            read(&store, book, days_from_civil(2026, month, 5), 12, minutes);
        }
        let d = days_from_civil(2026, 12, 5);
        assert_eq!((get(&store, "top-cat", d).times, get(&store, "bookworm", d).times), (2, 0));
        store.conn.execute("DELETE FROM reading_time WHERE day > '2026-08-31'", []).unwrap();
        assert_eq!(get(&store, "top-cat", d).times, 1, "earned once, it stays");
    }

    #[test]
    fn a_long_novel_and_a_first_finish() {
        let (_d, mut store, short) = store();
        let d = days_from_civil(2026, 12, 1);
        let c = store.chapters(short).unwrap()[1].id;
        store.record_chapter_read_at(d * DAY, c, 0).unwrap();
        assert!(get(&store, "once-upon-a-time", d).earned && get(&store, "the-end", d).earned);
        assert!(!get(&store, "long-road", d).earned);
        let long = novel(&mut store, "Long", 1000);
        let c = store.chapters(long).unwrap()[999].id;
        store.record_chapter_read_at(d * DAY, c, 0).unwrap();
        assert!(get(&store, "long-road", d).earned);
    }
}
