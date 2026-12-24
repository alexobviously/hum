import 'dart:math' as math;
import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:test/test.dart';

/// Estimates the dominant frequency of [samples] using a single-resolution DFT
/// scan over `[minHz, maxHz]` (in Hz) with a Hann window.
double _measureDominantFreq(
  Float32List samples,
  int sampleRate, {
  required double minHz,
  required double maxHz,
  double stepHz = 2.0,
}) {
  final n = samples.length;
  double bestHz = 0.0;
  double bestMagSq = -1.0;

  for (double hz = minHz; hz <= maxHz; hz += stepHz) {
    final w = 2.0 * math.pi * hz / sampleRate;
    double re = 0.0;
    double im = 0.0;
    for (int i = 0; i < n; i++) {
      final win = 0.5 * (1.0 - math.cos(2.0 * math.pi * i / (n - 1)));
      final s = samples[i] * win;
      re += s * math.cos(w * i);
      im -= s * math.sin(w * i);
    }
    final magSq = re * re + im * im;
    if (magSq > bestMagSq) {
      bestMagSq = magSq;
      bestHz = hz;
    }
  }
  return bestHz;
}

/// Processes [input] through [proc] in chunks of [vectorSize] and returns the
/// concatenated output.
Float32List _renderMono(
  PitchShifterProcessor proc,
  Float32List input, {
  int sampleRate = 48000,
  int vectorSize = 128,
}) {
  final total = input.length;
  final out = Float32List(total);
  final inBlock = Float32List(vectorSize);
  final outBlock = Float32List(vectorSize);
  final ctx = ProcessContext(sampleRate: sampleRate, vectorSize: vectorSize);

  for (int offset = 0; offset < total; offset += vectorSize) {
    final end = math.min(offset + vectorSize, total);
    final count = end - offset;
    if (count < vectorSize) inBlock.fillRange(0, vectorSize, 0.0);
    inBlock.setRange(0, count, input, offset);
    proc.process(ctx, [inBlock], [outBlock]);
    out.setRange(offset, end, outBlock);
  }
  return out;
}

Float32List _sine(double freq, int length, int sampleRate) {
  final buf = Float32List(length);
  for (int i = 0; i < length; i++) {
    buf[i] = math.sin(2.0 * math.pi * freq * i / sampleRate);
  }
  return buf;
}

