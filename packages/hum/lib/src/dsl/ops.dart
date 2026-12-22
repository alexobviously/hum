import 'package:hum/hum.dart';
import 'package:hum/src/dsl/signal.dart';
import 'package:hum/src/dsl/stage.dart';

// ---------------------------------------------------------------------------
// Sources
// ---------------------------------------------------------------------------

/// Sine wave oscillator at [freq] Hz (static or modulated).
Signal sine([Param freq = 440.0]) =>
    Signal.mono(SineOscillator(frequency: Stage.param(freq, 'freq')));

/// Band-limited sawtooth wave oscillator at [freq] Hz (static or modulated).
Signal saw([Param freq = 440.0]) =>
    Signal.mono(SawtoothOscillator(frequency: Stage.param(freq, 'freq')));

/// Band-limited square wave oscillator at [freq] Hz (static or modulated).
Signal square([Param freq = 440.0]) =>
    Signal.mono(SquareOscillator(frequency: Stage.param(freq, 'freq')));

/// Band-limited triangle wave oscillator at [freq] Hz (static or modulated).
Signal tri([Param freq = 440.0]) =>
    Signal.mono(TriangleOscillator(frequency: Stage.param(freq, 'freq')));

/// Noise generator (defaults to [NoiseType.white]).
Signal noise({NoiseType type = .white, int? seed}) =>
    Signal.mono(NoiseGenerator(type: type, seed: seed));

/// Multi-oscillator detuned stereo cluster (supersaw / drone).
Signal swarm(
  Param freq, {
  SwarmWaveform waveform = .sawtooth,
  int voices = 7,
  double detuneCents = 20.0,
  double stereoSpread = 0.8,
}) => Signal.stereo(
  Swarm(
    frequency: Stage.param(freq, 'freq'),
    waveform: waveform,
    voices: voices,
    detuneCents: detuneCents,
    stereoSpread: stereoSpread,
  ),
);

/// Synthesised kick drum triggered by [trigger] (positive trigger height
/// scales hit velocity).
Signal kick(
  MonoOut trigger, {
  Param frequency = 45.0,
  Param sweep = 120.0,
  Param pitchDecay = 0.045,
  Param decay = 0.22,
  Param? drive,
}) => Signal.mono(
  Kick(
    trigger: trigger.outlet,
    frequency: Stage.param(frequency, 'frequency'),
    sweep: Stage.param(sweep, 'sweep'),
    pitchDecay: Stage.param(pitchDecay, 'pitchDecay'),
    decay: Stage.param(decay, 'decay'),
    drive: drive == null ? null : Stage.param(drive, 'drive'),
  ),
);

/// Step sequencer advancing through [steps] on each rising edge of [clock].
Signal seq(MonoOut clock, List<double> steps, {MonoOut? reset}) => Signal.mono(
  StepSequencer.fromList(
    clock: clock.outlet,
    steps: steps,
    reset: reset?.outlet,
  ),
);

// ---------------------------------------------------------------------------
// Modulation / CV utilities
// ---------------------------------------------------------------------------

/// Maps a mono control signal from `[inLow, inHigh]` (default bipolar
/// `[-1.0, 1.0]`, e.g. an oscillator LFO) to `[outLow, outHigh]`.
Stage range(
  double outLow,
  double outHigh, {
  double inLow = -1.0,
  double inHigh = 1.0,
}) => Stage.mono(
  (x) => MapRange(
    input: x,
    inLow: .value(inLow),
    inHigh: .value(inHigh),
    outLow: .value(outLow),
    outHigh: .value(outHigh),
  ),
);

/// Slew-rate limiter / portamento stage (`time` in seconds per 1.0 unit step;
/// pass [rise] and [fall] to override symmetrically).
Stage slew(
  Param time, {
  Param? rise,
  Param? fall,
  double? initialValue,
}) {
  final riseParam = Stage.param(rise ?? time, 'rise');
  final fallParam = Stage.param(fall ?? time, 'fall');
  return Stage.channels(
    (ch) => Slew(
      channels: ch,
      rise: riseParam,
      fall: fallParam,
      initialValue: initialValue,
    ),
  );
}

// ---------------------------------------------------------------------------
// Channel-preserving stages (N -> N)
// ---------------------------------------------------------------------------

/// Low-pass biquad filter at [cutoff] Hz (static or modulated).
Stage lpf(Param cutoff, {Param q = 0.7071067811865476}) {
  final freqParam = Stage.param(cutoff, 'cutoff');
  final qParam = Stage.param(q, 'q');
  return Stage.channels(
    (ch) => BiquadFilter(
      channels: ch,
      frequency: freqParam,
      q: qParam,
      mode: .lowpass,
    ),
  );
}

