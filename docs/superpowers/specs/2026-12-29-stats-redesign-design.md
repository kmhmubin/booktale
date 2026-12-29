# Statistics redesign

Status: waiting for approval. The look was approved on the canvas; the rules marked **My call** were not drawn there.

Pictures: [page, light](2026-12-29-stats-redesign/page-light.png), [page, dark](2026-12-29-stats-redesign/page-dark.png),
[genre tapped](2026-12-29-stats-redesign/genre-tapped.png), [badges, light](2026-12-29-stats-redesign/badges-light.png),
[badges, dark](2026-12-29-stats-redesign/badges-dark.png). Badge drawings: [badge_stamps.py](../../../ui/tool/badge_stamps.py).

## Why

The user loves reading data, but the page repeated itself (goal said three ways, awards and milestones side by side) and
hid the interesting charts on a second page. Now: one page, each fact once, words anyone understands, badges worth
collecting.

**Goals:** when you read, where your hours go and which genres hold you, all on the main page; 30 hand-drawn badges.
**Not goals:** more chart pages, sharing charts, badge pop-ups while reading, syncing badge dates.
**Would make it a failure:** a chart that draws a confident pattern from two days of reading; a badge taken away; words
that need explaining.

## The page

Header: "212 in library · 148 started · 61 finished". The recap banner stays above everything in the first week of a month.

1. **Today**, with Edit Goal.
   - Ring: "22" over "of 30 min". Beside it "8 minutes to go" and "About 1 chapter at your pace."
   - Goal reached: "Goal met" and "Your streak is safe for today." No Goal: ring full once you have read, "min today",
     "No daily goal" and "Any reading keeps your streak."
   - Flame and "25-day streak"; on the right "Your best yet" or "Best: 40 days". No streak: "No streak yet" and
     "Read today to start one". Tapping opens the Streak page.
   - The last seven days, ending "Today": tick = goal met, moon = rest day, outline = today, plain = missed.
     "Rest day. Your streak stays safe." shows only when a moon does.
2. **Week / Month / Year / All Time.** Controls the next two cards only.
3. **Time Reading**: total; a comparison; bars with values; three numbers.
   - Bars: Week = 7 days, Month = 1–7, 8–14, 15–21, 22–28, 29–end, Year = 12 months, All Time = years. Headings
     "Day by day", "Week by week", "Month by month", "Year by year"; right, "About 1h 35m a day". Highest bar in accent.
     Month's unfinished bar says "so far" instead of a value, unless it is the highest.
   - Numbers: chapters read, words read, listened. If you never listened: days read.
   - Nothing read in the period: the existing empty state and Go to Library.
4. **Where Your Hours Go**: "Most read: Tower of Small Hours"; ring with genres inside and novels outside; top four
   genres and Other; See All opens the Most Read list. Tapping a genre dims the rest, shows its top three novels and
   "41% of your time went to Fantasy."; tapping it again or the middle goes back.
5. **Overall** heading.
6. **Reading Rhythm**, last 14 weeks: "You read most on Mondays."; day squares; "80 days with reading"; Less/More; then
   "Time of day" with "Most often 9 to 11 pm" and the curve from 5 am to 5 am, split Morning 5–12, Afternoon 12–17,
   Evening 17–21, Night 21–5, each with its share, the largest in accent.
7. **Genre Strength**: "You stick with Cultivation the most."; radar of up to six genres; "Share of novels you read past
   chapter 25."
8. **Badges**: three stamps, See All, and the badge you are closest to with its bar.

Removed: Highlights, the Most Read card (its list stays behind See All), Insights, Milestones, the Achievements card, the
footnote about devices. These facts go for good: words a minute, chapters per novel, time per reading day, novels read
in the period, the tracked count in the header, and "your best week since October".

**Badges page**: "17 of 30 earned", eight family cards, three stamps a row, then Records (biggest day, biggest binge,
longest streak, most in a month). Locked stamps are the same drawing in grey with a bar and "5 of 8". Tapping one opens a
sheet: large stamp, how it is earned, and the date or progress; Share when earned.

