## 0.1.1

* Ship prebuilt native binaries (macOS, iOS, Linux, Windows) downloaded and SHA-256 verified automatically in `hook/build.dart`, removing the need for a local Rust toolchain. Set `hooks.user_defines.hum_midi.local_build: true` in `pubspec.yaml` to compile from source instead.

## 0.1.0

* Initial release: cross-platform MIDI input and output powered by Rust `midir` (macOS, Linux, Windows, iOS) and Web MIDI (browsers), including virtual MIDI ports on Unix platforms.
