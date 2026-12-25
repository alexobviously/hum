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

/// Stereo width stage (`2 -> 2`, static or modulated [amount]).
///
/// `0.0` collapses to mono, `1.0` leaves the image unchanged, and values above
/// `1.0` widen the side signal.
Stage width(Param amount, {double interpTime = 0.02}) {
  final widthParam = Stage.param(amount, 'amount');

  return .channels((ch) {
    if (ch.length != 2) {
      throw StateError(
        'width() expected 2 input channel(s), but received ${ch.length}.',
      );
    }

    return StereoWidth(
      left: ch[0],
      right: ch[1],
      width: widthParam,
      interpTime: interpTime,
    );
  });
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

/// Pass-through FFT [SpectrumAnalyser] stage.
///
/// Preserves all input channels while analysing their mono mixdown. Pair with
/// [tap] to capture the [SpectrumAnalyser] node mid-chain:
/// ```dart
/// SpectrumAnalyser? sa;
/// final graph = sine(440) >> pan(0.0) >> spectrum() >> tap<SpectrumAnalyser>((n) => sa = n) >>> out;
/// ```
///
/// When building graphs with node references instead of a DSL pipe, you can
/// also attach a [SpectrumAnalyser] without splicing it inline via
/// `setGraph(root: out, taps: [analyser])`.
Stage spectrum({
  int fftSize = 1024,
  int? hopSize,
  WindowFunction window = .hann,
}) => Stage.channels(
  (ch) => SpectrumAnalyser(
    inputs: ch,
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
  ),
);

/// Pass-through 12-bin [ChromaAnalyser] stage.
///
/// Preserves all input channels while folding their mono mixdown into 12
/// pitch-class bins (`C` through `B`). Pair with [tap] to capture the
/// [ChromaAnalyser] node mid-chain:
/// ```dart
/// ChromaAnalyser? ch;
/// final graph = synth >> chroma() >> tap<ChromaAnalyser>((n) => ch = n) >>> out;
/// ```
Stage chroma({
  int fftSize = 4096,
  int? hopSize,
  WindowFunction window = .hann,
  double minFrequency = 65.0,
  double maxFrequency = 2000.0,
  double a4 = 440.0,
  double minRms = 0.005,
}) => Stage.channels(
  (ch) => ChromaAnalyser(
    inputs: ch,
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
    minFrequency: minFrequency,
    maxFrequency: maxFrequency,
    a4: a4,
    minRms: minRms,
  ),
);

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

/// Reads the previous block from audio bus [id] into a pipe ([BusReceive]).
///
/// Pair with [send] using the same [id] for shared FX sends, cross-patch
/// routing, or cross-coupled loops (with a deterministic 1-block delay):
/// ```dart
/// final ping = (src + receive('pong') * 0.6) >> delay(0.375, feedback: 0.0, mix: 1.0) >> send('ping');
/// final pong = (receive('ping') * 0.6) >> delay(0.375, feedback: 0.0, mix: 1.0) >> send('pong');
/// ```
Signal receive(String id, {int channels = 1}) => Signal.from(
  BusReceive(
    bus: AudioBus(id: id, channels: channels),
  ),
);

/// Pass-through stage summing onto audio bus [id] ([BusSend]).
///
/// Channel count is inferred automatically from the incoming signal.
Stage send(String id) => Stage.channels(
  (ch) => BusSend(
    bus: AudioBus(id: id, channels: ch.length),
    inputs: ch,
  ),
);

/// Builds an explicit 1-block feedback loop on [bus] using [BusReceive]
/// and a pass-through [BusSend].
///
/// Gives full control over where [fb] is mixed into the loop:
/// ```dart
/// final wet = feedbackLoop(const .stereo('dub'), (fb) =>
///   (dry + fb * 0.6) >> delay(0.375, feedback: 0.0, mix: 1.0) >> svfLp(1800),
/// );
/// ```
Signal feedbackLoop(
  AudioBus bus,
  Signal Function(Signal fb) build,
) => Signal.from(
  BusSend.loop(
    bus: bus,
    build: (fb) => build(fb.signal).outlets,
  ),
);

/// Pipe-friendly feedback [Stage] that sums the input with `fb * amount` and
/// runs the result through [body] on [bus].
///
/// ```dart
/// final wet = dry >> feedback(
///   const .stereo('dub'),
///   0.6,
///   delay(0.375, feedback: 0.0, mix: 1.0) >> svfLp(1800) >> saturate(drive: 1.5),
/// );
/// ```
///
/// Multiple [feedback] stages targeting the same [AudioBus.id] sum their
/// sends together on that bus.
Stage feedback(AudioBus bus, Param amount, Stage body) {
  final amountParam = Stage.param(amount, 'amount');
  return Stage(
    (input) => feedbackLoop(
      bus,
      (fb) => (input + fb * amountParam) >> body,
    ),
  );
}

/// Terminal [Out] sink for ending a pipe (`signal >>> out`) or calling
/// directly (`out(signal)`).
final Sink out = Sink((s) => Out(channels: s.outlets));
