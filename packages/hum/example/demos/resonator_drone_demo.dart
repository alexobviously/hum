import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';

import '../harness.dart';

/// Demonstrates acoustic physical modeling drone synthesis using [ResonatorBank].
void main(List<String> args) => runDemo(
  name: 'resonator_drone_demo',
  tempo: const Tempo(60),
  bars: 2,
  description:
      'Ambient acoustic drone: brown noise -> ResonatorBank modal chord',
  args: args,
  builder: (context, tempo, _) {
    final driftLfo = sine(0.1) >> range(0.995, 1.005);

    // Am 9th modal chord
    final droneChord = [
      'A2', 'E3', 'A3', 'C4', //
      'E4', 'G4', 'B4', 'E5',
    ].map(Note.parse).toList();

    return ResonatorBank.chord(
          noise(type: .brown).outlet,
          notes: droneChord,
          q: const .value(45.0), // High Q produces long, bell-like sustain
          brightness: const .value(
            0.92,
          ), // High frequencies decay slightly faster
          spread: const .value(1.0), // Full stereo width
          frequencyMultiplier: .signal(driftLfo.outlet),
        ) >>
        saturate(mode: .tanh, drive: 1.8, mix: 1.0, dcBlock: true) >>
        verb(roomSize: 0.85, damp: 0.4, width: 1.0, mix: 0.45) >>
        compress(
          threshold: -34.0,
          ratio: 4.0,
          attack: 0.05,
          release: 0.2,
          makeupGain: 20.0,
        ) >>>
        out;
  },
);
