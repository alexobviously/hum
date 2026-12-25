import 'dart:math' as math;
import 'dart:typed_data';

import '../../music/decibels.dart';
import 'spectrum_analyser.dart';

/// Ballistics, scaling, and log-frequency binning configuration for
/// [SpectrumBallistics].
class const SpectrumBallisticsConfig({
  /// Number of logarithmically spaced display bands (`>= 1`).
  final int bandCount = 32,

  /// Lower frequency bound in Hz (`> 0`).
  final double minFrequency = 20.0,

  /// Upper frequency bound in Hz (clamped to Nyquist at runtime).
  final double maxFrequency = 20000.0,

  /// Lower display floor in dBFS (values at or below this map to `0.0`).
  final double minDb = -72.0,

  /// Upper display ceiling in dBFS (values at or above this map to `1.0`).
  final double maxDb = 0.0,

  /// Optional spectral tilt in dB per octave, anchored at 1 kHz.
  ///
  /// `0.0` displays a flat frequency response; values around `3.0`–`4.5`
  /// tilt the spectrum upward so pink noise appears roughly flat.
  final double tiltDbPerOctave = 0.0,

  /// Exponential attack time constant in seconds (`0.0` for instant attack).
  final double attackSeconds = 0.02,

  /// Linear release rate in decibels per second.
  final double releaseDbPerSec = 36.0,

  /// How long peak-hold markers remain frozen before falling, in seconds.
  final double peakHoldSeconds = 1.0,

  /// Linear falloff rate for peak-hold markers after [peakHoldSeconds],
  /// in decibels per second.
  final double peakHoldDecayDbPerSec = 24.0,
}) {
  /// Returns a copy of this configuration with the given fields overridden.
  SpectrumBallisticsConfig copyWith({
    int? bandCount,
    double? minFrequency,
    double? maxFrequency,
    double? minDb,
    double? maxDb,
    double? tiltDbPerOctave,
    double? attackSeconds,
    double? releaseDbPerSec,
    double? peakHoldSeconds,
    double? peakHoldDecayDbPerSec,
  }) => SpectrumBallisticsConfig(
    bandCount: bandCount ?? this.bandCount,
    minFrequency: minFrequency ?? this.minFrequency,
    maxFrequency: maxFrequency ?? this.maxFrequency,
    minDb: minDb ?? this.minDb,
    maxDb: maxDb ?? this.maxDb,
    tiltDbPerOctave: tiltDbPerOctave ?? this.tiltDbPerOctave,
    attackSeconds: attackSeconds ?? this.attackSeconds,
    releaseDbPerSec: releaseDbPerSec ?? this.releaseDbPerSec,
    peakHoldSeconds: peakHoldSeconds ?? this.peakHoldSeconds,
    peakHoldDecayDbPerSec: peakHoldDecayDbPerSec ?? this.peakHoldDecayDbPerSec,
  );

  @override
  bool operator ==(Object other) =>
      other is SpectrumBallisticsConfig &&
      other.bandCount == bandCount &&
      other.minFrequency == minFrequency &&
      other.maxFrequency == maxFrequency &&
      other.minDb == minDb &&
      other.maxDb == maxDb &&
      other.tiltDbPerOctave == tiltDbPerOctave &&
      other.attackSeconds == attackSeconds &&
      other.releaseDbPerSec == releaseDbPerSec &&
      other.peakHoldSeconds == peakHoldSeconds &&
      other.peakHoldDecayDbPerSec == peakHoldDecayDbPerSec;

  @override
  int get hashCode => Object.hash(
    bandCount,
    minFrequency,
    maxFrequency,
    minDb,
    maxDb,
    tiltDbPerOctave,
    attackSeconds,
    releaseDbPerSec,
    peakHoldSeconds,
    peakHoldDecayDbPerSec,
  );
}

