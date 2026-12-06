## 0.1.2

* Added `CpalThreadPriority` (`userInteractive` default, `normal` opt-out) on `CpalAudioOutput` and `CpalAudioInput` to promote the Dart audio worker thread on macOS/iOS (`QOS_CLASS_USER_INTERACTIVE`), Windows (`THREAD_PRIORITY_HIGHEST`), and Android (`THREAD_PRIORITY_AUDIO`), with thread-local caching for Dart's shared isolate thread pool.

## 0.1.1

* Android support.

## 0.1.0

* Initial release.
