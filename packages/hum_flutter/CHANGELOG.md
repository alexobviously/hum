## 0.1.4
* `SpectrumWidget`: renders FFT telemetry from the `SpectrumAnalyser` node.

## 0.1.3
* Added `TelemetryBuilder`, `TelemetryCanvas`, and `MeterWidget` (`MeterStyle`, `MeterPainter`) for zero-rebuild Flutter audio telemetry and level metering.
* Exposed `transport` on `HumAudioSession` and `HumAudioController`.

## 0.1.2
* Added optional `outputHardwareBufferFrames` and `inputHardwareBufferFrames` parameters to `HumAudioSession.open(...)` (forwarded to `CpalAudioOutput` / `CpalAudioInput` on native).
* Exposed resolved `outputDeviceId`, `inputDeviceId`, `streamNotices`, `outputHardwareBufferSizeFrames`, and `inputHardwareBufferSizeFrames` on `HumAudioSession`.
* Declared all supported platforms (`android`, `ios`, `linux`, `macos`, `web`, `windows`) in `flutter.plugin.platforms` so `pub.dev` accurately reflects cross-platform support.

## 0.1.1
* Android support.

## 0.1.0
* Initial release.
