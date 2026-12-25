import 'dart:math' as math;
import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Parameter bag for updating a [ChromaAnalyserProcessor] in-place.
typedef ChromaAnalyserParams = ({int? hopSize, double? minRms});

/// A chord identification result produced by [ChromaChordMatcher] or
/// [ChromaReading.identifyChord].
class const ChordMatch({
  /// Matched [Chord] (root note in octave 4, pattern, and optional inversion).
  required final Chord chord,

  /// Cosine similarity score in `[0.0, 1.0]` between the chroma vector and the
  /// chord template.
  required final double confidence,

  /// Detected bass pitch class (`0 = C`..`11 = B`) used to resolve inversions,
  /// or `null` if none was detected.
  final int? bassPitchClass,
}) {
  @override
  String toString() =>
      'ChordMatch(${chord.name}, '
      'confidence: ${(confidence * 100.0).toStringAsFixed(1)}%)';
}

/// 12-bin Pitch Class Profile (Chroma) telemetry snapshot emitted by
/// [ChromaAnalyser].
///
/// Each index `0..11` corresponds to a semitone pitch class (`0 = C`, `1 = C#`,
/// ..., `11 = B`), normalized so the strongest pitch class is `1.0` (or all
/// `0.0` when gated by silence).
class const ChromaReading({
  /// Normalized 12-bin pitch class amplitudes (`C` through `B`) in `[0.0, 1.0]`.
  required final Float32List bins,

  /// RMS-equivalent spectral energy of the analysed chroma band (`0.0` when
  /// silent).
  required final double energy,

  /// Strongest pitch class (`0..11`) detected in the bass register, or `null`
  /// when silent or no bass energy was present.
  final int? bassPitchClass,

  /// Reference A4 tuning in Hz used when constructing [Chord] matches.
  final double a4 = 440.0,
}) {
  /// Whether this frame was gated as silent (`energy <= 0.0`).
  bool get isSilent => energy <= 0.0;

  /// Amplitude of pitch class [pitchClass] (`0 = C`..`11 = B`).
  double operator [](int pitchClass) => bins[pitchClass];

  /// Index (`0..11`) of the strongest pitch class (or `0` when silent).
  int get dominantPitchClass {
    int best = 0;
    double bestVal = bins[0];
    for (int i = 1; i < 12; i++) {
      final double v = bins[i];
      if (v > bestVal) {
        bestVal = v;
        best = i;
      }
    }
    return best;
  }

  /// Name of [dominantPitchClass] (e.g. `'C'`, `'F#'`).
  String get dominantPitchClassName => pitchClassNames[dominantPitchClass];

  /// Identifies the best-matching [Chord] for this chroma vector using
  /// cosine-similarity template correlation.
  ///
  /// Returns `null` when silent or when no candidate reaches [minConfidence].
  ChordMatch? identifyChord({
    List<ChordPattern>? patterns,
    double minConfidence = 0.65,
    bool detectInversion = true,
  }) => ChromaChordMatcher(
    patterns: patterns ?? ChromaChordMatcher.defaultPatterns,
    minConfidence: minConfidence,
  ).match(this, detectInversion: detectInversion);

  @override
  String toString() {
    if (isSilent) return 'ChromaReading(silent)';
    final match = identifyChord();
    final chordStr = match != null ? ', chord: ${match.chord.name}' : '';
    return 'ChromaReading(dominant: $dominantPitchClassName$chordStr, '
        'energy: ${energy.toStringAsFixed(3)})';
  }
}

/// Host-side chord template matcher converting [ChromaReading] frames into
/// ranked [ChordMatch]es using `hum`'s [Chord] and [ChordPattern] types.
///
/// Precomputes unit-L2-normalized 12-bin templates for every `(root, pattern)`
/// combination so real-time host polling stays fast and allocation-light.
class ChromaChordMatcher {
  /// Default chord vocabulary covering standard triads and 7th chords.
  static const List<ChordPattern> defaultPatterns = [
    .major,
    .minor,
    .diminished,
    .augmented,
    .sus2,
    .sus4,
    .dominant7,
    .major7,
    .minor7,
    .diminished7,
    .halfDiminished7,
  ];

  /// Candidate chord patterns evaluated during matching.
  final List<ChordPattern> patterns;

