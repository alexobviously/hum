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

/// Linear amplitude scaling stage (static or modulated).
Stage gain(Param amount) {
  final valueParam = Stage.param(amount, 'amount');
  return Stage.channels((ch) => Mult(channels: ch, value: valueParam));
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
}) {
  final driveParam = Stage.param(drive, 'drive');
  final mixParam = Stage.param(mix, 'mix');
  return Stage.channels(
    (ch) => Saturator(
      channels: ch,
      drive: driveParam,
      mix: mixParam,
      mode: mode,
    ),
  );
}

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

/// Wraps any [ChannelOut] (including any [Signal]) in a terminal [Out] node.
Out out(ChannelOut source) => Out(channels: source.audioOutlets);
