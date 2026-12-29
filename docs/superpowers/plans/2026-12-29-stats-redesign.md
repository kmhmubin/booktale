# Statistics Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild Statistics as one page (Today, Time Reading, Where Your Hours Go, Reading Rhythm, Genre Strength,
Badges) with 30 illustrated badges, and remove Highlights, Insights, milestones and the old awards.

**Architecture:** All counting lives in `bt-core` and is tested there. `bt-ffi` passes numbers through. Flutter holds the
words, the painters and the 30 stamp SVGs. Tasks 1–6 only add; Task 7 switches the page over and deletes the old code, so
the app builds after every task.

**Tech Stack:** Rust (rusqlite), flutter_rust_bridge 2.13 (`mise run gen`), Flutter 3.50, flutter_svg 2.5.

**Spec:** `docs/superpowers/specs/2026-12-29-stats-redesign-design.md` (pictures beside it; sizes, colours and wording
come from them)

## Global Constraints

- No new packages, no database change.
- Plain English, wording exactly as in the spec. No "TTS", no trailing "…".
- Colours only from `Paper` / `Paper.t`, type from `Txt` / `StatTxt`. Accent shades: opacity .35 / .65 / 1.
- Charts and stamps carry a `Semantics` label saying what they show. Tap targets are at least 36 px tall.
- Fades use `Motion.quick`. Nothing moves with Reduce Motion or E-ink.
- The checkout has unrelated uncommitted work. Commit by listing files, never `git add -A`. Do not edit
  `ui/integration_test/more_extras_test.dart`. Commits stay local; no push.
- `mise run test` passes at the end of every task.
- Never run `flutter test` or `mise run it` on the phone: it wipes the app's data.

## Review Focus

1. **No Goal** (saved as 0): ring, squares, streak and reminder all work, nothing divides by zero. Tasks 1, 5, 6.
2. **Novels without genre tags** (16 of 25 on the test phone): the ring still adds up, and all-untagged shows the list. Tasks 2, 6.
3. **Less than a week of reading:** no pattern is claimed. Task 6.
4. **Goal raised, or a novel deleted, after a badge was earned:** the badge stays. Task 3.
5. **First open after the update:** old badges don't all claim they were earned today. Task 3.

## Files

| File | Job |
|---|---|
| `crates/bt-core/src/stats.rs` | goal fix, genre groups, pace, 14-week overall numbers |
| `crates/bt-core/src/badges.rs` (new) | 30 badge rules and remembered days |
| `crates/bt-ffi/src/api/stats.rs` | views for the app |
| `ui/tool/badge_stamps.py` (moved from the spec folder) | draws `ui/assets/badges/<id>.svg` |
| `ui/lib/features/more/badges.dart` (new) | badge words, stamp, card, page, sheet |
| `ui/lib/features/more/stats_cards.dart` (new) | Today, Time Reading |
| `ui/lib/features/more/stats_charts.dart` (new) | Where Your Hours Go, Reading Rhythm, Genre Strength |
| `ui/lib/features/more/stats_page.dart` | page layout, shared bits |
| `ui/test/stats_test.dart` (new) | words, states, badge choices |

---

### Task 1: No Goal is kept

**Files:** Modify and test `crates/bt-core/src/stats.rs` (`set_stats_prefs`, line 100)

- [ ] **Step 1: Failing test**

```rust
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
```

- [ ] **Step 2:** `cargo test -p bt-core no_goal` → FAIL, left 5, right 0.
- [ ] **Step 3:** Clamp to 5–240 only when `goal_minutes != 0`.
- [ ] **Step 4:** Same command → PASS.
- [ ] **Step 5:** Commit `stats.rs`: "Keep No Goal instead of saving it as five minutes".

### Task 2: Numbers for the charts

**Files:** Modify and test `crates/bt-core/src/stats.rs`

**Interfaces, produces:**

