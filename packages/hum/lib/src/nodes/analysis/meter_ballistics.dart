import 'dart:math' as math;

import '../../music/decibels.dart';
import 'meter.dart';

/// Ballistics and scaling configuration for [MeterBallistics].
class const MeterBallisticsConfig({
  /// Lower display floor in dBFS (values at or below this map to `0.0`).
  final double minDb = -60.0,

  /// Upper display ceiling in dBFS (values at or above this map to `1.0`).
  final double maxDb = 0.0,

  /// Linear release rate for the peak bar, in decibels per second.
  final double peakDecayDbPerSec = 24.0,

  /// Exponential attack time constant for the RMS bar, in seconds.
  final double rmsAttackSeconds = 0.05,

  /// Exponential release time constant for the RMS bar, in seconds.
  final double rmsReleaseSeconds = 0.25,

  /// How long the peak-hold marker remains frozen before falling, in seconds.
  final double peakHoldSeconds = 1.5,

  /// Linear falloff rate for the peak-hold marker after [peakHoldSeconds],
  /// in decibels per second.
  final double peakHoldDecayDbPerSec = 18.0,

  /// Linear amplitude threshold at or above which a channel latches as clipped.
  final double clipThreshold = 1.0,
}) {
  /// Returns a copy of this configuration with the given fields overridden.
  MeterBallisticsConfig copyWith({
    double? minDb,
    double? maxDb,
    double? peakDecayDbPerSec,
    double? rmsAttackSeconds,
    double? rmsReleaseSeconds,
    double? peakHoldSeconds,
    double? peakHoldDecayDbPerSec,
    double? clipThreshold,
  }) => MeterBallisticsConfig(
    minDb: minDb ?? this.minDb,
    maxDb: maxDb ?? this.maxDb,
    peakDecayDbPerSec: peakDecayDbPerSec ?? this.peakDecayDbPerSec,
    rmsAttackSeconds: rmsAttackSeconds ?? this.rmsAttackSeconds,
    rmsReleaseSeconds: rmsReleaseSeconds ?? this.rmsReleaseSeconds,
    peakHoldSeconds: peakHoldSeconds ?? this.peakHoldSeconds,
    peakHoldDecayDbPerSec: peakHoldDecayDbPerSec ?? this.peakHoldDecayDbPerSec,
    clipThreshold: clipThreshold ?? this.clipThreshold,
  );

  @override
  bool operator ==(Object other) =>
      other is MeterBallisticsConfig &&
      other.minDb == minDb &&
      other.maxDb == maxDb &&
      other.peakDecayDbPerSec == peakDecayDbPerSec &&
      other.rmsAttackSeconds == rmsAttackSeconds &&
      other.rmsReleaseSeconds == rmsReleaseSeconds &&
      other.peakHoldSeconds == peakHoldSeconds &&
      other.peakHoldDecayDbPerSec == peakHoldDecayDbPerSec &&
      other.clipThreshold == clipThreshold;

  @override
  int get hashCode => Object.hash(
    minDb,
    maxDb,
    peakDecayDbPerSec,
    rmsAttackSeconds,
    rmsReleaseSeconds,
    peakHoldSeconds,
    peakHoldDecayDbPerSec,
    clipThreshold,
  );
}

/// Smoothed per-channel display state maintained by [MeterBallistics].
class ChannelMeterState({required double minDb}) {
  static const double _settleEpsilonDb = 0.05;

  double _peakDb = minDb;
  double _rmsDb = minDb;
  double _peakHoldDb = minDb;
  double _holdTimer = 0.0;
  bool _clipped = false;
  ChannelLevel? _pending;

  /// Smoothed peak level in dBFS.
  double get peakDb => _peakDb;

  /// Smoothed RMS level in dBFS.
  double get rmsDb => _rmsDb;

  /// Held peak level in dBFS.
  double get peakHoldDb => _peakHoldDb;

  /// Whether this channel has latched a clip since the last reset.
  bool get clipped => _clipped;

  void _ingest(ChannelLevel raw, double clipThreshold) {
    final prev = _pending;
    _pending = prev == null
        ? raw
        : ChannelLevel(peak: math.max(prev.peak, raw.peak), rms: raw.rms);
    if (raw.peak >= clipThreshold) _clipped = true;
  }

  bool _tick(MeterBallisticsConfig config, double dt) {
    final minDb = config.minDb;
    final pending = _pending;
    _pending = null;

    final incomingPeakDb = pending == null
        ? minDb
        : _linearToDb(pending.peak, minDb);
    final incomingRmsDb = pending == null
        ? minDb
        : _linearToDb(pending.rms, minDb);

    // Peak: instant attack, linear dB/s release.
    _peakDb = math.max(
      incomingPeakDb,
      math.max(minDb, _peakDb - config.peakDecayDbPerSec * dt),
    );

    // RMS: exponential attack / release in dB domain.
    final tau = incomingRmsDb >= _rmsDb
        ? config.rmsAttackSeconds
        : config.rmsReleaseSeconds;
    _rmsDb = _smoothApproach(_rmsDb, incomingRmsDb, tau, dt);
    if (incomingRmsDb <= minDb && _rmsDb < minDb + _settleEpsilonDb) {
      _rmsDb = minDb;
    }

    // Peak hold: latch on new high, hold, then fall linearly.
    if (_peakDb >= _peakHoldDb && _peakDb > minDb) {
      _peakHoldDb = _peakDb;
      _holdTimer = config.peakHoldSeconds;
    } else if (_holdTimer > 0.0) {
      _holdTimer = math.max(0.0, _holdTimer - dt);
    } else if (_peakHoldDb > minDb) {
      _peakHoldDb = math.max(
        minDb,
        _peakHoldDb - config.peakHoldDecayDbPerSec * dt,
      );
    }

    return _peakDb > minDb ||
        _rmsDb > minDb ||
        _peakHoldDb > minDb ||
        _holdTimer > 0.0;
  }

