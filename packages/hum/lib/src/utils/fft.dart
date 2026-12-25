import 'dart:math' as math;
import 'dart:typed_data';

const double _twoPi = 2.0 * math.pi;

/// Zero-allocation, pure-Dart iterative Radix-2 Cooley-Tukey FFT.
///
/// Precomputes immutable bit-reversal and twiddle lookup tables at construction
/// time so [forward], [forwardReal], [inverse], [magnitudes], and
/// [powerSpectrum] perform zero heap allocations on the audio thread.
///
/// Uses the standard DFT convention:
/// - Forward: $X[k] = \sum_{n=0}^{N-1} x[n] e^{-i 2\pi k n / N}$
/// - Inverse: $x[n] = \frac{1}{N} \sum_{k=0}^{N-1} X[k] e^{+i 2\pi k n / N}$
class Fft {
  /// Transform size in samples (always a power of two `>= 2`).
  final int size;

  final Int32List _bitRev;
  final Float64List _cosTable;
  final Float64List _sinTable;

  /// Creates an [Fft] plan for power-of-two [size] (`>= 2`).
  ///
  /// Throws [ArgumentError] if [size] is less than `2` or not a power of two.
  Fft(this.size)
    : _bitRev = Int32List(_validateSize(size)),
      _cosTable = Float64List(size >> 1),
      _sinTable = Float64List(size >> 1) {
    final int bits = size.bitLength - 1;
    for (int i = 0; i < size; i++) {
      int x = i;
      int rev = 0;
      for (int b = 0; b < bits; b++) {
        rev = (rev << 1) | (x & 1);
        x >>= 1;
      }
      _bitRev[i] = rev;
    }

    final int half = size >> 1;
    final double step = -_twoPi / size;
    for (int k = 0; k < half; k++) {
      final double angle = step * k;
      _cosTable[k] = math.cos(angle);
      _sinTable[k] = math.sin(angle);
    }
  }

  static int _validateSize(int size) {
    if (size < 2 || (size & (size - 1)) != 0) {
      throw ArgumentError.value(size, 'size', 'must be a power of two >= 2');
    }
    return size;
  }

  /// Number of non-negative frequency bins (`size ~/ 2 + 1`, DC through
  /// Nyquist inclusive) for a real-valued input signal.
  int get spectrumLength => (size >> 1) + 1;

  /// Computes the in-place forward complex FFT of ([real], [imag]).
  ///
  /// Throws [ArgumentError] if either buffer's length does not equal [size].
  void forward(Float64List real, Float64List imag) {
    _validateBuffers(real, imag);
    _transform(real, imag, 1.0);
  }

  /// Zeroes [imag] and computes the in-place forward FFT of a real-valued
  /// signal stored in [real].
  ///
  /// Throws [ArgumentError] if either buffer's length does not equal [size].
  void forwardReal(Float64List real, Float64List imag) {
    _validateBuffers(real, imag);
    imag.fillRange(0, size, 0.0);
    _transform(real, imag, 1.0);
  }

  /// Computes the in-place inverse complex FFT of ([real], [imag]), normalized
  /// by `1 / size`.
  ///
  /// Throws [ArgumentError] if either buffer's length does not equal [size].
  void inverse(Float64List real, Float64List imag) {
    _validateBuffers(real, imag);
    _transform(real, imag, -1.0);

    final int n = size;
    final double invN = 1.0 / n;
    for (int i = 0; i < n; i++) {
      real[i] *= invN;
      imag[i] *= invN;
    }
  }

