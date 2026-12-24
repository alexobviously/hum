import 'dart:math' as math;
import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Callback invoked by [AudioEngine] when a throttled telemetry batch is ready.
///
/// [meta] contains [count] consecutive `(nodeId, offset, length)` triples
/// indexing into the flat [data] buffer.
typedef TelemetryFlushCallback = void Function(
  Int32List meta,
  Float32List data,
  int count,
);

/// Callback invoked by [AudioEngine] when a [TransportSnapshot] is published.
typedef TransportStateCallback = void Function(TransportSnapshot snapshot);

typedef _TelemetryEmitterSlot = ({
  int nodeId,
  TelemetryProcessor processor,
  int offset,
  int length,
});

/// A single step in the engine's linear execution schedule.
class const EngineStep({
  required final AudioProcessor processor,
  required final List<Float32List> inputs,
  required final List<Float32List> outputs,
}) {
  /// Executes this processor synchronously using its pre-mapped buffers.
  @pragma('vm:prefer-inline')
  void process(ProcessContext context) {
    processor.process(context, inputs, outputs);
  }
}

/// The runtime audio execution engine.
///
/// Owns the active [AudioProcessor] instances, pre-allocated memory buffer pool,
/// and linear execution schedule. Receives transactional [GraphDiff] updates at
/// block boundaries with zero allocations during the real-time [process] loop.
class AudioEngine({
  required final ProcessContext context,
  final Duration telemetryInterval = const Duration(milliseconds: 20),
  final TelemetryFlushCallback? onTelemetry,
  final EngineStatsCallback? onStats,
  final TransportStateCallback? onTransport,
}) {
  final Map<int, AudioProcessor> _processors = {};
  final Map<BufferId, AudioBuffer> _buffers = {};
  final Map<String, FeedbackBufferPair> _feedbackBuses = {};
  List<FeedbackBufferPair> _feedbackBusList = const [];
  final List<Float32List> _bufferPool = [];
  late final Float32List _emptyBuffer = Float32List(context.vectorSize);
  late final int _telemetryIntervalSamples = math.max(
    1,
    (telemetryInterval.inMicroseconds * context.sampleRate) ~/ 1000000,
  );
  late final Stopwatch _statsWatch = Stopwatch()..start();
  late final double _ticksToMicros = 1000000.0 / _statsWatch.frequency;
  late final double _budgetMicros =
      (context.vectorSize * 1000000.0) / context.sampleRate;
  late final int _budgetTicks =
      ((context.vectorSize * _statsWatch.frequency) / context.sampleRate)
          .round();

  final TransportEngineState _transport = TransportEngineState(
    sampleRate: context.sampleRate,
  );
  List<EngineStep> _steps = [];
  List<Float32List> _inputs = const [];
  List<Float32List> _outputs = [];
  int _topologyEpoch = 0;
  late ProcessContext _processContext = context.withTransport(_transport);
  List<_TelemetryEmitterSlot> _telemetryEmitters = const [];
  Float32List _telemetryData = Float32List(0);
  Int32List _telemetryMeta = Int32List(0);
  int _samplesSinceTelemetry = 0;
  int _samplesSinceStats = 0;
  int _samplesSinceTransport = 0;
  int _statsTotalTicks = 0;
  int _statsPeakTicks = 0;
  int _statsBlockCount = 0;
  int _statsOverruns = 0;

  /// The engine's live timeline transport state.
  TransportEngineState get transport => _transport;

  /// Publishes an immediate [TransportSnapshot] to [onTransport], if registered.
  void emitTransportSnapshot() {
    final callback = onTransport;
    if (callback != null) {
      _samplesSinceTransport = 0;
      callback(_transport.snapshot());
    }
  }

  /// The active input buffers of the engine (one [Float32List] per input channel).
  List<Float32List> get inputs => _inputs;

  /// The number of active input channels.
  int get numInputChannels => _inputs.length;

  /// The active output buffers of the engine (one [Float32List] per output channel).
  List<Float32List> get outputs => _outputs;

  /// Configures the engine's input channel buffers and binds them to all
  /// active [InputAwareProcessor]s.
  void configureInputs(int numChannels) {
    switch (numChannels) {
      case <= 0:
        _inputs = const [];
      case final n when n == _inputs.length:
        for (final buf in _inputs) {
          buf.fillRange(0, context.vectorSize, 0.0);
        }
      default:
        _inputs = List.generate(
          numChannels,
          (_) => Float32List(context.vectorSize),
          growable: false,
        );
    }

    for (final processor in _processors.values) {
      if (processor case final InputAwareProcessor p) {
        p.bindInputs(_inputs);
      }
    }
  }

  AudioBuffer? _lookupBuffer(BufferId id) => _buffers[id];

  /// Registers [buffer] under [id] and rebinds all active [BufferAwareProcessor]s.
  void loadBuffer(BufferId id, AudioBuffer buffer) {
    _buffers[id] = buffer;
    for (final processor in _processors.values) {
      if (processor case final BufferAwareProcessor p) {
        p.bindBuffers(_lookupBuffer);
      }
    }
  }

  /// Removes the buffer registered under [id] and rebinds all active
  /// [BufferAwareProcessor]s so references drop cleanly to silence.
  void unloadBuffer(BufferId id) {
    if (_buffers.remove(id) == null) return;
    for (final processor in _processors.values) {
      if (processor case final BufferAwareProcessor p) {
        p.bindBuffers(_lookupBuffer);
      }
    }
  }

  /// The number of output channels.
  int get numChannels => _outputs.length;

  /// The number of currently instantiated processors.
  int get processorCount => _processors.length;

  /// The number of execution steps in the current schedule.
  int get stepCount => _steps.length;

  /// The number of buffers in the allocated buffer pool.
  int get bufferPoolSize => _bufferPool.length;

  /// Monotonic counter incremented whenever the execution schedule or buffer
  /// slot assignments change.
  int get topologyEpoch => _topologyEpoch;

  /// Retrieves the active processor for [nodeId], or null if not registered.
  T? processorOf<T extends AudioProcessor>(int nodeId) =>
      switch (_processors[nodeId]) {
        final T p => p,
        _ => null,
      };

  /// Applies a [GraphDiff] transaction at a block boundary.
  void applyDiff(GraphDiff diff) {
    bool feedbackChanged = false;

    // 1. Instantiate new processors
    for (final MapEntry(key: id, value: node) in diff.addedNodes.entries) {
      final processor = node.createProcessor();
      if (processor case final InputAwareProcessor p) {
        p.bindInputs(_inputs);
      }
      if (processor case final BufferAwareProcessor p) {
        p.bindBuffers(_lookupBuffer);
      }
      if (processor is FeedbackAwareProcessor) {
        feedbackChanged = true;
      }
      _processors[id] = processor;
    }

    // 2. In-place parameter updates
    for (final MapEntry(key: id, value: params) in diff.updatedParams.entries) {
      _processors[id]?.update(params);
    }

    // 3. Drop and dispose removed processors
    for (final id in diff.removedNodeIds) {
      final removed = _processors.remove(id);
      if (removed is FeedbackAwareProcessor) {
        feedbackChanged = true;
      }
      if (removed case final DisposableAudioProcessor p) {
        p.dispose();
      }
    }

    if (feedbackChanged) {
      _syncFeedbackBuses();
    }

    if (diff.addedNodes.isNotEmpty || diff.removedNodeIds.isNotEmpty) {
      _rebuildTelemetrySlots();
    }

    // 4. Rebuild schedule and buffer pool if topology changed
    if (diff.newSchedule case final schedule?) {
      while (_bufferPool.length < schedule.totalSlotsRequired) {
        _bufferPool.add(Float32List(context.vectorSize));
      }

      _steps = [
        for (final step in schedule.steps)
          EngineStep(
            processor: _processors[step.nodeId]!,
            inputs: [
              for (final slot in step.inputSlots)
                slot >= 0 ? _bufferPool[slot] : _emptyBuffer,
            ],
            outputs: [
              for (final slot in step.outputSlots) _bufferPool[slot],
            ],
          ),
      ];

      _outputs = [
        for (final slot in schedule.outputSlots) _bufferPool[slot],
      ];

      _topologyEpoch++;
      _processContext = _processContext.withEpoch(_topologyEpoch);
    }
  }

  /// Fast-path direct parameter update for [nodeId] (bypasses graph diffing).
  void updateParam(int nodeId, Object params) {
    _processors[nodeId]?.update(params);
  }

  /// Delivers a discrete [event] to the [EventReceiver] processor at [nodeId].
  ///
  /// [sampleOffset] is clamped to `[0, context.vectorSize - 1]`. Ignored if
  /// [nodeId] is not registered or its processor does not implement
  /// [EventReceiver].
  void sendEvent(int nodeId, Object event, {int sampleOffset = 0}) {
    final processor = _processors[nodeId];
    if (processor case final EventReceiver<dynamic> receiver) {
      final offset = sampleOffset <= 0
          ? 0
          : (sampleOffset >= context.vectorSize
                ? context.vectorSize - 1
                : sampleOffset);
      receiver.onEvent(event, offset);
    }
  }

  /// Processes one block of audio across all scheduled nodes.
  ///
  /// Zero heap allocations occur during this call.
  @pragma('vm:prefer-inline')
  void process() {
    final statsCallback = onStats;
    final startTicks = statsCallback != null ? _statsWatch.elapsedTicks : 0;

    final transport = _transport;
    transport.beginBlock(context.vectorSize);

    final ctx = _processContext;
    for (int i = 0; i < _steps.length; i++) {
      _steps[i].process(ctx);
    }

    final feedbackBuses = _feedbackBusList;
    if (feedbackBuses.isNotEmpty) {
      for (int i = 0; i < feedbackBuses.length; i++) {
        feedbackBuses[i].swap();
      }
    }

    transport.endBlock();

    final transportCallback = onTransport;
    if (transportCallback != null && transport.isPlaying) {
      _samplesSinceTransport += context.vectorSize;
      if (_samplesSinceTransport >= _telemetryIntervalSamples) {
        _samplesSinceTransport -= _telemetryIntervalSamples;
        transportCallback(transport.snapshot());
      }
    }

    if (statsCallback != null) {
      final elapsed = _statsWatch.elapsedTicks - startTicks;
      _statsTotalTicks += elapsed;
      if (elapsed > _statsPeakTicks) _statsPeakTicks = elapsed;
      _statsBlockCount++;
      if (elapsed > _budgetTicks) _statsOverruns++;
      _samplesSinceStats += context.vectorSize;
      if (_samplesSinceStats >= _telemetryIntervalSamples) {
        _samplesSinceStats -= _telemetryIntervalSamples;
        _flushStats(statsCallback);
      }
    }

    final callback = onTelemetry;
    if (callback != null && _telemetryEmitters.isNotEmpty) {
      _samplesSinceTelemetry += context.vectorSize;
      if (_samplesSinceTelemetry >= _telemetryIntervalSamples) {
        _samplesSinceTelemetry -= _telemetryIntervalSamples;
        _flushTelemetry(callback);
      }
    }
  }

  void _flushStats(EngineStatsCallback callback) {
    final count = _statsBlockCount;
    if (count == 0) return;
    final avgMicros = (_statsTotalTicks / count) * _ticksToMicros;
    final peakMicros = _statsPeakTicks * _ticksToMicros;
    final budget = _budgetMicros;
    final overruns = _statsOverruns;

    _statsTotalTicks = 0;
    _statsPeakTicks = 0;
    _statsBlockCount = 0;
    _statsOverruns = 0;

    callback(
      EngineStats(
        avgLoad: budget > 0.0 ? avgMicros / budget : 0.0,
        peakLoad: budget > 0.0 ? peakMicros / budget : 0.0,
        avgBlockMicros: avgMicros,
        peakBlockMicros: peakMicros,
        budgetMicros: budget,
        blockCount: count,
        overruns: overruns,
      ),
    );
  }

  void _syncFeedbackBuses() {
    final activeIds = <String>{};
    final activeSenders = <String>{};

    for (final processor in _processors.values) {
      if (processor case final FeedbackAwareProcessor p) {
        final busId = p.feedbackBusId;
        activeIds.add(busId);

        if (p is FeedbackSendProcessor) {
          activeSenders.add(busId);
        }

        final existing = _feedbackBuses[busId];
        final pair =
            (existing != null && existing.channels == p.feedbackChannels)
            ? existing
            : (_feedbackBuses[busId] = FeedbackBufferPair(
                channels: p.feedbackChannels,
                vectorSize: context.vectorSize,
              ));

        p.bindFeedbackBuffer(pair);
      }
    }

    _feedbackBuses.removeWhere((id, _) => !activeIds.contains(id));

    for (final MapEntry(key: id, value: pair) in _feedbackBuses.entries) {
      if (!activeSenders.contains(id)) {
        pair.clear();
      }
    }

    _feedbackBusList = _feedbackBuses.isEmpty
        ? const []
        : _feedbackBuses.values.toList(growable: false);
  }

  void _rebuildTelemetrySlots() {
    final slots = <_TelemetryEmitterSlot>[];
    int offset = 0;
    for (final MapEntry(key: id, value: processor) in _processors.entries) {
      if (processor case final TelemetryProcessor emitter) {
        final len = emitter.telemetryLength;
        if (len > 0) {
          slots.add((
            nodeId: id,
            processor: emitter,
            offset: offset,
            length: len,
          ));
          offset += len;
        }
      }
    }

    _telemetryEmitters = slots;
    if (_telemetryData.length < offset) {
      _telemetryData = Float32List(offset);
    }
    final metaLen = slots.length * 3;
    if (_telemetryMeta.length < metaLen) {
      _telemetryMeta = Int32List(metaLen);
    }
  }

  void _flushTelemetry(TelemetryFlushCallback callback) {
    final emitters = _telemetryEmitters;
    final data = _telemetryData;
    final meta = _telemetryMeta;
    int written = 0;

    for (int i = 0; i < emitters.length; i++) {
      final slot = emitters[i];
      if (slot.processor.writeTelemetry(data, slot.offset)) {
        final base = written * 3;
        meta[base] = slot.nodeId;
        meta[base + 1] = slot.offset;
        meta[base + 2] = slot.length;
        written++;
      }
    }

    if (written > 0) {
      callback(meta, data, written);
    }
  }

  /// Disposes all active processors and releases engine resources.
  Future<void> dispose() async {
    for (final processor in _processors.values) {
      if (processor case final DisposableAudioProcessor p) {
        await p.dispose();
      }
    }
    _processors.clear();
    _buffers.clear();
    _feedbackBuses.clear();
    _feedbackBusList = const [];
    _steps.clear();
    _bufferPool.clear();
    _telemetryEmitters = const [];
    _samplesSinceTelemetry = 0;
    _inputs = const [];
    _outputs = [];
  }
}
