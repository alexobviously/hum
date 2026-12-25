## 0.1.8
* `WindowFunction` enum and helpers for filling/applying common window functions in `utils/window.dart`.
* `Fft` (`utils/fft.dart`): zero-allocation Radix-2 Cooley-Tukey FFT (`forward`, `forwardReal`, `inverse`, `magnitudes`, `powerSpectrum`) plus `SpectralFramer` helper for shared STFT ring/hop framing.
* New analysis nodes:
  * `SpectrumAnalyser`: pass-through windowed FFT magnitude telemetry, with `SpectrumBallistics` for log-frequency band mapping, tilt, smoothing, and peak-hold.
  * `ChromaAnalyser`: 12-bin Pitch Class Profile telemetry with parabolic peak refinement, bass register tracking, and host-side `ChromaChordMatcher` for chord and inversion identification.
  * `OnsetDetector`: real-time transient detector with `.energy`, `.spectralFlux`, `.hfc`, and `.hybrid` modes (using log-compressed SuperFlux), audio-rate `trigger` outlet, and transport-stamped `OnsetReading` (`beatOffsetMs`).

## 0.1.7
* `AudioBus`: system for sending and receiving signals across block boundaries for e.g. feedback loops. Write to a `BusSend` and read from `BusReceive` (with the same bus ID) in different parts of the graph.
* Pipe-based DSL (`package:hum/dsl.dart`) for building audio graphs with `>>`, `>>>`, `|`, and arithmetic operators.
* Added `taps` parameter to `compileGraph`, `compilePipeline`, and `AudioHost.setGraph` for side-tap nodes (meters, analysis probes, sinks) that execute every block without contributing output channels. This lets you use analysis nodes without making them pass through or roots (the latter changes the output configuration).
* New node: `PitchShifter` (dual-delay granular).
* Some improvements to reduce verbosity/boilerplate in processor code:
  * `SmoothedValue.updateFrom(old, new, time)` helper.
  * `delay_utils.dart`: `nextPow2()`, `readDelayLinear()`, `readDelayHermite()`, `flushDenormal()`, `dampOnePole()`.

## 0.1.6
* `Transport`: engine timeline system, including all the sorts of stuff you would expect to find in a DAW timeline or similar.
* `PitchDetector`: moved `hopSize` and `maxFrequency` from `fixedProps` to `dynamicProps` so they update in-place without rebuilding the processor.
* `VoiceBank`: polyphonic subgraph synth, supports MIDI and graph trigger input.
* `AutomationLane`: easy way to specify patterns for parameter changes (like you'd find in a DAW).
* `MeterBallistics`: helpers for rendering level meter animated UIs (see `hum_flutter` 0.1.3).
* `Tempo` / `NoteValue`: added `beats`, `dottedBeats`, `tripletBeats`, `beatsPerBar`, and `beatsFor(...)` helpers.

## 0.1.5
* PCM24 wav export.
* Added `streamNotices` (non-fatal notices that happen on the audio thread, e.g. device changed), `outputHardwareBufferSizeFrames`, and `inputHardwareBufferSizeFrames` (number of frames actually requested by hardware) to `AudioHost`. 

## 0.1.4
* `EventChannel` system for event-driven data (MIDI, OSC, etc) that processors in the engine can receive directly, without a graph rebuild.
* MIDI: `MidiMessage` class, parsing, and `MidiReceiver` node (mono & polyphonic). See also: [hum_midi](https://pub.dev/packages/hum_midi).
* New nodes: `MidSideEncode`, `MidSideDecode`, `StereoWidth`, `BiquadFilter` (cytomic-style TPT filter).
* Fixed `SmoothedValue` not smoothing when first configured with 44.1 kHz and a 0.05 s ramp.

## 0.1.3
* Signal input for envelope parameters in `Adsr` and `Decay` now work as expected.
* New nodes: `Phaser`, `Limiter`, `EnvelopeFollower`.
* Added telemetry to nodes: `Compressor`, `Expander`, `NoiseGate`, `SamplePlayer`, `Clock`.
* Fixed a few nodes doing a bit of heap allocation in the loop because of record types.

## 0.1.2

* Optimisation: engine topology epochs, allowing nodes that should change when topology changes to more easily detect changes, without comparing every buffer, e.g. nodes that cache SIMD views.
* Optimisation: use graph colouring to reuse buffers once their lifecycle has ended, e.g. A -> B -> C, A's output buffer is not needed after B, so we can reuse it for C.
* Wavetable synthesis: `WavetableOscillator`, with `Wavetable` buffer wrapper and utilities.
* `StepSequencer.mode` (`enum StepMode`): allows reverse, random, etc step selection instead of just forward.
* `KarplusStrong` v2, params: `pickHardness`, `pickPosition`, `damping`.
* Safety: guard against out of bounds/NaN/infinity in audio output.
* `Expander` and `NoiseGate` nodes.

## 0.1.1

* New nodes: `PitchDetector`, `SamplePlayer`, `Branch`.
* Added telemetry to `Autocorrelation` node.
* Added `AudioBuffer` system for allocating buffers to be used in e.g. `SamplePlayer`.

## 0.1.0

* Initial release.
