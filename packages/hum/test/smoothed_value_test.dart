import 'package:hum/hum.dart';
import 'package:test/test.dart';

void main() {
  group('SmoothedValue', () {
    test('initializes as settled at initial value', () {
      final smoother = SmoothedValue(100.0);
      expect(smoother.current, equals(100.0));
      expect(smoother.target, equals(100.0));
      expect(smoother.isSettled, isTrue);
      expect(smoother.next(), equals(100.0));
    });

    test('snapTo teleports immediately with zero glide', () {
      final smoother = SmoothedValue(0.0);
      smoother.snapTo(440.0);
      expect(smoother.current, equals(440.0));
      expect(smoother.target, equals(440.0));
      expect(smoother.isSettled, isTrue);
      expect(smoother.next(), equals(440.0));
    });

    test('first configure with 44.1k / 0.05s still enables smoothing', () {
      // Regression: these values used to match the internal placeholder
      // defaults, so configure() returned early and the glide was instant.
      final smoother = SmoothedValue(0.0);
      smoother.configure(sampleRate: 44100.0, rampTime: 0.05);
      smoother.setTarget(1.0);

      final first = smoother.next();
      expect(first, greaterThan(0.0));
      expect(first, lessThan(0.01));
      expect(smoother.isSettled, isFalse);
    });

    test('glides smoothly towards new target', () {
      final smoother = SmoothedValue(0.0);
      smoother.configure(sampleRate: 1000.0, rampTime: 0.1); // 100 samples ramp
      smoother.setTarget(1.0);

      expect(smoother.isSettled, isFalse);

      final first = smoother.next();
      expect(first, greaterThan(0.0));
      expect(first, lessThan(1.0));

      double prev = first;
      // Advance 50 samples
      for (int i = 0; i < 50; i++) {
        final val = smoother.next();
        expect(val, greaterThan(prev));
        prev = val;
      }

      // Eventually settles at target
      for (int i = 0; i < 1000; i++) {
        smoother.next();
      }

      expect(smoother.current, equals(1.0));
      expect(smoother.isSettled, isTrue);
      expect(smoother.next(), equals(1.0));
    });

    test('zero ramp time snaps immediately', () {
      final smoother = SmoothedValue(10.0);
      smoother.configure(sampleRate: 44100.0, rampTime: 0.0);
      smoother.setTarget(50.0);

      expect(smoother.next(), equals(50.0));
      expect(smoother.isSettled, isTrue);
    });

    test('skip advances smoothing ahead', () {
      final s1 = SmoothedValue(0.0);
      final s2 = SmoothedValue(0.0);

      s1.configure(sampleRate: 1000.0, rampTime: 0.1);
      s2.configure(sampleRate: 1000.0, rampTime: 0.1);

      s1.setTarget(10.0);
      s2.setTarget(10.0);

      // Advance s1 sample-by-sample
      for (int i = 0; i < 64; i++) {
        s1.next();
      }

      // Advance s2 via skip
      s2.skip(64);

      expect(s2.current, closeTo(s1.current, 1e-4));
    });

    group('updateFrom', () {
      test('ignores null newValue', () {
        final s = SmoothedValue(0.25);
        s.configure(sampleRate: 1000.0, rampTime: 0.1);
        s.updateFrom(0.25, null, 0.1);
        expect(s.current, equals(0.25));
        expect(s.target, equals(0.25));
        expect(s.isSettled, isTrue);
      });

      test('snaps when oldValue is null or rampTime <= 0', () {
        final s = SmoothedValue(0.0);
        s.configure(sampleRate: 1000.0, rampTime: 0.1);

        s.updateFrom(null, 0.8, 0.1);
        expect(s.current, equals(0.8));
        expect(s.target, equals(0.8));
        expect(s.isSettled, isTrue);

        s.updateFrom(0.8, 0.2, 0.0);
        expect(s.current, equals(0.2));
        expect(s.target, equals(0.2));
        expect(s.isSettled, isTrue);
      });

      test('glides when oldValue is non-null and rampTime > 0', () {
        final s = SmoothedValue(0.0);
        s.configure(sampleRate: 1000.0, rampTime: 0.1);

        s.updateFrom(0.0, 1.0, 0.1);
        expect(s.current, equals(0.0));
        expect(s.target, equals(1.0));
        expect(s.isSettled, isFalse);
      });

      test('clamps target to min and max bounds', () {
        final s = SmoothedValue(0.5);
        s.configure(sampleRate: 1000.0, rampTime: 0.1);

        s.updateFrom(0.5, 2.5, 0.1, min: 0.0, max: 1.0);
        expect(s.target, equals(1.0));
        expect(s.isSettled, isFalse);

        s.updateFrom(null, -3.0, 0.1, min: 0.0, max: 1.0);
        expect(s.current, equals(0.0));
        expect(s.target, equals(0.0));
        expect(s.isSettled, isTrue);
      });
    });
  });
}
