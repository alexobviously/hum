import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';

import '../harness.dart';

/// Demonstrates sidechain ducking compression with [Compressor].
///
/// In modern electronic music (house, techno, synthwave, EDM), sidechain
/// compression ducks the bassline every time the kick drum fires. This creates:
/// 1. Low-end clarity: the kick transient punches through without clashing with the sub bass.
/// 2. Iconic rhythmic "pumping" groove.
void main(List<String> args) => runDemo(
  name: 'compressor_ducking_demo',
  tempo: const Tempo(128),
  bars: 4,
  description: 'Four-on-the-floor kick ducking an acid synth bassline via sidechain compression.',
  args: args,
  builder: (context, tempo, _) {
    // 1. Kick Drum Synthesizer: 4-on-the-floor (quarter notes)
    final kickClock = Clock(
      frequency: .value(1 / tempo.beat),
      pulseWidth: const .value(0.1),
    );
    final kickVoice = kick(
      kickClock.trigger,
      frequency: 45.0,
      sweep: 120.0,
      pitchDecay: 0.045,
      decay: 0.22,
    );

    // 2. Rolling Synth Bassline: 16th notes with lowpass resonance
    final bassClock = Clock(
      frequency: .value(1 / tempo.sixteenth),
      pulseWidth: const .value(0.5),
    );
    final bassSeq = StepSequencer.notes(
      clock: bassClock.trigger,
      notes: ['D1', 'D2', 'D1', 'F1', 'D1', 'D2', 'G1', 'A1'],
    );
    final bassEnv = Adsr(
      gate: bassClock.gate,
      attack: const .value(0.005),
      decay: const .value(0.080),
      sustain: const .value(0.65),
      release: const .value(0.040),
      curve: .exponential,
    );

    // 3. Sidechain Compression: Duck the bass whenever the kick hits
    final duckedBass =
        (saw(bassSeq) >> svfLp(650.0, resonance: 1.8)) * bassEnv >>
        compress(
          sidechain: kickVoice,
          threshold: -22.0,
          ratio: 8.0,
          attack: 0.002,
          release: 0.180,
          knee: 4.0,
        );

    // 4. Mix Bus: Combine kick and ducked bass into stereo master
    return (kickVoice + duckedBass) * 0.65 >> stereo() >>> out;
  },
);
