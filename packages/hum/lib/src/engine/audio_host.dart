import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Error reported asynchronously during continuous real-time playback.
///
/// Emitted on [AudioHost.playbackErrors] when a runtime failure (such as a
/// driver `write` exception or device disconnection) interrupts an already
/// running playback loop. Startup failures are instead thrown directly by
/// [AudioHost.startPlayback].
class const AudioPlaybackError({
  required final Object error,
  final StackTrace? stackTrace,
}) {
  @override
  String toString() => 'AudioPlaybackError($error)';
}

/// Direction of an active audio stream.
enum AudioStreamDirection {
  /// Hardware or virtual playback output stream.
  output,

  /// Hardware or virtual capture input stream.
  input,
}

/// Non-fatal stream notice reported by an audio backend without stopping the
/// stream.
enum AudioStreamNoticeKind {
  /// The OS audio route or active device configuration changed (e.g.
  /// headphones plugged/unplugged or sample rate/period changed).
  deviceChanged,

  /// The OS denied real-time thread priority promotion for the audio callback.
  realtimeDenied,
}

/// A non-fatal notice emitted on [AudioHost.streamNotices] during active
/// playback or capture.
class const AudioStreamNotice({
  required final AudioStreamDirection direction,
  required final AudioStreamNoticeKind kind,
}) {
  @override
  bool operator ==(Object other) =>
      other is AudioStreamNotice &&
      other.direction == direction &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(direction, kind);

  @override
  String toString() => 'AudioStreamNotice(${direction.name}, ${kind.name})';
}

/// The main controller and coordinator for declarative audio graphs.
///
/// Manages graph compilation, state snapshots, and communicates transactions
/// to an underlying [AudioEngine] either synchronously or over an isolate boundary.
abstract class const AudioHost() {
  /// The audio configuration context (sample rate, vector size).
  ProcessContext get context;

  /// The currently active graph snapshot.
  GraphSnapshot get currentSnapshot;

  /// The number of output channels in the currently active graph.
  int get numChannels => currentSnapshot.outputSlots.length;

  /// Compiles, validates, and sets the active audio graph.
  ///
  /// Diffs the new graph against [currentSnapshot] and applies the resulting
  /// [GraphDiff] to the audio engine.
  ///
  /// [taps] are discovered, validated, and executed every block alongside the
  /// main graph without contributing channels to the host's output buffers
  /// (useful for side-tap meters, analysis probes, or sinks).
  ///
  /// Returns a list of [NodeDiagnostic]s if validation fails (empty if successful).
  List<NodeDiagnostic> setGraph({
    AudioNode? root,
    List<AudioNode>? roots,
    List<Outlet>? targetOutputs,
    List<AudioNode>? taps,
  });

  /// Fast-path in-place parameter update for [node] (bypasses full graph diffing).
  void update(AudioNode node, Object params);

  /// Fast-path in-place parameter update by integer [nodeId].
  void updateById(int nodeId, Object params);

  /// Returns a typed [TelemetryChannel] for [node] in the active graph, or
  /// `null` if [node] is not part of [currentSnapshot].
  ///
  /// Channels are keyed by compiled `nodeId` and survive declarative
  /// [setGraph] updates as long as `GraphDiff` retains the underlying node.
  TelemetryChannel<T>? telemetryOf<T>(TelemetryNode<T> node);

  /// Returns a typed [EventChannel] for pushing host-to-engine events to
  /// [node] in the active graph, or `null` if [node] is not part of
  /// [currentSnapshot].
  ///
  /// Channels are keyed by compiled `nodeId` and survive declarative
  /// [setGraph] updates as long as `GraphDiff` retains the underlying node.
  EventChannel<T>? eventsFor<T extends Object>(
    EventNode<T, EventReceiver<T>> node,
  );

  /// Sends a single [event] to [node] in the active graph.
  ///
  /// Returns `true` if [node] is part of [currentSnapshot] and the event was
  /// dispatched, or `false` otherwise.
  bool sendEvent<T extends Object>(
    EventNode<T, EventReceiver<T>> node,
    T event, {
    int sampleOffset = 0,
  });

  /// Sends a raw [event] directly to the processor with compiled [nodeId].
  void sendEventById(int nodeId, Object event, {int sampleOffset = 0});

  /// Registers [buffer] with the underlying [AudioEngine] and returns a
  /// lightweight [BufferHandle] for use in audio nodes (e.g. [SamplePlayer]).
  ///
  /// Synchronous and FIFO-ordered with [setGraph]: the returned handle can be
  /// used in a graph immediately.
  BufferHandle loadBuffer(AudioBuffer buffer);

  /// Removes the buffer referenced by [handle] from the [AudioEngine].
  ///
  /// Active nodes still referencing [handle] fall back to silence safely.
  void unloadBuffer(BufferHandle handle);

  /// Renders [count] blocks of audio and returns the resulting channel buffers.
  Future<List<Float32List>> renderBlocks(int count);

  /// Whether real-time playback is currently active.
  bool get isPlaying;

  /// Broadcast stream of asynchronous errors occurring during active playback.
  Stream<AudioPlaybackError> get playbackErrors;

  /// Broadcast stream of non-fatal backend notices (such as audio route
  /// changes or denied real-time priority) occurring during active playback.
  Stream<AudioStreamNotice> get streamNotices;

  /// Active output hardware buffer period in frames reported by the running
  /// output driver, or `null` when idle or unsupported by the backend.
  int? get outputHardwareBufferSizeFrames;

  /// Active input hardware buffer period in frames reported by the running
  /// input driver, or `null` when idle or unsupported by the backend.
  int? get inputHardwareBufferSizeFrames;

  /// Broadcast stream of periodic [EngineStats] (DSP load, block timings,
  /// overruns) emitted at the host's telemetry interval.
  Stream<EngineStats> get stats;

  /// Most recently received [EngineStats] snapshot, or `null` before the first
  /// reporting window completes.
  EngineStats? get latestStats;

  /// Opt-in timeline transport controller for play/pause/stop/seek, tempo,
  /// time signature, and sample-accurate loop ranges.
  TransportController get transport;

  /// Starts continuous real-time audio playback, optionally reading from
  /// [input] and streaming graph outputs to [output].
  ///
  /// Paced to real-time deadlines with backpressure to prevent buffer bloat.
  /// If [output] is omitted, the engine runs continuously in real-time without
  /// writing to physical output devices (driving in-graph sinks, analysis
  /// nodes, or input-only graphs).
  ///
  /// When [safetyGuard] is `true` (the default) and [output] is provided,
  /// non-finite output samples (`NaN`, `±Infinity`) are replaced with `0.0` and
  /// finite samples are clamped to `[-1.0, 1.0]` before writing to [output].
  /// Pass `safetyGuard: false` to opt out and send raw unclamped floats.
  ///
  /// Throws [StateError] if playback is already active or if no graph is loaded.
  /// Throws [ArgumentError] if [output] or [input] channel count or vector size
  /// does not match the active graph context.
  Future<void> startPlayback({
    AudioOutput? output,
    AudioInput? input,
    bool safetyGuard = true,
  });

  /// Stops continuous real-time audio playback.
  Future<void> stopPlayback();

  /// Disposes resources and terminates the background isolate worker if active.
  Future<void> dispose();

  /// Creates a synchronous [AudioHost] running directly on the caller thread.
  ///
  /// Ideal for unit testing, offline batch scripts, and WebAssembly / Flutter Web.
  factory sync({
    required ProcessContext context,
    Duration telemetryInterval,
  }) = SyncAudioHost;
}
