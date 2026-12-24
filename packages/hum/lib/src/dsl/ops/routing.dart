import 'package:hum/hum.dart';
import 'package:hum/src/dsl/signal.dart';
import 'package:hum/src/dsl/stage.dart';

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

/// Pass-through peak/RMS [Meter] stage.
///
/// Pair with [tap] to capture the [Meter] node mid-chain:
/// ```dart
/// Meter? m;
/// final graph = sine(220) >> pan(0.0) >> meter() >> tap<Meter>((n) => m = n) >>> out;
/// ```
///
/// When building graphs with node references instead of a DSL pipe, you can
/// also attach a [Meter] without splicing it inline via
/// `setGraph(root: out, taps: [meter])`.
Stage meter() => Stage.channels((ch) => Meter(inputs: ch));

/// Pass-through [Stage] that invokes [onNode] with the upstream [AudioNode]
/// of type [T] as a signal flows through a pipe.
///
/// This is not related to `AudioHost.setGraph(taps: [...])`.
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

/// Terminal [Out] sink for ending a pipe (`signal >>> out`) or calling
/// directly (`out(signal)`).
final Sink out = Sink((s) => Out(channels: s.outlets));
