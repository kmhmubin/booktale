# Later

Work that was skipped or cut short on purpose, so nothing gets lost. Figma frame numbers in brackets.
The core pages (More, Settings, Search, About) are built first; each item below plugs into them when its time comes.

## Phase 4 leftovers
- ReadingMemory: re-importing a deleted file restores its place and marks (check it end to end).
- Remaining ported sources from Kothagolp.

## Read-aloud (Phase 3 leftovers)
- Online voices (spec §9.3 differs, not in Figma): built as Gemini and ElevenLabs on the reader's own key, with
  failover per sentence to the phone voice and an audio cache (300 MB, least recently played out). Changed on purpose:
  - Azure Speech and Google Cloud were built, then removed (2026-12-22, user): account, card and resource setup was
    too much for readers. In git history before c7d7541 if wanted back.
  - Microsoft Edge voices not built: since Oct 2026 they sit behind an obfuscated anti-bot token; using them means
    defeating it.
  - Gemini's free tier is 10 requests a day (one per sentence), so it's labelled paid. Its 3-at-once fetching kept
    ahead of playback on the free tier; not checked with a paid key or against paid per-minute limits.
  - Gemini audio is cached as WAV, about 6x the size of Opus, so the cache holds fewer chapters. Convert to Opus on
    the phone if that matters.
- Kokoro (offline, sherpa-onnx 1.13.8, fp32 model 320 MB): 2.8x slower than real time on the Unisoc T612 test phone,
  so it pauses there (the page warns). Not checked on a faster phone. The resumable download was only tested on the
  computer, and the in-app speed check (kokoroSpeed) hasn't run on the phone. Piper voices (20-60 MB, lighter) would
  suit slow phones; not built.
- Friendly voice names: Google's English voices (US, UK, AU, IN) have names from a code table in listen.dart;
  other engines and languages still show "Voice 1, Voice 2". The names' genders aren't checked against each voice.
- A book's language: Novel Settings › Language, else its source's; books from files count as English (files have
  no Novel Settings page, so no override for them yet).
- Read-aloud stress suite re-run 2026-12-21: 10 of 12 pass; bengali_text (synth code -4 on every segment, likely no
  Bengali voice data on the test phone) and mixed_bengali_english (stalls at segment 2 of 4) fail. Read-aloud is
  English-only for now (user, 2026-12-22), so these are left.

## More / Settings rows not built yet
Each opens a "Coming in a later update" page today.
- Save to SD card (7.50) is built but untested on a phone with a card (the test phone has none). With a Booktale
  folder picked, its place decides where downloads go and the Save To row hides.
- Booktale folder (no Figma frame; onboarding step after Welcome, Settings › Downloads › Booktale Folder): Downloads,
  Backups, Local, Logs in a folder picked with the system picker (phone storage or SD card only). Files written
  there aren't atomic (a cut-off chapter reads as not downloaded). Local brings EPUB/TXT in at start and on return;
  a file removed from the library isn't brought back. Picking the folder can't be driven from the integration tests
  (system UI): checked by hand on the phone.
- App text: 415 strings of 22 screens are in `ui/lib/l10n/app_en.arb` (read through the global `l10n`). Still in
  code: strings with numbers or names in them ("Deleted 3 Chapters"), and the screens the script couldn't move
  safely (onboarding, For You, library, extensions, fonts, stats, AI, notes, settings extras, recent). Moving them
  needs ICU placeholders and a hand review, since some capitalised strings there are data (font and pose names).
- About › Help Translate opens the repo (no translation site yet); real build number. Language (7.49) lists only
  English until translations exist. Update Available (7.72) opens the GitHub release; no in-app download.
- Downloads: no Undo after Delete (Figma 7.21 shows none; the files are gone, the confirm alert is the guard).
- Backup & Sync leftovers (Phase 5; 7.30–7.41 are built, Drive sync in docs/sync.md): signing in needs the Google
  Cloud registration in docs/sync.md. Not synced: settings, covers you set, voice-note audio. 0.12's "Not the right
  account? Change" isn't built. Tablet has T7.33b–T7.35c; From Dropbox (0.10) is mobile only
  (no tablet restore screen in onboarding). No desktop frames (desktop is its own design, Phase 7). Backups survive an
  uninstall only with a Booktale folder picked.
