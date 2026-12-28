# Booktale

Open-source novel reader for Android phones and tablets. Rust core + Flutter UI.

**Alpha.** Expect bugs; back up your library (Back Up Now, in Backup & Sync) before updating.

- Reads EPUB, PDF, MOBI, AZW3, FB2, DjVu and TXT files from your device, with paper themes, pages or scroll, notes and statistics.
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

## Sources

Booktale provides no sources, has no repository of its own and isn't affiliated with any that others make. Readers
add repositories by link.

No build carries sources, debug ones included. A plugins checkout at `plugins/` (a folder or a link, ignored by git)
is only for tests: its `tests/sites.rs` runs with `cargo test`, and `tests/sites.json` tells the device tests which
repository to add and which sites to open (`ui/integration_test/sites.dart`).

## Credits

- [Mihon](https://github.com/mihonapp/mihon) (Apache-2.0): Booktale's trackers are modelled on Mihon's.
- Xreader (MIT): the AI Horde picture flow.
- [Supertonic 3](https://huggingface.co/Supertone/supertonic-3) (OpenRAIL-M, with use restrictions) and
  [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) (Apache-2.0) voices, downloaded by the reader and run by
  [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) (Apache-2.0).
  [Name pronunciation](https://huggingface.co/PeterReid/graphemes_to_phonemes_en_us) by PeterReid (Apache-2.0).
- [Inter](https://github.com/rsms/inter) and [Newsreader](https://github.com/productiontype/Newsreader) (OFL-1.1)
  fonts, [Hugeicons](https://hugeicons.com) (MIT) icons.
- [MangaBaka](https://mangabaka.org) series data ([CC BY-NC-SA 4.0](https://mangabaka.org/about/data-license)).
- Flutter, Rust and the packages listed in the app under More › About › Licenses.

Full notices are in [NOTICE](NOTICE). After changing Rust dependencies, run `python3 tools/licenses.py`.

## License

[Apache-2.0](LICENSE).
