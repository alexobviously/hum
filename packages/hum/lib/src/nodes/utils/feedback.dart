import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Isolate-safe descriptor identifying a feedback bus shared between one or
/// more [FeedbackSend] and [FeedbackReceive] nodes.
///
/// Multiple [FeedbackSend] nodes targeting the same [id] sum together (like
/// Max/MSP `send~`/`receive~` or DAW aux sends). Use an explicit, stable [id]
/// (for example `const FeedbackBus.stereo('dub')`) so [GraphDiff] preserves the
/// feedback buffer tail across graph rebuilds.
class const FeedbackBus({
  required final String id,
  final int channels = 1,
}) {
  /// Creates a 1-channel mono feedback bus identified by [id].
  const new mono(String id) : this(id: id, channels: 1);

  /// Creates a 2-channel stereo feedback bus identified by [id].
  const new stereo(String id) : this(id: id, channels: 2);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FeedbackBus && other.id == id && other.channels == channels;

  @override
  int get hashCode => Object.hash(id, channels);

  @override
  String toString() => 'FeedbackBus($id, channels: $channels)';
}

/// Reads the previous audio block written to [bus] by a [FeedbackSend].
///
/// Has no upstream DAG inlets, allowing arbitrary DSP nodes inside a feedback
/// loop without triggering cycle detection. Introduces a deterministic 1-block
/// (`vectorSize`-sample) delay.
///
/// If no [FeedbackSend] is active on [bus], outputs silence.
class FeedbackReceive({
  required final FeedbackBus bus,
}) extends AudioNode<FeedbackReceiveProcessor> with MultiChannelOut {
  /// Creates a mono [FeedbackReceive] reading from bus [id].
  factory mono(String id) => FeedbackReceive(bus: FeedbackBus.mono(id));

  /// Creates a stereo [FeedbackReceive] reading from bus [id].
  factory stereo(String id) => FeedbackReceive(bus: FeedbackBus.stereo(id));

  @override
  List<Inlet> get inlets => const [];

  @override
  List<Outlet> get outlets => List.generate(
    bus.channels,
    (i) => Outlet(node: this, index: i),
  );

  @override
  FeedbackReceiveProcessor createProcessor() => FeedbackReceiveProcessor(
    feedbackBusId: bus.id,
    feedbackChannels: bus.channels,
  );

  @override
  List<AudioNodeError> get errors => [
    if (bus.id.isEmpty)
      const AudioNodeParamError(param: 'bus', error: 'id must not be empty'),
    if (bus.channels <= 0)
      AudioNodeParamError(
        param: 'bus',
        error: 'channels must be positive (got ${bus.channels})',
      ),
  ];

  @override
  List<Object?> get fixedProps => [bus.id, bus.channels];

  @override
  List<Object?> get dynamicProps => const [];

  @override
  Object get params => ();
}

/// Runtime processor for [FeedbackReceive].
class FeedbackReceiveProcessor({
  @override required final String feedbackBusId,
  @override required final int feedbackChannels,
}) implements FeedbackAwareProcessor {
  FeedbackBufferPair? _buffer;

  @override
  void bindFeedbackBuffer(FeedbackBufferPair buffer) {
    _buffer = buffer;
  }

  @override
  void update(Object params) {}

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final vs = context.vectorSize;
    final buffer = _buffer;

    if (buffer == null) {
      for (int c = 0; c < feedbackChannels; c++) {
        outputs[c].fillRange(0, vs, 0.0);
      }
      return;
    }

    final read = buffer.read;
    for (int c = 0; c < feedbackChannels; c++) {
      outputs[c].setRange(0, vs, read[c]);
    }
  }
}