**Tablet**: same cards, two columns: Today | Badges, then the switch, Time Reading | Where Your Hours Go, Overall,
Reading Rhythm | Genre Strength.

## Rules not on the canvas (My call)

- **Comparison wording.** It compares the same number of days, so on December 5 "more than in November" would be untrue.
  It says "9 hours more than at this point in November" (or "at this point last week", "at this point in 2025"). Under an
  hour it uses minutes; no earlier reading, no line. Reading less is said the same way, with no warning colour.
- **One genre per novel in the ring.** Source tags are often alphabetical (6 of 13 lists on the test phone), so the first
  tag means nothing. A novel goes to whichever of its tags you read most overall. Novels with no tags (16 of 25 on the
  test phone) count under Other. If nothing in the period has tags, the ring
  shows the top four novels and Other instead. EPUB files name their own genres (`dc:subject`), read when they are added.
- **Genre Strength** counts a novel under each of its tags, needs at least 3 started novels in a genre and at least 3
  such genres, and ignores novels with 25 chapters or fewer.
- **Too little data.** Rhythm needs 7 days with reading: before that, squares show and the sentence and curve are
  replaced by "Your pattern shows after 7 days of reading." Genre Strength shows "Start a few more novels to see which
  genres hold you." The pace line needs 5 chapters in the last 28 days.
- **Next badge** never picks a streak, Comeback, Top Cat or a one-step badge, nor one with no progress.
- **Earned stays earned**, even if you raise your goal or delete novels. Badges already earned when this update arrives
  show "Earned" with no date, because the real date isn't known.

## Badges

| Family | Badge: goal |
|---|---|
| Streaks | First Week: 7 days in a row. Month Strong: 30. Hundred Days: 100 |
| Chapters | Bookworm: 100. Library Card: 1,000. Deep Reader: 10,000 |
| Novels | Finisher: finish 10. Explorer: start 25. Grand Shelf: start 100 |
| Habits | Night Owl: 20 nights (11 pm–4 am). Early Bird: 20 mornings (4–7 am). Weekender: 8 weekends, both days |
| Feats | Comeback: read again after 60 days away. Marathon: 3 hours in a day. Binge: 50 chapters in one day |
| Tastes | World Hopper: 5 genres. True Fan: 100 hours in one genre. Good Listener: listen 10 hours |
| Cats | Cat Nap: 10 afternoons. Curious Cat: start 5 novels in a week. Fat Cat: 1 million words. Lap Cat: one novel 7 days in a row. Nine Lives: return to 9 novels after 30 days or more away. Top Cat: a month that beats your best month so far, once that best is 5 hours or more |
| Animals | Big Appetite: 100 hours. Speedy Bunny: finish a novel of 10 or more chapters within 7 days. Fresh Start: read on January 1. Slow Sunday: 10 Sundays. Loyal Friend: 500 chapters of one novel. No Rush: read one novel on 90 days |

World Hopper and True Fan use the one-genre-per-novel rule; otherwise a single novel with five tags would earn World Hopper.

## Constraints

- Plain English, no "TTS", no abbreviations beyond "h", "m", "min". Existing colours, type and icons; every theme.
- Reading time and chapters include synced devices. Listening time does not (it never leaves the device).
- Rereading a chapter counts once; there is only a day, not an hour, for each chapter read.
- No database change is needed.
- **Bug fixed on the way:** choosing No Goal saves as 5 minutes today. Anyone who chose it must choose it again; a
  5-minute goal can't be told apart from a real one.

## Approaches

- **Chart package or own painters.** Own painters (chosen): the page already draws its ring and bars, and the two-ring
  chart, squares and split curve would be custom in any package.
- **Stamps as 90 pictures or 30 plus a colour filter.** 30 drawings (chosen), about 450 KB; grey is one colour matrix, so
  it fits every theme. Drawing stamps in Flutter code would mean porting all 30 by hand.
- **Badge rules in the app or the core.** Core (chosen): it has the data and fast tests; the app holds only words.

## Left to the builder

Exact paint code, test helpers, tablet spacing within the existing 18 px gutters.
