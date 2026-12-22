import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';

import '../harness.dart';

/// Demonstrates stereo-linked sidechain gating with [NoiseGate]:
/// a lush stereo supersaw chord pad chopped by a syncopated 16th-note
/// sidechain pattern, with LFO-modulated gate hold time and subtle post-gate reverb.
void main(List<String> args) => runDemo(
  name: 'trance_gate_demo',
  tempo: const Tempo(132),
  bars: 8,
  description: 'Sidechain trance gate: Stereo Swarm chord pad -> SVF sweep -> NoiseGate (16th-note sidechain + LFO hold) -> Freeverb',
  args: args,
  configureArgs: (parser) {
    parser.addOption(
      'range',
      help: 'Gate attenuation floor in dB (e.g. -22 for pumping, -80 for hard chop)',
      defaultsTo: '-22',
    );
  },
  builder: (context, tempo, rawArgs) {
    final rangeDb = double.tryParse(rawArgs.option('range') ?? '') ?? -22.0;

    // 1-bar clock driving a 4-chord progression (Am7 -> Fmaj7 -> Cmaj7 -> Gadd9)
    final barClock = Clock(
      frequency: .value(1 / tempo.bar),
      pulseWidth: const .value(0.5),
    );

    final chords = [
      ['A2', 'E3', 'G3', 'C4'], // Am7
      ['F2', 'C3', 'E3', 'A3'], // Fmaj7
      ['C3', 'G3', 'B3', 'E4'], // Cmaj7
      ['G2', 'D3', 'A3', 'B3'], // Gadd9
    ];

    final pad = mix([
      for (int i = 0; i < 4; i++)
        swarm(
          seq(barClock.trigger, [
                for (final c in chords) Note.parse(c[i]).hz,
              ]) >>
              slew(0.025, initialValue: Note.parse(chords.first[i]).hz),
          voices: 5,
          detuneCents: 14.0,
          stereoSpread: 0.85,
        ),
    ]);

    // Slow 4-bar filter sweep across the supersaw pad
    final cutoffLane = AutomationLane.looping(
      loopBeats: 16,
      points: const [
        .pt(0, 650.0, curve: .smoothstep),
        .pt(8, 3400.0, curve: .smoothstep),
        .pt(16, 650.0),
      ],
    );

    // Syncopated 16th-note sidechain key pattern
    final sixteenthClock = Clock(
      frequency: .value(1 / tempo.sixteenth),
      pulseWidth: const .value(0.55),
    );

    // Multiply pattern by 16th clock gate so consecutive active steps re-articulate cleanly
    final sidechainKey =
        seq(sixteenthClock.trigger, const [
          1.0, 0.0, 1.0, 1.0, //
          0.0, 1.0, 1.0, 0.0,
          1.0, 0.0, 1.0, 1.0,
          0.0, 1.0, 0.0, 1.0,
        ]) *
        sixteenthClock.gate;

    // Slowly morph gate hold time from tight staccato (10ms) to swelling groove (75ms)
    final holdLane = AutomationLane.looping(
      loopBeats: 16,
      points: const [
        .pt(0, 0.010, curve: .smoothstep),
        .pt(8, 0.075, curve: .smoothstep),
        .pt(16, 0.010),
      ],
    );

    // Pad -> SVF sweep -> Stereo-linked NoiseGate -> Post-gate Freeverb
    final wetPad =
        pad >>
        gain(0.22) >>
        svfLp(cutoffLane, resonance: 1.8) >>
        noiseGate(
          sidechain: sidechainKey,
          threshold: -12.0,
          hysteresis: 2.0,
          range: rangeDb,
          attack: 0.004,
          hold: holdLane,
          release: 0.045,
        ) >>
        verb(roomSize: 0.72, damp: 0.4, mix: 0.22);

    // Four-on-the-floor kick anchor so the syncopated gate locks to a clear pulse
    final kickClock = Clock(frequency: .value(1 / tempo.quarter));
    final kickBus = kick(kickClock.trigger) >> gain(0.5) >> stereo();

    return (wetPad + kickBus) >> gain(0.8) >>> out;
  },
);