void main() {
  group('PitchShifter node', () {
    test('declares expected inlets, outlets, and extension', () {
      final osc = SineOscillator(frequency: const .value(440));
      final mono = PitchShifter.mono(input: osc.outlet);

      expect(mono.numChannels, equals(1));
      // semitones, windowSize, feedback, damp, mix, audioIn
      expect(mono.inlets.length, equals(6));
      expect(mono.outlets.length, equals(1));
      expect(mono.outlet, equals(mono.outlets.first));

      final ext = osc.outlet.pitchShifter(semitones: const .value(7));
      expect(ext.numChannels, equals(1));

      final oscL = SineOscillator(frequency: const .value(440));
      final oscR = SineOscillator(frequency: const .value(880));
      final stereo = PitchShifter.stereo(
        leftInput: oscL.outlet,
        rightInput: oscR.outlet,
      );

      expect(stereo.numChannels, equals(2));
      // semitones, windowSize, feedback, damp, mix, inL, inR
      expect(stereo.inlets.length, equals(7));
      expect(stereo.outlets.length, equals(2));
      expect(stereo.left, equals(stereo.outlets[0]));
      expect(stereo.right, equals(stereo.outlets[1]));
    });

    test('reports validation errors for invalid parameters', () {
      final osc = SineOscillator(frequency: const .value(440));
      final bad = PitchShifter(
        channels: const [],
        interpTime: -0.1,
      );
      expect(bad.errors, hasLength(2));

      final ok = PitchShifter.mono(input: osc.outlet);
      expect(ok.errors, isEmpty);
      expect(ok.fixedProps, equals([1, 0.2]));
    });

    test('unison (0 semitones) preserves frequency and amplitude', () {
      const sampleRate = 48000;
      const inputHz = 440.0;
      const total = 12000;
      final input = _sine(inputHz, total, sampleRate);
      final proc = PitchShifterProcessor(
        numChannels: 1,
        semitones: 0.0,
        windowSize: 0.05,
        mix: 1.0,
      );

      final output = _renderMono(proc, input, sampleRate: sampleRate);
      // Skip initial fill delay (~0.5 * 0.05s = 1200 samples).
      final steady = Float32List.sublistView(output, 4000, 12000);

      double peak = 0.0;
      for (int i = 0; i < steady.length; i++) {
        final a = steady[i].abs();
        if (a > peak) peak = a;
      }
      expect(peak, closeTo(1.0, 0.02));

      final measured = _measureDominantFreq(
        steady,
        sampleRate,
        minHz: 300,
        maxHz: 600,
        stepHz: 1.0,
      );
      expect(measured, closeTo(inputHz, 3.0));
    });

    test('shifts +12 semitones to double frequency', () {
      const sampleRate = 48000;
      const inputHz = 440.0;
      const total = 16384;
      final input = _sine(inputHz, total, sampleRate);
      final proc = PitchShifterProcessor(
        numChannels: 1,
        semitones: 12.0,
        windowSize: 0.05,
        mix: 1.0,
      );

      final output = _renderMono(proc, input, sampleRate: sampleRate);
      final steady = Float32List.sublistView(output, 4096, total);
      final measured = _measureDominantFreq(
        steady,
        sampleRate,
        minHz: 600,
        maxHz: 1100,
        stepHz: 2.0,
      );
      expect(measured, closeTo(880.0, 10.0));
    });

    test('shifts -12 semitones to halve frequency', () {
      const sampleRate = 48000;
      const inputHz = 440.0;
      const total = 16384;
      final input = _sine(inputHz, total, sampleRate);
      final proc = PitchShifterProcessor(
        numChannels: 1,
        semitones: -12.0,
        windowSize: 0.05,
        mix: 1.0,
      );

      final output = _renderMono(proc, input, sampleRate: sampleRate);
      final steady = Float32List.sublistView(output, 4096, total);
      final measured = _measureDominantFreq(
        steady,
        sampleRate,
        minHz: 120,
        maxHz: 360,
        stepHz: 2.0,
      );
      expect(measured, closeTo(220.0, 10.0));
    });

    test('shifts +7 semitones (perfect fifth)', () {
      const sampleRate = 48000;
      const inputHz = 400.0;
      final expectedHz = inputHz * math.pow(2.0, 7.0 / 12.0);
      const total = 16384;
      final input = _sine(inputHz, total, sampleRate);
      final proc = PitchShifterProcessor(
        numChannels: 1,
        semitones: 7.0,
        windowSize: 0.05,
        mix: 1.0,
      );

      final output = _renderMono(proc, input, sampleRate: sampleRate);
      final steady = Float32List.sublistView(output, 4096, total);
      final measured = _measureDominantFreq(
        steady,
        sampleRate,
        minHz: 450,
        maxHz: 750,
        stepHz: 2.0,
      );
      expect(measured, closeTo(expectedHz, 10.0));
    });

    test('mix = 0.0 passes dry input with zero latency', () {
      const sampleRate = 48000;
      const vectorSize = 64;
      final input = _sine(440.0, vectorSize, sampleRate);
      final out = Float32List(vectorSize);
      final proc = PitchShifterProcessor(
        numChannels: 1,
        semitones: 12.0,
        mix: 0.0,
      );

      proc.process(
        const ProcessContext(sampleRate: sampleRate, vectorSize: vectorSize),
        [input],
        [out],
      );

      for (int i = 0; i < vectorSize; i++) {
        expect(out[i], closeTo(input[i], 1e-6));
      }
    });

    test('stereo channels stay phase-locked and isolated', () {
      const sampleRate = 48000;
      const vectorSize = 128;
      const blocks = 40;
      final ctx = const ProcessContext(
        sampleRate: sampleRate,
        vectorSize: vectorSize,
      );
      final proc = PitchShifterProcessor(
        numChannels: 2,
        semitones: 7.0,
        windowSize: 0.04,
        mix: 1.0,
      );

      final inL = Float32List(vectorSize);
      final inR = Float32List(vectorSize);
      final outL = Float32List(vectorSize);
      final outR = Float32List(vectorSize);

      // Identical L/R inputs must yield identical L/R outputs.
      for (int b = 0; b < blocks; b++) {
        for (int i = 0; i < vectorSize; i++) {
          final s = math.sin(
            2.0 * math.pi * 440.0 * (b * vectorSize + i) / sampleRate,
          );
          inL[i] = s;
          inR[i] = s;
        }
        proc.process(ctx, [inL, inR], [outL, outR]);
        for (int i = 0; i < vectorSize; i++) {
          expect(outL[i], equals(outR[i]));
        }
      }

      // Silence on R must produce silence on R even while L carries audio.
      final procIso = PitchShifterProcessor(
        numChannels: 2,
        semitones: 12.0,
        windowSize: 0.04,
        mix: 1.0,
      );
      inR.fillRange(0, vectorSize, 0.0);
      for (int b = 0; b < blocks; b++) {
        procIso.process(ctx, [inL, inR], [outL, outR]);
        for (int i = 0; i < vectorSize; i++) {
          expect(outR[i], equals(0.0));
        }
      }
    });

    test('feedback sustains decaying shifted energy', () {
      const sampleRate = 48000;
      const total = 24000;
      final input = Float32List(total);
      final burst = _sine(440.0, 2000, sampleRate);
      input.setRange(0, burst.length, burst);

      final noFb = _renderMono(
        PitchShifterProcessor(
          numChannels: 1,
          semitones: 12.0,
          windowSize: 0.04,
          feedback: 0.0,
          mix: 1.0,
        ),
        input,
        sampleRate: sampleRate,
      );
      final withFb = _renderMono(
        PitchShifterProcessor(
          numChannels: 1,
          semitones: 12.0,
          windowSize: 0.04,
          feedback: 0.65,
          damp: 0.2,
          mix: 1.0,
        ),
        input,
        sampleRate: sampleRate,
      );

      double energyNoFb = 0.0;
      double energyWithFb = 0.0;
      for (int i = 6000; i < 12000; i++) {
        energyNoFb += noFb[i] * noFb[i];
        energyWithFb += withFb[i] * withFb[i];
      }

      expect(energyNoFb, lessThan(1e-4));
      expect(energyWithFb, greaterThan(0.1));
    });

    test('supports update(), CV inlets, and extreme parameter clamping', () {
      const sampleRate = 48000;
      const vectorSize = 128;
      final ctx = const ProcessContext(
        sampleRate: sampleRate,
        vectorSize: vectorSize,
      );

      final proc = PitchShifterProcessor(
        numChannels: 1,
        semitones: null,
        windowSize: null,
        feedback: 0.0,
        damp: 0.0,
        mix: 1.0,
        interpTime: 0.01,
      );

      final stBuf = Float32List(vectorSize)..fillRange(0, vectorSize, 100.0);
      final winBuf = Float32List(vectorSize)..fillRange(0, vectorSize, 0.00001);
      final fbBuf = Float32List(vectorSize)..fillRange(0, vectorSize, 0.0);
      final dampBuf = Float32List(vectorSize)..fillRange(0, vectorSize, 0.0);
      final mixBuf = Float32List(vectorSize)..fillRange(0, vectorSize, 1.0);
      final audio = _sine(440.0, vectorSize, sampleRate);
      final out = Float32List(vectorSize);

      for (int b = 0; b < 20; b++) {
        proc.process(
          ctx,
          [stBuf, winBuf, fbBuf, dampBuf, mixBuf, audio],
          [out],
        );
        for (int i = 0; i < vectorSize; i++) {
          expect(out[i].isFinite, isTrue);
        }
      }

      proc.update((
        semitones: -100.0,
        windowSize: 5.0,
        feedback: 0.3,
        damp: 0.5,
        mix: 0.7,
        maxWindowSize: 0.2,
        interpTime: 0.0,
      ));
      proc.process(ctx, [stBuf, winBuf, fbBuf, dampBuf, mixBuf, audio], [out]);
      for (int i = 0; i < vectorSize; i++) {
        expect(out[i].isFinite, isTrue);
      }
    });
  });
}
