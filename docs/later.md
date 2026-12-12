# Later

Work that was skipped or cut short on purpose, so nothing gets lost. Figma frame numbers in brackets.
The core pages (More, Settings, Search, About) are built first; each item below plugs into them when its time comes.

## Phase 4 leftovers
- EPUB 3 export (2.19 Export).
- ReadingMemory: re-importing a deleted file restores its place and marks (check it end to end).
- Remaining ported sources from Kothagolp.

## Read-aloud (Phase 3 leftovers)
- Cloud voices: Azure Speech (own key) and Microsoft Edge (opt-in), with failover per sentence. Spec §9.3; not in Figma.
- Keep listening after leaving the reader: a mini player outside the reader (Library / Recent). Today leaving the reader stops.
- Friendly voice names (Figma "Aria · Warm") — Android only gives codes ("Tpf"); needs a per-engine name table.
- Voices for languages other than English (per-book language).
- Voice preview ▷ in the voice menu (3.39).
- Speed page (7.54); the Speed menu covers it for now.
- Compressed audio cache (opus) so re-listening costs nothing.
- Re-run the read-aloud stress suite (`mise run tts-stress`) against the new engine.
- Countdown card shows the next chapter at 0:00 instead of "Chapter finished" (3.41b).
- Lock-screen skip buttons move by sentence; make them move by chapter.

## More / Settings rows not built yet
Each opens a "Coming in a later update" page today.
- Settings › Notifications (7.51): Backup problems, Reading reminder, Quiet hours (each with
  its feature: backup, a daily reminder worker, a quiet-hours check in UpdateWorker).
- Reader Customize (3.66): Mode (Scroll/Pages) and Page Turn wait for the paged reader.
- Settings › Hidden Shelf; Cached Pages size + Clear (7.42, 7.43); Erase All Data (7.44).
- About › Help Translate (no translation site yet); real build number and App Updates check.
- Statistics leftovers: Top Genres (7.6), Reading Recap (7.10) and its banner, award detail sheets (7.7, 7.8),
  Daily Goal page (7.9; the goal is set from Adjust Goal now), Milestone screen and theme/app-icon rewards (7.14,
  needs Appearance 7.45/7.46), rest-day check on app resume (start only now).
- Downloads: foreground "Downloading…" notification for long queues; Save to SD card (7.50 Storage); undo after
  Delete (7.21); "Showing 5 of 42" paging on a novel's downloads (7.19).
- Notes & Highlights across books (7.22–7.29).
- Backup & Sync, Restore & Import, Kothagolp import (7.30–7.41) — Phase 5.
- Settings › Appearance (7.45), App Icon (7.46), E-ink mode (7.47–7.48), Language (7.49).
- Tracking (7.55–7.59) and AI Helpers (7.60–7.64).
- App Lock (7.65–7.66).
- About › What's New (7.68), Report a Problem (7.69), Privacy (7.70), Open-Source Licenses (7.71), Update Available (7.72).
- Something Went Wrong screen (7.73).
- Onboarding (0.1–0.21).
- Home-screen widgets (section 8).

## Search
- Search In / scope to some sources (6.11, 6.12), Your Tags, Incognito search (6.5).
- Swipe to delete one recent (6.2, 6.3), result menu on touch and hold (6.9, 6.10).
- Offline and library-only states (6.14, 6.15); typing suggestions (6.6).

## Library
- Share a novel (1.19, 1.27b); Move to New Source.
- Optional biometric lock.
- Own books show no source line ("Chapter 508 · Royal Road").

## Novel page
- Notes and Similar tabs (2.16, 2.17), rating, tracker chips, AI ✦, chapter dates, volumes, "N missing".
- Edit Novel, Novel Settings, Export as EPUB, Share (2.19).
- Chapter bookmarks (2.20b), Bookmarked filter, chapter swipe (2.22).
- Download sheet sizes, Custom Amount, Choose Chapters (2.23) (the queue is in; the sheet still offers fixed amounts).
- Move to New Source, Find on Other Sources (2.11–2.14).
- Inline retry when the chapter list fails (2.4).

## Reader
- Share Chapter, Reload Chapter, Open in Browser (3.5).
- Pages mode and page-turn settings in Customize (3.32, 3.33, 3.66).
- Chapter search in Contents.
- Inline error when the next online chapter fails (3.62).
- Voice notes, Scribble, Look Up, Translate in the selection bar (3.79–3.81).
- Chapter images: resize/webp on save (spec §7.4); Save before Android 10 (needs storage permission); image
  alt text / captions from the book; images inside TXT imports.
- AI helpers (3.54, 3.55), trackers (3.57).

## Recent
- Select Chapters (4.17), per-row download progress (4.18), Bookmark and Share (4.15).
- Update Problems: select mode (4.34), Move All, Turn Off for a source.
- Download New Chapters in Update Settings (4.10).
- Notification actions: Mark Read, Download.

## Browse & sources
- For You (5.1–5.21).
- Grid/list choice saved across runs (5.40).
- "Already in Your Library" from another source (5.52).
- Site check ladder steps 2–3 (solve, replay).
- Editable source website (5.30).
- Port the remaining Kothagolp sources (Phase 4); `nsfw` flag in the plugin index like Mihon's.

## Under the hood
- Dark mode and the Mist / Sage / Harbor themes.
- Resized cover cache, image pipeline (Phase 4).
- Per-source concurrency for update checks.
- TXT "Find Chapters" sheet (user pattern), UTF-16 detection, sentence abbreviations ("Mr.").
- EPUB: SVG covers, several TOC chapters in one file.