/// High-pass biquad filter at [cutoff] Hz (static or modulated).
Stage hpf(Param cutoff, {Param q = 0.7071067811865476}) {
  final freqParam = Stage.param(cutoff, 'cutoff');
  final qParam = Stage.param(q, 'q');
  return Stage.channels(
    (ch) => BiquadFilter(
      channels: ch,
      frequency: freqParam,
      q: qParam,
      mode: .highpass,
    ),
  );
}

/// State-variable low-pass filter (`SvfFilter`) at [cutoff] Hz (12 dB/oct,
/// audio-rate modulation safe). Applied per channel to preserve channel count.
Stage svfLp(Param cutoff, {Param resonance = 0.7071}) {
  final cutoffParam = Stage.param(cutoff, 'cutoff');
  final resParam = Stage.param(resonance, 'resonance');
  return Stage.channels(
    (ch) => Signal([
      for (final x in ch)
        SvfFilter(input: x, cutoff: cutoffParam, resonance: resParam).lowpass,
    ]),
  );
}

/// Linear amplitude scaling stage (static or modulated).
Stage gain(Param amount) {
  final valueParam = Stage.param(amount, 'amount');
  return Stage.channels((ch) => Mult(channels: ch, value: valueParam));
}

/// Symmetrical hard-clipping stage bounding samples to `[-threshold, threshold]`.
Stage clip([double threshold = 1.0]) {
  final t = threshold.abs();
  return Stage.channels(
    (ch) => Clamp(channels: ch, min: .value(-t), max: .value(t)),
  );
}

/// Quadrature chorus stage.
Stage chorus({
  Param rate = 1.2,
  Param depth = 0.003,
  Param baseDelay = 0.015,
  Param feedback = 0.0,
  Param mix = 0.5,
}) {
  final rateParam = Stage.param(rate, 'rate');
  final depthParam = Stage.param(depth, 'depth');
  final baseDelayParam = Stage.param(baseDelay, 'baseDelay');
  final feedbackParam = Stage.param(feedback, 'feedback');
  final mixParam = Stage.param(mix, 'mix');
  return Stage.channels(
    (ch) => Chorus(
      channels: ch,
      rate: rateParam,
      depth: depthParam,
      baseDelay: baseDelayParam,
      feedback: feedbackParam,
      mix: mixParam,
    ),
  );
}

/// Feedback delay stage with [time] in seconds (all params static or
/// modulated).
Stage delay(
  Param time, {
  Param feedback = 0.4,
  Param mix = 0.35,
  Param damp = 0.0,
}) {
  final timeParam = Stage.param(time, 'time');
  final feedbackParam = Stage.param(feedback, 'feedback');
  final mixParam = Stage.param(mix, 'mix');
  final dampParam = Stage.param(damp, 'damp');
  return Stage.channels(
    (ch) => Delay(
      channels: ch,
      time: timeParam,
      feedback: feedbackParam,
      mix: mixParam,
      damp: dampParam,
    ),
  );
}

/// Soft-clipping saturator stage (static or modulated [drive] and [mix]).
Stage saturate({
  Param drive = 2.0,
  Param mix = 1.0,
  SaturationMode mode = .tanh,
  bool dcBlock = false,
}) {
  final driveParam = Stage.param(drive, 'drive');
  final mixParam = Stage.param(mix, 'mix');
  return Stage.channels(
    (ch) => Saturator(
      channels: ch,
      drive: driveParam,
      mix: mixParam,
      mode: mode,
      dcBlock: dcBlock,
    ),
  );
}

/// Channel-linked downward compressor with optional external [sidechain].
Stage compress({
  MonoOut? sidechain,
  Param threshold = -18.0,
  Param ratio = 4.0,
  Param attack = 0.010,
  Param release = 0.100,
  Param knee = 6.0,
  Param makeupGain = 0.0,
}) {
  final thresholdParam = Stage.param(threshold, 'threshold');
  final ratioParam = Stage.param(ratio, 'ratio');
  final attackParam = Stage.param(attack, 'attack');
  final releaseParam = Stage.param(release, 'release');
  final kneeParam = Stage.param(knee, 'knee');
  final makeupParam = Stage.param(makeupGain, 'makeupGain');
  return Stage.channels(
    (ch) => Compressor(
      channels: ch,
      sidechain: sidechain?.outlet,
      threshold: thresholdParam,
      ratio: ratioParam,
      attack: attackParam,
      release: releaseParam,
      knee: kneeParam,
      makeupGain: makeupParam,
    ),
  );
}

