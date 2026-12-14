import 'dart:async';
import 'dart:typed_data';

import '../music/tempo.dart';

/// Validates that [bpm] is finite and positive.
void validateTransportBpm(double bpm) {
  if (!bpm.isFinite || bpm <= 0.0) {
    throw ArgumentError.value(bpm, 'bpm', 'must be finite and positive');
  }
}

/// Validates that [timeSignature] has a positive numerator and a positive
/// power-of-two denominator (e.g. `(4, 4)`, `(3, 4)`, `(6, 8)`).
void validateTransportTimeSignature(TimeSignature timeSignature) {
  final (numerator, denominator) = timeSignature;
  if (numerator <= 0) {
    throw ArgumentError.value(numerator, 'numerator', 'must be positive');
  }
  if (denominator <= 0 || (denominator & (denominator - 1)) != 0) {
    throw ArgumentError.value(
      denominator,
      'denominator',
      'must be a positive power of two (e.g. 1, 2, 4, 8, 16)',
    );
  }
}

/// Validates a [Tempo] for transport use.
void validateTransportTempo(Tempo tempo) {
  validateTransportBpm(tempo.bpm);
  validateTransportTimeSignature(tempo.timeSignature);
}

/// 1-based musical bar/beat/tick position (with negative bar numbers during
/// count-in before bar 1).
///
/// `beat` is counted in the active [TimeSignature]'s beat unit (`1..numerator`,
/// e.g. `1..4` in `4/4`, `1..7` in `7/8`). `tick` is `0..ticksPerBeat - 1`.
typedef BarBeatTick = ({int bar, int beat, int tick});

/// Immutable, isolate-sendable snapshot of the engine's transport state,
/// emitted on [TransportController.state] for UI playheads and controllers.
class const TransportSnapshot({
  final bool isPlaying = false,
  final int frame = 0,
  final int sampleRate = 44100,
  final Tempo tempo = const Tempo(120.0),
  final bool loopEnabled = false,
  final int loopStartFrame = 0,
  final int loopEndFrame = 0,
  final int discontinuityCount = 0,
}) {
  /// Default idle transport state (stopped at frame 0, 44100 Hz, 120 BPM, 4/4).
  static const initial = TransportSnapshot();

  /// Current tempo in quarter-note beats per minute.
  double get bpm => tempo.bpm;

  /// Current musical time signature.
  TimeSignature get timeSignature => tempo.timeSignature;

  /// Continuous 0-indexed quarter-note beat position at [sampleRate].
  double get beat => (frame * tempo.bpm) / (60.0 * sampleRate);

  /// Continuous 0-indexed bar position at [sampleRate].
  double get bar => frame / (tempo.bar * sampleRate);

  /// Wall-clock duration corresponding to [frame] at [sampleRate].
  Duration get position =>
      Duration(microseconds: ((frame * 1000000) / sampleRate).round());

  /// 1-based musical `(bar, beat, tick)` position in the active [timeSignature].
  ///
  /// `beat` uses the time signature's beat unit (`1..numerator`, e.g. `1..4`
  /// in `4/4`, `1..7` in `7/8`). During count-in (`frame < 0`), `bar` is
  /// negative (`-1`, `-2`, ...) while `beat` still counts forward
  /// `1..numerator`.
  BarBeatTick barBeatTick({int ticksPerBeat = 960}) {
    if (ticksPerBeat <= 0) {
      throw ArgumentError.value(
        ticksPerBeat,
        'ticksPerBeat',
        'must be positive',
      );
    }

    final (int numerator, int denominator) = tempo.timeSignature;
    final int ticksPerBar = numerator * ticksPerBeat;
    final double totalMeterBeats =
        (frame * tempo.bpm * denominator) / (240.0 * sampleRate);
    final int totalTicks = (totalMeterBeats * ticksPerBeat).floor();

    final int barIndex = totalTicks >= 0
        ? totalTicks ~/ ticksPerBar
        : -((-totalTicks + ticksPerBar - 1) ~/ ticksPerBar);
    final int tickInBar = totalTicks - barIndex * ticksPerBar;
    final int beatInBar = tickInBar ~/ ticksPerBeat;
    final int tick = tickInBar - beatInBar * ticksPerBeat;
    final int displayBar = barIndex >= 0 ? barIndex + 1 : barIndex;

    return (bar: displayBar, beat: beatInBar + 1, tick: tick);
  }

  @override
  bool operator ==(Object other) =>
      other is TransportSnapshot &&
      other.isPlaying == isPlaying &&
      other.frame == frame &&
      other.sampleRate == sampleRate &&
      other.tempo == tempo &&
      other.loopEnabled == loopEnabled &&
      other.loopStartFrame == loopStartFrame &&
      other.loopEndFrame == loopEndFrame &&
      other.discontinuityCount == discontinuityCount;

  @override
  int get hashCode => Object.hash(
    isPlaying,
    frame,
    sampleRate,
    tempo,
    loopEnabled,
    loopStartFrame,
    loopEndFrame,
    discontinuityCount,
  );

  @override
  String toString() =>
      'TransportSnapshot(playing=$isPlaying, frame=$frame, '
      'sampleRate=$sampleRate, tempo=$tempo, '
      'loop=$loopEnabled[$loopStartFrame..$loopEndFrame))';
}

