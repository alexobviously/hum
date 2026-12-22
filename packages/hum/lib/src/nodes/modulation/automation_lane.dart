import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Interpolation shape used between an [AutomationPoint] and the next point.
enum AutomationCurve {
  /// Step / sample-and-hold: holds this point's value until the next point.
  hold,

  /// Linear ramp (or continuous curved bend when [AutomationPoint.tension]
  /// is non-zero).
  linear,

  /// Cubic Hermite S-curve (`3t^2 - 2t^3`) with zero slope at both endpoints.
  smoothstep,

  /// Quadratic ease-in (`t^2`), starting slowly and accelerating.
  easeIn,

  /// Quadratic ease-out (`1 - (1 - t)^2`), starting quickly and decelerating.
  easeOut,
}

/// A single breakpoint on an [AutomationLane] timeline.
///
/// [beat] is expressed in 0-indexed quarter-note beats (matching
/// `TransportView.beatAtFrame` and standard DAW PPQ coordinates).
/// [curve] and [tension] govern the segment leaving this point toward the
/// following point.
class const AutomationPoint({
  required final double beat,
  required final double value,
  final AutomationCurve curve = .linear,

  /// Continuous curve bend in `[-1.0, 1.0]` applied when [curve] is
  /// [AutomationCurve.linear]: `0.0` is linear, positive values bow upward
  /// (fast initial rise / logarithmic), negative values bow downward
  /// (slow initial rise / exponential).
  final double tension = 0.0,
}) {
  /// Convenience constructor that's a bit more concise.
  const new pt(
    double beat,
    double value, {
    AutomationCurve curve = .linear,
    double tension = 0.0,
  }) : this(beat: beat, value: value, curve: curve, tension: tension);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AutomationPoint &&
          beat == other.beat &&
          value == other.value &&
          curve == other.curve &&
          tension == other.tension;

  @override
  int get hashCode => Object.hash(beat, value, curve, tension);

  @override
  String toString() =>
      'AutomationPoint(beat: $beat, value: $value, curve: ${curve.name}'
      '${tension != 0.0 ? ', tension: $tension' : ''})';
}

/// Pre-sorted, precomputed parameter update payload for [AutomationLane].
///
/// Built on the main isolate so `AutomationLaneProcessor.update` on the audio
/// thread performs zero sorting, clamping, or allocations. Also exposes
/// [sampleAt] and [sampleRange] so UI widgets (such as Flutter `CustomPainter`s)
/// can render the exact same curve evaluated by the audio thread.
class const AutomationLaneParams({
  required final Float64List beats,
  required final Float64List values,
  required final Int8List curves,
  required final Float64List bendB,
  required final double defaultValue,
  required final bool hasLoop,
  required final double loopStart,
  required final double loopLen,
}) {
  /// Evaluates the curve at [rawBeat] (quarter-note beats), applying local
  /// looping if configured.
  double sampleAt(double rawBeat) {
    final int count = beats.length;
    if (count == 0) return defaultValue;

    double beat = rawBeat;
    if (hasLoop && beat >= loopStart) {
      final double rel = beat - loopStart;
      beat = loopStart + (rel - (rel / loopLen).toInt() * loopLen);
    }

    if (beat < beats[0]) return values[0];
    final int last = count - 1;
    if (beat >= beats[last]) return values[last];

    int lo = 0;
    int hi = last;
    while (lo < hi) {
      final int mid = (lo + hi + 1) >> 1;
      if (beats[mid] <= beat) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }

    final int curve = curves[lo];
    if (curve == 0) return values[lo];

    final double b0 = beats[lo];
    final double span = beats[lo + 1] - b0;
    if (span <= 0.0) return values[lo];

    final double t = ((beat - b0) / span).fastClamp(0.0, 1.0);
    final double v0 = values[lo];
    final double dv = values[lo + 1] - v0;

    if (curve == 1) {
      final double b = bendB[lo];
      return b == 1.0 ? v0 + dv * t : v0 + dv * (t / (t + (1.0 - t) * b));
    }
    if (curve == 2) return v0 + dv * (t * t * (3.0 - 2.0 * t));
    if (curve == 3) return v0 + dv * (t * t);
    final double inv = 1.0 - t;
    return v0 + dv * (1.0 - inv * inv);
  }

  /// Samples [count] evenly spaced values across `[startBeat, endBeat]`
  /// (inclusive when `count > 1`) into a new [Float32List].
  Float32List sampleRange({
    required double startBeat,
    required double endBeat,
    required int count,
  }) {
    if (count < 0) {
      throw ArgumentError.value(count, 'count', 'must be non-negative');
    }
    final Float32List out = Float32List(count);
    if (count == 0) return out;
    if (count == 1) {
      out[0] = sampleAt(startBeat);
      return out;
    }
    final double step = (endBeat - startBeat) / (count - 1);
    for (int i = 0; i < count; i++) {
      out[i] = sampleAt(startBeat + i * step);
    }
    return out;
  }
}

