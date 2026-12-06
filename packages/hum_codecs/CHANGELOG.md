## 0.1.1

- Ship prebuilt native binaries (macOS, iOS, Linux, Windows, Android) downloaded and SHA-256 verified automatically in `hook/build.dart`, removing the need for a local Rust toolchain. Set `hooks.user_defines.hum_codecs.local_build: true` in `pubspec.yaml` to compile from source instead.

## 0.1.0

- Initial release of `hum_codecs`.
- Native audio decoding powered by Rust `symphonia` over Dart FFI (MP3, FLAC, Ogg Vorbis, AAC/M4A, ALAC, WAV, AIFF).
- Browser audio decoding powered by Web Audio `AudioContext.decodeAudioData`.
- Cross-platform async `decodeAudio(Uint8List)` entrypoint (`hum_codecs.dart`) and native-only `decodeAudioSync`, `loadAudio`, `loadAudioSync` helpers (`native.dart`).