/// Read-only view of the engine's transport exposed on `ProcessContext.transport`
/// inside `AudioProcessor.process`.
///
/// Updated in place by `AudioEngine` before each audio block with zero heap
/// allocations.
///
/// Timeline-aware processors (such as clip players, automation evaluators,
/// `TransportClock`, or native plug-in wrappers) should iterate over the
/// pre-computed contiguous spans `[0 .. spanCount)`:
/// ```dart
/// final t = context.transport;
/// for (int s = 0; s < t.spanCount; s++) {
///   final offset = t.spanOffset(s);
///   final length = t.spanLength(s);
///   final startFrame = t.spanStartFrame(s);
///   // Render block samples [offset .. offset + length)
///   // at timeline frames [startFrame .. startFrame + length).
/// }
/// ```
/// When [isPlaying] is `false`, [spanCount] is `0` while [frame] retains the
/// stationary playhead position.
abstract interface class TransportView {
  /// Whether the timeline transport is currently rolling.
  ///
  /// Independent of `AudioHost.isPlaying`: the audio graph can be running for
  /// live monitoring or synthesis while the timeline transport is stopped.
  bool get isPlaying;

  /// Exact integer audio frame at sample `0` of the current block.
  ///
  /// May be negative during pre-roll or count-in before frame `0`.
  int get frame;

  /// Current musical [Tempo] (BPM and time signature).
  Tempo get tempo;

  /// Current tempo in quarter-note beats per minute (`tempo.bpm`).
  double get bpm;

  /// Current musical time signature (`tempo.timeSignature`).
  TimeSignature get timeSignature;

  /// Whether half-open looping over `[loopStartFrame, loopEndFrame)` is active.
  bool get loopEnabled;

  /// Inclusive start frame of the active loop range.
  int get loopStartFrame;

  /// Exclusive end frame of the active loop range.
  int get loopEndFrame;

  /// Monotonic counter incremented on `seek()`, `play()` after stop/pause, or
  /// a loop wrap.
  ///
  /// Processors can compare this value in O(1) to detect non-contiguous jumps.
  int get discontinuityCount;

  /// Number of contiguous timeline spans covered by the current block.
  ///
  /// `0` when [isPlaying] is `false`; `1` during normal linear playback;
  /// `>= 2` when a loop boundary wraps inside the current block.
  int get spanCount;

  /// Sample offset within `[0, vectorSize)` where span [index] begins.
  int spanOffset(int index);

  /// Number of contiguous samples in span [index].
  int spanLength(int index);

  /// Exact integer timeline frame at `spanOffset(index)`.
  int spanStartFrame(int index);

  /// Continuous 0-indexed quarter-note beat position at `spanOffset(index)`.
  double spanStartBeat(int index);

  /// Converts an exact timeline audio [frame] to its continuous 0-indexed
  /// quarter-note beat position under the active tempo.
  double beatAtFrame(int frame);
}