/// A sample-accurate breakpoint automation curve node outputting a single
/// audio-rate [Outlet] suitable for any `ControlParam<double>.signal(...)`.
///
/// By default, evaluates against `ProcessContext.transport` in quarter-note
/// beats (`TransportView.beatAtFrame`), handling mid-block loop wraps, seeks,
/// and stationary playhead scrubbing automatically.
///
/// Optionally accepts:
/// - [loopStartBeat] / [loopEndBeat] (or [loopBeats] shorthand for
///   `[0, loopBeats)`) to wrap beats modulo a local loop region — enabling
///   polymetric curves (e.g. a 3-beat filter wobble over 4/4) or intro-plus-loop
///   shapes independent of the global transport loop.
/// - [position]: an optional audio-rate beat position [Outlet]. When connected,
///   samples the curve at the incoming signal value instead of the transport,
///   turning [AutomationLane] into a custom drawable LFO or waveshaper.
///
/// ```dart
/// final cutoff = AutomationLane(
///   points: const [
///     .pt(0, 200, curve: .easeIn),
///     .pt(8, 4000),
///     .pt(16, 200),
///   ],
///   loopEndBeat: 16,
/// );
/// final filter = SvfFilter(input: osc.outlet, cutoff: .signal(cutoff.outlet));
/// ```
class AutomationLane({
  List<AutomationPoint> points = const [],
  final double defaultValue = 0.0,
  final double? loopStartBeat,
  final double? loopEndBeat,
  final Outlet? position,
}) extends AudioNode<AutomationLaneProcessor> with MonoOut {
  /// Immutable snapshot of the breakpoints captured at node construction so
  /// mutating a caller-owned list cannot break `diffGraph` equality checks.
  final List<AutomationPoint> points = List<AutomationPoint>.unmodifiable(
    points,
  );

  /// Shorthand for an [AutomationLane] looping over `[0.0, loopBeats)`.
  factory looping({
    required List<AutomationPoint> points,
    required double loopBeats,
    double defaultValue = 0.0,
    Outlet? position,
  }) => AutomationLane(
    points: points,
    defaultValue: defaultValue,
    loopStartBeat: 0.0,
    loopEndBeat: loopBeats,
    position: position,
  );

  @override
  late final List<Inlet> inlets = position == null
      ? const []
      : [Inlet(node: this, index: 0, source: position)];

  @override
  late final List<Outlet> outlets = [Outlet(node: this, index: 0)];

  /// Audio-rate evaluated automation signal.
  @override
  Outlet get outlet => outlets[0];

  /// Evaluates this lane's curve at [beat] (quarter-note beats).
  ///
  /// For sampling many points (e.g. inside a Flutter `CustomPainter`), prefer
  /// [sampleRange] or caching `final p = lane.params` and calling `p.sampleAt`.
  double sampleAt(double beat) => params.sampleAt(beat);

  /// Samples [count] evenly spaced values across `[startBeat, endBeat]`
  /// (inclusive when `count > 1`) using the exact curve evaluated on the audio
  /// thread.
  Float32List sampleRange({
    required double startBeat,
    required double endBeat,
    required int count,
  }) => params.sampleRange(
    startBeat: startBeat,
    endBeat: endBeat,
    count: count,
  );

  @override
  AutomationLaneProcessor createProcessor() => AutomationLaneProcessor(
    initialParams: params,
    hasPositionInlet: position != null,
  );

  @override
  AutomationLaneParams get params {
    // Build all this stuff here so the audio thread doesn't
    // have to deal with it.
    final double safeDefault = defaultValue.isFinite ? defaultValue : 0.0;
    final double? loopEnd = loopEndBeat;
    final double loopStart = loopStartBeat ?? 0.0;
    final bool hasLoop =
        loopEnd != null &&
        loopEnd.isFinite &&
        loopStart.isFinite &&
        loopEnd > loopStart;
    final double loopLen = hasLoop ? loopEnd - loopStart : 0.0;

    final int n = points.length;
    if (n == 0) {
      return AutomationLaneParams(
        beats: Float64List(0),
        values: Float64List(0),
        curves: Int8List(0),
        bendB: Float64List(0),
        defaultValue: safeDefault,
        hasLoop: hasLoop,
        loopStart: hasLoop ? loopStart : 0.0,
        loopLen: loopLen,
      );
    }

    // Stably sort by ascending beat (tie-breaking by original index so vertical
    // jumps at identical timestamps keep their order even for >32 points).
    final List<int> order = List<int>.generate(n, (i) => i, growable: false)
      ..sort((i, j) {
        final int cmp = points[i].beat.compareTo(points[j].beat);
        return cmp != 0 ? cmp : i.compareTo(j);
      });

    final Float64List beats = Float64List(n);
    final Float64List values = Float64List(n);
    final Int8List curves = Int8List(n);
    final Float64List bendB = Float64List(n);

    for (int i = 0; i < n; i++) {
      final AutomationPoint pt = points[order[i]];
      beats[i] = pt.beat;
      values[i] = pt.value;
      curves[i] = pt.curve.index;
      final double clamped = pt.tension.fastClamp(-0.99, 0.99);
      bendB[i] = clamped == 0.0 ? 1.0 : (1.0 - clamped) / (1.0 + clamped);
    }

    return AutomationLaneParams(
      beats: beats,
      values: values,
      curves: curves,
      bendB: bendB,
      defaultValue: safeDefault,
      hasLoop: hasLoop,
      loopStart: hasLoop ? loopStart : 0.0,
      loopLen: loopLen,
    );
  }

  @override
  List<AudioNodeError> get errors {
    final List<AudioNodeError> list = [];
    if (!defaultValue.isFinite) {
      list.add(
        const AudioNodeParamError(
          param: 'defaultValue',
          error: 'must be finite',
        ),
      );
    }
    if (loopStartBeat != null && !loopStartBeat!.isFinite) {
      list.add(
        const AudioNodeParamError(
          param: 'loopStartBeat',
          error: 'must be finite',
        ),
      );
    }
    if (loopEndBeat != null) {
      final double start = loopStartBeat ?? 0.0;
      if (!loopEndBeat!.isFinite || loopEndBeat! <= start) {
        list.add(
          AudioNodeParamError(
            param: 'loopEndBeat',
            error: 'must be finite and greater than loopStartBeat ($start)',
          ),
        );
      }
    }
    for (int i = 0; i < points.length; i++) {
      final AutomationPoint p = points[i];
      if (!p.beat.isFinite || !p.value.isFinite) {
        list.add(
          AudioNodeParamError(
            param: 'points[$i]',
            error: 'beat and value must be finite',
          ),
        );
      }
      if (!p.tension.isFinite || p.tension < -1.0 || p.tension > 1.0) {
        list.add(
          AudioNodeParamError(
            param: 'points[$i].tension',
            error: 'must be in [-1.0, 1.0]',
          ),
        );
      }
    }
    return list;
  }

  @override
  List<Object?> get fixedProps => [position != null];

  @override
  List<Object?> get dynamicProps => [
    points,
    defaultValue,
    loopStartBeat,
    loopEndBeat,
  ];
}

