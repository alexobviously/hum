import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Isolate-safe descriptor identifying a 1-block-delayed summing audio bus
/// shared between one or more [BusSend] and [BusReceive] nodes.
///
/// Multiple [BusSend] nodes targeting the same [id] sum together (like
/// Max/MSP `send~`/`receive~` or DAW aux sends). Because reads observe the
/// previous block, buses allow explicit feedback loops without violating DAG
/// cycle detection, and incur a deterministic 1-block (`vectorSize`-sample)
/// delay. For sample-accurate zero-latency parallel summing, use [Sum] /
/// `mix(...)` directly.
///
/// Use an explicit, stable [id] (for example `const AudioBus.stereo('dub')`)
/// so [GraphDiff] preserves bus contents across graph rebuilds.
class const AudioBus({
  required final String id,
  final int channels = 1,
}) {
  /// Creates a 1-channel mono audio bus identified by [id].
  const AudioBus.mono(String id) : this(id: id, channels: 1);

  /// Creates a 2-channel stereo audio bus identified by [id].
  const AudioBus.stereo(String id) : this(id: id, channels: 2);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AudioBus && other.id == id && other.channels == channels;

  @override
  int get hashCode => Object.hash(id, channels);

  @override
  String toString() => 'AudioBus($id, channels: $channels)';
}

/// Reads the previous audio block summed onto [bus] by [BusSend] nodes.
///
/// Has no upstream DAG inlets, allowing arbitrary DSP nodes inside a feedback
/// loop without triggering cycle detection. Introduces a deterministic 1-block
/// (`vectorSize`-sample) delay.
///
/// If no [BusSend] is active on [bus], outputs silence.
class BusReceive({
  required final AudioBus bus,
}) extends AudioNode<BusReceiveProcessor> with MultiChannelOut {
  /// Creates a mono [BusReceive] reading from bus [id].
  factory mono(String id) => BusReceive(bus: AudioBus.mono(id));

  /// Creates a stereo [BusReceive] reading from bus [id].
  factory stereo(String id) => BusReceive(bus: AudioBus.stereo(id));

  @override
  List<Inlet> get inlets => const [];

  @override
  List<Outlet> get outlets => List.generate(
    bus.channels,
    (i) => Outlet(node: this, index: i),
  );

  @override
  BusReceiveProcessor createProcessor() => BusReceiveProcessor(
    busId: bus.id,
    busChannels: bus.channels,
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

/// Runtime processor for [BusReceive].
class BusReceiveProcessor({
  @override required final String busId,
  @override required final int busChannels,
}) implements BusAwareProcessor {
  BusBufferPair? _buffer;

  @override
  void bindBusBuffer(BusBufferPair buffer) {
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
      for (int c = 0; c < busChannels; c++) {
        outputs[c].fillRange(0, vs, 0.0);
      }
      return;
    }

    final read = buffer.read;
    for (int c = 0; c < busChannels; c++) {
      outputs[c].setRange(0, vs, read[c]);
    }
  }
}

/// Sums [inputs] onto [bus] for consumption by [BusReceive] on the next audio
/// block, while passing this node's own input audio straight through its
/// [outlets] (not the summed bus).
///
/// Because [BusSend] is pass-through, it can be patched inline before [Out]
/// (requiring no extra `taps:` entry), or attached as a side-branch via
/// `setGraph(root: out, taps: [send])`.
///
/// If you want to build a more complex network where [BusSend] is **not**
/// passthrough, then you need to add it to `taps` in the `host.setGraph()`
/// call. If it's passthrough, then you don't need to.
///
/// Multiple [BusSend] nodes targeting the same [AudioBus.id] sum together
/// automatically (all nodes sharing an `id` must match in channel count).
class BusSend({
  required final AudioBus bus,
  required final List<Outlet> inputs,
}) extends AudioNode<BusSendProcessor> with MultiChannelOut {
  /// Creates a mono pass-through [BusSend] writing [input] to bus [id].
  factory mono({required String id, required Outlet input}) => BusSend(
    bus: AudioBus.mono(id),
    inputs: [input],
  );

  /// Creates a stereo pass-through [BusSend] writing [left] and [right] to
  /// bus [id].
  factory stereo({
    required String id,
    required Outlet left,
    required Outlet right,
  }) => BusSend(
    bus: AudioBus.stereo(id),
    inputs: [left, right],
  );

  /// Convenience factory that pairs a [BusReceive] and pass-through [BusSend]
  /// on [bus].
  ///
  /// The returned [BusSend] exposes the loop output as [MultiChannelOut]
  /// outlets and keeps the entire loop reachable from [Out] without requiring
  /// `taps:`.
  factory loop({
    required AudioBus bus,
    required List<Outlet> Function(BusReceive receive) build,
  }) {
    final receive = BusReceive(bus: bus);
    return BusSend(bus: bus, inputs: build(receive));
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
  BusSendProcessor createProcessor() => BusSendProcessor(
    busId: bus.id,
    busChannels: bus.channels,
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

/// Runtime processor for [BusSend].
class BusSendProcessor({
  @override required final String busId,
  @override required final int busChannels,
}) implements BusAwareProcessor {
  BusBufferPair? _buffer;

  @override
  void bindBusBuffer(BusBufferPair buffer) {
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
      for (int c = 0; c < busChannels; c++) {
        final inBuf = inputs[c];
        final writeBuf = write[c];
        for (int i = 0; i < vs; i++) {
          writeBuf[i] += inBuf[i];
        }
        outputs[c].setRange(0, vs, inBuf);
      }
      return;
    }

    for (int c = 0; c < busChannels; c++) {
      outputs[c].setRange(0, vs, inputs[c]);
    }
  }
}