```rust
pub struct GenreGroup { pub name: String, pub seconds: u32, pub novels: Vec<(String, u32)> } // titles, most first
pub struct GenreKept { pub name: String, pub kept: u32, pub started: u32 }
pub struct Overall { pub from: i64, pub days: Vec<u32>, pub hours: [u32; 24], pub strength: Vec<GenreKept> }
impl Store {
    pub(crate) fn main_genres(&self) -> Result<HashMap<i64, String>>;            // book -> its one genre
    pub fn genre_groups(&self, from: i64, to: i64) -> Result<Vec<GenreGroup>>;   // at most 4 genres, then "Other"
    pub fn overall(&self, today: i64) -> Result<Overall>;
    pub fn pace(&self, today: i64) -> Result<Option<u32>>;                       // seconds a chapter
}
```

- [ ] **Step 1: Failing tests.** Add a helper `tagged(&mut Store, name, chapters: usize, genres_json) -> i64` that imports
  a TXT and inserts its `novel_meta` row.

```rust
#[test]
fn each_novel_counts_under_its_most_read_genre() {
    // A ["Action","Fantasy"] 900 s, B ["fantasy"] 1800 s, C no tags 600 s, all on `day`
    let g = store.genre_groups(day, day).unwrap();
    assert_eq!(g.iter().map(|g| (g.name.as_str(), g.seconds)).collect::<Vec<_>>(), [("Fantasy", 2700), ("Other", 600)]);
    assert_eq!(g[0].novels, [("B".to_string(), 1800), ("A".to_string(), 900)]);
    // hide B: gone from the groups, and A falls back to Action (first by name on a tie)
    assert_eq!(store.genre_groups(day, day).unwrap()[0].name, "Action");
}

#[test]
fn small_genres_fold_into_other_last() {
    // six novels, one genre each, 600, 500, 400, 300, 200, 100 s
    assert_eq!(g.len(), 5);
    assert_eq!((g[4].name.as_str(), g[4].seconds, g[4].novels.len()), ("Other", 300, 2));
}

#[test]
fn overall_covers_fourteen_weeks_and_strength_ignores_short_novels() {
    // today = Tuesday 2026-12-29. Read 600 s at 21:00 today and 600 s on Sunday 2026-09-27 (outside).
    assert_eq!((o.from, o.days.len()), (days_from_civil(2026, 9, 28), 98));
    assert_eq!((o.days.iter().sum::<u32>(), o.hours[21]), (600, 600));
    // Fantasy: three 30-chapter novels started, one read to chapter index 25, one to 24; a 10-chapter one is ignored
    assert_eq!((o.strength[0].name.as_str(), o.strength[0].kept, o.strength[0].started), ("Fantasy", 1, 3));
}

#[test]
fn pace_needs_five_chapters_in_28_days() {
    // 4 chapters, 2400 s -> None; a 5th with 600 s more -> Some(600)
}
```

- [ ] **Step 2:** `cargo test -p bt-core stats::` → the four fail to compile (missing functions).
- [ ] **Step 3: Implement.**
  - `main_genres`: over all reading of visible novels (`hidden_at` and `deleted_at` NULL), split each novel's seconds
    evenly over its trimmed tags, matched ignoring case, spelled as first seen; each novel takes its tag with the largest
    total, ties by name. Untagged novels are absent.
  - `genre_groups`: group the period's seconds by that map. A tag literally named "Other" and untagged novels go to Other.
  - `overall`: `from` is the Monday 13 weeks before this week's; `days` ends on this Sunday; `hours` covers the same days.
  - `strength`: visible novels with a `chapter_reads` row and `total_chapters > 25`, under every tag they carry; `kept` =
    `MAX(chapter_index) >= 25`. Only genres with `started >= 3`; the six with most started; ties by name.
  - `pace`: reading seconds over chapters read in the last 28 days, `None` under 5 chapters.
  - `recap`: `top_genre` becomes the first group not named Other, so it agrees with the ring.
- [ ] **Step 4:** `cargo test -p bt-core` → PASS.
- [ ] **Step 5:** Commit `stats.rs`: "Count genres, rhythm and pace for the new Statistics page".

### Task 3: Badge rules

**Files:** Create `crates/bt-core/src/badges.rs` (tests inside); modify `crates/bt-core/src/lib.rs`