/// Headless, UI-agnostic log-frequency band mapper and ballistics processor
/// for [SpectrumReading] telemetry.
///
/// Maps linear FFT magnitude bins into logarithmically spaced display bands,
/// preserves transient peaks across multiple [ingest] calls between display
/// frames, and advances frame-rate-independent attack, decay, and peak-hold
/// on each [tick].
///
/// Shared across Flutter widgets (`TelemetryCanvas`), terminal visualisers,
/// and custom hosts.
class SpectrumBallistics({
  SpectrumBallisticsConfig config = const SpectrumBallisticsConfig(),
}) {
  static const double _maxDtSeconds = 0.1;
  static const double _settleEpsilonDb = 0.05;
  static const double _tiltAnchorHz = 1000.0;

  SpectrumBallisticsConfig _config = _validateConfig(config);

  late Float64List _levelsDb;
  late Float64List _levels;
  late Float64List _peakHoldDb;
  late Float64List _peakHold;
  late Float64List _holdTimers;
  late Float64List _pendingDb;
  bool _hasPending = false;

  // Cached log-frequency band -> FFT bin mapping.
  int _cachedSampleRate = 0;
  int _cachedFftSize = 0;
  int _cachedBinCount = 0;
  late Int32List _binStart;
  late Int32List _binEnd;
  late Float64List _centerBin;
  late Float64List _bandCenterHz;
  late Float64List _tiltOffsetDb;

  this {
    _allocateState(_config.bandCount, _config.minDb);
    _updateBandFrequencies(_config.maxFrequency);
  }

  static SpectrumBallisticsConfig _validateConfig(
    SpectrumBallisticsConfig config,
  ) {
    if (config.bandCount <= 0) {
      throw ArgumentError.value(
        config.bandCount,
        'bandCount',
        'must be positive',
      );
    }
    if (config.minFrequency <= 0.0 || !config.minFrequency.isFinite) {
      throw ArgumentError.value(
        config.minFrequency,
        'minFrequency',
        'must be finite and positive',
      );
    }
    if (config.maxFrequency <= config.minFrequency ||
        !config.maxFrequency.isFinite) {
      throw ArgumentError.value(
        config.maxFrequency,
        'maxFrequency',
        'must be finite and greater than minFrequency',
      );
    }
    return config;
  }

  /// Active ballistics and binning configuration.
  SpectrumBallisticsConfig get config => _config;

  /// Updates the active configuration, resizing state buffers if
  /// [SpectrumBallisticsConfig.bandCount] changed.
  set config(SpectrumBallisticsConfig value) {
    if (_config == value) return;
    final validated = _validateConfig(value);
    final bool countChanged = validated.bandCount != _config.bandCount;
    _config = validated;
    _cachedSampleRate = 0;
    _cachedFftSize = 0;
    _cachedBinCount = 0;

    if (countChanged) {
      _allocateState(_config.bandCount, _config.minDb);
    } else {
      final minDb = _config.minDb;
      for (int b = 0; b < _levelsDb.length; b++) {
        if (_levelsDb[b] < minDb) _levelsDb[b] = minDb;
        if (_peakHoldDb[b] < minDb) _peakHoldDb[b] = minDb;
        if (_pendingDb[b] < minDb) _pendingDb[b] = minDb;
      }
      _syncNormalised();
    }
    _updateBandFrequencies(_config.maxFrequency);
  }

  /// Number of display bands.
  int get bandCount => _config.bandCount;

  /// Smoothed per-band levels in dBFS.
  Float64List get levelsDb => _levelsDb;

  /// Smoothed per-band levels normalised to `0.0..1.0`.
  Float64List get levels => _levels;

  /// Per-band peak-hold levels in dBFS.
  Float64List get peakHoldDb => _peakHoldDb;

  /// Per-band peak-hold levels normalised to `0.0..1.0`.
  Float64List get peakHold => _peakHold;

  /// Geometric center frequency in Hz of each band.
  Float64List get bandCenterHz => _bandCenterHz;

  /// Maps a level in dBFS to a normalised `0.0..1.0` range using
  /// [SpectrumBallisticsConfig.minDb] and [SpectrumBallisticsConfig.maxDb].
  double normaliseDb(double db) {
    final span = _config.maxDb - _config.minDb;
    if (span <= 0.0) return 0.0;
    final norm = (db - _config.minDb) / span;
    if (norm <= 0.0) return 0.0;
    if (norm >= 1.0) return 1.0;
    return norm;
  }

  /// Ingests a raw [SpectrumReading] emitted from [SpectrumAnalyser] telemetry.
  ///
  /// Multiple calls before the next [tick] preserve the maximum energy in each
  /// band so short transients are never missed.
  void ingest(SpectrumReading reading) {
    if (reading.magnitudes.isEmpty ||
        reading.sampleRate <= 0 ||
        reading.fftSize < 2) {
      return;
    }

    _ensureBinMap(reading.sampleRate, reading.fftSize, reading.binCount);

    final mags = reading.magnitudes;
    final int count = _config.bandCount;
    final double minDb = _config.minDb;
    final bool merge = _hasPending;

    for (int b = 0; b < count; b++) {
      final double mag = _sampleBandMagnitude(mags, b);
      final double db = _magnitudeToDb(mag, b, minDb);
      if (!merge || db > _pendingDb[b]) {
        _pendingDb[b] = db;
      }
    }
    _hasPending = true;
  }

  /// Advances ballistics by [dtSeconds] and returns `true` if any band is
  /// still active/decaying, or `false` once all bands have settled at
  /// [SpectrumBallisticsConfig.minDb].
  bool tick(double dtSeconds) {
    final double dt = dtSeconds <= 0.0
        ? 0.0
        : (dtSeconds > _maxDtSeconds ? _maxDtSeconds : dtSeconds);
    final int count = _config.bandCount;
    final double minDb = _config.minDb;
    final double attackTau = _config.attackSeconds;
    final double releaseStep = _config.releaseDbPerSec * dt;
    final double holdSeconds = _config.peakHoldSeconds;
    final double holdDecayStep = _config.peakHoldDecayDbPerSec * dt;
    final bool hasPending = _hasPending;
    _hasPending = false;

    final double attackAlpha = (dt > 0.0 && attackTau > 0.0)
        ? 1.0 - math.exp(-dt / attackTau)
        : 1.0;

    bool active = false;
    for (int b = 0; b < count; b++) {
      final double incomingDb = hasPending ? _pendingDb[b] : minDb;
      _pendingDb[b] = minDb;

      double level = _levelsDb[b];
      if (incomingDb >= level) {
        level = attackTau <= 0.0
            ? incomingDb
            : level + (incomingDb - level) * attackAlpha;
      } else {
        level = math.max(incomingDb, math.max(minDb, level - releaseStep));
      }
      if (incomingDb <= minDb && level < minDb + _settleEpsilonDb) {
        level = minDb;
      }
      _levelsDb[b] = level;

      double hold = _peakHoldDb[b];
      double timer = _holdTimers[b];
      if (level >= hold && level > minDb) {
        hold = level;
        timer = holdSeconds;
      } else if (timer > 0.0) {
        timer = math.max(0.0, timer - dt);
      } else if (hold > minDb) {
        hold = math.max(minDb, hold - holdDecayStep);
      }
      _peakHoldDb[b] = hold;
      _holdTimers[b] = timer;

      _levels[b] = normaliseDb(level);
      _peakHold[b] = normaliseDb(hold);

      if (level > minDb || hold > minDb || timer > 0.0) {
        active = true;
      }
    }

    return active;
  }

  /// Immediately snaps all bands and peak-hold markers to [reading] without
  /// smoothing or decay.
  ///
  /// Useful for static snapshots, widget previews, and controlled views.
  void setImmediate(SpectrumReading reading) {
    if (reading.magnitudes.isEmpty ||
        reading.sampleRate <= 0 ||
        reading.fftSize < 2) {
      reset();
      return;
    }

    _ensureBinMap(reading.sampleRate, reading.fftSize, reading.binCount);

    final mags = reading.magnitudes;
    final int count = _config.bandCount;
    final double minDb = _config.minDb;
    final double holdSeconds = _config.peakHoldSeconds;

    for (int b = 0; b < count; b++) {
      final double mag = _sampleBandMagnitude(mags, b);
      final double db = _magnitudeToDb(mag, b, minDb);
      _levelsDb[b] = db;
      _peakHoldDb[b] = db;
      _holdTimers[b] = db > minDb ? holdSeconds : 0.0;
      _pendingDb[b] = minDb;
      final norm = normaliseDb(db);
      _levels[b] = norm;
      _peakHold[b] = norm;
    }
    _hasPending = false;
  }

  /// Resets all bands and peak-hold markers to [SpectrumBallisticsConfig.minDb].
  void reset() {
    final double minDb = _config.minDb;
    _levelsDb.fillRange(0, _levelsDb.length, minDb);
    _peakHoldDb.fillRange(0, _peakHoldDb.length, minDb);
    _pendingDb.fillRange(0, _pendingDb.length, minDb);
    _holdTimers.fillRange(0, _holdTimers.length, 0.0);
    _levels.fillRange(0, _levels.length, 0.0);
    _peakHold.fillRange(0, _peakHold.length, 0.0);
    _hasPending = false;
  }

  void _allocateState(int count, double minDb) {
    _levelsDb = Float64List(count)..fillRange(0, count, minDb);
    _levels = Float64List(count);
    _peakHoldDb = Float64List(count)..fillRange(0, count, minDb);
    _peakHold = Float64List(count);
    _holdTimers = Float64List(count);
    _pendingDb = Float64List(count)..fillRange(0, count, minDb);
    _hasPending = false;
    _binStart = Int32List(count);
    _binEnd = Int32List(count);
    _centerBin = Float64List(count);
    _bandCenterHz = Float64List(count);
    _tiltOffsetDb = Float64List(count);
  }

  void _syncNormalised() {
    for (int b = 0; b < _levelsDb.length; b++) {
      _levels[b] = normaliseDb(_levelsDb[b]);
      _peakHold[b] = normaliseDb(_peakHoldDb[b]);
    }
  }

  void _updateBandFrequencies(double maxFreq) {
    final int count = _config.bandCount;
    final double minFreq = _config.minFrequency;
    final double effectiveMax = maxFreq > minFreq ? maxFreq : minFreq * 2.0;
    final double ratio = effectiveMax / minFreq;
    final double tilt = _config.tiltDbPerOctave;

    for (int b = 0; b < count; b++) {
      final double fLo = minFreq * math.pow(ratio, b / count);
      final double fHi = minFreq * math.pow(ratio, (b + 1) / count);
      final double fCenter = math.sqrt(fLo * fHi);
      _bandCenterHz[b] = fCenter;
      _tiltOffsetDb[b] = tilt == 0.0
          ? 0.0
          : tilt * (math.log(fCenter / _tiltAnchorHz) / math.ln2);
    }
  }

  void _ensureBinMap(int sampleRate, int fftSize, int binCount) {
    if (_cachedSampleRate == sampleRate &&
        _cachedFftSize == fftSize &&
        _cachedBinCount == binCount) {
      return;
    }
    _cachedSampleRate = sampleRate;
    _cachedFftSize = fftSize;
    _cachedBinCount = binCount;

    final int count = _config.bandCount;
    final double nyquist = sampleRate * 0.5;
    final double minFreq = math.min(_config.minFrequency, nyquist);
    final double maxFreq = math.min(_config.maxFrequency, nyquist);
    final double effectiveMax = maxFreq > minFreq ? maxFreq : nyquist;
    final double ratio = effectiveMax / minFreq;
    final double hzToBin = fftSize / sampleRate;
    final int maxBin = binCount - 1;
    final double tilt = _config.tiltDbPerOctave;

    for (int b = 0; b < count; b++) {
      final double fLo = minFreq * math.pow(ratio, b / count);
      final double fHi = minFreq * math.pow(ratio, (b + 1) / count);
      final double fCenter = math.sqrt(fLo * fHi);

      _bandCenterHz[b] = fCenter;
      _tiltOffsetDb[b] = tilt == 0.0
          ? 0.0
          : tilt * (math.log(fCenter / _tiltAnchorHz) / math.ln2);

      final double binLo = fLo * hzToBin;
      final double binHi = fHi * hzToBin;
      final int start = binLo.ceil().clamp(0, maxBin);
      final int end = binHi.floor().clamp(0, maxBin);

      _binStart[b] = start;
      _binEnd[b] = end;
      _centerBin[b] = (fCenter * hzToBin).clamp(0.0, maxBin.toDouble());
    }
  }

  double _sampleBandMagnitude(Float32List mags, int band) {
    final int start = _binStart[band];
    final int end = _binEnd[band];
    if (start <= end) {
      double peak = mags[start];
      for (int i = start + 1; i <= end; i++) {
        final double v = mags[i];
        if (v > peak) peak = v;
      }
      return peak;
    }

    // Band is narrower than one FFT bin: linearly interpolate at center bin.
    final double pos = _centerBin[band];
    final int lo = pos.floor();
    final int hi = lo + 1 < mags.length ? lo + 1 : lo;
    final double frac = pos - lo;
    return mags[lo] + (mags[hi] - mags[lo]) * frac;
  }

  double _magnitudeToDb(double mag, int band, double minDb) {
    if (mag <= 0.0) return minDb;
    final double db = gainToDb(mag, minDb: minDb) + _tiltOffsetDb[band];
    return db < minDb ? minDb : db;
  }
}
