import 'dart:math' as math;
import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Detection algorithm used by [OnsetDetector].
enum OnsetMode {
  /// Lightweight time-domain fast/slow envelope ratio.
  ///
  /// Zero FFT overhead and sample-accurate latency (~1–2 ms). Best for drums,
  /// desk taps, and percussive plucks against a quiet background.
  energy,

  /// Half-wave rectified FFT magnitude spectral flux.
  ///
  /// Detects energy appearing in *new* frequency bins, catching legato note
  /// changes, chord changes, and soft attacks even when overall volume stays
  /// flat.
  spectralFlux,

  /// Frequency-weighted positive FFT spectral flux (High-Frequency Content).
  ///
  /// Emphasises sharp upper-spectrum bursts (such as guitar pick clicks and
  /// snare/hat transients), cutting cleanly through ringing low/mid sustain.
  hfc,

  /// Balanced blend of [spectralFlux] and [hfc] computed in a single FFT pass.
  ///
  /// Catches both bright percussive pick attacks over sustain and smoother
  /// melodic/harmonic transitions.
  hybrid,
}

/// Parameter bag for updating an [OnsetDetectorProcessor] in-place.
typedef OnsetDetectorParams = ({
  double? threshold,
  double? lockout,
  double? minRms,
  int? hopSize,
});

/// Onset / transient telemetry event emitted by [OnsetDetector].
class const OnsetReading({
  /// Relative onset strength (novelty-to-baseline ratio or amplitude) at the
  /// moment of detection.
  required final double strength,

  /// Monotonic count of detected onsets since the processor was created.
  required final int count,

  /// Exact audio-thread quarter-note beat position when the onset occurred
  /// while [TransportController] was playing, or `null` if the transport was
  /// stopped.
  final double? transportBeat,

  /// Active transport tempo in BPM at the moment of the onset, or `null` if
  /// the transport was stopped.
  final double? transportBpm,
}) {
  /// Timing offset in milliseconds relative to the nearest musical grid
  /// [subdivision] (in quarter-note beats, e.g. `1.0` = quarter notes,
  /// `0.5` = eighth notes, `0.25` = sixteenth notes).
  ///
  /// Negative values indicate an early hit; positive values indicate a late
  /// hit. Returns `null` if the transport was not playing when this onset was
  /// detected.
  double? beatOffsetMs({double subdivision = 1.0}) {
    final beat = transportBeat;
    final bpm = transportBpm;
    if (beat == null || bpm == null || bpm <= 0.0 || subdivision <= 0.0) {
      return null;
    }
    final nearestGrid = (beat / subdivision).round() * subdivision;
    final deltaBeats = beat - nearestGrid;
    return (deltaBeats * 60000.0) / bpm;
  }

  @override
  String toString() {
    final beatStr = transportBeat != null
        ? ', beat: ${transportBeat!.toStringAsFixed(3)}'
        : '';
    return 'OnsetReading(#$count, strength: ${strength.toStringAsFixed(2)}$beatStr)';
  }
}