**Interfaces**
- Consumes: `Store::main_genres`, `Store::streak`, `civil`, `day_number`, `app_pref`, `set_app_pref`.
- Produces: `pub struct Badge { pub id: &'static str, pub progress: u32, pub target: u32, pub earned: bool, pub day: Option<i64> }`
  and `Store::badges(&self, today: i64) -> Result<Vec<Badge>>`, 30 in this order:

| id | target | progress counts |
|---|---|---|
| `first-week`, `month`, `hundred-days` | 7, 30, 100 | best streak |
| `bookworm`, `library`, `deep-reader` | 100, 1000, 10000 | chapters read |
| `finisher` | 10 | novels whose last chapter was read |
| `explorer`, `grand-shelf` | 25, 100 | novels with a chapter read |
| `night-owl`, `early-bird` | 20, 20 | days with reading at hours 23, 0–3; at 4–6 |
| `weekender` | 8 | weeks with reading on both Saturday and Sunday |
| `comeback` | 60 | longest gap in days between two reading days |
| `marathon` | 180 | most minutes in a day |
| `binge` | 50 | most chapters in a day |
| `world-hopper` | 5 | different values in `main_genres` |
| `true-fan` | 6000 | most minutes in one main genre |
| `good-listener` | 600 | minutes listened |
| `cat-nap` | 10 | days with reading at hours 12–16 |
| `curious-cat` | 5 | most novels first read in one Monday–Sunday week |
| `fat-cat` | 1000000 | words in chapters read |
| `lap-cat` | 7 | longest run of days with the same novel |
| `nine-lives` | 9 | novels with a gap of 30 days or more, then read again |
| `top-cat` | best earlier month in minutes, at least 300 | this month's minutes |
| `big-appetite` | 6000 | minutes in all |
| `speedy-bunny` | 1 | a novel of 10+ chapters, first reading day to the day its last chapter was read is 7 days or fewer, counting both |
| `fresh-start` | 1 | any January 1 with reading |
| `slow-sunday` | 10 | Sundays with reading |
| `loyal-friend` | 500 | most chapters of one novel |
| `no-rush` | 90 | most reading days for one novel |

  The first eight existing ids keep their names, so saved days still match. `progress` is capped at `target`. A badge is
  earned at `progress >= target` or when its id is saved. `top-cat` is the exception: earned when any month after your
  first has more minutes than every earlier month and that earlier best is at least 300; reaching the target alone isn't enough.

- [ ] **Step 1: Failing tests**

```rust
#[test]
fn thirty_badges_with_unique_ids() { /* len 30, HashSet of ids len 30, none earned in an empty library */ }

#[test]
fn an_earned_badge_stays() {
    // read 30 min on 7 days in a row -> first-week earned; goal raised to 60 -> streak best drops, still earned
    // delete the novel's row -> still earned
}

#[test]
fn badges_from_before_the_update_have_no_date() {
    // 'awards.earned' = {"bookworm": 20000}; night-owl already met on the first call
    // first call:  bookworm.day == Some(20000), night-owl.earned && night-owl.day == None
    // cat-nap met later, second call on `today`: cat-nap.day == Some(today)
}

#[test]
fn gaps_weekends_and_runs() {
    // a gap of 59 days -> comeback progress 59; 60 -> earned
    // Saturday only -> weekender 0; Saturday and Sunday -> 1
    // the same novel 6 days, a miss, 1 day -> lap-cat 6
    // Sunday 23:00 -> slow-sunday 1 and night-owl 1
}

#[test]
fn top_cat_needs_a_real_earlier_month() {
    // Oct 2 min, Nov 5 min -> not earned; Oct 300 min, Nov 300 -> not earned; Nov 301 -> earned
}

#[test]
fn one_novel_with_many_tags_is_one_genre() { /* tags of five genres -> world-hopper 1 */ }
```

- [ ] **Step 2:** `cargo test -p bt-core badges::` → FAIL (module missing).
- [ ] **Step 3: Implement.** Read `SELECT DISTINCT book_id, day` and `SELECT day, hour, SUM(seconds)` once each and work out
  runs, gaps and weekdays in Rust. Days are saved in app pref `awards.earned` (`{id: day}`). On the first call
  (`badges.seen` not set) newly earned ids are saved as day 0, then `badges.seen` = "1"; `Badge.day` is `None` for 0.
