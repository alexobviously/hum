import 'dart:math' as math;

import 'package:hum/hum.dart';
import 'package:hum_flutter/hum_flutter.dart';

const availableKeys = <String>[
  'C4',
  'C#4',
  'D4',
  'D#4',
  'E4',
  'F4',
  'F#4',
  'G4',
  'G#4',
  'A4',
  'A#4',
  'B4',
];

const availableScales = <ScalePattern>[
  .major,
  .minor,
  .dorian,
  .phrygian,
  .lydian,
  .mixolydian,
  .locrian,
  .harmonicMinor,
  .melodicMinor,
  .majorPentatonic,
  .minorPentatonic,
  .blues,
  .wholeTone,
];

/// Holds the step sequencer pattern, synth parameters, and builds the `hum`
/// DSP graph.
class SequencerState {
  static const int numSteps = 8;
  static const int numNotes = 7;

  // Active note indices (0..numNotes-1) per step (empty set = rest).
  final List<Set<int>> steps = [
    {0, 2},
    {4},
    {2, 4},
    {5},
    {0, 4},
    {3},
    {1, 3},
    {2},
  ];

  String rootKey = 'A4';
  ScalePattern scalePattern = .major;
  double bpm = 120;

  // Envelope
  double attack = 0.015;
  double decay = 0.18;
  double sustain = 0.35;
  double release = 0.12;

  // 3-waveform oscillator mix (inspired by hum's interactive arp demo)
  double sineLevel = 0.55;
  double squareLevel = 0.2;
  double sawLevel = 0.3;

  // Filter & FX
  double cutoff = 2400;
  double resonance = 2.0;
  double delayMix = 0.2;
  double delayFeedback = 0.35;
  double reverbMix = 0.25;

  // Bitcrusher
  bool bitcrushEnabled = false;
  double bitDepth = 8;
  double downsample = 4;
  double bitcrushMix = 0.8;

  /// Most recently constructed row [StepSequencer], used to look up its
  /// live playhead [TelemetryChannel] on the host.
  StepSequencer? playheadSequencer;

  /// Most recently constructed master output [Meter], used to drive the live
  /// stereo [MeterWidget].
  Meter? masterMeter;

  List<Note> get notes =>
      scalePattern.at(.parse(rootKey)).take(numNotes).toList();

  void toggleCell(int step, int noteIdx) {
    final Set<int> column = steps[step];
    if (!column.remove(noteIdx)) {
      column.add(noteIdx);
    }
  }

  void randomizeSequence() {
    final rng = math.Random();
    for (int i = 0; i < numSteps; i++) {
      final Set<int> column = steps[i]..clear();
      final double roll = rng.nextDouble();
      if (roll < 0.15) continue; // rest
      final int noteCount = roll < 0.65 ? 1 : (roll < 0.90 ? 2 : 3);
      for (int k = 0; k < noteCount; k++) {
        column.add(rng.nextInt(numNotes));
      }
    }
  }

  void clearSequence() {
    for (final Set<int> column in steps) {
      column.clear();
    }
  }

  void randomizeSettings() {
    final rng = math.Random();
    double range(double min, double max) =>
        min + rng.nextDouble() * (max - min);

    rootKey = availableKeys[rng.nextInt(availableKeys.length)];
    scalePattern = availableScales[rng.nextInt(availableScales.length)];
    bpm = range(80, 175).roundToDouble();

    attack = range(0.002, 0.12);
    decay = range(0.05, 0.45);
    sustain = range(0.05, 0.75);
    release = range(0.03, 0.4);

    sineLevel = range(0.1, 0.9);
    squareLevel = range(0.0, 0.7);
    sawLevel = range(0.0, 0.8);

    cutoff = range(400, 9000);
    resonance = range(0.7, 4.5);
    delayMix = range(0.0, 0.55);
    delayFeedback = range(0.1, 0.95);
    reverbMix = range(0.05, 0.9);

    bitcrushEnabled = rng.nextDouble() < 0.35;
    if (bitcrushEnabled) {
      bitDepth = range(3, 12).roundToDouble();
      downsample = range(1.5, 10.0);
      bitcrushMix = range(0.3, 0.9);
    }
  }

  AudioNode buildGraph(HumAudioSession session) {
    final currentNotes = notes;
    final tempo = Tempo(bpm);

    final clock = Clock(
      frequency: .value(1 / tempo.eighth),
      pulseWidth: const .value(0.5),
    );

    // One 2-voice VoiceBank per scale row: allows simultaneous chords across
    // all 7 rows, overlapping release tails on repeated notes, and 0% CPU
    // sleeping for idle rows.
    final List<Outlet> rowOutlets = [];
    for (int row = 0; row < numNotes; row++) {
      final double noteHz = currentNotes[row].hz;
      final rowSeq = StepSequencer.fromList(
        clock: clock.trigger,
        steps: [
          for (int s = 0; s < numSteps; s++) steps[s].contains(row) ? 1.0 : 0.0,
        ],
      );
      if (row == 0) {
        playheadSequencer = rowSeq;
      }

      final rowTrigger = Mult.mono(
        input: clock.trigger,
        value: .signal(rowSeq.outlet),
      );
      final rowGate = Mult.mono(
        input: clock.gate,
        value: .signal(rowSeq.outlet),
      );

      final rowBank = VoiceBank.mono(
        voices: 2,
        trigger: rowTrigger.outlet,
        gate: rowGate.outlet,
        gain: const .value(0.45),
        stealMode: .quietest,
        buildVoice: (v) {
          final sine = SineOscillator(
            frequency: .value(noteHz),
          ).outlet.mult(sineLevel);
          final square = SquareOscillator(
            frequency: .value(noteHz),
          ).outlet.mult(squareLevel);
          final saw = SawtoothOscillator(
            frequency: .value(noteHz),
          ).outlet.mult(sawLevel);

          final mixed = (sine.outlet + square.outlet + saw.outlet).clip(1.0);

          final filter = SvfFilter(
            input: mixed,
            cutoff: .value(cutoff),
            resonance: .value(resonance),
          );

          final env = Adsr(
            gate: v.gate,
            attack: .value(attack),
            decay: .value(decay),
            sustain: .value(sustain),
            release: .value(release),
            curve: .exponential,
          );

          return Mult.mono(
            input: filter.lowpass,
            value: .signal(env.outlet),
          ).outlet;
        },
      );
      rowOutlets.add(rowBank.outlet);
    }

    final polyMix = Sum(inputs: rowOutlets);

    final crushed = Bitcrusher.mono(
      input: polyMix.outlet,
      bitDepth: .value(bitDepth),
      downsample: .value(downsample),
      mix: .value(bitcrushEnabled ? bitcrushMix : 0.0),
    );

    final delay = Delay.mono(
      input: crushed.outlet,
      time: .value(tempo.dottedSixteenth),
      feedback: .value(delayFeedback),
      mix: .value(delayMix),
    );

    final reverb = Freeverb.mono(
      input: delay.outlet,
      roomSize: const .value(0.65),
      damp: const .value(0.4),
      mix: .value(reverbMix),
    );

    final master = Mult.stereo(
      leftInput: reverb.left,
      rightInput: reverb.right,
      value: const .value(0.55),
    );

    final limited = Limiter.stereo(master.outlets[0], master.outlets[1]);

    final meter = masterMeter = Meter.stereo(
      left: limited.left,
      right: limited.right,
    );

    final outCh = session.outputChannels;
    final channels = outCh <= 1
        ? [meter.left]
        : [
            meter.left,
            meter.right,
            for (int c = 2; c < outCh; c++) meter.left,
          ];
    return Out(channels: channels);
  }
}
