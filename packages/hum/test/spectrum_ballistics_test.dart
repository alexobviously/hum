import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:test/test.dart';

SpectrumReading _toneReading({
  required double hz,
  double amplitude = 1.0,
  int sampleRate = 48000,
  int fftSize = 1024,
}) {
  final bins = Float32List(fftSize ~/ 2 + 1);
  final bin = ((hz * fftSize) / sampleRate).round().clamp(0, bins.length - 1);
  bins[bin] = amplitude;
  return SpectrumReading(
    magnitudes: bins,
    sampleRate: sampleRate,
    fftSize: fftSize,
  );
}

void main() {
  group('SpectrumBallistics', () {
    test('validates configuration', () {
      expect(
        () => SpectrumBallistics(
          config: const SpectrumBallisticsConfig(bandCount: 0),
        ),
        throwsArgumentError,
      );
      expect(
        () => SpectrumBallistics(
          config: const SpectrumBallisticsConfig(minFrequency: 0.0),
        ),
        throwsArgumentError,
      );
      expect(
        () => SpectrumBallistics(
          config: const SpectrumBallisticsConfig(
            minFrequency: 1000.0,
            maxFrequency: 500.0,
          ),
        ),
        throwsArgumentError,
      );
    });

    test('normalises dB values within [minDb, maxDb]', () {
      final ballistics = SpectrumBallistics(
        config: const SpectrumBallisticsConfig(minDb: -60.0, maxDb: 0.0),
      );

      expect(ballistics.normaliseDb(-60.0), 0.0);
      expect(ballistics.normaliseDb(-90.0), 0.0);
      expect(ballistics.normaliseDb(-30.0), closeTo(0.5, 1e-6));
      expect(ballistics.normaliseDb(0.0), 1.0);
      expect(ballistics.normaliseDb(6.0), 1.0);
    });

    test('maps tones into expected logarithmically spaced bands', () {
      final ballistics = SpectrumBallistics(
        config: const SpectrumBallisticsConfig(
          bandCount: 24,
          minFrequency: 40.0,
          maxFrequency: 16000.0,
          minDb: -72.0,
          maxDb: 0.0,
          attackSeconds: 0.0,
        ),
      );

      // 1 kHz tone should land near the middle of a 40..16000 Hz log span.
      ballistics.setImmediate(_toneReading(hz: 1000.0));

      int peakBand = 0;
      for (int b = 1; b < ballistics.bandCount; b++) {
        if (ballistics.levels[b] > ballistics.levels[peakBand]) {
          peakBand = b;
        }
      }

      expect(ballistics.levels[peakBand], closeTo(1.0, 1e-3));
      expect(
        ballistics.bandCenterHz[peakBand],
        closeTo(1000.0, 200.0),
      );
      // Band center frequencies must be strictly increasing.
      for (int b = 1; b < ballistics.bandCount; b++) {
        expect(
          ballistics.bandCenterHz[b],
          greaterThan(ballistics.bandCenterHz[b - 1]),
        );
      }
    });

    test('preserves maximum transient across multiple ingests before tick', () {
      final ballistics = SpectrumBallistics(
        config: const SpectrumBallisticsConfig(
          bandCount: 16,
          minDb: -60.0,
          maxDb: 0.0,
          attackSeconds: 0.0,
        ),
      );

      // Loud 1 kHz transient followed by silence before the next display tick.
      ballistics.ingest(_toneReading(hz: 1000.0, amplitude: 1.0));
      ballistics.ingest(_toneReading(hz: 1000.0, amplitude: 0.0));

      expect(ballistics.tick(1 / 60), isTrue);
      final maxLevel = ballistics.levels.reduce((a, b) => a > b ? a : b);
      expect(maxLevel, closeTo(1.0, 1e-3));
    });

    test('decays smoothly, holds peak-hold, and settles to idle', () {
      final ballistics = SpectrumBallistics(
        config: const SpectrumBallisticsConfig(
          bandCount: 16,
          minDb: -60.0,
          maxDb: 0.0,
          attackSeconds: 0.0,
          releaseDbPerSec: 30.0,
          peakHoldSeconds: 0.5,
          peakHoldDecayDbPerSec: 60.0,
        ),
      );

      ballistics.ingest(_toneReading(hz: 1000.0, amplitude: 0.5));
      expect(ballistics.tick(0.016), isTrue);

      int activeBand = 0;
      for (int b = 1; b < ballistics.bandCount; b++) {
        if (ballistics.levelsDb[b] > ballistics.levelsDb[activeBand]) {
          activeBand = b;
        }
      }

      final initialDb = ballistics.levelsDb[activeBand];
      expect(initialDb, closeTo(gainToDb(0.5), 0.5));
      expect(ballistics.peakHoldDb[activeBand], closeTo(initialDb, 1e-6));

      // Advance 0.25s without new signal: bar decays, peak-hold stays frozen.
      for (int i = 0; i < 5; i++) {
        ballistics.tick(0.05);
      }
      expect(ballistics.levelsDb[activeBand], lessThan(initialDb - 5.0));
      expect(ballistics.peakHoldDb[activeBand], closeTo(initialDb, 1e-6));

      // Advance until fully settled.
      bool active = true;
      for (int i = 0; i < 60; i++) {
        active = ballistics.tick(0.05);
      }
      expect(active, isFalse);
      expect(ballistics.levelsDb[activeBand], equals(-60.0));
      expect(ballistics.levels[activeBand], equals(0.0));
      expect(ballistics.peakHoldDb[activeBand], equals(-60.0));
      expect(ballistics.peakHold[activeBand], equals(0.0));
    });

    test('applies spectral tilt anchored at 1 kHz', () {
      final flat = SpectrumBallistics(
        config: const SpectrumBallisticsConfig(
          bandCount: 16,
          minDb: -72.0,
          maxDb: 0.0,
          tiltDbPerOctave: 0.0,
        ),
      );
      final tilted = SpectrumBallistics(
        config: const SpectrumBallisticsConfig(
          bandCount: 16,
          minDb: -72.0,
          maxDb: 0.0,
          tiltDbPerOctave: 3.0,
        ),
      );

      // Equal -24 dB tones at 250 Hz (-2 oct from 1k) and 4 kHz (+2 oct).
      const amp = 0.063095734; // ~ -24 dB
      final bins = Float32List(513);
      bins[(250 * 1024 / 48000).round()] = amp;
      bins[(4000 * 1024 / 48000).round()] = amp;
      final reading = SpectrumReading(
        magnitudes: bins,
        sampleRate: 48000,
        fftSize: 1024,
      );

      flat.setImmediate(reading);
      tilted.setImmediate(reading);

      // High band should be boosted relative to low band under positive tilt.
      final lowBand = 4;
      final highBand = 12;
      final flatDiff = flat.levelsDb[highBand] - flat.levelsDb[lowBand];
      final tiltedDiff = tilted.levelsDb[highBand] - tilted.levelsDb[lowBand];
      expect(tiltedDiff, greaterThan(flatDiff + 6.0));
    });

    test('supports resizing via config setter and reset()', () {
      final ballistics = SpectrumBallistics(
        config: const SpectrumBallisticsConfig(bandCount: 16),
      );
      ballistics.setImmediate(_toneReading(hz: 1000.0));
      expect(ballistics.bandCount, equals(16));

      ballistics.config = ballistics.config.copyWith(bandCount: 32);
      expect(ballistics.bandCount, equals(32));
      expect(ballistics.levels.length, equals(32));
      expect(ballistics.bandCenterHz.length, equals(32));

      ballistics.setImmediate(_toneReading(hz: 1000.0));
      ballistics.reset();
      for (int b = 0; b < ballistics.bandCount; b++) {
        expect(ballistics.levels[b], equals(0.0));
        expect(ballistics.peakHold[b], equals(0.0));
      }
    });
  });
}