- [ ] **Step 4:** `cargo test -p bt-core` → PASS.
- [ ] **Step 5:** Commit both files: "Add rules for 30 reading badges".

### Task 4: Pass it to the app

**Files:** Modify `crates/bt-ffi/src/api/stats.rs`; regenerate `frb_generated.rs` and `ui/lib/src/rust/`

**Interfaces, produces (Dart names in camelCase; existing fields stay until Task 7):**

```rust
pub struct StatsBar { pub label: String, pub seconds: u32, pub now: bool }   // now = holds today
pub struct GenreNovel { pub title: String, pub seconds: u32 }
pub struct GenreGroupView { pub name: String, pub seconds: u32, pub novels: Vec<GenreNovel> }
// StatsView gains:
pub last_days: Vec<StreakDay>,          // seven days ending today
pub pace_seconds: Option<u32>,
pub genre_groups: Vec<GenreGroupView>,
pub struct GenreKeptView { pub name: String, pub kept: u32, pub started: u32 }
pub struct OverallView { pub from: i64, pub today: i64, pub days: Vec<u32>, pub hours: Vec<u32>, pub strength: Vec<GenreKeptView> }
pub struct BadgeItem { pub id: String, pub progress: u32, pub target: u32, pub earned: bool, pub day: Option<i64> }
pub struct BadgesView { pub badges: Vec<BadgeItem>, pub biggest_day: Option<RecordDay>, pub binge: Option<RecordBinge>,
    pub streak_from: Option<i64>, pub streak_to: Option<i64>, pub best_streak: u32, pub month: Option<RecordMonth> }
pub fn stats_overall(offset_minutes: i32) -> Result<OverallView, String>;
pub fn stats_badges(offset_minutes: i32) -> Result<BadgesView, String>;
```

- [ ] **Step 1:** Add them. Month labels become `1–7`, `8–14`, `15–21`, `22–28`, `29–31` (en dash; the last day of the month
  ends the last one; February 29 alone is `29`). Days in `last_days` before the first reading day are `missed`; today
  unread is `open`.
- [ ] **Step 2:** `mise run gen && mise run test` → PASS. The old page still builds and shows the new month labels.
- [ ] **Step 3:** Commit the API file and generated files: "Expose rhythm, genre groups and badges to the app".

### Task 5: Stamps and badges

**Files:** Create `ui/lib/features/more/badges.dart`, `ui/test/stats_test.dart`, `ui/assets/badges/*.svg`; move
`docs/superpowers/specs/2026-12-29-stats-redesign/badge_stamps.py` to `ui/tool/badge_stamps.py`; modify `ui/pubspec.yaml`

**Interfaces**
- Consumes: `BadgeItem`, `BadgesView`, `statsBadges`; `StatCard`, `CardHead`, `Meter`, `CoverThumb` from `stats_page.dart`.
- Produces:

```dart
class BadgeInfo { final String id, family, title, caption, how, one, many; final bool hours; }
const List<BadgeInfo> badgeCatalog;                      // the table below, in order
BadgeItem? nextBadge(List<BadgeItem> all);
List<BadgeItem> showcase(List<BadgeItem> all);           // three for the card
String toGo(BadgeItem b);                                // "3 more weekends to Weekender"
String progressWords(BadgeItem b);                       // "5 of 8", "38 of 100 hours"
class BadgeStamp extends StatelessWidget { const BadgeStamp(this.id, {super.key, required double size, required bool earned}); }
class BadgesCard extends StatelessWidget { const BadgesCard({super.key, required List<BadgeItem> badges, required VoidCallback onAll}); }
class BadgesPage extends StatefulWidget {}
Future<void> showBadgeSheet(BuildContext context, BadgeItem b);
```

**Words** (`hours: true` rows store minutes and show hours; `–` = never shown as progress):

