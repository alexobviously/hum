import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:test/test.dart';

void main() {
  group('fillWindow / createWindow', () {
    test('handles empty and single-sample windows', () {
      for (final type in WindowFunction.values) {
        final empty = Float64List(0);
        expect(fillWindow(empty, type), equals(0.0));

        final single = Float64List(1);
        expect(fillWindow(single, type), equals(1.0));
        expect(single[0], equals(1.0));

        expect(windowSample(type, 0, 1), equals(1.0));
      }
    });

    test('rectangular window is all ones with coherent gain 1.0', () {
      final w = Float64List(64);
      final gain = fillWindow(w, .rectangular);
      expect(gain, equals(1.0));
      for (final sample in w) {
        expect(sample, equals(1.0));
      }
    });

    test('periodic windows match expected coherent gains', () {
      const n = 1024;
      final expected = <WindowFunction, double>{
        .rectangular: 1.0,
        .hann: 0.5,
        .hamming: 0.54,
        .blackman: 0.42,
        .blackmanHarris: 0.35875,
        .bartlett: 0.5,
        .flatTop: 0.21557895,
      };

      final buf = Float64List(n);
      for (final MapEntry(key: type, value: target) in expected.entries) {
        final gain = fillWindow(buf, type, periodic: true);
        expect(gain, closeTo(target, 1e-6), reason: '$type coherent gain');
        expect(windowCoherentGain(buf), closeTo(gain, 1e-12));
      }
    });

    test('symmetric windows are palindromic and match known endpoints', () {
      const n = 65;
      for (final type in WindowFunction.values) {
        final w = createWindow(n, type, periodic: false);
        for (int i = 0; i < n ~/ 2; i++) {
          expect(
            w[i],
            closeTo(w[n - 1 - i], 1e-12),
            reason: '$type symmetry at $i',
          );
        }
        // Center sample of an odd symmetric window peaks at ~1.0.
        expect(w[n ~/ 2], closeTo(1.0, 1e-6), reason: '$type center peak');
      }

      expect(
        createWindow(n, .hann, periodic: false).first,
        closeTo(0.0, 1e-12),
      );
      expect(
        createWindow(n, .bartlett, periodic: false).first,
        closeTo(0.0, 1e-12),
      );
      expect(
        createWindow(n, .hamming, periodic: false).first,
        closeTo(0.08, 1e-12),
      );
      expect(
        createWindow(n, .blackman, periodic: false).first,
        closeTo(0.0, 1e-12),
      );
      expect(
        createWindow(n, .blackmanHarris, periodic: false).first,
        closeTo(0.00006, 1e-6),
      );
    });

    test('periodic Hann has COLA sum of 1.0 at 50% overlap', () {
      const n = 1024;
      final w = createWindow(n, .hann, periodic: true);
      for (int i = 0; i < n ~/ 2; i++) {
        expect(w[i] + w[i + n ~/ 2], closeTo(1.0, 1e-12));
      }
    });

    test('windowSample matches fillWindow element-for-element', () {
      const n = 17;
      for (final type in WindowFunction.values) {
        for (final periodic in [true, false]) {
          final w = createWindow(n, type, periodic: periodic);
          for (int i = 0; i < n; i++) {
            expect(
              windowSample(type, i, n, periodic: periodic),
              closeTo(w[i], 1e-12),
              reason: '$type periodic=$periodic index=$i',
            );
          }
        }
      }
    });

    test('validates arguments', () {
      expect(() => createWindow(-1, .hann), throwsArgumentError);
      expect(() => windowSample(.hann, -1, 8), throwsArgumentError);
      expect(() => windowSample(.hann, 8, 8), throwsArgumentError);
      expect(() => windowSample(.hann, 0, 0), throwsArgumentError);
    });
  });

  group('windowEnergyGain / applyWindow', () {
    test('computes energy gain for empty, rectangular, and periodic Hann', () {
      expect(windowEnergyGain(Float64List(0)), equals(0.0));
      expect(windowEnergyGain(createWindow(64, .rectangular)), equals(1.0));
      // Periodic Hann mean square is 3/8 = 0.375.
      expect(
        windowEnergyGain(createWindow(1024, .hann, periodic: true)),
        closeTo(0.375, 1e-6),
      );
    });

    test('applyWindow multiplies in-place and checks length mismatch', () {
      final w = createWindow(4, .hann, periodic: true);
      final data = Float64List.fromList([2.0, 2.0, 2.0, 2.0]);
      applyWindow(w, data);
      for (int i = 0; i < 4; i++) {
        expect(data[i], closeTo(2.0 * w[i], 1e-12));
      }

      expect(() => applyWindow(w, Float64List(3)), throwsArgumentError);
    });
  });
}
