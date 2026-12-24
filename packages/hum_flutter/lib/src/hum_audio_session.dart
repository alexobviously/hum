import 'package:hum/hum.dart';

import 'platform/backend.dart';

/// A platform-adaptive audio session uniting an [AudioHost] with its
/// platform-specific [AudioOutput] and/or [AudioInput] descriptors.
///
/// On native platforms (macOS, Linux, Windows, iOS), [HumAudioSession.open]
/// spawns an `IsolateAudioHost` backed by `hum_cpal`.
///
/// On Web, [HumAudioSession.open] creates a `web.AudioContext` synchronously
/// inside the caller's user gesture (before any `await`) and pairs an
/// `AudioHost.sync` with `hum_web` (`AudioWorklet`), sharing a single
/// `AudioContext` for full-duplex sessions.
class HumAudioSession({
  /// The underlying [AudioHost] (`IsolateAudioHost` on native, `SyncAudioHost`
  /// on Web).
  required final AudioHost host,

  /// Output descriptor configured for this session, if output is enabled.
  final AudioOutput? output,

  /// Input descriptor configured for this session, if input is enabled.
  final AudioInput? input,

  /// Number of output channels configured (0 when output is disabled).
  final int outputChannels = 0,

  /// Number of input channels configured (0 when input is disabled).
  final int inputChannels = 0,

  /// Resolved output device ID when output is enabled, if known.
  final String? outputDeviceId,

  /// Resolved input device ID when input is enabled, if known.
  final String? inputDeviceId,

  Future<void> Function()? onDispose,
}) {
  final Future<void> Function()? _onDisposeCallback = onDispose;
  bool _isDisposed = false;

  /// Opens a platform-appropriate [HumAudioSession].
  ///
  /// When [sampleRate], [outputChannels], or [inputChannels] are omitted,
  /// sensible defaults are probed from the active audio device (native) or
  /// browser `AudioContext` (Web).
  ///
  /// On Web, call this directly inside a button tap/click handler so the
  /// underlying `AudioContext` is created within a user gesture.
  static Future<HumAudioSession> open({
    bool enableOutput = true,
    bool enableInput = false,
    int? sampleRate,
    int? vectorSize,
    int? outputChannels,
    int? inputChannels,
    int bufferFrames = 2048,
    int? outputHardwareBufferFrames,
    int? inputHardwareBufferFrames,
    String? outputDeviceId,
    String? inputDeviceId,
  }) => openPlatformSession(
    enableOutput: enableOutput,
    enableInput: enableInput,
    sampleRate: sampleRate,
    vectorSize: vectorSize,
    outputChannels: outputChannels,
    inputChannels: inputChannels,
    bufferFrames: bufferFrames,
    outputHardwareBufferFrames: outputHardwareBufferFrames,
    inputHardwareBufferFrames: inputHardwareBufferFrames,
    outputDeviceId: outputDeviceId,
    inputDeviceId: inputDeviceId,
  );

  /// The active [ProcessContext] (`sampleRate` and `vectorSize`).
  ProcessContext get context => host.context;

  /// Whether real-time playback/capture is currently running.
  bool get isPlaying => host.isPlaying;

  /// Whether [dispose] has been called on this session.
  bool get isDisposed => _isDisposed;

  /// Broadcast stream of asynchronous runtime errors during playback.
  Stream<AudioPlaybackError> get playbackErrors => host.playbackErrors;

  /// Opt-in timeline transport controller for play/pause/stop/seek, tempo,
  /// time signature, and sample-accurate loop ranges.
  TransportController get transport => host.transport;

  /// Broadcast stream of non-fatal backend notices (such as audio route
  /// changes or denied real-time priority) during playback.
  Stream<AudioStreamNotice> get streamNotices => host.streamNotices;

  /// Active output hardware buffer period in frames reported by the running
  /// output driver, or `null` when idle or unsupported by the backend.
  int? get outputHardwareBufferSizeFrames =>
      host.outputHardwareBufferSizeFrames;

  /// Active input hardware buffer period in frames reported by the running
  /// input driver, or `null` when idle or unsupported by the backend.
  int? get inputHardwareBufferSizeFrames => host.inputHardwareBufferSizeFrames;

  /// Compiles, validates, and installs the audio graph on [host].
  ///
  /// [taps] are executed every block without contributing output channels
  /// (useful for side-tap meters, analysis probes, or sinks).
  List<NodeDiagnostic> setGraph({
    AudioNode? root,
    List<AudioNode>? roots,
    List<Outlet>? targetOutputs,
    List<AudioNode>? taps,
  }) {
    _checkNotDisposed();
    return host.setGraph(
      root: root,
      roots: roots,
      targetOutputs: targetOutputs,
      taps: taps,
    );
  }

  /// Starts real-time playback and/or capture using the session's configured
  /// [output] and [input].
  Future<void> start() {
    _checkNotDisposed();
    return host.startPlayback(output: output, input: input);
  }

  /// Stops real-time playback and/or capture without disposing the session.
  Future<void> stop() {
    if (_isDisposed) return Future<void>.value();
    return host.stopPlayback();
  }

  /// Fast-path in-place parameter update for [node].
  void update(AudioNode node, Object params) {
    if (_isDisposed) return;
    host.update(node, params);
  }

  /// Fast-path in-place parameter update by integer [nodeId].
  void updateById(int nodeId, Object params) {
    if (_isDisposed) return;
    host.updateById(nodeId, params);
  }

  /// Returns a typed [TelemetryChannel] for [node] in the active graph, or
  /// `null` if disposed or [node] is not in the compiled graph.
  TelemetryChannel<T>? telemetryOf<T>(TelemetryNode<T> node) {
    if (_isDisposed) return null;
    return host.telemetryOf<T>(node);
  }

  /// Stops playback, disposes [host], and releases any platform-owned
  /// resources (such as a Web `AudioContext`). Safe to call multiple times.
  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;
    try {
      if (host.isPlaying) {
        await host.stopPlayback();
      }
    } finally {
      await host.dispose();
      await _onDisposeCallback?.call();
    }
  }

  void _checkNotDisposed() {
    if (_isDisposed) {
      throw StateError('HumAudioSession has been disposed.');
    }
  }
}