| id | Title | Caption | How it is earned | One / many |
|---|---|---|---|---|
| **Streaks** `first-week` | First Week | 7 days in a row | Meet your goal 7 days in a row. Rest days keep it going. | day / days |
| `month` | Month Strong | 30 days in a row | Meet your goal 30 days in a row. Rest days keep it going. | day / days |
| `hundred-days` | Hundred Days | 100 days in a row | Meet your goal 100 days in a row. Rest days keep it going. | day / days |
| **Chapters** `bookworm` | Bookworm | 100 chapters | Read 100 chapters of any novels. | chapter / chapters |
| `library` | Library Card | 1,000 chapters | Read 1,000 chapters of any novels. | chapter / chapters |
| `deep-reader` | Deep Reader | 10,000 chapters | Read 10,000 chapters of any novels. | chapter / chapters |
| **Novels** `finisher` | Finisher | Finish 10 novels | Finish 10 novels. Short ones count too. | novel / novels |
| `explorer` | Explorer | Start 25 novels | Read at least one chapter of 25 novels. | novel / novels |
| `grand-shelf` | Grand Shelf | Start 100 novels | Read at least one chapter of 100 novels. | novel / novels |
| **Habits** `night-owl` | Night Owl | 20 nights | Read after 11 pm on 20 nights. | night / nights |
| `early-bird` | Early Bird | 20 mornings | Read between 4 and 7 am on 20 mornings. | morning / mornings |
| `weekender` | Weekender | 8 full weekends | Read on both Saturday and Sunday, 8 times. | weekend / weekends |
| **Feats** `comeback` | Comeback | 60 days away | Come back to reading after 60 days away. | – |
| `marathon` | Marathon | 3 hours in a day | Read for 3 hours in one day. | hour / hours, hours |
| `binge` | Binge | 50 in one day | Read 50 chapters in one day. | chapter / chapters |
| **Tastes** `world-hopper` | World Hopper | Read 5 genres | Read novels from 5 different genres. | genre / genres |
| `true-fan` | True Fan | 100h in one genre | Spend 100 hours in one genre. | hour / hours, hours |
| `good-listener` | Good Listener | Listen 10 hours | Listen to novels for 10 hours on this device. | hour / hours, hours |
| **Cats** `cat-nap` | Cat Nap | 10 afternoons | Read between 12 and 5 pm on 10 days. | afternoon / afternoons |
| `curious-cat` | Curious Cat | Start 5 in a week | Start 5 novels in one week, Monday to Sunday. | novel / novels |
| `fat-cat` | Fat Cat | 1 million words | Read 1 million words. | word / words |
| `lap-cat` | Lap Cat | One novel, 7 days | Read the same novel 7 days in a row. | day / days |
| `nine-lives` | Nine Lives | Resume 9 novels | Go back to 9 novels you left for 30 days or more. | novel / novels |
| `top-cat` | Top Cat | Best month yet | Read more in a month than in any month before it. | hour / hours, hours |
| **Animals** `big-appetite` | Big Appetite | Read 100 hours | Read for 100 hours in all. | hour / hours, hours |
| `speedy-bunny` | Speedy Bunny | Finish in a week | Finish a novel of 10 or more chapters within 7 days. | – |
| `fresh-start` | Fresh Start | Read on January 1 | Read on the first day of a year. | – |
| `slow-sunday` | Slow Sunday | 10 Sundays | Read on 10 Sundays. | Sunday / Sundays |
| `loyal-friend` | Loyal Friend | 500 chapters of one novel | Read 500 chapters of the same novel. | chapter / chapters |
| `no-rush` | No Rush | 90 days with one novel | Read the same novel on 90 different days. | day / days |

- [ ] **Step 1: Export the stamps.** Add an `IDS` map (stamp name → id above) and a main block writing
  `ui/assets/badges/<id>.svg` from `stamp(name, 120)`, run from the repo root. It needs `fonttools`; note the command in
  the docstring. Add `- assets/badges/` to `pubspec.yaml`.
- [ ] **Step 2: Failing tests** in `ui/test/stats_test.dart`

