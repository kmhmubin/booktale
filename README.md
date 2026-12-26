# Booktale

Open-source novel reader for Android phones and tablets. Rust core + Flutter UI.

**Alpha.** Expect bugs; back up your library (Back Up Now, in Backup & Sync) before updating.

- Reads EPUB and TXT files from your device, with paper themes, pages or scroll, notes and statistics.
- Reads chapters aloud, highlighting the paragraph as it goes.
- Booktale comes with no sources and no content. Repositories you add are your own choice.

Install: get the APK from [Releases](https://github.com/kmhmubin/booktale/releases) (64-bit ARM
phones and tablets). Something wrong? More › About › Report a Problem.

## Layout

```
crates/bt-core      Rust core (storage, net, text, tts, sync — added per phase)
crates/bt-sources   Sandboxed rquickjs runtime for source plugins
crates/bt-ffi       flutter_rust_bridge API (package `bt_ffi`)
apps/booktale-cli   Headless CLI
ui/                 Flutter app (Android, Linux dev harness)
  rust_builder/     Cargokit plugin that compiles crates/bt-ffi during Flutter builds
                    (patched: android_environment.dart passes the NDK sysroot to bindgen)
```

## Setup

Requires [mise](https://mise.jdx.dev), Android SDK + NDK (`~/Android/Sdk`), and Linux desktop build deps (clang, cmake, ninja, GTK 3).

```bash
mise install
```

## Commands

```bash
mise tasks            # list everything
mise run test         # Rust tests + flutter analyze
mise run deny         # license / advisory gate
mise run cli hello    # headless CLI
mise run linux        # run the app on Linux
mise run android      # run on a device or emulator
mise run apk          # debug APK
mise run it linux     # integration test on Linux (or a device id)
mise run gen          # regenerate Dart bindings after editing crates/bt-ffi/src/api
```

## Release build

Signing reads `ui/android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`), which git
ignores. Without it the APK is signed with the debug key: never share that one.

```bash
cd ui && flutter build apk --release --target-platform android-arm64
```

## License

`MIT OR Apache-2.0`.
