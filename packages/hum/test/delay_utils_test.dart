import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:test/test.dart';

void main() {
  group('nextPow2', () {
    test('returns 1 for non-positive inputs and 1', () {
      expect(nextPow2(-10), equals(1));
      expect(nextPow2(0), equals(1));
      expect(nextPow2(1), equals(1));
    });

    test('returns exact powers of two unchanged', () {
      expect(nextPow2(2), equals(2));
      expect(nextPow2(4), equals(4));
      expect(nextPow2(64), equals(64));
      expect(nextPow2(1024), equals(1024));
    });

    test('rounds up non-powers of two', () {
      expect(nextPow2(3), equals(4));
      expect(nextPow2(5), equals(8));
      expect(nextPow2(17), equals(32));
      expect(nextPow2(48008), equals(65536));
    });
  });

  group('readDelayLinear', () {
    test('reads integer, fractional, and wrapped indices accurately', () {
      // Buffer of size 8 (mask = 7); writeIndex = 2 means:
      // delay 1 -> index 1 (10.0)
      // delay 2 -> index 0 (20.0)
      // delay 3 -> index 7 (30.0)  <-- wraps around 0
      // delay 4 -> index 6 (40.0)
      final buf = Float32List.fromList([20, 10, 999, 0, 0, 0, 40, 30]);
      const mask = 7;
      const writeIndex = 2;

      expect(readDelayLinear(buf, mask, writeIndex, 1.0), closeTo(10.0, 1e-6));
      expect(readDelayLinear(buf, mask, writeIndex, 2.0), closeTo(20.0, 1e-6));
      expect(readDelayLinear(buf, mask, writeIndex, 2.5), closeTo(25.0, 1e-6));
      expect(readDelayLinear(buf, mask, writeIndex, 3.25), closeTo(32.5, 1e-6));
    });
  });

  group('readDelayHermite', () {
    test('matches exact samples at integers and wraps cleanly', () {
      final buf = Float32List.fromList([2, 1, 999, 0, 0, 5, 4, 3]);
      const mask = 7;
      const writeIndex = 2;

      expect(readDelayHermite(buf, mask, writeIndex, 2.0), closeTo(2.0, 1e-6));
      expect(readDelayHermite(buf, mask, writeIndex, 3.0), closeTo(3.0, 1e-6));
      expect(readDelayHermite(buf, mask, writeIndex, 4.0), closeTo(4.0, 1e-6));
    });

    test('reproduces a linear ramp exactly across fractional delays', () {
      // Sequence written in time order: y(delay) = delay for delays 1..6.
      final buf = Float32List.fromList([2, 1, 999, 7, 6, 5, 4, 3]);
      const mask = 7;
      const writeIndex = 2;

      expect(readDelayHermite(buf, mask, writeIndex, 2.3), closeTo(2.3, 1e-6));
      expect(
        readDelayHermite(buf, mask, writeIndex, 2.75),
        closeTo(2.75, 1e-6),
      );
      expect(readDelayHermite(buf, mask, writeIndex, 4.4), closeTo(4.4, 1e-6));
    });

    test('reproduces a quadratic curve exactly (Catmull-Rom)', () {
      // y(delay) = delay^2 for delays 1..6.
      final buf = Float32List.fromList([4, 1, 999, 49, 36, 25, 16, 9]);
      const mask = 7;
      const writeIndex = 2;

      expect(
        readDelayHermite(buf, mask, writeIndex, 2.5),
        closeTo(6.25, 1e-5),
      );
      expect(
        readDelayHermite(buf, mask, writeIndex, 3.5),
        closeTo(12.25, 1e-5),
      );
    });
  });

  group('flushDenormal', () {
    test('flushes values strictly below 1e-15 to exact zero', () {
      expect(flushDenormal(0.0), equals(0.0));
      expect(flushDenormal(1e-16), equals(0.0));
      expect(flushDenormal(-9.9e-16), equals(0.0));
      expect(flushDenormal(1e-15), equals(1e-15));
      expect(flushDenormal(-1e-15), equals(-1e-15));
      expect(flushDenormal(0.25), equals(0.25));
    });
  });

  group('dampOnePole', () {
    test('interpolates between sample and prev based on coeff', () {
      expect(dampOnePole(1.0, 0.0, 0.0), closeTo(1.0, 1e-12));
      expect(dampOnePole(1.0, 0.0, 1.0), closeTo(0.0, 1e-12));
      expect(dampOnePole(1.0, 0.0, 0.25), closeTo(0.75, 1e-12));
      expect(dampOnePole(0.2, 0.8, 0.5), closeTo(0.5, 1e-12));
    });

    test('flushes denormal results to exact zero', () {
      expect(dampOnePole(0.0, 1e-15, 0.5), equals(0.0));
    });
  });
}