```dart
BadgeItem badge(String id, int have, int need, {bool earned = false, int? day}) =>
    BadgeItem(id: id, progress: have, target: need, earned: earned, day: day);

test('every badge has its drawing', () { /* 30 catalog ids, unique; assets/badges/<id>.svg exists for each */ });
test('next badge skips streaks, Comeback, Top Cat, one-step and untouched ones', () {
  final all = [badge('month', 29, 30), badge('comeback', 59, 60), badge('top-cat', 299, 300), badge('fresh-start', 0, 1),
    badge('explorer', 0, 25), badge('weekender', 5, 8), badge('finisher', 3, 10)];
  expect(nextBadge(all)!.id, 'weekender');
  expect(toGo(nextBadge(all)!), '3 more weekends to Weekender');
  expect(nextBadge([badge('month', 29, 30)]), isNull);
});
test('minutes read as hours', () {
  expect(toGo(badge('big-appetite', 5950, 6000)), '1 more hour to Big Appetite');
  expect(progressWords(badge('big-appetite', 2300, 6000)), '38 of 100 hours');
  expect(progressWords(badge('library', 420, 1000)), '420 of 1,000');
});
test('the card shows the newest three, then the closest ones', () { /* earned days 5, 9, 7, null -> 9, 7, 5; one earned -> it, then the two nearest */ });
testWidgets('every stamp draws, earned and locked, light and dark', (t) async { /* pump all 30; takeException() is null; label 'Night Owl badge, not earned yet' */ });
```

- [ ] **Step 3:** `cd ui && flutter test test/stats_test.dart` → FAIL (no `badges.dart`).
- [ ] **Step 4: Implement `badges.dart`.** Locked stamps use this filter (greys match the approved pictures):

```dart
ColorFilter lockedInk(bool dark) {
  final (a, z) = dark ? (const [0x27, 0x27, 0x2E], const [0x96, 0x96, 0x9E]) : (const [0x82, 0x7C, 0x71], const [0xF3, 0xF0, 0xE9]);
  return ColorFilter.matrix([
    for (var i = 0; i < 3; i++) ...[
      for (final w in const [.30, .59, .11]) (z[i] - a[i]) / 255 / .86 * w, 0, a[i] - (z[i] - a[i]) * .13 / .86,
    ],
    0, 0, 0, 1, 0,
  ]);
}
```

  `nextBadge` = highest `progress / target` left after the skips. Hours round down in `progressWords` and up in `toGo`. The
  card's stamps are 102 px and the next badge's 64 px; `nextBadge == null` drops that row and its divider. One-step badges
  and Comeback show no bar anywhere. `BadgesPage` moves `_Records` here from `stats_screens.dart` unchanged and ends with
  it. The sheet: stamp 160 px, title, "How it is earned", then "Earned 3 November 2026", "Earned", or bar and progress;
  Share sends "I earned the Night Owl badge on Booktale."
- [ ] **Step 5:** Same test command → PASS; `mise run test` → PASS.
- [ ] **Step 6:** Commit the files above: "Add 30 illustrated badges".

### Task 6: The five cards

**Files:** Create `ui/lib/features/more/stats_cards.dart`, `ui/lib/features/more/stats_charts.dart`; extend `ui/test/stats_test.dart`

**Interfaces**
- Consumes: Task 4 views; `StatCard`, `CardHead`, `StatTxt`, `hoursMinutes`, `compact`, `months`, `weekdays`, `mostReadRows`.
- Produces:

```dart
// stats_cards.dart
(String, String?) goalWords(StatsView v);                    // headline, line under it
String? compareWords(StatsView v, StatsRange r);
String totalWords(int seconds);                              // under 10 hours "6h 12m", from 10 hours "46 hours"
class TodayCard extends StatelessWidget { const TodayCard({super.key, required StatsView v, required VoidCallback onEdit, required VoidCallback onStreak}); }
class TimeCard extends StatelessWidget { const TimeCard({super.key, required StatsView v, required StatsRange range}); }
// stats_charts.dart
String windowWords(int from);                                // best two hours
int? bestWindow(List<int> hours);
class HoursCard extends StatefulWidget { const HoursCard({super.key, required StatsView v, required VoidCallback onAll}); }
class RhythmCard extends StatelessWidget { const RhythmCard({super.key, required OverallView o, required int goalMinutes}); }
class StrengthCard extends StatelessWidget { const StrengthCard({super.key, required OverallView o}); }
```

- [ ] **Step 1: Failing tests.** A `view({...})` helper builds a `StatsView` with defaults.