/// Static no-op [TransportView] used by standalone `const ProcessContext(...)`
/// instances created outside `AudioEngine`.
class const IdleTransportView({final int sampleRate = 44100})
    implements TransportView {
  @override
  bool get isPlaying => false;

  @override
  int get frame => 0;

  @override
  Tempo get tempo => const Tempo(120.0);

  @override
  double get bpm => 120.0;

  @override
  TimeSignature get timeSignature => (4, 4);

  @override
  bool get loopEnabled => false;

  @override
  int get loopStartFrame => 0;

  @override
  int get loopEndFrame => 0;

  @override
  int get discontinuityCount => 0;

  @override
  int get spanCount => 0;

  @override
  int spanOffset(int index) => throw RangeError.index(index, this, 'index');

  @override
  int spanLength(int index) => throw RangeError.index(index, this, 'index');

  @override
  int spanStartFrame(int index) => throw RangeError.index(index, this, 'index');

  @override
  double spanStartBeat(int index) =>
      throw RangeError.index(index, this, 'index');

  @override
  double beatAtFrame(int frame) => (frame * 120.0) / (60.0 * sampleRate);
}

/// Mutable, zero-allocation [TransportView] owned by `AudioEngine`.
class TransportEngineState({final int sampleRate = 44100})
    implements TransportView {
  bool _isPlaying = false;
  int _frame = 0;
  int _nextFrame = 0;
  Tempo _tempo = const Tempo(120.0);
  bool _loopEnabled = false;
  int _loopStartFrame = 0;
  int _loopEndFrame = 0;
  int _discontinuityCount = 0;
  int _spanCount = 0;

  Int32List _spanOffsets = Int32List(8);
  Int32List _spanLengths = Int32List(8);
  // Fixed-length `List<int>` (rather than `Int64List`) so `package:hum/hum.dart`
  // remains compatible with `dart2js` as well as VM and `dart2wasm`.
  List<int> _spanStartFrames = List<int>.filled(8, 0);

  @override
  bool get isPlaying => _isPlaying;

  @override
  int get frame => _frame;

  @override
  Tempo get tempo => _tempo;

  @override
  double get bpm => _tempo.bpm;

  @override
  TimeSignature get timeSignature => _tempo.timeSignature;

  @override
  bool get loopEnabled => _loopEnabled;

  @override
  int get loopStartFrame => _loopStartFrame;

  @override
  int get loopEndFrame => _loopEndFrame;

  @override
  int get discontinuityCount => _discontinuityCount;

  @override
  int get spanCount => _spanCount;

  @override
  int spanOffset(int index) => _spanOffsets[index];

  @override
  int spanLength(int index) => _spanLengths[index];

  @override
  int spanStartFrame(int index) => _spanStartFrames[index];

  @override
  @pragma('vm:prefer-inline')
  double spanStartBeat(int index) => beatAtFrame(_spanStartFrames[index]);

  @override
  @pragma('vm:prefer-inline')
  double beatAtFrame(int frame) => (frame * _tempo.bpm) / (60.0 * sampleRate);

  /// Starts rolling the transport from the current [frame].
  void play() {
    if (_isPlaying) return;
    _isPlaying = true;
    _discontinuityCount++;
  }

  /// Pauses the transport at the current [frame].
  void pause() {
    if (!_isPlaying) return;
    _isPlaying = false;
  }

  /// Stops the transport and resets [frame] to `0`.
  void stop() {
    if (!_isPlaying && _frame == 0) return;
    _isPlaying = false;
    _frame = 0;
    _nextFrame = 0;
    _spanCount = 0;
    _discontinuityCount++;
  }

  /// Moves the playhead to [frame] (may be negative for pre-roll / count-in).
  void seek(int frame) {
    _frame = frame;
    _nextFrame = frame;
    _discontinuityCount++;
  }

  /// Moves the playhead to [position] at [sampleRate].
  void seekToDuration(Duration position, {required int sampleRate}) {
    seek(((position.inMicroseconds * sampleRate) / 1000000.0).round());
  }

  /// Moves the playhead to 0-indexed quarter-note [beat] using the current
  /// [tempo] and [sampleRate] (negative values allowed for count-in).
  void seekToBeat(double beat, {required int sampleRate}) {
    if (!beat.isFinite) {
      throw ArgumentError.value(beat, 'beat', 'must be finite');
    }
    seek(_tempo.samplesFor(beats: beat, sampleRate: sampleRate));
  }

  /// Moves the playhead to 0-indexed [bar] using the current [tempo] and
  /// [sampleRate] (negative values allowed for count-in).
  void seekToBar(double bar, {required int sampleRate}) {
    if (!bar.isFinite) {
      throw ArgumentError.value(bar, 'bar', 'must be finite');
    }
    seek(_tempo.samplesFor(bars: bar, sampleRate: sampleRate));
  }

  /// Sets both BPM and time signature atomically.
  void setTempo(Tempo tempo) {
    validateTransportTempo(tempo);
    _tempo = tempo;
  }

  /// Sets the tempo in beats per minute while keeping the current
  /// [timeSignature].
  void setBpm(double bpm) {
    validateTransportBpm(bpm);
    _tempo = Tempo(bpm, _tempo.timeSignature);
  }

  /// Sets the musical time signature while keeping the current [bpm].
  void setTimeSignature(TimeSignature timeSignature) {
    validateTransportTimeSignature(timeSignature);
    _tempo = Tempo(_tempo.bpm, timeSignature);
  }

  /// Configures the half-open loop range `[startFrame, endFrame)`.
  void setLoop({
    required int startFrame,
    required int endFrame,
    bool enabled = true,
  }) {
    if (enabled && endFrame <= startFrame) {
      throw ArgumentError(
        'loop endFrame ($endFrame) must be greater than startFrame ($startFrame).',
      );
    }
    _loopStartFrame = startFrame;
    _loopEndFrame = endFrame;
    _loopEnabled = enabled;
  }

  /// Configures the half-open loop range in 0-indexed quarter-note beats using
  /// the current [tempo] and [sampleRate].
  void setLoopBeats({
    required double startBeat,
    required double endBeat,
    required int sampleRate,
    bool enabled = true,
  }) {
    if (!startBeat.isFinite || !endBeat.isFinite) {
      throw ArgumentError('loop beats must be finite');
    }
    if (enabled && endBeat <= startBeat) {
      throw ArgumentError(
        'loop endBeat ($endBeat) must be greater than startBeat ($startBeat).',
      );
    }
    setLoop(
      startFrame: _tempo.samplesFor(beats: startBeat, sampleRate: sampleRate),
      endFrame: _tempo.samplesFor(beats: endBeat, sampleRate: sampleRate),
      enabled: enabled,
    );
  }

  /// Configures the half-open loop range in 0-indexed bars using the current
  /// [tempo] and [sampleRate].
  void setLoopBars({
    required double startBar,
    required double endBar,
    required int sampleRate,
    bool enabled = true,
  }) {
    if (!startBar.isFinite || !endBar.isFinite) {
      throw ArgumentError('loop bars must be finite');
    }
    if (enabled && endBar <= startBar) {
      throw ArgumentError(
        'loop endBar ($endBar) must be greater than startBar ($startBar).',
      );
    }
    setLoop(
      startFrame: _tempo.samplesFor(bars: startBar, sampleRate: sampleRate),
      endFrame: _tempo.samplesFor(bars: endBar, sampleRate: sampleRate),
      enabled: enabled,
    );
  }

  /// Disables looping while preserving the current [frame].
  void clearLoop() {
    _loopEnabled = false;
  }

  void _growSpans(int needed) {
    int newCap = _spanOffsets.length;
    while (newCap < needed) {
      newCap *= 2;
    }
    final newOffsets = Int32List(newCap);
    final newLengths = Int32List(newCap);
    final newStarts = List<int>.filled(newCap, 0);
    for (int i = 0; i < _spanOffsets.length; i++) {
      newOffsets[i] = _spanOffsets[i];
      newLengths[i] = _spanLengths[i];
      newStarts[i] = _spanStartFrames[i];
    }
    _spanOffsets = newOffsets;
    _spanLengths = newLengths;
    _spanStartFrames = newStarts;
  }

  /// Computes contiguous timeline spans for a block of [vectorSize] samples.
  ///
  /// Called by `AudioEngine` immediately before executing graph processors.
  @pragma('vm:prefer-inline')
  void beginBlock(int vectorSize) {
    if (!_isPlaying) {
      _spanCount = 0;
      _nextFrame = _frame;
      return;
    }

    int offset = 0;
    int curFrame = _frame;
    int count = 0;
    final bool hasLoop = _loopEnabled && _loopEndFrame > _loopStartFrame;

    while (offset < vectorSize) {
      final int remaining = vectorSize - offset;
      int spanLen = remaining;
      bool wrapsAfterSpan = false;

      if (hasLoop && curFrame < _loopEndFrame) {
        final int toEnd = _loopEndFrame - curFrame;
        if (toEnd <= remaining) {
          spanLen = toEnd;
          wrapsAfterSpan = true;
        }
      }

      if (count >= _spanOffsets.length) {
        _growSpans(count + 1);
      }
      _spanOffsets[count] = offset;
      _spanLengths[count] = spanLen;
      _spanStartFrames[count] = curFrame;
      count++;

      offset += spanLen;
      if (wrapsAfterSpan) {
        curFrame = _loopStartFrame;
        _discontinuityCount++;
      } else {
        curFrame += spanLen;
      }
    }

    _spanCount = count;
    _nextFrame = curFrame;
  }

  /// Advances [frame] to the end of the block computed by [beginBlock].
  ///
  /// Called by `AudioEngine` immediately after executing graph processors.
  @pragma('vm:prefer-inline')
  void endBlock() {
    if (_isPlaying) {
      _frame = _nextFrame;
    }
  }

  /// Captures an immutable [TransportSnapshot] of the current state.
  TransportSnapshot snapshot() => TransportSnapshot(
    isPlaying: _isPlaying,
    frame: _frame,
    sampleRate: sampleRate,
    tempo: _tempo,
    loopEnabled: _loopEnabled,
    loopStartFrame: _loopStartFrame,
    loopEndFrame: _loopEndFrame,
    discontinuityCount: _discontinuityCount,
  );
}