/// A real-time onset / transient detector node with dual-domain outputs:
///
/// - **Audio-rate outlets:** [audio] pass-through and [trigger] (1-sample
///   `1.0` pulse on every detected onset, `0.0` otherwise — can directly drive
///   `Adsr`, `Kick`, `Snare`, `SamplePlayer`, `StepSequencer`, or `VoiceBank`).
/// - **Host telemetry:** [OnsetReading] notifications via [TelemetryNode],
///   stamped with the audio-thread transport beat for sub-millisecond rhythm
///   timing analysis.
class OnsetDetector({
  /// Input audio signal to monitor for transients.
  required final Outlet input,

  /// Detection algorithm ([OnsetMode.energy], [OnsetMode.spectralFlux],
  /// [OnsetMode.hfc], or [OnsetMode.hybrid]).
  final OnsetMode mode = .energy,

  /// Sensitivity ratio above the adaptive baseline required to fire an onset.
  ///
  /// Lower values are more sensitive; higher values require sharper attacks.
  final double threshold = 1.5,

  /// Minimum retrigger lockout (debounce) interval in seconds.
  final double lockout = 0.05,

  /// Minimum linear amplitude / spectral energy required to fire an onset
  /// (noise-floor gate). Use `(-40).db` if you prefer specifying dBFS.
  final double minRms = 0.01,

  /// FFT size in samples for spectral modes ([OnsetMode.spectralFlux],
  /// [OnsetMode.hfc], [OnsetMode.hybrid]). Ignored in [OnsetMode.energy] mode.
  ///
  /// Defaults to `1024` (~21 ms at 48 kHz).
  final int fftSize = 1024,

  /// Hop interval in samples for spectral modes (defaults to `128`, or
  /// `fftSize ~/ 4` when `fftSize < 512`). Ignored in [OnsetMode.energy] mode.
  final int? hopSize,

  /// Window function applied prior to the FFT in spectral modes.
  final WindowFunction window = .hann,
}) extends AudioNode<OnsetDetectorProcessor> with TelemetryNode<OnsetReading> {
  /// Resolved hop size in samples for spectral modes.
  int get effectiveHopSize =>
      hopSize ?? (fftSize >= 512 ? 128 : (fftSize >= 4 ? fftSize >> 2 : 1));

  @override
  List<Inlet> get inlets => [Inlet(node: this, index: 0, source: input)];

  @override
  late final List<Outlet> outlets = [
    Outlet(node: this, index: 0),
    Outlet(node: this, index: 1),
  ];

  /// Audio pass-through outlet.
  Outlet get audio => outlets[0];

  /// Audio-rate trigger pulse outlet (`1.0` for 1 sample on onset, else `0.0`).
  Outlet get trigger => outlets[1];

  @override
  OnsetDetectorProcessor createProcessor() => OnsetDetectorProcessor(
    mode: mode,
    threshold: threshold,
    lockout: lockout,
    minRms: minRms,
    fftSize: fftSize,
    hopSize: effectiveHopSize,
    window: window,
  );

  @override
  List<AudioNodeError> get errors => [
    if (threshold <= 0.0)
      const AudioNodeParamError(param: 'threshold', error: 'must be positive'),
    if (lockout < 0.0)
      const AudioNodeParamError(
        param: 'lockout',
        error: 'must be non-negative',
      ),
    if (minRms < 0.0)
      const AudioNodeParamError(param: 'minRms', error: 'must be non-negative'),
    if (fftSize < 2 || (fftSize & (fftSize - 1)) != 0)
      const AudioNodeParamError(
        param: 'fftSize',
        error: 'must be a power of two >= 2',
      ),
    if (hopSize case final h? when h <= 0)
      const AudioNodeParamError(param: 'hopSize', error: 'must be positive'),
  ];

  @override
  List<Object?> get fixedProps => [mode, fftSize, window];

  @override
  List<Object?> get dynamicProps => [
    threshold,
    lockout,
    minRms,
    effectiveHopSize,
  ];

  @override
  Object get params => (
    threshold: threshold,
    lockout: lockout,
    minRms: minRms,
    hopSize: effectiveHopSize,
  );

  @override
  OnsetReading decodeTelemetry(Float32List data) {
    final bool hasTransport = data[2] > 0.5;
    return OnsetReading(
      strength: data[0],
      count: data[1].round(),
      transportBeat: hasTransport ? data[3] : null,
      transportBpm: hasTransport ? data[4] : null,
    );
  }
}