```dart
test('goal words', () {
  expect(goalWords(view(today: 22 * 60, goal: 30, pace: 500)), ('8 minutes to go', 'About 1 chapter at your pace.'));
  expect(goalWords(view(today: 22 * 60, goal: 30)), ('8 minutes to go', null));
  expect(goalWords(view(today: 1800, goal: 30)), ('Goal met', 'Your streak is safe for today.'));
  expect(goalWords(view(today: 0, goal: 0)), ('No daily goal', 'Any reading keeps your streak.'));
});
test('comparisons say what they compare', () {
  // dated December 29 2026
  expect(compareWords(view(seconds: 46 * 3600, before: 37 * 3600), StatsRange.month), '9 hours more than at this point in November');
  expect(compareWords(view(seconds: 3600, before: 5100), StatsRange.week), '25 minutes less than at this point last week');
  expect(compareWords(view(seconds: 3600, before: 3590), StatsRange.year), 'The same as at this point in 2025');
  expect(compareWords(view(seconds: 3600, before: 0), StatsRange.month), isNull);
  expect(compareWords(view(seconds: 3600, before: 0), StatsRange.all), isNull);
});
test('two-hour window, also across midnight', () {
  expect([21, 23, 11, 10].map(windowWords), ['9 to 11 pm', '11 pm to 1 am', '11 am to 1 pm', '10 am to 12 pm']);
  expect(bestWindow(List.filled(24, 0)), isNull);
});
testWidgets('tapping a genre shows its novels, tapping the middle goes back', (t) async { /* 'Fantasy' -> '41% of your time went to Fantasy.' and its novel; middle -> 'Most read: …' */ });
testWidgets('untagged novels list instead of a ring', (t) async { /* only group Other -> no ring key, three most-read rows */ });
testWidgets('six days of reading claim no pattern', (t) async { /* 'Your pattern shows after 7 days of reading.', no curve key; 7 days -> 'You read most on Mondays.' */ });
testWidgets('two genres are not a radar', (t) async { /* 'Start a few more novels to see which genres hold you.' */ });
testWidgets('cards fit 320 px at 1.3 text size with No Goal', (t) async { /* all five cards, takeException() is null */ });
```

- [ ] **Step 2:** `cd ui && flutter test test/stats_test.dart` → FAIL (missing files).
- [ ] **Step 3: `stats_cards.dart`.** Move `_Ring` and `_Empty` here from `stats_page.dart`. Bar values sit in
  `FittedBox(fit: BoxFit.scaleDown)`; Year bars from 1 hour up show whole hours ("12h"). Future bars show no value.
  A single step says "1 chapter", "1 minute", "1 hour".
- [ ] **Step 4: `stats_charts.dart`.**
  - Ring, 180 px box: genres radius 42–66, novels 68–89, 2 px gaps in the card colour. Genre fills are accent at 1, .72,
    .5, .32 and `fg2` at .24 for Other; novels at .6 of their genre (.8 for Other). Tapped: others drop to .22 / .14 of
    that. Neighbouring novels under 2° each merge into one slice of the same genre. More than three novels: the third row
    onwards ends with "2 more" and their time. Hit test by angle and radius; the whole ring is one gesture area.
  - Squares: 14 columns, `pitch = min(26, (width - 34) / 14)`, side `pitch - 3.7`, radius 4. Goal shading as today
    (full at the goal, .65 from half, .35 below); with No Goal any reading is full. No square after today. A month name
    sits over the first column that starts in it, skipped when closer than two columns to the last.
  - Curve: 24 points at hour middles from 5 am, ends at the mean of the 4 am and 5 am hours, joined by a monotone cubic
    so it never dips under zero:

```dart
// d = slopes between points; tangent at an inner point, 0 where the direction changes
final m = [d.first, for (var k = 1; k < d.length; k++) d[k - 1] * d[k] <= 0 ? 0.0 : 2 * d[k - 1] * d[k] / (d[k - 1] + d[k]), d.last];
```

  - Radar: works for 3 to 6 genres; axis `i` at `2πi / n` from the top; the best genre (ties: more novels started) in
    accent with the larger dot. All at 0%: the sentence is "No novel past chapter 25 yet."
- [ ] **Step 5:** Same test command → PASS; `mise run test` → PASS.
- [ ] **Step 6:** Commit: "Draw the new Statistics cards".

