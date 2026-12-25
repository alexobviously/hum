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

/// Every synth and FX parameter in the sequencer that can be driven by an
/// [AutomationLane].
enum AutomatableParam(
  final String label,
  final double min,
  final double max,
) {
  attack('Attack', 0.002, 0.4),
  decay('Decay', 0.02, 0.6),
  sustain('Sustain', 0.0, 1.0),
  release('Release', 0.01, 0.6),
  sineLevel('Sine', 0.0, 1.0),
  squareLevel('Square', 0.0, 1.0),
  sawLevel('Saw', 0.0, 1.0),
  cutoff('Cutoff', 150.0, 12000.0),
  resonance('Resonance', 0.5, 6.0),
  delayMix('Delay Mix', 0.0, 0.7),
  delayFeedback('Delay Feedback', 0.0, 0.85),
  reverbMix('Reverb Mix', 0.0, 0.8),
  bitDepth('Bit Depth', 2.0, 16.0),
  downsample('Downsample', 1.0, 16.0),
  bitcrushMix('Crush Mix', 0.0, 1.0);

  String formatValue(double value) => switch (this) {
    .attack || .decay || .release => '${(value * 1000).round()} ms',
    .sustain ||
    .sineLevel ||
    .squareLevel ||
    .sawLevel ||
    .delayMix ||
    .delayFeedback ||
    .reverbMix ||
    .bitcrushMix => '${(value * 100).round()}%',
    .cutoff => '${value.round()} Hz',
    .resonance => value.toStringAsFixed(1),
    .bitDepth => '${value.round()} bit',
    .downsample => '${value.toStringAsFixed(1)}x',
  };
}

/// Holds the step sequencer pattern, synth parameters, per-parameter
/// automation lanes, and builds the `hum` DSP graph.
class SequencerState {
  static const int numSteps = 8;
  static const int numNotes = 7;

  /// Length of one 8-step (8th-note) sequencer bar in quarter-note beats.
  static const double loopBeats = 4.0;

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

  /// Active per-parameter automation lanes keyed by [AutomatableParam].
  ///
  /// Any parameter present here is locked from manual slider edits and
  /// [randomizeSettings].
  final Map<AutomatableParam, List<AutomationPoint>> automations = {};

  /// Currently focused parameter in the automation curve editor, if any.
  AutomatableParam? selectedAutomation;

  /// Most recently constructed row [StepSequencer], used to look up its
  /// live playhead [TelemetryChannel] on the host.
  StepSequencer? playheadSequencer;

  /// Most recently constructed master output [Meter], used to drive the live
  /// stereo [MeterWidget].
  Meter? masterMeter;

  /// Most recently constructed master output [SpectrumAnalyser], used to drive
  /// the live [SpectrumWidget].
  SpectrumAnalyser? masterSpectrum;

  List<Note> get notes =>
      scalePattern.at(.parse(rootKey)).take(numNotes).toList();

  bool isAutomated(AutomatableParam param) => automations.containsKey(param);

  double valueOf(AutomatableParam param) => switch (param) {
    .attack => attack,
    .decay => decay,
    .sustain => sustain,
    .release => release,
    .sineLevel => sineLevel,
    .squareLevel => squareLevel,
    .sawLevel => sawLevel,
    .cutoff => cutoff,
    .resonance => resonance,
    .delayMix => delayMix,
    .delayFeedback => delayFeedback,
    .reverbMix => reverbMix,
    .bitDepth => bitDepth,
    .downsample => downsample,
    .bitcrushMix => bitcrushMix,
  };

  void setValueOf(AutomatableParam param, double value) {
    switch (param) {
      case .attack:
        attack = value;
      case .decay:
        decay = value;
      case .sustain:
        sustain = value;
      case .release:
        release = value;
      case .sineLevel:
        sineLevel = value;
      case .squareLevel:
        squareLevel = value;
      case .sawLevel:
        sawLevel = value;
      case .cutoff:
        cutoff = value;
      case .resonance:
        resonance = value;
      case .delayMix:
        delayMix = value;
      case .delayFeedback:
        delayFeedback = value;
      case .reverbMix:
        reverbMix = value;
      case .bitDepth:
        bitDepth = value.roundToDouble();
      case .downsample:
        downsample = value;
      case .bitcrushMix:
        bitcrushMix = value;
    }
  }

  /// Enables automation on [param] (seeding a gentle default curve from its
  /// current value) and focuses it in the curve editor; if already automated,
  /// focuses it in the editor.
  void openOrEnableAutomation(AutomatableParam param) {
    if (!automations.containsKey(param)) {
      final double v = valueOf(param).clamp(param.min, param.max);
      final double mid = (v + (param.max - param.min) * 0.25).clamp(
        param.min,
        param.max,
      );
      automations[param] = [
        .pt(0.0, v, curve: .smoothstep),
        .pt(loopBeats * 0.5, mid, curve: .smoothstep),
        .pt(loopBeats, v),
      ];
    }
    selectedAutomation = param;
  }

  /// Removes automation from [param], unlocking its slider.
  void removeAutomation(AutomatableParam param) {
    automations.remove(param);
    if (selectedAutomation == param) {
      selectedAutomation = automations.isEmpty ? null : automations.keys.first;
    }
  }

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

    if (!isAutomated(.attack)) attack = range(0.002, 0.12);
    if (!isAutomated(.decay)) decay = range(0.05, 0.45);
    if (!isAutomated(.sustain)) sustain = range(0.05, 0.75);
    if (!isAutomated(.release)) release = range(0.03, 0.4);

