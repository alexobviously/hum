import 'package:hum/hum.dart';
import 'package:test/test.dart';

void main() {
  group('MeterBallistics', () {
    test('normalises dB values within [minDb, maxDb]', () {
      final ballistics = MeterBallistics(
        config: const MeterBallisticsConfig(minDb: -60.0, maxDb: 0.0),
      );

      expect(ballistics.normaliseDb(-60.0), 0.0);
      expect(ballistics.normaliseDb(-90.0), 0.0);
      expect(ballistics.normaliseDb(-30.0), closeTo(0.5, 1e-6));
      expect(ballistics.normaliseDb(0.0), 1.0);
      expect(ballistics.normaliseDb(6.0), 1.0);
    });

    test('preserves maximum transient peak across multiple ingests', () {
      final ballistics = MeterBallistics(
        config: const MeterBallisticsConfig(minDb: -60.0, maxDb: 0.0),
      );

      // Loud transient followed by quiet reading before the next tick.
      ballistics.ingest(
        const MeterReading([ChannelLevel(peak: 1.0, rms: 0.5)]),
      );
      ballistics.ingest(
        const MeterReading([ChannelLevel(peak: 0.01, rms: 0.01)]),
      );

      expect(ballistics.tick(1 / 60), isTrue);
      expect(ballistics.channelCount, 1);
      expect(ballistics.channels[0].peakDb, closeTo(0.0, 1e-3));
      expect(ballistics.channels[0].clipped, isTrue);
      expect(ballistics.clipped, isTrue);
    });

    test('decays peak, holds peak-hold, and settles to idle', () {
      final ballistics = MeterBallistics(
        config: const MeterBallisticsConfig(
          minDb: -60.0,
          maxDb: 0.0,
          peakDecayDbPerSec: 30.0,
          rmsAttackSeconds: 0.01,
          rmsReleaseSeconds: 0.05,
          peakHoldSeconds: 0.5,
          peakHoldDecayDbPerSec: 60.0,
        ),
      );

      ballistics.ingest(
        const MeterReading([
          ChannelLevel(peak: 0.5, rms: 0.5),
          ChannelLevel(peak: 0.25, rms: 0.25),
        ]),
      );

      // Initial frame latches peak (~-6.02 dB on L, ~-12.04 dB on R).
      expect(ballistics.tick(0.016), isTrue);
      final initialPeakL = ballistics.channels[0].peakDb;
      expect(initialPeakL, closeTo(gainToDb(0.5), 1e-2));
      expect(ballistics.channels[0].peakHoldDb, closeTo(initialPeakL, 1e-2));

      // Advance 0.25s without new signal: peak decays, peak-hold stays frozen.
      for (int i = 0; i < 5; i++) {
        ballistics.tick(0.05);
      }
      expect(ballistics.channels[0].peakDb, lessThan(initialPeakL - 5.0));
      expect(ballistics.channels[0].peakHoldDb, closeTo(initialPeakL, 1e-2));

      // Advance past hold time until fully settled.
      bool active = true;
      for (int i = 0; i < 60; i++) {
        active = ballistics.tick(0.05);
      }
      expect(active, isFalse);
      expect(ballistics.channels[0].peakDb, -60.0);
      expect(ballistics.channels[0].rmsDb, -60.0);
      expect(ballistics.channels[0].peakHoldDb, -60.0);
    });

    test('setImmediate snaps without decay and clearClip resets latch', () {
      final ballistics = MeterBallistics();
      ballistics.setImmediate(
        const MeterReading([ChannelLevel(peak: 1.0, rms: 0.5)]),
      );

      expect(ballistics.channels[0].peakDb, closeTo(0.0, 1e-3));
      expect(ballistics.channels[0].rmsDb, closeTo(gainToDb(0.5), 1e-2));
      expect(ballistics.clipped, isTrue);

      ballistics.clearClip();
      expect(ballistics.clipped, isFalse);

      ballistics.reset();
      expect(ballistics.channels[0].peakDb, ballistics.config.minDb);
    });
  });
}
