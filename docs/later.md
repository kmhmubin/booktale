# Later

Work that was skipped or cut short on purpose, so nothing gets lost. Figma frame numbers in brackets.
The core pages (More, Settings, Search, About) are built first; each item below plugs into them when its time comes.

## Phase 4 leftovers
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

## More / Settings rows not built yet
Each opens a "Coming in a later update" page today.
- Settings › Notifications (7.51): Backup problems, Reading reminder, Quiet hours (each with
  its feature: backup, a daily reminder worker, a quiet-hours check in UpdateWorker).
- Cached Pages size + Clear (7.42, 7.43); Erase All Data (7.44).
- About › Help Translate (no translation site yet); real build number and App Updates check.
- Statistics leftovers: Top Genres (7.6), Reading Recap (7.10) and its banner, award detail sheets (7.7, 7.8),
  Daily Goal page (7.9; the goal is set from Adjust Goal now), Milestone screen and theme/app-icon rewards (7.14,
  needs Appearance 7.45/7.46), rest-day check on app resume (start only now).
- Downloads: foreground "Downloading…" notification for long queues; Save to SD card (7.50 Storage); undo after
  Delete (7.21); "Showing 5 of 42" paging on a novel's downloads (7.19).
- Notes & Highlights across books (7.22–7.29).
- Backup & Sync leftovers (Phase 5; local Backup / Restore 7.30, 7.31, 7.36–7.38 are built):
  Sync Across Devices with Google Drive (7.32–7.35, needs a Google OAuth client ID); From Kothagolp (7.39–7.41)
  and From LNReader imports; a backup copy outside the app folder (backups are lost if the app is uninstalled);
  automatic backup when update checks are off (it runs after each background check today); backup problem notice.
- Settings › Appearance rows beyond Light/Dark and Theme (7.45: Text Size, Reduce Motion, Pure black, Novel page
  tint/Similar), App Icon (7.46), E-ink mode (7.47–7.48), Language (7.49).
- Tracking (7.55–7.59); AI Helpers providers (7.60 Provider/Image provider/Privacy sections, 7.61–7.64).
- App Lock (7.65–7.66).
- About › What's New (7.68), Report a Problem (7.69), Privacy (7.70), Open-Source Licenses (7.71), Update Available (7.72).
- Something Went Wrong screen (7.73).
- Onboarding (0.1–0.21).
- Home-screen widgets (section 8).

## Library
- Move Options (1.45b): Tracking row waits for trackers. Search Manually results show no author.

## Novel page
- Tracker chips (Tracking 7.55–7.59, 2.24–2.24k, 2.44, 2.45): blocked on tracker client IDs.
- Review cards in Ratings & Reviews (2.15): no source hands out written reviews yet; the sheet shows the score.
- Copy Original Title (2.6): sources give no original-language title.
- AI system behind the screens (2.27–2.41 built as screens in features/ai/ai.dart): providers and keys
  (7.61–7.64), recap / Who's Who / image jobs, storing entries and pictures, Set as Cover / For Character /
  Create Again / Delete in the image viewer (2.38). Today every action ends at "isn't set up yet".
- Volumes (sources give no volume data yet).
- Export as EPUB before Android 10 (needs storage permission); the file also stays in the app's exports folder.

## Reader
- Pages mode: Auto-Scroll is hidden; Scribble shows only on the page where its paragraph starts.
- Voice notes: no transcript line (3.80 "Transcribed" needs a speech-to-text engine).
- Translate (3.75): the card and Change Language are built; the translation engine is not.
- Fonts: Charter, Lexie Readable, Source Serif/Sans Pro use open stand-ins (Charis SIL, Andika, Source 4/3).
- Character cards (3.84–3.87) and the chapter recap read Who's Who / AI data, which stays empty until the AI system lands.
- Chapter images: resize/webp on save (spec §7.4); Save before Android 10 (needs storage permission); image
  alt text / captions from the book; images inside TXT imports.
- Tracker toast (3.57) is wired to chapter-read but dormant until trackers exist.

## Recent
- Per-chapter download percentage (4.18 shows "40%"); a chapter downloads in one request today.

## Browse & sources
- For You (5.1–5.21).
- Site check ladder steps 2–3 (solve, replay).
- Editable source website (5.30).
- Port the remaining Kothagolp sources (Phase 4); `nsfw` flag in the plugin index like Mihon's.

## Under the hood
- Resized cover cache, image pipeline (Phase 4).
- Per-source concurrency for update checks.
- TXT Find Chapters: own heading pattern; UTF-16 detection without a BOM; sentence abbreviations ("Mr.").
- EPUB: SVG covers, several TOC chapters in one file.