/// Channel-linked noise gate with optional external [sidechain].
Stage noiseGate({
  MonoOut? sidechain,
  Param threshold = -40.0,
  Param hysteresis = 4.0,
  Param range = -80.0,
  Param attack = 0.002,
  Param hold = 0.050,
  Param release = 0.100,
}) {
  final thresholdParam = Stage.param(threshold, 'threshold');
  final hysteresisParam = Stage.param(hysteresis, 'hysteresis');
  final rangeParam = Stage.param(range, 'range');
  final attackParam = Stage.param(attack, 'attack');
  final holdParam = Stage.param(hold, 'hold');
  final releaseParam = Stage.param(release, 'release');
  return Stage.channels(
    (ch) => NoiseGate(
      channels: ch,
      sidechain: sidechain?.outlet,
      threshold: thresholdParam,
      hysteresis: hysteresisParam,
      range: rangeParam,
      attack: attackParam,
      hold: holdParam,
      release: releaseParam,
    ),
  );
}

/// Pass-through peak/RMS [Meter] stage.
///
/// Pair with [tap] to capture the [Meter] node mid-chain:
/// ```dart
/// Meter? m;
/// final graph = sine(220) >> pan(0.0) >> meter() >> tap<Meter>((n) => m = n) >>> out;
/// ```
Stage meter() => Stage.channels((ch) => Meter(inputs: ch));

/// Pass-through [Stage] that invokes [onNode] with the upstream [AudioNode]
/// of type [T] as a signal flows through a pipe.
Stage tap<T extends AudioNode>(void Function(T node) onNode) => Stage((input) {
  if (input.outlets.isEmpty) {
    throw StateError('tap<$T> cannot inspect an empty signal.');
  }
  final candidate = input.outlets.first.node;
  if (candidate is! T) {
    throw StateError(
      'tap<$T> expected upstream node of type $T, '
      'but got ${candidate.runtimeType}.',
    );
  }
  onNode(candidate);
  return input;
});

// ---------------------------------------------------------------------------
// Stereo / spatial stages
// ---------------------------------------------------------------------------

/// Constant-power stereo panner (`-1.0` = hard left, `0.0` = center,
/// `1.0` = hard right; static or modulated). Converts mono (`1`) to stereo (`2`).
Stage pan([Param position = 0.0]) {
  final posParam = Stage.param(position, 'position');
  return Stage.monoToStereo((x) => StereoPan(input: x, pan: posParam));
}

/// Duplicates a mono signal (`1`) into identical left and right channels (`2`).
Stage stereo() => Stage.monoToStereo((x) => StereoSplit(input: x));

/// Sums a stereo signal (`2`) down to mono (`1`) as `0.5 * (L + R)`.
Stage mono() => Stage.stereoToMono(
  (l, r) => Mult.mono(
    value: const .value(0.5),
    input: Sum(inputs: [l, r]).outlet,
  ),
);

/// Stereo Freeverb algorithmic reverb stage (`2 -> 2`).
Stage verb({
  Param roomSize = 0.5,
  Param damp = 0.5,
  Param width = 1.0,
  Param mix = 0.3,
}) {
  final roomSizeParam = Stage.param(roomSize, 'roomSize');
  final dampParam = Stage.param(damp, 'damp');
  final widthParam = Stage.param(width, 'width');
  final mixParam = Stage.param(mix, 'mix');
  return Stage.stereo(
    (l, r) => Freeverb.stereo(
      left: l,
      right: r,
      roomSize: roomSizeParam,
      damp: dampParam,
      width: widthParam,
      mix: mixParam,
    ),
  );
}

// ---------------------------------------------------------------------------
// Mixing & output helpers
// ---------------------------------------------------------------------------

/// Sums multiple signals channel-wise into one [Signal].
///
/// All inputs must share the same channel count.
Signal mix(List<ChannelOut> inputs) {
  if (inputs.isEmpty) {
    throw ArgumentError.value(inputs, 'inputs', 'must not be empty');
  }
  final channels = inputs.first.numChannels;
  for (final input in inputs.skip(1)) {
    if (input.numChannels != channels) {
      throw StateError(
        'mix() expected all inputs to have $channels channel(s), '
        'but got ${input.numChannels}.',
      );
    }
  }
  return Signal([
    for (int c = 0; c < channels; c++)
      Sum(inputs: [for (final s in inputs) s.audioOutlets[c]]).outlet,
  ]);
}

/// Terminal [Out] sink for ending a pipe (`signal >>> out`) or calling
/// directly (`out(signal)`).
final Sink out = Sink((s) => Out(channels: s.outlets));
