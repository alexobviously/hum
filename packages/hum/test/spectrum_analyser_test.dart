import 'dart:math' as math;

import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

void main() {
  group('SpectrumAnalyser validation & properties', () {
    test('reports validation errors for invalid configuration', () {
      final osc = SineOscillator(frequency: const .value(440));

      expect(SpectrumAnalyser(inputs: const []).errors, isNotEmpty);
      expect(
        SpectrumAnalyser.mono(input: osc.outlet, fftSize: 1).errors,
        isNotEmpty,
      );
      expect(
        SpectrumAnalyser.mono(input: osc.outlet, fftSize: 1000).errors,
        isNotEmpty,
      );
      expect(
        SpectrumAnalyser.mono(input: osc.outlet, hopSize: 0).errors,
        isNotEmpty,
      );
      expect(
        SpectrumAnalyser.mono(input: osc.outlet, hopSize: -64).errors,
        isNotEmpty,
      );
      expect(
        SpectrumAnalyser.mono(input: osc.outlet, fftSize: 1024).errors,
        isEmpty,
      );
    });

    test('computes default effectiveHopSize including fftSize == 2', () {
      final osc = SineOscillator(frequency: const .value(440));
      expect(
        SpectrumAnalyser.mono(
          input: osc.outlet,
          fftSize: 1024,
        ).effectiveHopSize,
        equals(256),
      );
      expect(
        SpectrumAnalyser.mono(input: osc.outlet, fftSize: 2).effectiveHopSize,
        equals(1),
      );
      expect(
        SpectrumAnalyser.mono(
          input: osc.outlet,
          fftSize: 1024,
          hopSize: 512,
        ).effectiveHopSize,
        equals(512),
      );
    });
  });

  group('SpectrumAnalyser DSP & SyncAudioHost telemetry', () {
    test('detects bin-centered sine wave amplitude and frequency', () {
      const sampleRate = 48000;
      const fftSize = 1024;
      const targetBin = 20;
      final targetHz = (targetBin * sampleRate) / fftSize;

      final host = SyncAudioHost(
        context: const ProcessContext(
          sampleRate: sampleRate,
          vectorSize: 128,
        ),
        telemetryInterval: const Duration(milliseconds: 5),
      );

      final osc = SineOscillator(frequency: .value(targetHz));
      final analyser = osc.outlet.spectrumAnalyser(
        fftSize: fftSize,
        hopSize: 256,
        window: .hann,
      );
      final sink = Out(channels: [analyser.outlet]);

      expect(host.setGraph(root: sink), isEmpty);
      final channel = analyser.telemetry(host)!;

      // Render enough blocks to fill fftSize and flush telemetry.
      for (int i = 0; i < 16; i++) {
        host.process();
      }

      final reading = channel.latest;
      expect(reading, isNotNull);
      expect(reading!.sampleRate, equals(sampleRate));
      expect(reading.fftSize, equals(fftSize));
      expect(reading.binCount, equals(fftSize ~/ 2 + 1));
      expect(reading.binWidthHz, closeTo(sampleRate / fftSize, 1e-9));
      expect(reading.peakBin, equals(targetBin));
      expect(reading.peakFrequency, closeTo(targetHz, 1e-6));
      expect(reading.peakMagnitude, closeTo(1.0, 0.02));
      expect(reading.magnitudeDb(targetBin), closeTo(0.0, 0.2));
      expect(reading.toString(), contains('SpectrumReading'));
    });

    test('passes stereo audio through untouched while analysing mono sum', () {
      const sampleRate = 48000;
      const fftSize = 512;
      final hzL = (10 * sampleRate) / fftSize;
      final hzR = (40 * sampleRate) / fftSize;

      final host = SyncAudioHost(
        context: const ProcessContext(
          sampleRate: sampleRate,
          vectorSize: 128,
        ),
        telemetryInterval: const Duration(milliseconds: 5),
      );

      final oscL = SineOscillator(frequency: .value(hzL));
      final oscR = SineOscillator(frequency: .value(hzR));
      final analyser = SpectrumAnalyser.stereo(
        left: oscL.outlet,
        right: oscR.outlet,
        fftSize: fftSize,
        hopSize: 128,
      );
      final sink = Out(channels: [analyser.left, analyser.right]);

      expect(host.setGraph(root: sink), isEmpty);
      final channel = analyser.telemetry(host)!;

      for (int i = 0; i < 12; i++) {
        host.process();
      }

      // Mono mixdown is 0.5 * (L + R), so each tone should read ~0.5.
      final reading = channel.latest!;
      expect(reading.magnitudes[10], closeTo(0.5, 0.02));
      expect(reading.magnitudes[40], closeTo(0.5, 0.02));

      // Verify stereo outputs stayed distinct (not collapsed to mono).
      host.process();
      double diffSum = 0.0;
      for (int i = 0; i < 128; i++) {
        diffSum += (host.outputs[0][i] - host.outputs[1][i]).abs();
      }
      expect(diffSum, greaterThan(1.0));
    });

    test('handles silence cleanly without NaN or Inf', () {
      final host = SyncAudioHost(
        context: const ProcessContext(sampleRate: 44100, vectorSize: 128),
        telemetryInterval: const Duration(milliseconds: 5),
      );

      final silence = Mult.mono(
        input: SineOscillator(frequency: const .value(440)).outlet,
        value: const .value(0.0),
      );
      final analyser = silence.outlet.spectrumAnalyser(
        fftSize: 256,
        hopSize: 128,
      );
      expect(host.setGraph(root: Out(channels: [analyser.outlet])), isEmpty);
      final channel = analyser.telemetry(host)!;

      for (int i = 0; i < 8; i++) {
        host.process();
      }

      final reading = channel.latest!;
      for (int i = 0; i < reading.binCount; i++) {
        expect(reading.magnitudes[i], equals(0.0));
        expect(reading.magnitudeDb(i), equals(-120.0));
      }
    });

    test('does not alias previous SpectrumReading across flushes', () {
      const sampleRate = 48000;
      const fftSize = 256;
      final hzA = (8 * sampleRate) / fftSize;
      final hzB = (32 * sampleRate) / fftSize;

      final host = SyncAudioHost(
        context: const ProcessContext(sampleRate: sampleRate, vectorSize: 64),
        telemetryInterval: const Duration(milliseconds: 2),
      );

      final osc = SineOscillator(frequency: .value(hzA));
      final analyser = osc.outlet.spectrumAnalyser(
        fftSize: fftSize,
        hopSize: 64,
      );
      expect(host.setGraph(root: Out(channels: [analyser.outlet])), isEmpty);
      final channel = analyser.telemetry(host)!;

      for (int i = 0; i < 8; i++) {
        host.process();
      }
      final firstReading = channel.latest!;
      expect(firstReading.peakBin, equals(8));
      final firstPeakMag = firstReading.magnitudes[8];

      // Switch oscillator frequency and render until new telemetry arrives.
      host.update(osc, (frequency: hzB));
      for (int i = 0; i < 12; i++) {
        host.process();
      }
      final secondReading = channel.latest!;
      expect(secondReading.peakBin, equals(32));

      // First reading must still hold its original immutable values.
      expect(firstReading.peakBin, equals(8));
      expect(firstReading.magnitudes[8], equals(firstPeakMag));
      expect(firstReading.magnitudes[32], lessThan(0.05));
    });

    test('works as a side-tap via setGraph(taps: [...])', () {
      const sampleRate = 48000;
      const fftSize = 512;
      final hz = (16 * sampleRate) / fftSize;

      final host = SyncAudioHost(
        context: const ProcessContext(sampleRate: sampleRate, vectorSize: 128),
        telemetryInterval: const Duration(milliseconds: 5),
      );

      final osc = SineOscillator(frequency: .value(hz));
      final analyser = osc.outlet.spectrumAnalyser(
        fftSize: fftSize,
        hopSize: 128,
      );
      final sink = Out(channels: [osc.outlet]);

      expect(host.setGraph(root: sink, taps: [analyser]), isEmpty);
      final channel = analyser.telemetry(host)!;

      for (int i = 0; i < 10; i++) {
        host.process();
      }

      expect(channel.latest, isNotNull);
      expect(channel.latest!.peakBin, equals(16));
    });

    test('updates hopSize in-place without rebuilding processor', () {
      final host = SyncAudioHost(
        context: const ProcessContext(sampleRate: 48000, vectorSize: 128),
        telemetryInterval: const Duration(milliseconds: 5),
      );

      final osc = SineOscillator(frequency: const .value(440));
      final a1 = osc.outlet.spectrumAnalyser(fftSize: 256, hopSize: 128);
      expect(host.setGraph(root: Out(channels: [a1.outlet])), isEmpty);
      final id1 = host.currentSnapshot.nodeIds[a1]!;

      final a2 = osc.outlet.spectrumAnalyser(fftSize: 256, hopSize: 64);
      expect(host.setGraph(root: Out(channels: [a2.outlet])), isEmpty);
      final id2 = host.currentSnapshot.nodeIds[a2]!;

      // Same nodeId confirms GraphDiff performed an in-place param update.
      expect(id2, equals(id1));
    });
  });

  group('SpectrumAnalyser DSL integration', () {
    test('works inline in a stereo DSL pipe with tap<SpectrumAnalyser>', () {
      const sampleRate = 48000;
      const fftSize = 512;
      final hz = (24 * sampleRate) / fftSize;

      final host = SyncAudioHost(
        context: const ProcessContext(sampleRate: sampleRate, vectorSize: 128),
        telemetryInterval: const Duration(milliseconds: 5),
      );

      SpectrumAnalyser? tapped;
      final graph =
          sine(hz) >>
          pan(0.0) >>
          spectrum(fftSize: fftSize, hopSize: 128) >>
          tap<SpectrumAnalyser>((n) => tapped = n) >>>
          out;

      expect(host.setGraph(root: graph), isEmpty);
      expect(tapped, isNotNull);
      expect(tapped!.numChannels, equals(2));

      final channel = tapped!.telemetry(host)!;
      for (int i = 0; i < 10; i++) {
        host.process();
      }

      final reading = channel.latest!;
      expect(reading.peakBin, equals(24));
      // Constant-power center pan scales both L and R by sqrt(0.5) ≈ 0.707.
      expect(reading.peakMagnitude, closeTo(math.sqrt(0.5), 0.02));
    });
  });

  group('SpectrumAnalyser IsolateAudioHost telemetry', () {
    test('delivers SpectrumReading across isolate boundary', () async {
      const sampleRate = 48000;
      const fftSize = 512;
      final hz = (12 * sampleRate) / fftSize;

      final host = await IsolateAudioHost.spawn(
        context: const ProcessContext(sampleRate: sampleRate, vectorSize: 128),
        telemetryInterval: const Duration(milliseconds: 5),
      );
      addTearDown(host.dispose);

      final osc = SineOscillator(frequency: .value(hz));
      final analyser = osc.outlet.spectrumAnalyser(
        fftSize: fftSize,
        hopSize: 128,
      );
      expect(host.setGraph(root: Out(channels: [analyser.outlet])), isEmpty);

      final channel = analyser.telemetry(host)!;
      final nextReading = channel.stream.first;

      await host.renderBlocks(12);
      final reading = await nextReading.timeout(const Duration(seconds: 2));

      expect(reading.sampleRate, equals(sampleRate));
      expect(reading.fftSize, equals(fftSize));
      expect(reading.peakBin, equals(12));
      expect(reading.peakMagnitude, closeTo(1.0, 0.02));
    });
  });
}
