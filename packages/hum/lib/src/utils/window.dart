import 'dart:math' as math;
import 'dart:typed_data';

const double _twoPi = 2.0 * math.pi;

/// Standard window functions for spectral analysis (FFT/STFT), FIR design,
/// and overlap-add synthesis.
enum WindowFunction {
  /// Uniform boxcar / Dirichlet window (`w[n] = 1.0`).
  ///
  /// Narrowest main lobe, highest spectral leakage (-13 dB first sidelobe).
  rectangular,

  /// Raised-cosine Hann window.
  ///
  /// Good all-purpose choice for spectral analysis and COLA overlap-add
  /// synthesis (-31.5 dB first sidelobe).
  hann,

  /// Hamming window (`a0 = 0.54`, `a1 = 0.46`).
  ///
  /// Minimizes the first sidelobe (-43 dB), commonly used in speech/MFCC
  /// pipelines.
  hamming,

  /// Three-term Blackman window (`a0 = 0.42`, `a1 = 0.50`, `a2 = 0.08`).
  ///
  /// Low sidelobes (-58 dB) with a wider main lobe than [hann].
  blackman,

  /// Four-term minimum Blackman-Harris window.
  ///
  /// Very low spectral leakage (-92 dB sidelobes), ideal for high-dynamic-range
  /// spectrum displays and harmonic/THD measurement.
  blackmanHarris,

  /// Triangular (Bartlett) window.
  ///
  /// Linear taper from `0` at the edges to `1` at the center.
  bartlett,

  /// Five-term ISO/Heinzel flat-top window.
  ///
  /// Minimizes scalloping loss for accurate sinusoidal amplitude calibration.
  /// Contains small negative sidelobe coefficients.
  flatTop,
}

/// Evaluates a single sample of [type] at [index] for a window of [length].
///
/// When [periodic] is `true` (the default, matching FFT/DFT-even convention
/// such as `scipy`'s `fftbins=True`), the denominator is `length` so the window
/// spans `[0, 2π)` without duplicating the endpoint. When `false`, the
/// denominator is `length - 1` for a symmetric window.
///
/// Throws [ArgumentError] if [length] is negative or [index] is outside
/// `[0, length)`.
@pragma('vm:prefer-inline')
double windowSample(
  WindowFunction type,
  int index,
  int length, {
  bool periodic = true,
}) {
  if (length <= 0 || index < 0 || index >= length) {
    throw ArgumentError(
      'Invalid window index $index for length $length.',
    );
  }
  if (length == 1) return 1.0;

  final double denom = periodic ? length.toDouble() : (length - 1).toDouble();
  final double phase = (_twoPi * index) / denom;

  return switch (type) {
    .rectangular => 1.0,
    .hann => 0.5 * (1.0 - math.cos(phase)),
    .hamming => 0.54 - 0.46 * math.cos(phase),
    .blackman => 0.42 - 0.5 * math.cos(phase) + 0.08 * math.cos(2.0 * phase),
    .blackmanHarris =>
      0.35875 -
          0.48829 * math.cos(phase) +
          0.14128 * math.cos(2.0 * phase) -
          0.01168 * math.cos(3.0 * phase),
    .bartlett => 1.0 - ((2.0 * index) / denom - 1.0).abs(),
    .flatTop =>
      0.21557895 -
          0.41663158 * math.cos(phase) +
          0.277263158 * math.cos(2.0 * phase) -
          0.083578947 * math.cos(3.0 * phase) +
          0.006947368 * math.cos(4.0 * phase),
  };
}

