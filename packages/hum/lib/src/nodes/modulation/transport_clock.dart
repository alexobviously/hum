import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Parameter update payload for [TransportClock].
class const TransportClockParams({
  final double? pulsesPerBeat,
  final bool clearPulsesPerBeat = false,
});

/// A modular bridge node that reads `ProcessContext.transport` and outputs
/// standard audio-rate clock, bar, reset, playing, and BPM signals.
///
/// Keeps modular DSP nodes (`StepSequencer`, `Adsr`, `Delay`, etc.) 100%
/// signal-driven while allowing them to lock sample-accurately to the engine's
/// timeline transport:
/// ```dart
/// final clock = TransportClock(pulsesPerBeat: 4); // 16th notes
/// final seq = StepSequencer(
///   clock: clock.trigger,
///   reset: clock.reset,
///   steps: const .value([60, 63, 67, 72]),
/// );
/// ```
///
/// When [pulsesPerBeat] is `null` (the default), [trigger] fires once per
/// beat of the active `TimeSignature` (`denominator / 4` pulses per quarter
/// note — e.g. quarter notes in `4/4` and `3/4`, eighth notes in `6/8` and
/// `7/8`), so every bar downbeat aligns cleanly with beat 1.
class TransportClock({
  /// Number of trigger pulses per quarter-note beat (`1` = quarter notes,
  /// `2` = eighth notes, `4` = sixteenth notes), or `null` to follow the active
  /// time signature's beat unit (`denominator / 4`).
  final double? pulsesPerBeat,
}) extends AudioNode<TransportClockProcessor> {
  @override
  List<Inlet> get inlets => const [];

  @override
  late final List<Outlet> outlets = [
    Outlet(node: this, index: 0),
    Outlet(node: this, index: 1),
    Outlet(node: this, index: 2),
    Outlet(node: this, index: 3),
    Outlet(node: this, index: 4),
  ];

  /// 1-sample `1.0` impulse at every subdivision boundary while playing.
  Outlet get trigger => outlets[0];

  /// 1-sample `1.0` impulse at every bar downbeat while playing.
  Outlet get barTrigger => outlets[1];

  /// 1-sample `1.0` impulse on transport start, seek, or loop wrap.
  Outlet get reset => outlets[2];

  /// Gate signal: `1.0` while transport is playing, `0.0` while stopped/paused.
  Outlet get playing => outlets[3];

  /// Current transport tempo in beats per minute.
  Outlet get bpm => outlets[4];

  @override
  TransportClockProcessor createProcessor() =>
      TransportClockProcessor(pulsesPerBeat: pulsesPerBeat);

  @override
  Object get params => TransportClockParams(
    pulsesPerBeat: pulsesPerBeat,
    clearPulsesPerBeat: pulsesPerBeat == null,
  );

  @override
  List<AudioNodeError> get errors => [
    if (pulsesPerBeat != null &&
        (!pulsesPerBeat!.isFinite || pulsesPerBeat! <= 0.0))
      const AudioNodeParamError(
        param: 'pulsesPerBeat',
        error: 'must be finite and positive',
      ),
  ];

  @override
  List<Object?> get fixedProps => const [];

  @override
  List<Object?> get dynamicProps => [pulsesPerBeat];
}

/// Runtime processor for [TransportClock].
class TransportClockProcessor({double? pulsesPerBeat})
    implements AudioProcessor {
  double? _pulsesPerBeat = pulsesPerBeat;
  int _lastDiscontinuity = -1;
  bool _hasPrevious = false;
  int _lastPulseIdx = 0;
  int _lastBarIdx = 0;

  @override
  void update(Object params) {
    if (params case final TransportClockParams p) {
      if (p.clearPulsesPerBeat) {
        _pulsesPerBeat = null;
      } else if (p.pulsesPerBeat != null &&
          p.pulsesPerBeat!.isFinite &&
          p.pulsesPerBeat! > 0.0) {
        _pulsesPerBeat = p.pulsesPerBeat!;
      }
    }
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final int size = context.vectorSize;
    final Float32List trigOut = outputs[0];
    final Float32List barOut = outputs[1];
    final Float32List resetOut = outputs[2];
    final Float32List playingOut = outputs[3];
    final Float32List bpmOut = outputs[4];

    final TransportView t = context.transport;
    final double bpm = t.bpm;

    trigOut.fillRange(0, size, 0.0);
    barOut.fillRange(0, size, 0.0);
    resetOut.fillRange(0, size, 0.0);
    bpmOut.fillRange(0, size, bpm);

    if (!t.isPlaying) {
      playingOut.fillRange(0, size, 0.0);
      _hasPrevious = false;
      _lastDiscontinuity = t.discontinuityCount;
      return;
    }

    playingOut.fillRange(0, size, 1.0);

    final (int num, int den) = t.timeSignature;
    final double effectivePulsesPerBeat = _pulsesPerBeat ?? (den / 4.0);
    final double beatsPerBar = num * (4.0 / den);
    final double invBeatsPerBar = 1.0 / beatsPerBar;
    final double beatsPerSample = bpm / (60.0 * context.sampleRate);
    // Tiny epsilon absorbs IEEE-754 rounding on `startBeat + i * beatsPerSample`
    // at exact integer pulse/bar boundaries (80 million times smaller than 1 sample).
    const double eps = 1e-12;

    final int spanCount = t.spanCount;
    // Detect start/seek discontinuity at the start of the block (mid-block
    // loop wraps are handled at `s > 0` below).
    final int wrapsInBlock = spanCount > 1 ? spanCount - 1 : 0;
    final int startDiscontinuity = t.discontinuityCount - wrapsInBlock;
    if (startDiscontinuity != _lastDiscontinuity) {
      resetOut[0] = 1.0;
      _hasPrevious = false;
    }
    _lastDiscontinuity = t.discontinuityCount;

    for (int s = 0; s < spanCount; s++) {
      final int offset = t.spanOffset(s);
      final int length = t.spanLength(s);
      final double startBeat = t.spanStartBeat(s);

      if (s > 0) {
        resetOut[offset] = 1.0;
        _hasPrevious = false;
      }

      for (int i = 0; i < length; i++) {
        final double beat = startBeat + i * beatsPerSample;
        final int pulseIdx = (beat * effectivePulsesPerBeat + eps).floor();
        final int barIdx = (beat * invBeatsPerBar + eps).floor();

        if (!_hasPrevious) {
          final double prevBeat = beat - beatsPerSample;
          final int prevPulse = (prevBeat * effectivePulsesPerBeat + eps)
              .floor();
          final int prevBar = (prevBeat * invBeatsPerBar + eps).floor();
          if (pulseIdx != prevPulse) {
            trigOut[offset + i] = 1.0;
          }
          if (barIdx != prevBar) {
            barOut[offset + i] = 1.0;
          }
          _hasPrevious = true;
        } else {
          if (pulseIdx != _lastPulseIdx) {
            trigOut[offset + i] = 1.0;
          }
          if (barIdx != _lastBarIdx) {
            barOut[offset + i] = 1.0;
          }
        }
        _lastPulseIdx = pulseIdx;
        _lastBarIdx = barIdx;
      }
    }
  }
}
