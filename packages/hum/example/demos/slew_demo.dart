import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';

import '../harness.dart';

/// A dedicated, musical demonstration of [Slew] / [Portamento] / [Lag].
///
/// Features an alternating 2-octave synth lead (A2 110 Hz <-> A4 440 Hz)
/// with articulated phrasing and headroom to clearly hear how slew shapes
/// note transitions without distortion or clipping.
///
/// The demo progresses through 4 distinct 4-second stages across 8 bars:
/// 1. **Stage 1 (0.0s - 4.0s)**: Slew = 0.0s (Instant staccato octave jumps, zero glide)
/// 2. **Stage 2 (4.0s - 8.0s)**: Slew = 0.08s (Snappy, classic synthesizer portamento)
/// 3. **Stage 3 (8.0s - 12.0s)**: Slew = 0.30s (Deep, dramatic siren-like sweeps)
/// 4. **Stage 4 (12.0s - 16.0s)**: Asymmetric Slew (0.35s slow rise glide, 0.0s instant snap fall)
void main(List<String> args) => runDemo(
  name: 'slew_demo',
  tempo: const Tempo(120),
  bars: 8,
  description: 'Slew/Portamento: Alternating 2-octave lead cycling through 4 stages of glide times',
  args: args,
  builder: (context, tempo, _) {
    // 1. Note Clock: 2 notes per second (120 BPM quarter notes)
    // Gate stays high for 80% of the note (0.4s note, 0.1s space)
    final noteClock = Clock(
      frequency: const .value(2.0),
      pulseWidth: const .value(0.8),
    );

    // 2. Stage Sequencer: advances every 2 bars (4.0 seconds @ 120 BPM)
    final stageClock = Clock(frequency: .value(1.0 / (tempo.bar * 2)));
    final riseSeq = seq(stageClock.trigger, const [0.0, 0.08, 0.30, 0.35]);
    final fallSeq = seq(stageClock.trigger, const [0.0, 0.08, 0.30, 0.0]);

    // 3. Alternating 0 -> 1 pitch CV -> Asymmetric Slew -> A2..A4 Hz
    final pitch =
        SquareOscillator(frequency: const .value(1.0), usePolyBlep: false) >>
        range(0.0, 1.0) >>
        slew(0.0, rise: riseSeq, fall: fallSeq) >>
        range(
          Note.parse('A2').hz,
          Note.parse('A4').hz,
          inLow: 0.0,
          inHigh: 1.0,
        );

    // 4. Amplitude Envelope
    final env = Adsr(
      gate: noteClock.gate,
      attack: const .value(0.01),
      decay: const .value(0.15),
      sustain: const .value(0.7),
      release: const .value(0.08),
      curve: .exponential,
    );

    // 5. Saw -> 1200 Hz SVF -> Env -> Headroom -> Dry (L) | Delayed (R)
    return (saw(pitch) >> svfLp(1200.0, resonance: 1.2)) * env * 0.35 >>
        (gain(1.0) | delay(0.25, feedback: 0.3, mix: 0.25)) >>>
        out;
  },
);
