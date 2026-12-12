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
- Suggestions from the sources themselves while typing (6.6 shows recents, tags and library titles only).
- Search In choice saved across runs (it lasts while the page is open).

## Library
- Optional biometric lock.

## Novel page
- Rating, tracker chips (Tracking 7.55–7.59), AI ✦ (7.60–7.64).
- Volumes (sources give no volume data yet).
- Export as EPUB (2.19).
- Novel Settings › Reader: same as other novels / just for this novel (2.51); per-novel reader settings.
- Move to New Source matches chapters by position; match by chapter number if sources number differently.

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
- Per-chapter download percentage (4.18 shows "40%"); a chapter downloads in one request today.
- Move All for many novels opens one Move sheet per novel; an automatic best-match move per source.

## Browse & sources
- For You (5.1–5.21).
- Site check ladder steps 2–3 (solve, replay).
- Editable source website (5.30).
- Port the remaining Kothagolp sources (Phase 4); `nsfw` flag in the plugin index like Mihon's.

## Under the hood
- Dark mode and the Mist / Sage / Harbor themes.
- Resized cover cache, image pipeline (Phase 4).
- Per-source concurrency for update checks.
- TXT "Find Chapters" sheet (user pattern), UTF-16 detection, sentence abbreviations ("Mr.").
- EPUB: SVG covers, several TOC chapters in one file.