  /// Minimum cosine similarity in `[0.0, 1.0]` required to accept a match.
  final double minConfidence;

  late final List<_ChordTemplate> _templates;

  /// Creates a [ChromaChordMatcher] over [patterns] with [minConfidence].
  ChromaChordMatcher({
    this.patterns = defaultPatterns,
    this.minConfidence = 0.65,
  }) {
    final templates = <_ChordTemplate>[];
    for (final pattern in patterns) {
      for (int rootPc = 0; rootPc < 12; rootPc++) {
        final weights = Float64List(12);
        for (final interval in pattern.intervals) {
          weights[(rootPc + interval) % 12] = 1.0;
        }
        double normSq = 0.0;
        for (int i = 0; i < 12; i++) {
          normSq += weights[i] * weights[i];
        }
        if (normSq <= 0.0) continue;
        final invNorm = 1.0 / math.sqrt(normSq);
        for (int i = 0; i < 12; i++) {
          weights[i] *= invNorm;
        }
        templates.add(
          _ChordTemplate(
            rootPitchClass: rootPc,
            pattern: pattern,
            unitWeights: weights,
          ),
        );
      }
    }
    _templates = templates;
  }

  /// Returns the highest-confidence [ChordMatch] for [reading], or `null` when
  /// silent or below [minConfidence].
  ChordMatch? match(ChromaReading reading, {bool detectInversion = true}) {
    if (reading.isSilent) return null;

    final bins = reading.bins;
    double normSq = 0.0;
    for (int i = 0; i < 12; i++) {
      final double v = bins[i];
      normSq += v * v;
    }
    if (normSq <= 0.0) return null;
    final double invNorm = 1.0 / math.sqrt(normSq);

    _ChordTemplate? best;
    double bestScore = minConfidence;

    for (int t = 0; t < _templates.length; t++) {
      final tpl = _templates[t];
      final w = tpl.unitWeights;
      double dot = 0.0;
      for (int i = 0; i < 12; i++) {
        dot += bins[i] * w[i];
      }
      final double score = dot * invNorm;
      if (score >= bestScore) {
        bestScore = score;
        best = tpl;
      }
    }

    if (best == null) return null;
    return _buildMatch(best, bestScore, reading, detectInversion);
  }

  /// Returns up to [limit] candidate [ChordMatch]es above [minConfidence],
  /// sorted by descending confidence.
  List<ChordMatch> topMatches(
    ChromaReading reading, {
    int limit = 3,
    bool detectInversion = true,
  }) {
    if (reading.isSilent || limit <= 0) return const [];

    final bins = reading.bins;
    double normSq = 0.0;
    for (int i = 0; i < 12; i++) {
      final double v = bins[i];
      normSq += v * v;
    }
    if (normSq <= 0.0) return const [];
    final double invNorm = 1.0 / math.sqrt(normSq);

    final scored = <(_ChordTemplate, double)>[];
    for (int t = 0; t < _templates.length; t++) {
      final tpl = _templates[t];
      final w = tpl.unitWeights;
      double dot = 0.0;
      for (int i = 0; i < 12; i++) {
        dot += bins[i] * w[i];
      }
      final double score = dot * invNorm;
      if (score >= minConfidence) {
        scored.add((tpl, score));
      }
    }

    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final count = math.min(limit, scored.length);
    return [
      for (int i = 0; i < count; i++)
        _buildMatch(scored[i].$1, scored[i].$2, reading, detectInversion),
    ];
  }

  ChordMatch _buildMatch(
    _ChordTemplate tpl,
    double score,
    ChromaReading reading,
    bool detectInversion,
  ) {
    int inversion = 0;
    final int? bassPc = reading.bassPitchClass;
    if (detectInversion && bassPc != null) {
      final intervals = tpl.pattern.intervals;
      for (int i = 0; i < intervals.length; i++) {
        if ((tpl.rootPitchClass + intervals[i]) % 12 == bassPc) {
          inversion = i;
          break;
        }
      }
    }

    // Represent root in octave 4 (C4 = MIDI 60).
    final rootNote = Note(60 + tpl.rootPitchClass, reading.a4);
    final chord = Chord(rootNote, tpl.pattern, inversion: inversion);
    return ChordMatch(
      chord: chord,
      confidence: score.clamp(0.0, 1.0),
      bassPitchClass: bassPc,
    );
  }
}