/// Host-side controller for the engine's timeline transport, exposed via
/// `AudioHost.transport` and `HumAudioSession.transport`.
///
/// Transport is opt-in: if you never call [play], [seek], or other mutators,
/// the engine incurs zero transport overhead.
abstract class TransportController {
  /// Broadcast stream of [TransportSnapshot]s emitted immediately on state
  /// changes and throttled at the host's `telemetryInterval` while playing.
  Stream<TransportSnapshot> get state;

  /// Most recently known [TransportSnapshot].
  TransportSnapshot get latestState;

  /// Starts rolling the timeline transport from its current frame.
  void play();

  /// Pauses the timeline transport at its current frame.
  void pause();

  /// Stops the timeline transport and resets its frame to `0`.
  void stop();

  /// Seeks the playhead to exact integer [frame] (negative values allowed for
  /// pre-roll / count-in).
  void seek(int frame);

  /// Seeks the playhead to wall-clock [position] (negative durations allowed
  /// for pre-roll / count-in).
  void seekToDuration(Duration position);

  /// Seeks the playhead to 0-indexed quarter-note [beat] using the engine's
  /// active [Tempo] (negative values allowed for count-in).
  void seekToBeat(double beat);

  /// Seeks the playhead to 0-indexed [bar] using the engine's active [Tempo]
  /// (negative values allowed for count-in).
  void seekToBar(double bar);

  /// Updates both BPM and time signature atomically.
  void setTempo(Tempo tempo);

  /// Updates the tempo in quarter-note beats per minute while keeping the
  /// current time signature.
  void setBpm(double bpm);

  /// Updates the musical time signature while keeping the current BPM.
  void setTimeSignature(TimeSignature timeSignature);

  /// Configures half-open looping over `[startFrame, endFrame)`.
  void setLoop({
    required int startFrame,
    required int endFrame,
    bool enabled = true,
  });

  /// Configures half-open looping over 0-indexed quarter-note beats
  /// `[startBeat, endBeat)` using the engine's active [Tempo].
  void setLoopBeats({
    required double startBeat,
    required double endBeat,
    bool enabled = true,
  });

  /// Configures half-open looping over 0-indexed bars `[startBar, endBar)` using
  /// the engine's active [Tempo].
  void setLoopBars({
    required double startBar,
    required double endBar,
    bool enabled = true,
  });

  /// Disables looping while keeping the current playhead position.
  void clearLoop();
}