  void _setImmediate(ChannelLevel raw, MeterBallisticsConfig config) {
    final minDb = config.minDb;
    _peakDb = _linearToDb(raw.peak, minDb);
    _rmsDb = _linearToDb(raw.rms, minDb);
    _peakHoldDb = _peakDb;
    _holdTimer = _peakDb > minDb ? config.peakHoldSeconds : 0.0;
    _clipped = raw.peak >= config.clipThreshold;
    _pending = null;
  }

  void _clampFloor(double minDb) {
    _peakDb = math.max(_peakDb, minDb);
    _rmsDb = math.max(_rmsDb, minDb);
    _peakHoldDb = math.max(_peakHoldDb, minDb);
  }

  void _clearClip() => _clipped = false;

  void _reset(double minDb) {
    _peakDb = minDb;
    _rmsDb = minDb;
    _peakHoldDb = minDb;
    _holdTimer = 0.0;
    _clipped = false;
    _pending = null;
  }

  static double _linearToDb(double linear, double minDb) =>
      linear <= 0.0 ? minDb : math.max(minDb, gainToDb(linear, minDb: minDb));

  static double _smoothApproach(
    double current,
    double target,
    double timeConstant,
    double dt,
  ) {
    if (dt <= 0.0) return current;
    if (timeConstant <= 0.0) return target;
    return current + (target - current) * (1.0 - math.exp(-dt / timeConstant));
  }
}

/// Headless, UI-agnostic ballistics processor for [MeterReading] telemetry.
///
/// Accumulates raw per-window peak/RMS readings (preserving transients even
/// when multiple telemetry packets arrive between display frames) and advances
/// frame-rate-independent decay, RMS smoothing, peak-hold, and clip latching
/// on each [tick].
///
/// Shared across Flutter widgets, terminal UIs, and custom hosts.
class MeterBallistics({
  MeterBallisticsConfig config = const MeterBallisticsConfig(),
  int initialChannels = 0,
}) {
  static const double _maxDtSeconds = 0.1;

  MeterBallisticsConfig _config = config;
  final List<ChannelMeterState> _channels = [
    for (int i = 0; i < initialChannels; i++)
      ChannelMeterState(minDb: config.minDb),
  ];

  /// Active ballistics configuration.
  MeterBallisticsConfig get config => _config;

  /// Updates the active ballistics configuration.
  set config(MeterBallisticsConfig value) {
    if (_config == value) return;
    _config = value;
    for (final ch in _channels) {
      ch._clampFloor(_config.minDb);
    }
  }

  /// Current per-channel smoothed meter states.
  List<ChannelMeterState> get channels => _channels;

  /// Number of channels currently tracked.
  int get channelCount => _channels.length;

  /// Whether any tracked channel has latched a clip.
  bool get clipped => _channels.any((ch) => ch.clipped);

  /// Maps a level in dBFS to a normalised `0.0..1.0` range using
  /// [MeterBallisticsConfig.minDb] and [MeterBallisticsConfig.maxDb].
  double normaliseDb(double db) {
    final span = _config.maxDb - _config.minDb;
    return span <= 0.0 ? 0.0 : ((db - _config.minDb) / span).clamp(0.0, 1.0);
  }

  /// Ingests a raw [MeterReading] emitted from [Meter] telemetry.
  ///
  /// Multiple calls before the next [tick] preserve the maximum peak and clip
  /// state so short transients are never lost.
  void ingest(MeterReading reading) {
    final count = reading.channels.length;
    if (count == 0) return;
    _resize(count);

    for (int i = 0; i < count; i++) {
      _channels[i]._ingest(reading.channels[i], _config.clipThreshold);
    }
  }

  /// Advances ballistics by [dtSeconds] and returns `true` if any channel is
  /// still active/decaying, or `false` once all channels have settled at
  /// [MeterBallisticsConfig.minDb].
  bool tick(double dtSeconds) {
    final dt = dtSeconds.clamp(0.0, _maxDtSeconds);
    bool active = false;
    for (final ch in _channels) {
      if (ch._tick(_config, dt)) active = true;
    }
    return active;
  }

  /// Immediately sets all channels to [reading] without smoothing or decay.
  ///
  /// Useful for static snapshots, widget previews, and controlled views.
  void setImmediate(MeterReading reading) {
    final count = reading.channels.length;
    if (count == 0) return;
    _resize(count);

    for (int i = 0; i < count; i++) {
      _channels[i]._setImmediate(reading.channels[i], _config);
    }
  }

  /// Clears latched clip indicators on all channels.
  void clearClip() {
    for (final ch in _channels) {
      ch._clearClip();
    }
  }

  /// Resets all channels to [MeterBallisticsConfig.minDb] and clears clip
  /// indicators.
  void reset() {
    for (final ch in _channels) {
      ch._reset(_config.minDb);
    }
  }

  void _resize(int count) {
    if (_channels.length > count) {
      _channels.length = count;
    } else {
      for (int i = _channels.length; i < count; i++) {
        _channels.add(ChannelMeterState(minDb: _config.minDb));
      }
    }
  }
}
