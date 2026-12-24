# Later

Work still to do. Figma frame numbers in brackets.

## Main work
- Home-screen widgets (section 8, 8.1–8.5).
- Port the remaining Kothagolp sources; `nsfw` flag in the plugin index like Mihon's.
- Tablet layout (Figma Tablet page): no tablet code yet.
- Source sign-in banner (5.62–5.64): built; shows on the phone once `booktale-cli plugins-index` re-signs the index.

## Smaller gaps
- Version: About shows a build number kept by hand next to pubspec's version. Update Available (7.72) opens the
  GitHub release; no in-app download.
- E-ink (7.47) and Reduce Motion reach the whole app: routes, menus, sheets and the app's own animations are
  instant on E-ink and cross-fade with Reduce Motion; looping animations hold still. On E-ink, Flutter's own motion
  is off too (ripples, tap highlights, dialogs, the date picker, snack bars, scrollbar fades, overscroll stretch,
  fling glide). Still moving: page snapping in PageViews (the reader's own paged mode is separate and still).
- Report a Problem (7.69) puts recent app logs in the prefilled issue, folded away, with file names and links cut
  down; the oldest lines go when the link would pass GitHub's ~8 KB limit. Longer logs are in Booktale/Logs (a week)
  to attach by hand.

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
- Remove the throwaway screens in `ui/lib/spike/` (debug-only Developer Spikes menu row in the library).
