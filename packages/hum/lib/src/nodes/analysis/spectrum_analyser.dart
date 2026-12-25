import 'dart:typed_data';

import 'package:hum/hum.dart';

/// Parameter bag for updating a [SpectrumAnalyserProcessor] in-place.
typedef SpectrumAnalyserParams = ({int? hopSize});

/// Frequency-domain magnitude telemetry snapshot emitted by [SpectrumAnalyser].
///
/// Holds normalized one-sided linear magnitudes (`0..fftSize ~/ 2` inclusive,
/// DC through Nyquist) so host/UI code can convert to decibels lazily and apply
/// display smoothing or peak-hold ballistics without taxing the audio thread.
class const SpectrumReading({
  /// Normalized linear magnitudes for bins `0..fftSize ~/ 2` inclusive.
  required final Float32List magnitudes,

  /// Engine sample rate in Hz at the time this frame was analysed.
  required final int sampleRate,

  /// FFT size in samples used to produce [magnitudes].
  required final int fftSize,
}) {
  /// Number of frequency bins (`fftSize ~/ 2 + 1`).
  int get binCount => magnitudes.length;

  /// Frequency spacing in Hz between adjacent bins (`sampleRate / fftSize`).
  double get binWidthHz => sampleRate / fftSize;

  /// Center frequency in Hz of [bin] (`0 <= bin < binCount`).
  double binFrequency(int bin) {
    RangeError.checkValidIndex(bin, magnitudes, 'bin');
    return (bin * sampleRate) / fftSize;
  }

  /// Magnitude of [bin] converted to decibels full-scale (dBFS).
  double magnitudeDb(
    int bin, {
    double floor = 1e-6,
    double minDb = -120.0,
  }) => gainToDb(magnitudes[bin], floor: floor, minDb: minDb);

  /// Index of the bin with the highest linear magnitude (or `0` if empty).
  int get peakBin {
    final int len = magnitudes.length;
    if (len == 0) return 0;
    int best = 0;
    double bestVal = magnitudes[0];
    for (int i = 1; i < len; i++) {
      final double v = magnitudes[i];
      if (v > bestVal) {
        bestVal = v;
        best = i;
      }
    }
    return best;
  }

  /// Linear amplitude of [peakBin] (or `0.0` if empty).
  double get peakMagnitude => magnitudes.isEmpty ? 0.0 : magnitudes[peakBin];

  /// Center frequency in Hz of [peakBin] (or `0.0` if empty).
  double get peakFrequency => magnitudes.isEmpty ? 0.0 : binFrequency(peakBin);

  @override
  String toString() {
    if (magnitudes.isEmpty) {
      return 'SpectrumReading(empty)';
    }
    final int peak = peakBin;
    final double hz = binFrequency(peak);
    final double db = magnitudeDb(peak);
    return 'SpectrumReading(bins: $binCount, '
        'peak: ${hz.toStringAsFixed(1)} Hz (${db.toStringAsFixed(1)} dB))';
  }
}