/// Runtime processor for [OnsetDetector].
class OnsetDetectorProcessor({
  final OnsetMode mode = .energy,
  double threshold = 1.5,
  double lockout = 0.05,
  double minRms = 0.01,
  final int fftSize = 1024,
  int hopSize = 128,
  final WindowFunction window = .hann,
}) implements TelemetryProcessor {
  static const double _fastTauSec = 0.005;
  static const double _slowTauSec = 0.10;
  static const double _fluxBaselineAlpha = 0.15;
  static const double _logCompression = 20.0;
  static const double _spectralFloorRatio = 0.12;

  double _threshold = threshold;
  double _lockout = lockout;
  double _minRms = minRms;

  // Spectral framing state (only allocated for FFT-based modes).
  final SpectralFramer? _framer = mode == .energy
      ? null
      : SpectralFramer(
          numChannels: 1,
          fftSize: fftSize,
          hopSize: hopSize,
          window: window,
        );

  late final Float32List _prevMags = _framer != null
      ? Float32List(_framer.spectrumLength)
      : Float32List(0);

  // Pre-allocated 1-element list for passing single-channel audio to _framer
  // without allocating inside process().
  final List<Float32List> _framerIn = List<Float32List>.filled(
    1,
    Float32List(0),
  );

  int _cachedSampleRate = 0;
  double _fastCoeff = 0.0;
  double _slowCoeff = 0.0;
  int _lockoutLength = 0;

  double _fastEnv = 0.0;
  double _slowEnv = 0.0;
  double _fluxBaseline = 0.0;
  int _lockoutRemaining = 0;

  int _onsetCount = 0;
  double _lastStrength = 0.0;
  bool _lastHasTransport = false;
  double _lastTransportBeat = 0.0;
  double _lastTransportBpm = 0.0;
  bool _hasNewOnset = false;

  /// Total number of onsets detected so far.
  int get onsetCount => _onsetCount;

  /// Relative strength of the most recently detected onset.
  double get lastStrength => _lastStrength;

  @override
  int get telemetryLength => 5;

  @override
  void update(Object params) {
    if (params case final OnsetDetectorParams p) {
      if (p.threshold != null && p.threshold! > 0.0) {
        _threshold = p.threshold!;
      }

      if (p.lockout != null && p.lockout! >= 0.0) {
        _lockout = p.lockout!;
        if (_cachedSampleRate > 0) {
          _lockoutLength = (_lockout * _cachedSampleRate).round();
        }
      }

      if (p.minRms != null && p.minRms! >= 0.0) {
        _minRms = p.minRms!;
      }

      if (p.hopSize != null && p.hopSize! > 0) {
        _framer?.hopSize = p.hopSize!;
      }
    }
  }

  void _ensureSampleRate(int sampleRate) {
    if (_cachedSampleRate == sampleRate) return;
    _cachedSampleRate = sampleRate;
    _fastCoeff = 1.0 - math.exp(-1.0 / (_fastTauSec * sampleRate));
    _slowCoeff = 1.0 - math.exp(-1.0 / (_slowTauSec * sampleRate));
    _lockoutLength = (_lockout * sampleRate).round();
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    _ensureSampleRate(context.sampleRate);

    final input = inputs[0];
    final int n = context.vectorSize;
    final Float32List? audioOut = outputs.isNotEmpty ? outputs[0] : null;
    final Float32List? trigOut = outputs.length > 1 ? outputs[1] : null;

    if (audioOut != null && !identical(audioOut, input)) {
      audioOut.setRange(0, n, input);
    }
    if (trigOut != null) {
      trigOut.fillRange(0, n, 0.0);
    }

    if (mode == .energy) {
      _processEnergy(context, input, trigOut, n);
    } else {
      _processSpectral(context, input, trigOut, n);
    }
  }

  void _processEnergy(
    ProcessContext context,
    Float32List input,
    Float32List? trigOut,
    int n,
  ) {
    double fast = _fastEnv;
    double slow = _slowEnv;
    int lockout = _lockoutRemaining;
    final double fastAlpha = _fastCoeff;
    final double slowAlpha = _slowCoeff;
    final double threshold = _threshold;
    final double minRms = _minRms;

    for (int i = 0; i < n; i++) {
      final double s = input[i];
      final double abs = s < 0.0 ? -s : s;

      // Both envelopes use symmetric EMAs so a steady ringing tone converges
      // to ratio == 1.0 (and a decaying string stays < 1.0) without retriggering.
      fast += (abs - fast) * fastAlpha;

      if (lockout > 0) {
        lockout--;
        // Track the attack peak during lockout so the same note cannot
        // double-trigger the instant lockout expires.
        if (slow < fast) slow = fast;
      } else if (fast >= minRms) {
        final double baseline = slow > minRms * 0.25 ? slow : minRms * 0.25;
        final double ratio = fast / baseline;
        if (ratio >= threshold) {
          if (trigOut != null) trigOut[i] = 1.0;
          _recordOnset(context, i, ratio);
          lockout = _lockoutLength;
          if (slow < fast) slow = fast;
        }
      }

      slow += (abs - slow) * slowAlpha;
    }

    _fastEnv = fast;
    _slowEnv = slow;
    _lockoutRemaining = lockout;
  }

  void _processSpectral(
    ProcessContext context,
    Float32List input,
    Float32List? trigOut,
    int n,
  ) {
    final framer = _framer!;
    _framerIn[0] = input;

    if (_lockoutRemaining > 0) {
      _lockoutRemaining -= n;
      if (_lockoutRemaining < 0) _lockoutRemaining = 0;
    }

    if (!framer.pushBlock(_framerIn, _framerIn, n)) {
      return;
    }

    final mags = framer.magnitudes;
    final prev = _prevMags;
    final int specLen = mags.length;
    final double invMaxBin = specLen > 1 ? 1.0 / (specLen - 1) : 1.0;

    double flux = 0.0;
    double hfc = 0.0;
    double sumLogMag = 0.0;
    double sumHfcLogMag = 0.0;
    double sumSq = 0.0;

    // Log-compressed SuperFlux (Böck & Widmer, DAFx-13):
    // https://github.com/CPJKU/SuperFlux
    // Compresses loud ringing fundamentals via ln(1 + gamma * |X[k]|) and
    // subtracts the 3-bin neighborhood max of the previous frame so vibrato,
    // string bends, and pitch drift do not cause false onset triggers.
    // Bins below `binFloor` are zeroed so broadband preamp/pickup hiss across
    // hundreds of upper bins cannot accumulate into false flux while a string
    // is ringing.
    final double binFloor = _minRms * 0.25;
    double prevLeft = prev[0];
    for (int k = 1; k < specLen; k++) {
      final double m = mags[k];
      final double logM = m > binFloor
          ? math.log(1.0 + _logCompression * (m - binFloor))
          : 0.0;
      final double prevMid = prev[k];
      final double prevRight = k + 1 < specLen ? prev[k + 1] : prevMid;
      double prevMax = prevMid > prevLeft ? prevMid : prevLeft;
      if (prevRight > prevMax) prevMax = prevRight;

      final double diff = logM - prevMax;
      final double freqWeight = k * invMaxBin;

      prevLeft = prevMid;
      prev[k] = logM;
      sumLogMag += logM;
      sumHfcLogMag += logM * freqWeight;
      sumSq += m * m;

      if (diff > 0.0) {
        flux += diff;
        hfc += diff * freqWeight;
      }
    }

    final double energy = math.sqrt(sumSq);
    final double novelty = switch (mode) {
      .spectralFlux => flux,
      // Multiply hfc by 2.0 to match average uniform bin weight of flux.
      .hfc => hfc * 2.0,
      .hybrid => 0.5 * flux + hfc,
      .energy => 0.0,
    };
    final double modeMag = switch (mode) {
      .spectralFlux => sumLogMag,
      .hfc => sumHfcLogMag * 2.0,
      .hybrid => 0.5 * sumLogMag + sumHfcLogMag,
      .energy => 0.0,
    };

    if (_lockoutRemaining == 0 && energy >= _minRms) {
      final double magFloor = modeMag * _spectralFloorRatio;
      const double minFloor = 1e-3;
      final double floorBaseline = magFloor > minFloor ? magFloor : minFloor;
      final double baseline = _fluxBaseline > floorBaseline
          ? _fluxBaseline
          : floorBaseline;
      final double ratio = novelty / baseline;

      if (ratio >= _threshold) {
        if (trigOut != null) trigOut[n - 1] = 1.0;
        _recordOnset(context, n - 1, ratio);
        _lockoutRemaining = _lockoutLength;
        if (_fluxBaseline < novelty) _fluxBaseline = novelty;
      }
    }

    _fluxBaseline += (novelty - _fluxBaseline) * _fluxBaselineAlpha;
  }

  void _recordOnset(ProcessContext context, int sampleOffset, double strength) {
    _onsetCount++;
    _lastStrength = strength;

    final t = context.transport;
    if (t.isPlaying) {
      _lastHasTransport = true;
      _lastTransportBpm = t.bpm;
      _lastTransportBeat =
          ((t.frame + sampleOffset) * t.bpm) / (60.0 * context.sampleRate);
    } else {
      _lastHasTransport = false;
      _lastTransportBeat = 0.0;
      _lastTransportBpm = 0.0;
    }
    _hasNewOnset = true;
  }

  @override
  bool writeTelemetry(Float32List out, int offset) {
    if (!_hasNewOnset) return false;
    out[offset] = _lastStrength;
    out[offset + 1] = _onsetCount.toDouble();
    out[offset + 2] = _lastHasTransport ? 1.0 : 0.0;
    out[offset + 3] = _lastTransportBeat;
    out[offset + 4] = _lastTransportBpm;
    _hasNewOnset = false;
    return true;
  }
}

/// Convenience extension for attaching an [OnsetDetector] to an [Outlet].
extension OnsetDetectorExtension on Outlet {
  /// Inserts an [OnsetDetector] on this outlet.
  OnsetDetector onsetDetector({
    OnsetMode mode = .energy,
    double threshold = 1.5,
    double lockout = 0.05,
    double minRms = 0.01,
    int fftSize = 1024,
    int? hopSize,
    WindowFunction window = .hann,
  }) => OnsetDetector(
    input: this,
    mode: mode,
    threshold: threshold,
    lockout: lockout,
    minRms: minRms,
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
  );
}
