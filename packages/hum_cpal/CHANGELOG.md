## 0.1.4

* Exposed active stream hardware buffer period (`hardwareBufferSizeFrames`), observed callback frame count (`lastCallbackFrames`), and non-fatal stream notices (`.deviceChanged`, `.realtimeDenied` via `takeStreamNotices()`) on `CpalAudioOutputDriver` and `CpalAudioInputDriver`.

## 0.1.3

* Ship prebuilt native binaries (macOS, iOS, Linux, Windows, Android API 26+) downloaded and SHA-256 verified automatically in `hook/build.dart`, removing the need for a local Rust toolchain. Set `hooks.user_defines.hum_cpal.local_build: true` in `pubspec.yaml` to compile from source instead.

## 0.1.2

* Added `CpalThreadPriority` (`userInteractive` default, `normal` opt-out) on `CpalAudioOutput` and `CpalAudioInput` to promote the Dart audio worker thread on macOS/iOS (`QOS_CLASS_USER_INTERACTIVE`), Windows (`THREAD_PRIORITY_HIGHEST`), and Android (`THREAD_PRIORITY_AUDIO`), with thread-local caching for Dart's shared isolate thread pool.

## 0.1.1

* Android support.

## 0.1.0

* Initial release.
