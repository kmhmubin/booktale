# Booktale

Open-source novel reader. Rust core + Flutter UI. Android (phone + tablet) first, desktop next.
Architecture: `../2026-12-01-booktale-architecture-design.md`.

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

## License

`MIT OR Apache-2.0`.