/// Fills [out] in-place with coefficients for [type] and returns its
/// **coherent gain** (`sum(out) / out.length`, or `0.0` if [out] is empty).
///
/// Dividing DFT magnitudes by `out.length * coherentGain` (or `sum(out)`)
/// normalizes a unit-amplitude DC component to `1.0`, and dividing interior
/// bins by `0.5 * out.length * coherentGain` normalizes a unit-amplitude
/// bin-centered sinusoid to `1.0`.
///
/// When [periodic] is `true` (default), uses the DFT-even denominator
/// `out.length`; when `false`, uses the symmetric denominator `out.length - 1`.
double fillWindow(
  Float64List out,
  WindowFunction type, {
  bool periodic = true,
}) {
  final int n = out.length;
  if (n == 0) return 0.0;
  if (n == 1) {
    out[0] = 1.0;
    return 1.0;
  }

  final double denom = periodic ? n.toDouble() : (n - 1).toDouble();
  final double step = _twoPi / denom;
  double sum = 0.0;

  switch (type) {
    case .rectangular:
      out.fillRange(0, n, 1.0);
      return 1.0;
    case .hann:
      for (int i = 0; i < n; i++) {
        final double w = 0.5 * (1.0 - math.cos(step * i));
        out[i] = w;
        sum += w;
      }
    case .hamming:
      for (int i = 0; i < n; i++) {
        final double w = 0.54 - 0.46 * math.cos(step * i);
        out[i] = w;
        sum += w;
      }
    case .blackman:
      for (int i = 0; i < n; i++) {
        final double p = step * i;
        final double w = 0.42 - 0.5 * math.cos(p) + 0.08 * math.cos(2.0 * p);
        out[i] = w;
        sum += w;
      }
    case .blackmanHarris:
      for (int i = 0; i < n; i++) {
        final double p = step * i;
        final double w =
            0.35875 -
            0.48829 * math.cos(p) +
            0.14128 * math.cos(2.0 * p) -
            0.01168 * math.cos(3.0 * p);
        out[i] = w;
        sum += w;
      }
    case .bartlett:
      final double twoOverDenom = 2.0 / denom;
      for (int i = 0; i < n; i++) {
        final double w = 1.0 - (twoOverDenom * i - 1.0).abs();
        out[i] = w;
        sum += w;
      }
    case .flatTop:
      for (int i = 0; i < n; i++) {
        final double p = step * i;
        final double w =
            0.21557895 -
            0.41663158 * math.cos(p) +
            0.277263158 * math.cos(2.0 * p) -
            0.083578947 * math.cos(3.0 * p) +
            0.006947368 * math.cos(4.0 * p);
        out[i] = w;
        sum += w;
      }
  }

  return sum / n;
}

/// Allocates and returns a [Float64List] of [length] containing [type] window
/// coefficients.
///
/// Use [fillWindow] instead when writing into a pre-allocated buffer (e.g.
/// inside an [AudioProcessor]).
Float64List createWindow(
  int length,
  WindowFunction type, {
  bool periodic = true,
}) {
  if (length < 0) {
    throw ArgumentError.value(length, 'length', 'must be non-negative');
  }

  final out = Float64List(length);

  fillWindow(out, type, periodic: periodic);
  return out;
}

/// Returns the coherent gain (`sum(w) / w.length`) of [window], or `0.0` if
/// [window] is empty.
double windowCoherentGain(Float64List window) {
  final int n = window.length;
  if (n == 0) return 0.0;

  double sum = 0.0;
  for (int i = 0; i < n; i++) {
    sum += window[i];
  }

  return sum / n;
}

/// Returns the mean-square energy gain (`sum(w[i]^2) / w.length`) of [window],
/// or `0.0` if [window] is empty.
///
/// Useful for power-spectrum scaling and equivalent noise bandwidth (ENBW):
/// `enbw = windowEnergyGain(w) / (coherentGain * coherentGain)`.
double windowEnergyGain(Float64List window) {
  final int n = window.length;
  if (n == 0) return 0.0;

  double sumSq = 0.0;
  for (int i = 0; i < n; i++) {
    final double w = window[i];
    sumSq += w * w;
  }

  return sumSq / n;
}

/// Multiplies [data] in-place by [window] with zero allocations.
///
/// Throws [ArgumentError] if `data.length != window.length`.
void applyWindow(Float64List window, Float64List data) {
  final int n = window.length;

  if (data.length != n) {
    throw ArgumentError(
      'Data length (${data.length}) must match window length ($n).',
    );
  }

  for (int i = 0; i < n; i++) {
    data[i] *= window[i];
  }
}