- E-ink mode (7.47) changes the reader only (theme, pages, edge taps, no page-turn animation), not app-wide motion.
  Reduce Motion: pages cross-fade (routes and the reader's Slide/Curl turns); custom PageRouteBuilder routes keep
  their own transitions.
- AI keys are sealed
  by the Android Keystore (Secrets.kt); a backup restored on another phone can't open them (enter the key again).
- Report a Problem (7.69) sends device details, not app logs: the issue is a prefilled link, too small and too public
  for them. Logs are in Booktale/Logs (a week) to attach by hand.
- Onboarding: built. Imports Kothagolp, Novery, LNReader and QuickNovel backups (onboarding and Backup & Sync).
  Kothagolp's reading time per day comes in (Statistics, streak). Import doesn't bring reader settings, chapters-read
  counts in Statistics or LNReader's downloaded chapters; QuickNovel and LNReader
  progress is by chapter position, so a source that orders chapters differently marks the wrong ones read.
  A novel whose link no longer opens is found by title on its own source; close titles go to Check These Matches
  (0.8). Finding it on a different source isn't done.
- Home-screen widgets (section 8).

## Library
- Move Options (1.45b): Search Manually results show no author.

## Novel page
- Review cards in Ratings & Reviews (2.15): no source hands out written reviews yet; the sheet shows the score.
- Copy Original Title (2.6): sources give no original-language title.
- AI system (spec docs/superpowers/specs/2026-12-22-ai-system-design.md). Done: Rust client bt-core ai.rs
  (Gemini, OpenRouter, OpenAI, Claude, Ollama, Other OpenAI-compatible), More › AI Providers holds every key,
  AI Picks + AI Discovery on For You, personal Top Picks (recommend.rs), recap / Who's Who / "this chapter so far"
  (lore.rs, job in bt-ffi api/ai.rs, bounded by chapters marked read), AI Horde pictures (horde.rs) with Set as
  Cover / For Character / Create Again / Delete. Builds cover the latest 30 read chapters first (Read Earlier
  Chapters for the rest) and keep up every 5 chapters read. On This Phone text AI was dropped (23 Dec). "Last chapter"
  recap is the furthest chapter read, not the one before where you are when re-reading.
- Volumes (sources give no volume data yet).
- Export as EPUB before Android 10 asks for the storage permission (untested: the test phone is newer).

## Reader
- Voice notes: transcripts need Android 13+ (the phone's speech service, live while recording); older phones
  record without one.
- Translate (3.74): ML Kit on the phone; the first use of a language downloads its model (about 30 MB).
- Fonts: Charter, Lexie Readable, Source Serif/Sans Pro use open stand-ins (Charis SIL, Andika, Source 4/3).
- Chapter images: saved as JPEG/PNG at most 1600 px wide, not webp (the image crate writes lossless webp only);
  Save before Android 10 asks for the storage permission (untested); image alt text / captions from the book; TXT pictures at
  local paths (the picker hands over the file alone, so only web links are fetched).

## Recent
- Per-chapter download percentage (4.18 shows "40%"); a chapter downloads in one request today.

## Browse & sources
- For You: Minimum Rating (5.13b) only
  knows novels opened before (source lists carry no ratings).
- Source sign-in banner (5.62–5.64): built; shows on the phone once `booktale-cli plugins-index` re-signs the index.
- Site check ladder step 4 (the WebView request proxy, spec §9.1) for hosts that stay checked after a solve;
  no current source needs it. Steps 2–3 (solve, replay) are built.
- A moved source website (5.30) redirects requests; covers already saved keep the old address until a refresh.
- Port the remaining Kothagolp sources (Phase 4); `nsfw` flag in the plugin index like Mihon's.

## Under the hood
- Covers decode at the size shown (cacheWidth); the files on the device stay as downloaded (Phase 4 image pipeline).
- EPUB SVG covers: the picture inside is used, a drawn one shows on shelves; the novel page's blurred backdrop
  and the Cover Viewer's backdrop skip it.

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
