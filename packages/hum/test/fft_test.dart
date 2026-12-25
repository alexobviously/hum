import 'dart:math' as math;
import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:test/test.dart';

void main() {
  group('Fft construction & validation', () {
    test('rejects non-power-of-two and sizes < 2', () {
      for (final bad in [-4, 0, 1, 3, 5, 6, 12, 100, 1023, 1025]) {
        expect(() => Fft(bad), throwsArgumentError, reason: 'size=$bad');
      }
    });

    test('exposes size and spectrumLength', () {
      for (final size in [2, 4, 8, 64, 1024, 2048]) {
        final fft = Fft(size);
        expect(fft.size, equals(size));
        expect(fft.spectrumLength, equals(size ~/ 2 + 1));
      }
    });

    test('validates buffer lengths and gains', () {
      final fft = Fft(16);
      final goodRe = Float64List(16);
      final goodIm = Float64List(16);
      final shortBuf = Float64List(8);

      expect(() => fft.forward(shortBuf, goodIm), throwsArgumentError);
      expect(() => fft.forward(goodRe, shortBuf), throwsArgumentError);
      expect(() => fft.forwardReal(shortBuf, goodIm), throwsArgumentError);
      expect(() => fft.inverse(goodRe, shortBuf), throwsArgumentError);

      final shortOut = Float32List(fft.spectrumLength - 1);
      final goodOut = Float32List(fft.spectrumLength);
      expect(
        () => fft.magnitudes(goodRe, goodIm, shortOut),
        throwsArgumentError,
      );
      expect(
        () => fft.magnitudes(goodRe, goodIm, goodOut, coherentGain: 0.0),
        throwsArgumentError,
      );
      expect(
        () => fft.magnitudes(goodRe, goodIm, goodOut, coherentGain: -1.0),
        throwsArgumentError,
      );
      expect(
        () => fft.powerSpectrum(goodRe, goodIm, shortOut),
        throwsArgumentError,
      );
      expect(
        () => fft.powerSpectrum(goodRe, goodIm, goodOut, energyGain: 0.0),
        throwsArgumentError,
      );
    });
  });

  group('Fft forward & inverse', () {
    test('impulse produces flat unit spectrum', () {
      for (final n in [2, 8, 64, 512]) {
        final fft = Fft(n);
        final re = Float64List(n)..[0] = 1.0;
        final im = Float64List(n);

        fft.forward(re, im);

        for (int k = 0; k < n; k++) {
          expect(re[k], closeTo(1.0, 1e-12), reason: 'n=$n bin=$k re');
          expect(im[k], closeTo(0.0, 1e-12), reason: 'n=$n bin=$k im');
        }
      }
    });

    test('matches naive DFT on complex input', () {
      const n = 32;
      final fft = Fft(n);
      final rng = math.Random(42);
      final srcRe = Float64List.fromList([
        for (int i = 0; i < n; i++) rng.nextDouble() * 2.0 - 1.0,
      ]);
      final srcIm = Float64List.fromList([
        for (int i = 0; i < n; i++) rng.nextDouble() * 2.0 - 1.0,
      ]);

      final re = Float64List.fromList(srcRe);
      final im = Float64List.fromList(srcIm);
      fft.forward(re, im);

      for (int k = 0; k < n; k++) {
        double refRe = 0.0;
        double refIm = 0.0;
        for (int t = 0; t < n; t++) {
          final angle = -2.0 * math.pi * k * t / n;
          final c = math.cos(angle);
          final s = math.sin(angle);
          refRe += srcRe[t] * c - srcIm[t] * s;
          refIm += srcRe[t] * s + srcIm[t] * c;
        }
        expect(re[k], closeTo(refRe, 1e-11), reason: 'bin $k re');
        expect(im[k], closeTo(refIm, 1e-11), reason: 'bin $k im');
      }
    });

    test('round-trips complex signals across sizes', () {
      final rng = math.Random(1234);
      for (final n in [2, 4, 16, 128, 1024, 4096]) {
        final fft = Fft(n);
        final origRe = Float64List.fromList([
          for (int i = 0; i < n; i++) rng.nextDouble() * 2.0 - 1.0,
        ]);
        final origIm = Float64List.fromList([
          for (int i = 0; i < n; i++) rng.nextDouble() * 2.0 - 1.0,
        ]);

        final re = Float64List.fromList(origRe);
        final im = Float64List.fromList(origIm);
        fft.forward(re, im);
        fft.inverse(re, im);

        for (int i = 0; i < n; i++) {
          expect(re[i], closeTo(origRe[i], 1e-11), reason: 'n=$n i=$i re');
          expect(im[i], closeTo(origIm[i], 1e-11), reason: 'n=$n i=$i im');
        }
      }
    });

    test('satisfies Parseval theorem', () {
      const n = 512;
      final fft = Fft(n);
      final rng = math.Random(99);
      final re = Float64List.fromList([
        for (int i = 0; i < n; i++) rng.nextDouble() * 2.0 - 1.0,
      ]);
      final im = Float64List.fromList([
        for (int i = 0; i < n; i++) rng.nextDouble() * 2.0 - 1.0,
      ]);

      double timeEnergy = 0.0;
      for (int i = 0; i < n; i++) {
        timeEnergy += re[i] * re[i] + im[i] * im[i];
      }

      fft.forward(re, im);

      double freqEnergy = 0.0;
      for (int k = 0; k < n; k++) {
        freqEnergy += re[k] * re[k] + im[k] * im[k];
      }
      freqEnergy /= n;

      expect(freqEnergy, closeTo(timeEnergy, 1e-10));
    });

    test('forwardReal zeroes stale imaginary buffer', () {
      const n = 64;
      final fft = Fft(n);
      final re = Float64List(n)..fillRange(0, n, 1.0);
      final im = Float64List(n)..fillRange(0, n, 999.0);

      fft.forwardReal(re, im);

      expect(re[0], closeTo(n.toDouble(), 1e-12));
      expect(im[0], closeTo(0.0, 1e-12));
      for (int k = 1; k < n; k++) {
        expect(re[k], closeTo(0.0, 1e-12));
        expect(im[k], closeTo(0.0, 1e-12));
      }
    });
  });

  group('Fft magnitudes & powerSpectrum', () {
    test('normalizes DC, bin-centered sine, and Nyquist accurately', () {
      const n = 1024;
      const targetBin = 37;
      const dcAmp = 0.25;
      const sineAmp = 0.8;
      const nyquistAmp = 0.4;

      final fft = Fft(n);
      final re = Float64List(n);
      final im = Float64List(n);
      for (int i = 0; i < n; i++) {
        re[i] =
            dcAmp +
            sineAmp * math.sin(2.0 * math.pi * targetBin * i / n) +
            nyquistAmp * (i.isEven ? 1.0 : -1.0);
      }

      fft.forwardReal(re, im);

      final mags = Float32List(fft.spectrumLength);
      fft.magnitudes(re, im, mags);

      expect(mags[0], closeTo(dcAmp, 1e-6));
      expect(mags[targetBin], closeTo(sineAmp, 1e-6));
      expect(mags[n ~/ 2], closeTo(nyquistAmp, 1e-6));
      for (int k = 1; k < n ~/ 2; k++) {
        if (k == targetBin) continue;
        expect(mags[k], closeTo(0.0, 1e-6), reason: 'bin $k');
      }
    });

    test('coherentGain normalizes windowed bin-centered sinusoids to 1.0', () {
      const n = 1024;
      const targetBin = 50;
      final fft = Fft(n);
      final window = Float64List(n);
      final re = Float64List(n);
      final im = Float64List(n);
      final mags = Float64List(fft.spectrumLength);

      for (final type in WindowFunction.values) {
        final gain = fillWindow(window, type, periodic: true);
        for (int i = 0; i < n; i++) {
          re[i] = math.cos(2.0 * math.pi * targetBin * i / n);
        }
        applyWindow(window, re);
        fft.forwardReal(re, im);
        fft.magnitudes(re, im, mags, coherentGain: gain);

        expect(
          mags[targetBin],
          closeTo(1.0, 1e-6),
          reason: '$type peak amplitude',
        );
      }
    });

    test('powerSpectrum preserves mean-square power', () {
      const n = 512;
      final fft = Fft(n);
      final re = Float64List(n);
      final im = Float64List(n);
      double timeMeanSq = 0.0;
      for (int i = 0; i < n; i++) {
        final s =
            0.3 +
            0.7 * math.sin(2.0 * math.pi * 11 * i / n) +
            0.5 * math.cos(2.0 * math.pi * 73 * i / n) +
            0.2 * (i.isEven ? 1.0 : -1.0);
        re[i] = s;
        timeMeanSq += s * s;
      }
      timeMeanSq /= n;

      fft.forwardReal(re, im);

      final power = Float64List(fft.spectrumLength);
      fft.powerSpectrum(re, im, power);

      double freqPower = 0.0;
      for (int k = 0; k < power.length; k++) {
        freqPower += power[k];
      }
      expect(freqPower, closeTo(timeMeanSq, 1e-12));

      // Also verify windowed power preservation with Hann energy gain.
      final window = createWindow(n, .hann, periodic: true);
      final eGain = windowEnergyGain(window);
      for (int i = 0; i < n; i++) {
        re[i] = math.sin(2.0 * math.pi * 23 * i / n);
      }
      applyWindow(window, re);
      fft.forwardReal(re, im);
      fft.powerSpectrum(re, im, power, energyGain: eGain);

      double windowedPower = 0.0;
      for (int k = 0; k < power.length; k++) {
        windowedPower += power[k];
      }
      // Mean-square power of unit sine is 0.5.
      expect(windowedPower, closeTo(0.5, 1e-6));
    });
  });
}