class const _ChordTemplate({
  required final int rootPitchClass,
  required final ChordPattern pattern,
  required final Float64List unitWeights,
});

/// Chord identifier.
///
/// A multi-channel pass-through Pitch Class Profile (Chroma) analyser node
/// that emits normalized 12-bin [ChromaReading] frames via [TelemetryNode].
///
/// Folds the FFT magnitude spectrum across octaves into 12 semitone energy
/// bins (`C` through `B`) with Gaussian tuning weights and tracks the bass
/// register pitch class for chord inversion identification.
///
/// Can be spliced inline (`synth -> analyser -> out`) or attached as a
/// side-tap via `setGraph(root: out, taps: [analyser])`.
class ChromaAnalyser({
  /// Input audio channels to pass through and analyse.
  required final List<Outlet> inputs,

  /// FFT transform size in samples (must be a power of two `>= 2`).
  ///
  /// Defaults to `4096` (~10.8 Hz bin spacing at 44.1 kHz) for clean pitch
  /// class separation down into the bass register.
  final int fftSize = 4096,

  /// Hop interval in samples between successive chroma frames.
  ///
  /// Defaults to `fftSize ~/ 4` (75% overlap), or `1` when `fftSize == 2`.
  final int? hopSize,

  /// Window function applied to each frame prior to the FFT.
  final WindowFunction window = .hann,

  /// Lowest frequency in Hz folded into the chroma vector (~C2 by default).
  final double minFrequency = 65.0,

  /// Highest frequency in Hz folded into the chroma vector (~B6 by default).
  final double maxFrequency = 2000.0,

  /// Reference A4 tuning in Hz for pitch-class mapping.
  final double a4 = 440.0,

  /// Minimum linear spectral RMS energy required before emitting non-silent
  /// chroma bins.
  final double minRms = 0.005,
}) extends AudioNode<ChromaAnalyserProcessor>
    with TelemetryNode<ChromaReading>, MultiChannelOut {
  /// Creates a single-channel [ChromaAnalyser].
  factory mono({
    required Outlet input,
    int fftSize = 4096,
    int? hopSize,
    WindowFunction window = .hann,
    double minFrequency = 65.0,
    double maxFrequency = 2000.0,
    double a4 = 440.0,
    double minRms = 0.005,
  }) => ChromaAnalyser(
    inputs: [input],
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
    minFrequency: minFrequency,
    maxFrequency: maxFrequency,
    a4: a4,
    minRms: minRms,
  );

  /// Creates a stereo [ChromaAnalyser] that passes left/right through
  /// untouched while analysing their mono sum.
  factory stereo({
    required Outlet left,
    required Outlet right,
    int fftSize = 4096,
    int? hopSize,
    WindowFunction window = .hann,
    double minFrequency = 65.0,
    double maxFrequency = 2000.0,
    double a4 = 440.0,
    double minRms = 0.005,
  }) => ChromaAnalyser(
    inputs: [left, right],
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
    minFrequency: minFrequency,
    maxFrequency: maxFrequency,
    a4: a4,
    minRms: minRms,
  );

  /// Resolved hop size in samples.
  int get effectiveHopSize => hopSize ?? (fftSize >= 4 ? fftSize >> 2 : 1);

  /// Number of pass-through audio channels.
  @override
  int get numChannels => inputs.length;

  @override
  List<Inlet> get inlets => [
    for (int i = 0; i < inputs.length; i++)
      Inlet(node: this, index: i, source: inputs[i]),
  ];

  @override
  List<Outlet> get outlets => [
    for (int i = 0; i < inputs.length; i++) Outlet(node: this, index: i),
  ];

  /// Pass-through outlet for mono usage.
  @override
  Outlet get outlet => outlets.first;

  /// Left pass-through outlet for stereo usage.
  @override
  Outlet get left => outlets[0];

  /// Right pass-through outlet for stereo usage.
  @override
  Outlet get right => outlets[1];

  @override
  ChromaAnalyserProcessor createProcessor() => ChromaAnalyserProcessor(
    numChannels: inputs.length,
    fftSize: fftSize,
    hopSize: effectiveHopSize,
    window: window,
    minFrequency: minFrequency,
    maxFrequency: maxFrequency,
    a4: a4,
    minRms: minRms,
  );

  @override
  List<AudioNodeError> get errors => [
    if (inputs.isEmpty)
      const AudioNodeParamError(param: 'inputs', error: 'must not be empty'),
    if (fftSize < 2 || (fftSize & (fftSize - 1)) != 0)
      const AudioNodeParamError(
        param: 'fftSize',
        error: 'must be a power of two >= 2',
      ),
    if (hopSize case final h? when h <= 0)
      const AudioNodeParamError(param: 'hopSize', error: 'must be positive'),
    if (minFrequency <= 0.0)
      const AudioNodeParamError(
        param: 'minFrequency',
        error: 'must be positive',
      ),
    if (maxFrequency <= minFrequency)
      const AudioNodeParamError(
        param: 'maxFrequency',
        error: 'must be greater than minFrequency',
      ),
    if (a4 <= 0.0)
      const AudioNodeParamError(param: 'a4', error: 'must be positive'),
    if (minRms < 0.0)
      const AudioNodeParamError(param: 'minRms', error: 'must be non-negative'),
  ];

  @override
  List<Object?> get fixedProps => [
    inputs.length,
    fftSize,
    window,
    minFrequency,
    maxFrequency,
    a4,
  ];

  @override
  List<Object?> get dynamicProps => [effectiveHopSize, minRms];

  @override
  Object get params => (hopSize: effectiveHopSize, minRms: minRms);

  @override
  ChromaReading decodeTelemetry(Float32List data) {
    final int bassRaw = data[13].round();
    return ChromaReading(
      bins: data.sublist(0, 12),
      energy: data[12],
      bassPitchClass: bassRaw >= 0 && bassRaw < 12 ? bassRaw : null,
      a4: a4,
    );
  }
}