    if (!isAutomated(.sineLevel)) sineLevel = range(0.1, 0.9);
    if (!isAutomated(.squareLevel)) squareLevel = range(0.0, 0.7);
    if (!isAutomated(.sawLevel)) sawLevel = range(0.0, 0.8);

    if (!isAutomated(.cutoff)) cutoff = range(400, 9000);
    if (!isAutomated(.resonance)) resonance = range(0.7, 4.5);
    if (!isAutomated(.delayMix)) delayMix = range(0.0, 0.55);
    if (!isAutomated(.delayFeedback)) delayFeedback = range(0.1, 0.95);
    if (!isAutomated(.reverbMix)) reverbMix = range(0.05, 0.9);

    final bool anyCrushAutomated =
        isAutomated(.bitDepth) ||
        isAutomated(.downsample) ||
        isAutomated(.bitcrushMix);
    if (!anyCrushAutomated) {
      bitcrushEnabled = rng.nextDouble() < 0.35;
    }
    if (bitcrushEnabled) {
      if (!isAutomated(.bitDepth)) bitDepth = range(3, 12).roundToDouble();
      if (!isAutomated(.downsample)) downsample = range(1.5, 10.0);
      if (!isAutomated(.bitcrushMix)) bitcrushMix = range(0.3, 0.9);
    }
  }

  AudioNode buildGraph(HumAudioSession session) {
    final currentNotes = notes;
    final tempo = Tempo(bpm);

    // Transport-locked 8th-note clock (8 steps = 4 quarter-note beats = 1 bar).
    final clock = TransportClock(pulsesPerBeat: 2.0);

    // Build an AutomationLane for each automated parameter.
    final Map<AutomatableParam, Outlet> autoOutlets = {
      for (final MapEntry(key: param, value: pts) in automations.entries)
        param: AutomationLane.looping(
          loopBeats: loopBeats,
          points: pts,
          defaultValue: valueOf(param),
        ).outlet,
    };

    ControlParam<double> outerParam(AutomatableParam p) {
      final Outlet? auto = autoOutlets[p];
      return auto != null ? .signal(auto) : .value(valueOf(p));
    }

    // Collect automated voice-level parameters to forward into each VoiceBank.
    const voiceParams = <AutomatableParam>[
      .attack,
      .decay,
      .sustain,
      .release,
      .sineLevel,
      .squareLevel,
      .sawLevel,
      .cutoff,
      .resonance,
    ];
    final Map<String, Outlet> voiceInputs = {
      for (final p in voiceParams)
        if (autoOutlets[p] case final Outlet out) p.name: out,
    };

    // One 2-voice VoiceBank per scale row: allows simultaneous chords across
    // all 7 rows, overlapping release tails on repeated notes, and 0% CPU
    // sleeping for idle rows.
    final List<Outlet> rowOutlets = [];
    for (int row = 0; row < numNotes; row++) {
      final double noteHz = currentNotes[row].hz;
      final rowSeq = StepSequencer.fromList(
        clock: clock.trigger,
        reset: clock.reset,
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
      // Linear decay over 1 eighth-note crosses 0.5 at exact 50% duty cycle,
      // giving each row's VoiceBank a transport-locked gate pulse.
      final rowGate = Decay.pure(
        trigger: rowTrigger.outlet,
        time: .value(tempo.eighth),
        curve: .linear,
      );

      final rowBank = VoiceBank.mono(
        voices: 2,
        trigger: rowTrigger.outlet,
        gate: rowGate.outlet,
        gain: const .value(0.45),
        stealMode: .quietest,
        inputs: voiceInputs,
        buildVoice: (v) {
          ControlParam<double> vp(AutomatableParam p) =>
              voiceInputs.containsKey(p.name)
              ? .signal(v.input(p.name))
              : .value(valueOf(p));

          final sine = Mult.mono(
            input: SineOscillator(frequency: .value(noteHz)).outlet,
            value: vp(.sineLevel),
          );
          final square = Mult.mono(
            input: SquareOscillator(frequency: .value(noteHz)).outlet,
            value: vp(.squareLevel),
          );
          final saw = Mult.mono(
            input: SawtoothOscillator(frequency: .value(noteHz)).outlet,
            value: vp(.sawLevel),
          );

          final mixed = (sine.outlet + square.outlet + saw.outlet).clip(1.0);

          final filter = SvfFilter(
            input: mixed,
            cutoff: vp(.cutoff),
            resonance: vp(.resonance),
          );

          final env = Adsr(
            gate: v.gate,
            attack: vp(.attack),
            decay: vp(.decay),
            sustain: vp(.sustain),
            release: vp(.release),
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
      bitDepth: outerParam(.bitDepth),
      downsample: outerParam(.downsample),
      mix: bitcrushEnabled ? outerParam(.bitcrushMix) : const .value(0.0),
    );

    final delay = Delay.mono(
      input: crushed.outlet,
      time: .value(tempo.dottedSixteenth),
      feedback: outerParam(.delayFeedback),
      mix: outerParam(.delayMix),
    );

    final reverb = Freeverb.mono(
      input: delay.outlet,
      roomSize: const .value(0.65),
      damp: const .value(0.4),
      mix: outerParam(.reverbMix),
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

    final spectrum = masterSpectrum = SpectrumAnalyser.stereo(
      left: meter.left,
      right: meter.right,
      fftSize: 2048,
      hopSize: 512,
    );

    final outCh = session.outputChannels;
    final channels = outCh <= 1
        ? [spectrum.left]
        : [
            spectrum.left,
            spectrum.right,
            for (int c = 2; c < outCh; c++) spectrum.left,
          ];
    return Out(channels: channels);
  }
}