### Task 7: Switch the page over and delete the old code

**Files:** Modify `ui/lib/features/more/stats_page.dart`, `stats_screens.dart`, `stats_extras.dart`,
`ui/integration_test/hello_test.dart`, `crates/bt-core/src/stats.rs`, `crates/bt-ffi/src/api/stats.rs`, generated files

- [ ] **Step 1: Page.** `_StatsPageState` loads `statsView`, `statsOverall` and `statsBadges` together; a period change reloads
  only `statsView`. Order and tablet pairs as in the spec. Edit Goal and coming back from Badges reload everything. Never
  read anything: Today, switch, empty state, Badges. Nothing read in this period: no hours card, the rest stays. Keep keys
  `stats-page`, `stats-goal`, `stats-today`, `stats-streak`, `stats-open-streak`, `stats-adjust-goal`, `stats-chart`,
  `stats-go-library`, `stats-empty`, `stats-most-read-all`; new `stats-hours`, `stats-rhythm`, `stats-strength`,
  `stats-badges`, `stats-badges-all`.
- [ ] **Step 2: Delete.**
  - Dart: `_TodayCard`, `_Dot`, `_SummaryCard`, `_Chart`, `_Dashes`, `_niceMinutes`, `_axis`, `_Highlights`, `GenreStrip`,
    `_ActivityCard`, `ordinal`, `milestoneOrder`, `_AchievementsCard`, `InsightsPage`, `_WhenCard`, `_GenresCard`,
    `AchievementsPage`, `_Milestones`, `_Awards`, `awardIcons`, `_awardText`, `awardsEarned`, `showAwardSheet`. Keep
    `milestones` and `MilestonePage`: those are streak days, used by the reader.
  - Rust: `Award`, `awards`, `Milestone`, `milestones`, both milestone lists; from `Period` `parts_of_day`, `weekdays`,
    `top_hour`, `genres`; `stats_achievements`, `AchievementsView`, `MilestoneItem`, `AwardItem`, `GenreShare`; from
    `StatsView` `parts_of_day`, `top_hour`, `awards`, `genres`, `weekdays`, `activity`, `activity_from`, `best_since`,
    `best_ever`. Trim the tests that used them; keep their checks on records, listening and Incognito.
- [ ] **Step 3:** `mise run gen && mise run test && (cd ui && flutter test)` → PASS, no unused-code warnings.
- [ ] **Step 4: Device test.** Update the Statistics test in `hello_test.dart`: 25 of 30 minutes shows "5 minutes to go";
  after choosing 15, "1-day streak" and "Goal met"; Month shows `1–7`; See All on Badges opens a page with key
  `badge-bookworm`; saving No Goal reopens with No Goal chosen and "No daily goal". Run on Linux, not the phone:
  `cd ui && flutter test integration_test/hello_test.dart -d linux --plain-name 'Statistics'` and again with `'Streak'` → PASS.
- [ ] **Step 5:** Commit the listed files: "New Statistics page: one page, clearer charts, badges".

### Task 8: Check on real devices

**Files:** none expected; fixes go to the file at fault

- [ ] **Step 1:** Build the arm64 profile APK and install with `adb install -r` (test phone `0902926X20000F9E`). Its own
  data has 5 reading days, so it shows the early states. Look at them first.
- [ ] **Step 2:** `python3 tools/phone_stress.py backup`, then `seed`. The seeder writes no reading history yet, so add a
  year of `reading_time` and `chapter_reads` rows to it (fixed random seed). `restore` afterwards; never clear app data.
- [ ] **Step 3:** Compare with the spec pictures in light and dark: every card, a tapped genre, Badges, a badge sheet, all
  four periods, No Goal, largest system text size.
- [ ] **Step 4:** Record the genre tap and the Badges page scroll and go through them frame by frame: no jump, no blank
  stamps on a second visit, no frame over 16 ms after the first load.
- [ ] **Step 5:** Tablet (Xiaomi, when connected): two columns, both orientations. If it isn't connected, say so; phone
  emulation is the fallback.
- [ ] **Step 6:** Restore the phone's data, leave the profile APK installed, and report with screenshots.