/// Runtime processor for [ChromaAnalyser].
///
/// Precomputes sparse bin-to-pitch-class Gaussian weight tables once per sample
/// rate so each hop folds the FFT spectrum into 12 chroma bins with zero heap
/// allocations.
class ChromaAnalyserProcessor({
  required final int numChannels,
  final int fftSize = 4096,
  int hopSize = 1024,
  final WindowFunction window = .hann,
  final double minFrequency = 65.0,
  final double maxFrequency = 2000.0,
  final double a4 = 440.0,
  double minRms = 0.005,
}) implements TelemetryProcessor {
  // Gaussian standard deviation in semitones (25 cents) for tuning selectivity.
  static const double _tuningSigma = 0.25;
  static const double _bassMaxHz = 350.0;

  double _minRms = minRms;

  final SpectralFramer _framer = SpectralFramer(
    numChannels: numChannels,
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
  );

  int _cachedSampleRate = 0;
  int _startBin = 1;
  int _endBin = 1;
  double _binHz = 0.0;

  final Float64List _chromaPower = Float64List(12);
  final Float64List _bassPower = Float64List(12);
  final Float32List _chromaOut = Float32List(12);
  double _energy = 0.0;
  int _bassPitchClass = -1;
  bool _hasNewFrame = false;

  /// Latest normalized 12-bin chroma vector (`C` through `B`).
  Float32List get chroma => _chromaOut;

  @override
  int get telemetryLength => 14; // 12 bins + energy + bassPitchClass

  @override
  void update(Object params) {
    if (params case final ChromaAnalyserParams p) {
      if (p.hopSize != null && p.hopSize! > 0) {
        _framer.hopSize = p.hopSize!;
      }
      if (p.minRms != null && p.minRms! >= 0.0) {
        _minRms = p.minRms!;
      }
    }
  }

  void _ensureMapping(int sampleRate) {
    if (_cachedSampleRate == sampleRate) return;
    _cachedSampleRate = sampleRate;

    final int specLen = _framer.spectrumLength;
    _binHz = sampleRate / fftSize;
    final double nyquist = sampleRate * 0.5;
    final double effMax = maxFrequency < nyquist ? maxFrequency : nyquist;

    // Leave 1 bin margin on each side for parabolic peak interpolation.
    _startBin = math.max(1, (minFrequency / _binHz).floor());
    _endBin = math.min(specLen - 2, (effMax / _binHz).ceil());
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    _ensureMapping(context.sampleRate);

    if (_framer.pushBlock(inputs, outputs, context.vectorSize)) {
      _analyse();
    }
  }

  void _analyse() {
    final mags = _framer.magnitudes;
    final int startBin = _startBin;
    final int endBin = _endBin;
    final double binHz = _binHz;
    const double invTwoSigmaSq = 1.0 / (2.0 * _tuningSigma * _tuningSigma);
    const double peakEps = 1e-7;

    _chromaPower.fillRange(0, 12, 0.0);
    _bassPower.fillRange(0, 12, 0.0);

    double totalPower = 0.0;
    for (int k = startBin; k <= endBin; k++) {
      final double curr = mags[k];
      if (curr <= peakEps) continue;
      final double prev = mags[k - 1];
      final double next = mags[k + 1];
      if (curr <= prev || curr < next) continue;

      // Quadratic interpolation in log-magnitude space refines the true peak
      // frequency to sub-cent accuracy (exact for Gaussian/Hann main lobes),
      // avoiding bass-register pitch rounding errors and sidelobe bleed.
      double shift = 0.0;
      if (prev > peakEps && next > peakEps) {
        final double a = math.log(prev);
        final double b = math.log(curr);
        final double c = math.log(next);
        final double denom = a - 2.0 * b + c;
        if (denom < -1e-12) {
          shift = (0.5 * (a - c) / denom).fastClamp(-0.5, 0.5);
        }
      }

      final double hz = (k + shift) * binHz;
      if (hz < minFrequency || hz > maxFrequency) continue;

      final double midi = hzToMidi(hz, a4);
      final int nearest = midi.round();
      final double dev = midi - nearest;
      final int pc = ((nearest % 12) + 12) % 12;

      final double weight = math.exp(-dev * dev * invTwoSigmaSq);
      final double weightedPower = curr * curr * weight;

      _chromaPower[pc] += weightedPower;
      totalPower += weightedPower;
      if (hz <= _bassMaxHz) {
        _bassPower[pc] += weightedPower;
      }
    }

    final double energy = math.sqrt(totalPower);
    if (energy < _minRms || totalPower <= 0.0) {
      _chromaOut.fillRange(0, 12, 0.0);
      _energy = 0.0;
      _bassPitchClass = -1;
      _hasNewFrame = true;
      return;
    }

    double maxPower = 0.0;
    for (int pc = 0; pc < 12; pc++) {
      final double p = _chromaPower[pc];
      if (p > maxPower) maxPower = p;
    }

    final double invMax = maxPower > 0.0 ? 1.0 / maxPower : 0.0;
    for (int pc = 0; pc < 12; pc++) {
      _chromaOut[pc] = math.sqrt(_chromaPower[pc] * invMax);
    }

    int bestBassPc = -1;
    double bestBassPower = 0.0;
    for (int pc = 0; pc < 12; pc++) {
      final double p = _bassPower[pc];
      if (p > bestBassPower) {
        bestBassPower = p;
        bestBassPc = pc;
      }
    }

    // Require bass candidate to carry meaningful energy relative to overall
    // peak so high-register chords don't falsely latch onto noise floor.
    _bassPitchClass = bestBassPower >= maxPower * 0.05 ? bestBassPc : -1;
    _energy = energy;
    _hasNewFrame = true;
  }

  @override
  bool writeTelemetry(Float32List out, int offset) {
    if (!_hasNewFrame) return false;
    out.setRange(offset, offset + 12, _chromaOut);
    out[offset + 12] = _energy;
    out[offset + 13] = _bassPitchClass.toDouble();
    _hasNewFrame = false;
    return true;
  }
}

/// Convenience extension for splicing a mono [ChromaAnalyser] onto an [Outlet].
extension ChromaAnalyserExtension on Outlet {
  /// Inserts a mono pass-through [ChromaAnalyser] on this outlet.
  ChromaAnalyser chromaAnalyser({
    int fftSize = 4096,
    int? hopSize,
    WindowFunction window = .hann,
    double minFrequency = 65.0,
    double maxFrequency = 2000.0,
    double a4 = 440.0,
    double minRms = 0.005,
  }) => ChromaAnalyser.mono(
    input: this,
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
    minFrequency: minFrequency,
    maxFrequency: maxFrequency,
    a4: a4,
    minRms: minRms,
  );
}
