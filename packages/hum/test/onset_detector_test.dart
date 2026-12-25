import 'dart:math' as math;
import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

/// Generates an AudioBuffer containing percussive bursts at the given sample
/// offsets.
AudioBuffer _burstBuffer({
  required int length,
  required int sampleRate,
  required List<int> onsetSamples,
  double frequency = 440.0,
  double decaySeconds = 0.04,
}) {
  final samples = Float32List(length);
  final decayRate = 1.0 / (decaySeconds * sampleRate);
  for (final start in onsetSamples) {
    for (int i = start; i < length; i++) {
      final dt = i - start;
      final env = math.exp(-dt * decayRate);
      if (env < 1e-4) break;
      samples[i] += env * math.sin(2.0 * math.pi * frequency * dt / sampleRate);
    }
  }
  return AudioBuffer(channels: [samples], sampleRate: sampleRate);
}

void main() {
  group('OnsetDetector validation', () {
    test('reports errors for invalid configuration', () {
      final osc = SineOscillator(frequency: const .value(440));
      expect(
        OnsetDetector(input: osc.outlet, threshold: 0.0).errors,
        isNotEmpty,
      );
      expect(
        OnsetDetector(input: osc.outlet, lockout: -0.01).errors,
        isNotEmpty,
      );
      expect(
        OnsetDetector(input: osc.outlet, minRms: -0.1).errors,
        isNotEmpty,
      );
      expect(
        OnsetDetector(input: osc.outlet, fftSize: 500).errors,
        isNotEmpty,
      );
      expect(
        OnsetDetector(input: osc.outlet, hopSize: 0).errors,
        isNotEmpty,
      );
      expect(OnsetDetector(input: osc.outlet).errors, isEmpty);
    });
  });

  group('OnsetDetector modes', () {
    for (final mode in OnsetMode.values) {
      test('detects distinct percussive hits in $mode mode', () {
        const sampleRate = 48000;
        const vectorSize = 64;
        // 3 hits spaced 250 ms apart (12000 samples apart).
        final hits = [2400, 14400, 26400];
        final totalSamples = 36000;

        final host = SyncAudioHost(
          context: const ProcessContext(
            sampleRate: sampleRate,
            vectorSize: vectorSize,
          ),
          telemetryInterval: const Duration(milliseconds: 5),
        );

        final buf = _burstBuffer(
          length: totalSamples,
          sampleRate: sampleRate,
          onsetSamples: hits,
          frequency: mode == .hfc ? 3000.0 : 440.0,
        );
        final handle = host.loadBuffer(buf);
        final player = SamplePlayer(buffer: handle);
        final detector = player.outlet.onsetDetector(
          mode: mode,
          threshold: 1.5,
          lockout: 0.1,
          minRms: 0.01,
          fftSize: 512,
          hopSize: 128,
        );
        final sink = Out(channels: [detector.audio, detector.trigger]);
        expect(host.setGraph(root: sink), isEmpty);

        final triggerSamples = <int>[];
        final blocks = totalSamples ~/ vectorSize;
        for (int b = 0; b < blocks; b++) {
          host.process();
          final trig = host.outputs[1];
          for (int i = 0; i < vectorSize; i++) {
            if (trig[i] > 0.5) {
              triggerSamples.add(b * vectorSize + i);
            }
          }
        }

        expect(
          triggerSamples.length,
          equals(hits.length),
          reason: 'mode=$mode triggers=$triggerSamples',
        );
        for (int h = 0; h < hits.length; h++) {
          // Energy triggers within a few ms; FFT modes within 1-2 hops.
          final maxLatencySamples = mode == .energy ? 256 : 768;
          final delta = triggerSamples[h] - hits[h];
          expect(
            delta,
            inInclusiveRange(0, maxLatencySamples),
            reason: 'mode=$mode hit $h delta=$delta',
          );
        }
      });
    }

    test('spectralFlux detects legato pitch change at constant amplitude', () {
      const sampleRate = 48000;
      const vectorSize = 64;
      const changeSample = 9600;
      const totalSamples = 19200;

      // Constant-amplitude sine jumping from 220 Hz to 660 Hz mid-stream.
      final samples = Float32List(totalSamples);
      double phase = 0.0;
      for (int i = 0; i < totalSamples; i++) {
        final hz = i < changeSample ? 220.0 : 660.0;
        samples[i] = 0.5 * math.sin(2.0 * math.pi * phase);
        phase += hz / sampleRate;
      }

      final host = SyncAudioHost(
        context: const ProcessContext(
          sampleRate: sampleRate,
          vectorSize: vectorSize,
        ),
      );
      final handle = host.loadBuffer(
        AudioBuffer(channels: [samples], sampleRate: sampleRate),
      );
      final player = SamplePlayer(buffer: handle);
      final detector = player.outlet.onsetDetector(
        mode: .spectralFlux,
        threshold: 2.0,
        lockout: 0.08,
        minRms: 0.01,
        fftSize: 512,
        hopSize: 128,
      );
      expect(
        host.setGraph(root: Out(channels: [detector.audio, detector.trigger])),
        isEmpty,
      );

      final triggers = <int>[];
      for (int b = 0; b < totalSamples ~/ vectorSize; b++) {
        host.process();
        final trig = host.outputs[1];
        for (int i = 0; i < vectorSize; i++) {
          if (trig[i] > 0.5) triggers.add(b * vectorSize + i);
        }
      }

      // Should detect the pitch jump near changeSample.
      final nearJump = triggers.where(
        (s) => s >= changeSample && s <= changeSample + 768,
      );
      expect(nearJump, isNotEmpty, reason: 'triggers=$triggers');
    });

    test('respects lockout debounce interval', () {
      const sampleRate = 48000;
      const vectorSize = 64;
      // Two hits only 20 ms apart (960 samples), with 100 ms lockout.
      final buf = _burstBuffer(
        length: 12000,
        sampleRate: sampleRate,
        onsetSamples: [1000, 1960],
        decaySeconds: 0.005,
      );

      final host = SyncAudioHost(
        context: const ProcessContext(
          sampleRate: sampleRate,
          vectorSize: vectorSize,
        ),
      );
      final handle = host.loadBuffer(buf);
      final detector = SamplePlayer(buffer: handle).outlet.onsetDetector(
        mode: .energy,
        threshold: 1.5,
        lockout: 0.1,
        minRms: 0.01,
      );
      expect(
        host.setGraph(root: Out(channels: [detector.audio, detector.trigger])),
        isEmpty,
      );

      int count = 0;
      for (int b = 0; b < 12000 ~/ vectorSize; b++) {
        host.process();
        for (int i = 0; i < vectorSize; i++) {
          if (host.outputs[1][i] > 0.5) count++;
        }
      }
      expect(count, equals(1));
    });

    for (final mode in OnsetMode.values) {
      test('does not retrigger while an open string rings in $mode mode', () {
        const sampleRate = 48000;
        const vectorSize = 64;
        // 1.5 s of a ringing low-E (82.4 Hz) guitar string with harmonics,
        // realistic 2.5 Hz string beating, and -50 dB preamp noise floor after
        // a single pluck at sample 1200.
        const totalSamples = 72000;
        const pluckSample = 1200;
        final rng = math.Random(7);
        final samples = Float32List(totalSamples);
        for (int i = 0; i < totalSamples; i++) {
          final noise = (rng.nextDouble() * 2.0 - 1.0) * 0.003;
          if (i < pluckSample) {
            samples[i] = noise;
            continue;
          }
          final t = (i - pluckSample) / sampleRate;
          final env = math.exp(-t * 1.2);
          final beat = 1.0 + 0.08 * math.sin(2.0 * math.pi * 2.5 * t);
          samples[i] =
              noise +
              env *
                  beat *
                  (0.5 * math.sin(2.0 * math.pi * 82.41 * t) +
                      0.3 * math.sin(2.0 * math.pi * 164.81 * t) +
                      0.15 * math.sin(2.0 * math.pi * 247.22 * t) +
                      0.08 * math.sin(2.0 * math.pi * 329.63 * t));
        }

        final host = SyncAudioHost(
          context: const ProcessContext(
            sampleRate: sampleRate,
            vectorSize: vectorSize,
          ),
        );
        final handle = host.loadBuffer(
          AudioBuffer(channels: [samples], sampleRate: sampleRate),
        );
        final detector = SamplePlayer(buffer: handle).outlet.onsetDetector(
          mode: mode,
          threshold: 1.8,
          lockout: 0.06,
          minRms: 0.01,
        );
        expect(
          host.setGraph(
            root: Out(channels: [detector.audio, detector.trigger]),
          ),
          isEmpty,
        );

        int count = 0;
        for (int b = 0; b < totalSamples ~/ vectorSize; b++) {
          host.process();
          for (int i = 0; i < vectorSize; i++) {
            if (host.outputs[1][i] > 0.5) count++;
          }
        }
        expect(count, equals(1), reason: 'mode=$mode');
      });
    }

    test('SuperFlux max-filter suppresses vibrato false triggers', () {
      const sampleRate = 48000;
      const vectorSize = 64;
      // 1.0 s sustained note at 440 Hz with 5 Hz +/-35-cent vibrato.
      const totalSamples = 48000;
      const startSample = 1200;
      final samples = Float32List(totalSamples);
      double phase = 0.0;
      for (int i = startSample; i < totalSamples; i++) {
        final t = (i - startSample) / sampleRate;
        final vibratoCents = 35.0 * math.sin(2.0 * math.pi * 5.0 * t);
        final hz = 440.0 * math.pow(2.0, vibratoCents / 1200.0);
        phase += hz / sampleRate;
        samples[i] =
            0.4 * math.sin(2.0 * math.pi * phase) +
            0.2 * math.sin(4.0 * math.pi * phase);
      }

      for (final mode in [
        OnsetMode.spectralFlux,
        OnsetMode.hfc,
        OnsetMode.hybrid,
      ]) {
        final host = SyncAudioHost(
          context: const ProcessContext(
            sampleRate: sampleRate,
            vectorSize: vectorSize,
          ),
        );
        final handle = host.loadBuffer(
          AudioBuffer(channels: [samples], sampleRate: sampleRate),
        );
        final detector = SamplePlayer(buffer: handle).outlet.onsetDetector(
          mode: mode,
          threshold: 1.5,
          lockout: 0.06,
          minRms: 0.01,
        );
        expect(
          host.setGraph(
            root: Out(channels: [detector.audio, detector.trigger]),
          ),
          isEmpty,
        );

        int count = 0;
        for (int b = 0; b < totalSamples ~/ vectorSize; b++) {
          host.process();
          for (int i = 0; i < vectorSize; i++) {
            if (host.outputs[1][i] > 0.5) count++;
          }
        }
        expect(count, equals(1), reason: 'mode=$mode');
      }
    });

    test('stays silent on silence', () {
      final host = SyncAudioHost(
        context: const ProcessContext(sampleRate: 48000, vectorSize: 64),
        telemetryInterval: const Duration(milliseconds: 5),
      );

      final silent = Mult.mono(
        input: SineOscillator(frequency: const .value(440)).outlet,
        value: const .value(0.0),
      );
      final detector = silent.outlet.onsetDetector(mode: .hybrid);
      expect(
        host.setGraph(root: Out(channels: [detector.audio, detector.trigger])),
        isEmpty,
      );
      final channel = detector.telemetry(host)!;

      for (int b = 0; b < 40; b++) {
        host.process();
        for (int i = 0; i < 64; i++) {
          expect(host.outputs[1][i], equals(0.0));
        }
      }
      expect(channel.latest, isNull);
    });
  });

  group('OnsetDetector telemetry & transport timing', () {
    test('stamps transportBeat and computes beatOffsetMs accurately', () {
      const sampleRate = 48000;
      const vectorSize = 64;
      // At 120 BPM (0.5 s / beat = 24000 samples/beat), place a hit 10 ms late
      // after beat 1 (sample 24000 + 480 = 24480).
      const targetHitSample = 24480;

      final host = SyncAudioHost(
        context: const ProcessContext(
          sampleRate: sampleRate,
          vectorSize: vectorSize,
        ),
        telemetryInterval: const Duration(milliseconds: 5),
      );
      host.transport.setBpm(120.0);
      host.transport.play();

      final buf = _burstBuffer(
        length: 30000,
        sampleRate: sampleRate,
        onsetSamples: [targetHitSample],
      );
      final handle = host.loadBuffer(buf);
      final detector = SamplePlayer(buffer: handle).outlet.onsetDetector(
        mode: .energy,
        threshold: 1.5,
        lockout: 0.1,
        minRms: 0.01,
      );
      expect(
        host.setGraph(root: Out(channels: [detector.audio, detector.trigger])),
        isEmpty,
      );
      final channel = detector.telemetry(host)!;

      for (int b = 0; b < 30000 ~/ vectorSize; b++) {
        host.process();
      }

      final reading = channel.latest;
      expect(reading, isNotNull);
      expect(reading!.count, equals(1));
      expect(reading.transportBpm, closeTo(120.0, 1e-4));
      expect(reading.transportBeat, isNotNull);
      // 10 ms late after beat 1 (within ~2 ms fast-envelope attack time).
      expect(reading.beatOffsetMs(subdivision: 1.0), closeTo(10.0, 2.5));
    });

    test('delivers OnsetReading across IsolateAudioHost', () async {
      const sampleRate = 48000;
      const vectorSize = 64;

      final host = await IsolateAudioHost.spawn(
        context: const ProcessContext(
          sampleRate: sampleRate,
          vectorSize: vectorSize,
        ),
        telemetryInterval: const Duration(milliseconds: 5),
      );
      addTearDown(host.dispose);

      final buf = _burstBuffer(
        length: 12000,
        sampleRate: sampleRate,
        onsetSamples: [2000],
      );
      final handle = host.loadBuffer(buf);
      final detector = SamplePlayer(buffer: handle).outlet.onsetDetector(
        mode: .hybrid,
        threshold: 1.5,
        lockout: 0.1,
        minRms: 0.01,
      );
      expect(
        host.setGraph(root: Out(channels: [detector.audio, detector.trigger])),
        isEmpty,
      );

      final channel = detector.telemetry(host)!;
      final firstOnset = channel.stream.first;

      await host.renderBlocks(120);
      final reading = await firstOnset.timeout(const Duration(seconds: 2));

      expect(reading.count, equals(1));
      expect(reading.strength, greaterThan(1.5));
      expect(reading.transportBeat, isNull); // transport wasn't playing
    });
  });
}