/// A multi-channel pass-through FFT spectrum analyser node that emits
/// throttled [SpectrumReading] frames via [TelemetryNode].
///
/// Passes all input channels through untouched while analysing their mono
/// mixdown on hop boundaries using a windowed Radix-2 FFT.
///
/// Can be spliced inline (`synth -> analyser -> out`) with a single graph root,
/// or attached as a side-tap via `setGraph(root: out, taps: [analyser])`.
class SpectrumAnalyser({
  /// Input audio channels to pass through and analyse.
  required final List<Outlet> inputs,

  /// FFT transform size in samples (must be a power of two `>= 2`).
  final int fftSize = 1024,

  /// Hop interval in samples between successive FFT frames.
  ///
  /// Defaults to `fftSize ~/ 4` (75% overlap), or `1` when `fftSize == 2`.
  final int? hopSize,

  /// Window function applied to each frame prior to the FFT.
  final WindowFunction window = .hann,
}) extends AudioNode<SpectrumAnalyserProcessor>
    with TelemetryNode<SpectrumReading>, MultiChannelOut {
  /// Creates a single-channel [SpectrumAnalyser].
  factory mono({
    required Outlet input,
    int fftSize = 1024,
    int? hopSize,
    WindowFunction window = .hann,
  }) => SpectrumAnalyser(
    inputs: [input],
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
  );

  /// Creates a stereo [SpectrumAnalyser] that passes left/right through
  /// untouched while analysing their mono sum.
  factory stereo({
    required Outlet left,
    required Outlet right,
    int fftSize = 1024,
    int? hopSize,
    WindowFunction window = .hann,
  }) => SpectrumAnalyser(
    inputs: [left, right],
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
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
  SpectrumAnalyserProcessor createProcessor() => SpectrumAnalyserProcessor(
    numChannels: inputs.length,
    fftSize: fftSize,
    hopSize: effectiveHopSize,
    window: window,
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
  ];

  @override
  List<Object?> get fixedProps => [inputs.length, fftSize, window];

  @override
  List<Object?> get dynamicProps => [effectiveHopSize];

  @override
  Object get params => (hopSize: effectiveHopSize);

  @override
  SpectrumReading decodeTelemetry(Float32List data) => SpectrumReading(
    // Copy out of the engine's reused telemetry buffer so readings remain
    // immutable across subsequent flushes on SyncAudioHost.
    magnitudes: data.sublist(1),
    sampleRate: data[0].round(),
    fftSize: fftSize,
  );
}

/// Runtime processor for [SpectrumAnalyser].
///
/// Maintains a pre-allocated power-of-two ring buffer and runs a zero-allocation
/// windowed Radix-2 FFT on hop boundaries.
class SpectrumAnalyserProcessor({
  required final int numChannels,
  final int fftSize = 1024,
  int hopSize = 256,
  final WindowFunction window = .hann,
}) implements TelemetryProcessor {
  int _hopSize = hopSize;

  final Fft _fft = Fft(fftSize);
  final Float64List _windowCoeffs = Float64List(fftSize);
  late final double _coherentGain;
  final Float32List _ring = Float32List(fftSize);
  final Float64List _re = Float64List(fftSize);
  final Float64List _im = Float64List(fftSize);
  late final Float32List _magnitudes = Float32List(_fft.spectrumLength);

  int _writeIdx = 0;
  int _samplesReceived = 0;
  int _hopCount = 0;
  int _lastSampleRate = 0;
  bool _hasNewFrame = false;

  this {
    _coherentGain = fillWindow(_windowCoeffs, window, periodic: true);
  }

  /// Latest normalized linear magnitude spectrum (`fftSize ~/ 2 + 1` bins).
  Float32List get magnitudes => _magnitudes;

  @override
  int get telemetryLength => _magnitudes.length + 1;

  @override
  void update(Object params) {
    if (params case final SpectrumAnalyserParams p) {
      if (p.hopSize != null && p.hopSize! > 0) {
        _hopSize = p.hopSize!;
      }
    }
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final int n = context.vectorSize;

    // Pass-through all channels untouched.
    for (int ch = 0; ch < numChannels; ch++) {
      final inp = inputs[ch];
      final out = outputs[ch];
      if (!identical(out, inp)) {
        out.setRange(0, n, inp);
      }
    }

    // Push mono (or averaged multi-channel) samples into the ring buffer.
    final int mask = fftSize - 1;
    final ring = _ring;
    int writeIdx = _writeIdx;

    if (numChannels == 1) {
      final inp = inputs[0];
      for (int i = 0; i < n; i++) {
        ring[writeIdx] = inp[i];
        writeIdx = (writeIdx + 1) & mask;
      }
    } else {
      final double invCh = 1.0 / numChannels;
      for (int i = 0; i < n; i++) {
        double sum = 0.0;
        for (int ch = 0; ch < numChannels; ch++) {
          sum += inputs[ch][i];
        }
        ring[writeIdx] = sum * invCh;
        writeIdx = (writeIdx + 1) & mask;
      }
    }
    _writeIdx = writeIdx;

    if (_samplesReceived < fftSize) {
      _samplesReceived += n;
    }

    // Trigger windowed FFT analysis on hop boundaries once the buffer is full.
    _hopCount += n;
    if (_hopCount >= _hopSize) {
      _hopCount %= _hopSize;
      if (_samplesReceived >= fftSize) {
        _lastSampleRate = context.sampleRate;
        _analyse();
      }
    }
  }

  void _analyse() {
    final int n = fftSize;
    final int writeIdx = _writeIdx;
    final int tailLen = n - writeIdx;
    final ring = _ring;
    final win = _windowCoeffs;
    final re = _re;

    // Fused ring-buffer unroll + window multiplication (oldest sample first).
    for (int i = 0; i < tailLen; i++) {
      re[i] = ring[writeIdx + i] * win[i];
    }
    for (int i = 0; i < writeIdx; i++) {
      re[tailLen + i] = ring[i] * win[tailLen + i];
    }

    _fft.forwardReal(re, _im);
    _fft.magnitudes(re, _im, _magnitudes, coherentGain: _coherentGain);
    _hasNewFrame = true;
  }

  @override
  bool writeTelemetry(Float32List out, int offset) {
    if (!_hasNewFrame) return false;
    out[offset] = _lastSampleRate.toDouble();
    out.setRange(offset + 1, offset + 1 + _magnitudes.length, _magnitudes);
    _hasNewFrame = false;
    return true;
  }
}

/// Convenience extension for splicing a mono [SpectrumAnalyser] onto an
/// [Outlet].
extension SpectrumAnalyserExtension on Outlet {
  /// Inserts a mono pass-through [SpectrumAnalyser] on this outlet.
  SpectrumAnalyser spectrumAnalyser({
    int fftSize = 1024,
    int? hopSize,
    WindowFunction window = .hann,
  }) => SpectrumAnalyser.mono(
    input: this,
    fftSize: fftSize,
    hopSize: hopSize,
    window: window,
  );
}