  /// Computes the one-sided linear magnitude spectrum (`0..size ~/ 2` inclusive,
  /// [spectrumLength] bins) from a forward FFT result ([real], [imag]) and
  /// writes it into [out].
  ///
  /// Pass the window's [coherentGain] (as returned by `fillWindow` or
  /// `windowCoherentGain`) so that a unit-amplitude DC signal normalizes to
  /// `1.0` at bin `0` and a unit-amplitude bin-centered sinusoid normalizes to
  /// `1.0` at its bin.
  ///
  /// Throws [ArgumentError] if buffer lengths are invalid or [coherentGain] is
  /// not positive.
  void magnitudes(
    Float64List real,
    Float64List imag,
    List<double> out, {
    double coherentGain = 1.0,
  }) {
    _validateBuffers(real, imag);
    final int half = size >> 1;
    final int bins = half + 1;
    if (out.length < bins) {
      throw ArgumentError.value(
        out.length,
        'out.length',
        'must be at least $bins',
      );
    }
    if (coherentGain <= 0.0 || !coherentGain.isFinite) {
      throw ArgumentError.value(
        coherentGain,
        'coherentGain',
        'must be finite and positive',
      );
    }

    final double dcScale = 1.0 / (size * coherentGain);
    final double binScale = 2.0 * dcScale;

    final double re0 = real[0];
    final double im0 = imag[0];
    out[0] = math.sqrt(re0 * re0 + im0 * im0) * dcScale;

    for (int k = 1; k < half; k++) {
      final double re = real[k];
      final double im = imag[k];
      out[k] = math.sqrt(re * re + im * im) * binScale;
    }

    final double reN = real[half];
    final double imN = imag[half];
    out[half] = math.sqrt(reN * reN + imN * imN) * dcScale;
  }

  /// Computes the one-sided power spectrum (`0..size ~/ 2` inclusive,
  /// [spectrumLength] bins) from a forward FFT result ([real], [imag]) and
  /// writes it into [out].
  ///
  /// Pass the window's [energyGain] (as returned by `windowEnergyGain`) so that
  /// summing all [spectrumLength] bins preserves the signal's mean-square power
  /// (Parseval's theorem).
  ///
  /// Throws [ArgumentError] if buffer lengths are invalid or [energyGain] is
  /// not positive.
  void powerSpectrum(
    Float64List real,
    Float64List imag,
    List<double> out, {
    double energyGain = 1.0,
  }) {
    _validateBuffers(real, imag);
    final int half = size >> 1;
    final int bins = half + 1;
    if (out.length < bins) {
      throw ArgumentError.value(
        out.length,
        'out.length',
        'must be at least $bins',
      );
    }
    if (energyGain <= 0.0 || !energyGain.isFinite) {
      throw ArgumentError.value(
        energyGain,
        'energyGain',
        'must be finite and positive',
      );
    }

    final double n = size.toDouble();
    final double dcScale = 1.0 / (n * n * energyGain);
    final double binScale = 2.0 * dcScale;

    final double re0 = real[0];
    final double im0 = imag[0];
    out[0] = (re0 * re0 + im0 * im0) * dcScale;

    for (int k = 1; k < half; k++) {
      final double re = real[k];
      final double im = imag[k];
      out[k] = (re * re + im * im) * binScale;
    }

    final double reN = real[half];
    final double imN = imag[half];
    out[half] = (reN * reN + imN * imN) * dcScale;
  }

  void _validateBuffers(Float64List real, Float64List imag) {
    if (real.length != size) {
      throw ArgumentError.value(
        real.length,
        'real.length',
        'must equal FFT size ($size)',
      );
    }
    if (imag.length != size) {
      throw ArgumentError.value(
        imag.length,
        'imag.length',
        'must equal FFT size ($size)',
      );
    }
  }

  void _transform(Float64List real, Float64List imag, double sinSign) {
    final int n = size;
    final Int32List bitRev = _bitRev;

    // Bit-reversal permutation.
    for (int i = 0; i < n; i++) {
      final int j = bitRev[i];
      if (i < j) {
        final double tr = real[i];
        real[i] = real[j];
        real[j] = tr;

        final double ti = imag[i];
        imag[i] = imag[j];
        imag[j] = ti;
      }
    }

    final Float64List cosTable = _cosTable;
    final Float64List sinTable = _sinTable;

    // Iterative Cooley-Tukey Radix-2 DIT butterflies.
    for (int len = 2; len <= n; len <<= 1) {
      final int halfLen = len >> 1;
      final int step = n ~/ len;

      for (int i = 0; i < n; i += len) {
        int tableIdx = 0;
        final int limit = i + halfLen;
        for (int a = i; a < limit; a++) {
          final int b = a + halfLen;
          final double wr = cosTable[tableIdx];
          final double wi = sinTable[tableIdx] * sinSign;

          final double br = real[b];
          final double bi = imag[b];
          final double tr = wr * br - wi * bi;
          final double ti = wr * bi + wi * br;

          final double ar = real[a];
          final double ai = imag[a];
          real[a] = ar + tr;
          imag[a] = ai + ti;
          real[b] = ar - tr;
          imag[b] = ai - ti;

          tableIdx += step;
        }
      }
    }
  }
}