/// Real-time zero-allocation processor for [AutomationLane].
class AutomationLaneProcessor({
  required AutomationLaneParams initialParams,
  required final bool hasPositionInlet,
}) implements AudioProcessor {
  // Pre-sorted, precomputed typed arrays received from AutomationLane.params.
  Float64List _beats = initialParams.beats;
  Float64List _values = initialParams.values;
  Int8List _curves = initialParams.curves;
  Float64List _bendB = initialParams.bendB;
  int _count = initialParams.beats.length;

  double _defaultValue = initialParams.defaultValue;
  bool _hasLoop = initialParams.hasLoop;
  double _loopStart = initialParams.loopStart;
  double _loopLen = initialParams.loopLen;

  int _segmentIdx = 0;
  int _lastDiscontinuity = -1;

  @override
  void update(Object params) {
    // Note: all this stuff is already sorted and prepared by the node.
    if (params case final AutomationLaneParams p) {
      _beats = p.beats;
      _values = p.values;
      _curves = p.curves;
      _bendB = p.bendB;
      _count = p.beats.length;
      _defaultValue = p.defaultValue;
      _hasLoop = p.hasLoop;
      _loopStart = p.loopStart;
      _loopLen = p.loopLen;
      _segmentIdx = 0;
      _lastDiscontinuity = -1;
    }
  }

  /// Binary-searches the last index `k` with `_beats[k] <= beat`, or `-1` if
  /// `beat < _beats[0]`.
  int _findSegment(double beat) {
    if (beat < _beats[0]) return -1;
    final int last = _count - 1;
    if (beat >= _beats[last]) return last;

    int lo = 0;
    int hi = last;
    while (lo < hi) {
      final int mid = (lo + hi + 1) >> 1;
      if (_beats[mid] <= beat) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  void _evalSpan(
    Float32List out,
    int offset,
    int length,
    double startBeat,
    double beatsPerSample,
  ) {
    final Float64List beats = _beats;
    final Float64List values = _values;
    final Int8List curves = _curves;
    final Float64List bendB = _bendB;
    final int last = _count - 1;
    final bool hasLoop = _hasLoop;
    final double loopStart = _loopStart;
    final double loopLen = _loopLen;
    final double firstBeat = beats[0];
    final double lastBeat = beats[last];
    final double firstVal = values[0];
    final double lastVal = values[last];
    int idx = _segmentIdx;

    for (int i = 0; i < length; i++) {
      double beat = startBeat + i * beatsPerSample;
      if (hasLoop && beat >= loopStart) {
        final double rel = beat - loopStart;
        beat = loopStart + (rel - (rel / loopLen).toInt() * loopLen);
      }

      if (beat < firstBeat) {
        idx = -1;
        out[offset + i] = firstVal;
        continue;
      }
      if (beat >= lastBeat) {
        idx = last;
        out[offset + i] = lastVal;
        continue;
      }

      if (idx < 0 || idx > last || beat < beats[idx]) {
        idx = _findSegment(beat);
      } else {
        while (idx < last && beats[idx + 1] <= beat) {
          idx++;
        }
      }

      final int curve = curves[idx];
      if (curve == 0) {
        out[offset + i] = values[idx];
        continue;
      }

      final double b0 = beats[idx];
      final double span = beats[idx + 1] - b0;
      if (span <= 0.0) {
        out[offset + i] = values[idx];
        continue;
      }

      double t = (beat - b0) / span;
      if (t < 0.0) t = 0.0;
      if (t > 1.0) t = 1.0;

      final double v0 = values[idx];
      final double dv = values[idx + 1] - v0;

      if (curve == 1) {
        final double b = bendB[idx];
        out[offset + i] = b == 1.0
            ? v0 + dv * t
            : v0 + dv * (t / (t + (1.0 - t) * b));
      } else if (curve == 2) {
        out[offset + i] = v0 + dv * (t * t * (3.0 - 2.0 * t));
      } else if (curve == 3) {
        out[offset + i] = v0 + dv * (t * t);
      } else {
        final double inv = 1.0 - t;
        out[offset + i] = v0 + dv * (1.0 - inv * inv);
      }
    }
    _segmentIdx = idx;
  }

  void _evalPositionBuffer(Float32List posIn, Float32List out, int size) {
    final Float64List beats = _beats;
    final Float64List values = _values;
    final Int8List curves = _curves;
    final Float64List bendB = _bendB;
    final int last = _count - 1;
    final bool hasLoop = _hasLoop;
    final double loopStart = _loopStart;
    final double loopLen = _loopLen;
    final double firstBeat = beats[0];
    final double lastBeat = beats[last];
    final double firstVal = values[0];
    final double lastVal = values[last];
    int idx = _segmentIdx;

    for (int i = 0; i < size; i++) {
      double beat = posIn[i];
      if (hasLoop && beat >= loopStart) {
        final double rel = beat - loopStart;
        beat = loopStart + (rel - (rel / loopLen).toInt() * loopLen);
      }

      if (beat < firstBeat) {
        idx = -1;
        out[i] = firstVal;
        continue;
      }
      if (beat >= lastBeat) {
        idx = last;
        out[i] = lastVal;
        continue;
      }

      if (idx < 0 || idx > last || beat < beats[idx]) {
        idx = _findSegment(beat);
      } else {
        while (idx < last && beats[idx + 1] <= beat) {
          idx++;
        }
      }

      final int curve = curves[idx];
      if (curve == 0) {
        out[i] = values[idx];
        continue;
      }

      final double b0 = beats[idx];
      final double span = beats[idx + 1] - b0;
      if (span <= 0.0) {
        out[i] = values[idx];
        continue;
      }

      double t = (beat - b0) / span;
      if (t < 0.0) t = 0.0;
      if (t > 1.0) t = 1.0;

      final double v0 = values[idx];
      final double dv = values[idx + 1] - v0;

      if (curve == 1) {
        final double b = bendB[idx];
        out[i] = b == 1.0 ? v0 + dv * t : v0 + dv * (t / (t + (1.0 - t) * b));
      } else if (curve == 2) {
        out[i] = v0 + dv * (t * t * (3.0 - 2.0 * t));
      } else if (curve == 3) {
        out[i] = v0 + dv * (t * t);
      } else {
        final double inv = 1.0 - t;
        out[i] = v0 + dv * (1.0 - inv * inv);
      }
    }
    _segmentIdx = idx;
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final int size = context.vectorSize;
    final Float32List out = outputs[0];

    if (_count == 0) {
      out.fillRange(0, size, _defaultValue);
      return;
    }

    // External position inlet mode (custom drawable LFO / waveshaper).
    if (hasPositionInlet) {
      _evalPositionBuffer(inputs[0], out, size);
      return;
    }

    final TransportView t = context.transport;

    // Stationary playhead: evaluate at current frame so DAW scrubbing works.
    if (!t.isPlaying) {
      _segmentIdx = -2;
      _lastDiscontinuity = t.discontinuityCount;
      _evalSpan(out, 0, 1, t.beatAtFrame(t.frame), 0.0);
      out.fillRange(1, size, out[0]);
      return;
    }

    final int spanCount = t.spanCount;
    final int wrapsInBlock = spanCount > 1 ? spanCount - 1 : 0;
    final int startDiscontinuity = t.discontinuityCount - wrapsInBlock;
    if (startDiscontinuity != _lastDiscontinuity) {
      _segmentIdx = -2; // Force re-sync on seek/start.
    }
    _lastDiscontinuity = t.discontinuityCount;

    final double beatsPerSample = t.bpm / (60.0 * context.sampleRate);

    for (int s = 0; s < spanCount; s++) {
      final int offset = t.spanOffset(s);
      final int length = t.spanLength(s);
      final double startBeat = t.spanStartBeat(s);
      if (s > 0) {
        _segmentIdx = -2; // Force re-sync after mid-block loop wrap.
      }
      _evalSpan(out, offset, length, startBeat, beatsPerSample);
    }
  }
}
