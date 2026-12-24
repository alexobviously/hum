import 'dart:typed_data';

/// Returns the smallest power of two greater than or equal to [n].
///
/// For `n <= 1`, returns `1`.
int nextPow2(int n) {
  int size = 1;

  while (size < n) {
    size <<= 1;
  }

  return size;
}

/// Reads a fractional delay using 2-point linear interpolation from a
/// power-of-two ring buffer (`mask = buf.length - 1`).
///
/// Requires `delay >= 1.0` and `delay + 1.0 < buf.length`.
@pragma('vm:prefer-inline')
double readDelayLinear(
  Float32List buf,
  int mask,
  int writeIndex,
  double delay,
) {
  final int intPart = delay.floor();
  final double frac = delay - intPart;
  final int read0 = (writeIndex - intPart) & mask;
  final double s0 = buf[read0];
  final double s1 = buf[(read0 - 1) & mask];
  return s0 + frac * (s1 - s0);
}

/// Reads a fractional delay using 4-point cubic Hermite (Catmull-Rom)
/// interpolation from a power-of-two ring buffer (`mask = buf.length - 1`).
///
/// Requires `delay >= 2.0` and `delay + 2.0 < buf.length`.
///
/// https://en.wikipedia.org/wiki/Cubic_Hermite_spline#Catmull%E2%80%93Rom_spline
@pragma('vm:prefer-inline')
double readDelayHermite(
  Float32List buf,
  int mask,
  int writeIndex,
  double delay,
) {
  final int intPart = delay.floor();
  final double t = delay - intPart;
  final int i1 = (writeIndex - intPart) & mask;
  final double y0 = buf[(i1 + 1) & mask];
  final double y1 = buf[i1];
  final double y2 = buf[(i1 - 1) & mask];
  final double y3 = buf[(i1 - 2) & mask];

  final double c1 = 0.5 * (y2 - y0);
  final double c2 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3;
  final double c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2);
  return ((c3 * t + c2) * t + c1) * t + y1;
}

/// Flushes tiny near-zero values (`|x| < 1e-15`) to `0.0` to prevent denormal
/// slowdowns in recursive feedback loops.
///
/// "Denormal" numbers are ones that are too small to be represented as
/// normal floating point numbers. They are handled separately by hardware,
/// and can cause slowdowns in some cases. Better to avoid in DSP.
@pragma('vm:prefer-inline')
double flushDenormal(double x) => x.abs() < 1e-15 ? 0.0 : x;

/// Advances a 1-pole lowpass damping filter by one sample and flushes
/// near-zero results to `0.0`.
///
/// Computes `sample + coeff * (prev - sample)` (algebraically equivalent to
/// `(1.0 - coeff) * sample + coeff * prev`).
/// - `coeff = 0.0`: no damping (passes [sample] unchanged).
/// - `coeff` near `1.0`: heavier high-frequency damping.
@pragma('vm:prefer-inline')
double dampOnePole(double sample, double prev, double coeff) =>
    flushDenormal(sample + coeff * (prev - sample));