/// Sums [inputs] into [bus] for consumption by [FeedbackReceive] on the next
/// audio block, while passing this node's own input audio straight through its
/// [outlets] (not the summed bus).
///
/// Because [FeedbackSend] is pass-through, it can be patched inline before
/// [Out] (requiring no extra `taps:` entry), or attached as a side-branch via
/// `setGraph(root: out, taps: [send])`.
///
/// If you want to build a more complex feedback network where [FeedbackSend]
/// is **not** passthrough, then you need to add it to `taps` in the
/// `host.setGraph()` call. If it's passthrough, then you don't need to.
///
/// Multiple [FeedbackSend] nodes targeting the same [FeedbackBus.id] sum
/// together automatically (all nodes sharing an `id` must match in channel
/// count).
class FeedbackSend({
  required final FeedbackBus bus,
  required final List<Outlet> inputs,
}) extends AudioNode<FeedbackSendProcessor> with MultiChannelOut {
  /// Creates a mono pass-through [FeedbackSend] writing [input] to bus [id].
  factory mono({required String id, required Outlet input}) => FeedbackSend(
    bus: FeedbackBus.mono(id),
    inputs: [input],
  );

  /// Creates a stereo pass-through [FeedbackSend] writing [left] and [right]
  /// to bus [id].
  factory stereo({
    required String id,
    required Outlet left,
    required Outlet right,
  }) => FeedbackSend(
    bus: FeedbackBus.stereo(id),
    inputs: [left, right],
  );

  /// Convenience factory that pairs a [FeedbackReceive] and pass-through
  /// [FeedbackSend] on [bus].
  ///
  /// The returned [FeedbackSend] exposes the loop output as [MultiChannelOut]
  /// outlets and keeps the entire loop reachable from [Out] without requiring
  /// `taps:`.
  factory loop({
    required FeedbackBus bus,
    required List<Outlet> Function(FeedbackReceive receive) build,
  }) {
    final receive = FeedbackReceive(bus: bus);
    return FeedbackSend(bus: bus, inputs: build(receive));
  }

  @override
  List<Inlet> get inlets => [
    for (int i = 0; i < inputs.length; i++)
      Inlet(node: this, index: i, source: inputs[i]),
  ];

  @override
  List<Outlet> get outlets => List.generate(
    inputs.length,
    (i) => Outlet(node: this, index: i),
  );

  @override
  FeedbackSendProcessor createProcessor() => FeedbackSendProcessor(
    feedbackBusId: bus.id,
    feedbackChannels: bus.channels,
  );

  @override
  List<AudioNodeError> get errors => [
    if (bus.id.isEmpty)
      const AudioNodeParamError(param: 'bus', error: 'id must not be empty'),
    if (bus.channels <= 0)
      AudioNodeParamError(
        param: 'bus',
        error: 'channels must be positive (got ${bus.channels})',
      ),
    if (inputs.length != bus.channels)
      AudioNodeParamError(
        param: 'inputs',
        error:
            'expected ${bus.channels} input channel(s) for bus "${bus.id}", '
            'got ${inputs.length}',
      ),
  ];

  @override
  List<Object?> get fixedProps => [bus.id, bus.channels];

  @override
  List<Object?> get dynamicProps => const [];

  @override
  Object get params => ();
}

/// Runtime processor for [FeedbackSend].
class FeedbackSendProcessor({
  @override required final String feedbackBusId,
  @override required final int feedbackChannels,
}) implements FeedbackAwareProcessor {
  FeedbackBufferPair? _buffer;

  @override
  void bindFeedbackBuffer(FeedbackBufferPair buffer) {
    _buffer = buffer;
  }

  @override
  void update(Object params) {}

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final vs = context.vectorSize;
    final buffer = _buffer;
    if (buffer != null) {
      final write = buffer.write;
      for (int c = 0; c < feedbackChannels; c++) {
        final inBuf = inputs[c];
        final writeBuf = write[c];
        for (int i = 0; i < vs; i++) {
          writeBuf[i] += inBuf[i];
        }
        outputs[c].setRange(0, vs, inBuf);
      }
      return;
    }

    for (int c = 0; c < feedbackChannels; c++) {
      outputs[c].setRange(0, vs, inputs[c]);
    }
  }
}
