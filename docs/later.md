# Later

Work that was skipped or cut short on purpose, so nothing gets lost. Figma frame numbers in brackets.
The core pages (More, Settings, Search, About) are built first; each item below plugs into them when its time comes.

## Phase 4 leftovers
- ReadingMemory: re-importing a deleted file restores its place and marks (check it end to end).
- Remaining ported sources from Kothagolp.

## Read-aloud (Phase 3 leftovers)
- Cloud voices: Azure Speech (own key) and Microsoft Edge (opt-in), with failover per sentence. Spec §9.3; not in Figma.
- Friendly voice names (Figma "Aria · Warm"): engines only give codes, so voices show as "Voice 1, Voice 2" per language.
  Real names need a per-engine table.
- A book's language comes from its source; books from files count as English. No per-book override yet.
- Compressed audio cache (opus) so re-listening costs nothing.
- Re-run the read-aloud stress suite (`mise run tts-stress`) against the new engine.
- Countdown card shows the next chapter at 0:00 instead of "Chapter finished" (3.41b).

## More / Settings rows not built yet
Each opens a "Coming in a later update" page today.
- Save to SD card (7.50) is built but untested on a phone with a card (the test phone has none). With a Booktale
  folder picked, its place decides where downloads go and the Save To row hides.
- Booktale folder (no Figma frame; onboarding step after Welcome, Settings › Downloads › Booktale Folder): Downloads,
  Backups, Local, Logs in a folder picked with the system picker (phone storage or SD card only). Files written
  there aren't atomic (a cut-off chapter reads as not downloaded). Local brings EPUB/TXT in at start and on return;
  a file removed from the library isn't brought back. Picking the folder can't be driven from the integration tests
  (system UI): checked by hand on the phone.
- Reading reminder always says "Time to read"; it doesn't skip days you already read.
- App text: 415 strings of 22 screens are in `ui/lib/l10n/app_en.arb` (read through the global `l10n`). Still in
  code: strings with numbers or names in them ("Deleted 3 Chapters"), and the screens the script couldn't move
  safely (onboarding, For You, library, extensions, fonts, stats, AI, notes, settings extras, recent). Moving them
  needs ICU placeholders and a hand review, since some capitalised strings there are data (font and pose names).
- About › Help Translate opens the repo (no translation site yet); real build number. Language (7.49) lists only
  English until translations exist. Update Available (7.72) opens the GitHub release; no in-app download.
- Statistics: the 100-day Lamp app icon reward (7.14) needs its icon art; that milestone celebrates with Share only.
- Downloads: no Undo after Delete (Figma 7.21 shows none; the files are gone, the confirm alert is the guard).
- Backup & Sync leftovers (Phase 5; Backup / Restore and From Kothagolp 7.30–7.41 are built):
  Google Drive sync sign-in (7.32–7.35 screens are built and end at "isn't set up"; needs a Google OAuth client
  ID), the Couldn't sync banner (7.33) and Turn Off Sync alert (7.35); backups survive an uninstall only with a
  Booktale folder picked; automatic backup when update checks are off (it runs after each background check today).
- E-ink mode (7.47) changes the reader only (theme, pages, edge taps, no page-turn animation), not app-wide motion.
  Reduce Motion calms what checks the motion setting (Golpo, sheets); page transitions still slide.
- Tracking sign-in (7.56–7.59): the page and Connect sheet are built; connecting needs tracker client IDs.
- AI Helpers: image provider and Privacy sections (7.60); keys are checked and kept in app prefs, not the Android
  Keystore; Other (OpenAI-compatible) provider (7.61).
- Report a Problem (7.69) sends device details, not app logs: the issue is a prefilled link, too small and too public
  for them. Logs are in Booktale/Logs (a week) to attach by hand.
- Onboarding: built. Imports Kothagolp, Novery, LNReader and QuickNovel backups (onboarding and Backup & Sync).
  Import doesn't bring reader settings, reading stats or LNReader's downloaded chapters; QuickNovel and LNReader
  progress is by chapter position, so a source that orders chapters differently marks the wrong ones read.
  A novel whose link no longer opens is found by title on its own source; close titles go to Check These Matches
  (0.8). Finding it on a different source isn't done. Still to come: Google Drive restore and backup (0.10–0.12,
  0.19 row shown as "later") once Drive has an OAuth client ID.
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
- Voice notes: transcripts need Android 13+ (the phone's speech service, live while recording); older phones
  record without one.
- Translate (3.74): ML Kit on the phone; the first use of a language downloads its model (about 30 MB).
- Fonts: Charter, Lexie Readable, Source Serif/Sans Pro use open stand-ins (Charis SIL, Andika, Source 4/3).
- Character cards (3.84–3.87) and the chapter recap read Who's Who / AI data, which stays empty until the AI system lands.
- Chapter images: saved as JPEG/PNG at most 1600 px wide, not webp (the image crate writes lossless webp only);
  Save before Android 10 (needs storage permission); image alt text / captions from the book; TXT pictures at
  local paths (the picker hands over the file alone, so only web links are fetched).
- Tracker toast (3.57) is wired to chapter-read but dormant until trackers exist.

## Recent
- Per-chapter download percentage (4.18 shows "40%"); a chapter downloads in one request today.

## Browse & sources
- For You: AI Picks (5.14–5.16) ends at "isn't set up" until AI providers exist; Minimum Rating (5.13b) only
  knows novels opened before (source lists carry no ratings).
- Source sign-in banner (5.62–5.64): built; shows on the phone once `booktale-cli plugins-index` re-signs the index.
- Site check ladder step 4 (the WebView request proxy, spec §9.1) for hosts that stay checked after a solve;
  no current source needs it. Steps 2–3 (solve, replay) are built.
- A moved source website (5.30) redirects requests; covers already saved keep the old address until a refresh.
- Port the remaining Kothagolp sources (Phase 4); `nsfw` flag in the plugin index like Mihon's.

## Under the hood
- Covers decode at the size shown (cacheWidth); the files on the device stay as downloaded (Phase 4 image pipeline).
- TXT Find Chapters: own heading pattern.
- EPUB: SVG covers (shown as a text cover; drawing SVG needs a package).

## Before the first public release
Release APK was 172 MB on 2026-12-20, almost all of it packaging. In order:
- Ship per chip (`flutter build apk --split-per-abi`, or an AAB on Play): about 58 MB per phone.
- Rust release profile in `Cargo.toml`: `lto = true`, `opt-level = "s"`, `strip = true`, `codegen-units = 1`
  (libbt_ffi 13 MB, roughly 5-7 MB). Keep panics unwinding: flutter_rust_bridge turns them into Dart errors.
- `flutter build --obfuscate --split-debug-info=<dir>`; keep the debug-info folder to read crash traces.
- Drop x86_64 unless Chromebooks or emulators matter.
- Decide on ML Kit translation (about 15 MB per chip; Google's closed-source code, which F-Droid won't take):
  make it optional, a later download, or use the phone's own translation.
- Rive is about 7 MB per chip for the Golpo cat alone; redo it in Flutter if no more Rive art is planned.
- A real release signing key, stored safely (releases use the debug key now; Play rejects that, and a lost key
  means users can't update).
- Opt-in crash reporting once others test.
