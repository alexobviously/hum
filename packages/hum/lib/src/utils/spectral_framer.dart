import 'dart:typed_data';

import 'fft.dart';
import 'window.dart';

/// Zero-allocation, stateful STFT framing helper composed by spectral analysis
/// processors (`SpectrumAnalyser`, `ChromaAnalyser`, MFCC, spectral flux).
///
/// Maintains a power-of-two ring buffer, mixes multi-channel input down to
/// mono while passing all channels through untouched, and runs a fused
/// unroll + window + forward FFT + magnitude calculation on hop boundaries.
class SpectralFramer({
  /// Number of pass-through input/output channels (`>= 1`).
  required final int numChannels,

  /// FFT transform size in samples (power of two `>= 2`).
  final int fftSize = 1024,

  /// Hop interval in samples between successive FFT frames (`>= 1`).
  int hopSize = 256,

  /// Window function applied to each frame prior to the FFT.
  final WindowFunction window = .hann,
}) {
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

  this {
    _coherentGain = fillWindow(_windowCoeffs, window, periodic: true);
  }

  /// Number of one-sided frequency bins (`fftSize ~/ 2 + 1`).
  int get spectrumLength => _fft.spectrumLength;

  /// Latest normalized linear magnitude spectrum (`spectrumLength` bins).
  Float32List get magnitudes => _magnitudes;

  /// Current hop interval in samples.
  int get hopSize => _hopSize;

  /// Updates [hopSize] in-place (ignored if `<= 0`).
  set hopSize(int value) {
    if (value > 0) _hopSize = value;
  }

  /// Passes [inputs] through to [outputs], pushes mono-mixed samples into the
  /// ring buffer, and returns `true` when a new FFT frame has been computed
  /// into [magnitudes].
  bool pushBlock(
    List<Float32List> inputs,
    List<Float32List> outputs,
    int vectorSize,
  ) {
    // Pass-through all channels untouched.
    for (int ch = 0; ch < numChannels; ch++) {
      final inp = inputs[ch];
      final out = outputs[ch];
      if (!identical(out, inp)) {
        out.setRange(0, vectorSize, inp);
      }
    }

    // Push mono (or averaged multi-channel) samples into the ring buffer.
    final int mask = fftSize - 1;
    final ring = _ring;
    int writeIdx = _writeIdx;

    if (numChannels == 1) {
      final inp = inputs[0];
      for (int i = 0; i < vectorSize; i++) {
        ring[writeIdx] = inp[i];
        writeIdx = (writeIdx + 1) & mask;
      }
    } else {
      final double invCh = 1.0 / numChannels;
      for (int i = 0; i < vectorSize; i++) {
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
      _samplesReceived += vectorSize;
    }

    // Trigger windowed FFT analysis on hop boundaries once the buffer is full.
    _hopCount += vectorSize;
    if (_hopCount >= _hopSize) {
      _hopCount %= _hopSize;
      if (_samplesReceived >= fftSize) {
        _computeFrame();
        return true;
      }
    }
    return false;
  }

  void _computeFrame() {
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
  }
}
