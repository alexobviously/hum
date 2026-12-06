import 'dart:async';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

void main() {
  const context = ProcessContext(sampleRate: 48000, vectorSize: 64);

  group('EngineStats', () {
    test(
      'SyncAudioHost emits throttled EngineStats with valid metrics',
      () async {
        final host = SyncAudioHost(
          context: context,
          telemetryInterval: const Duration(milliseconds: 10),
        );
        final osc = SineOscillator(frequency: const .value(440));
        expect(host.setGraph(root: Out.mono(osc.outlet)), isEmpty);
        expect(host.latestStats, isNull);

        final received = <EngineStats>[];
        final sub = host.stats.listen(received.add);

        // 10 ms @ 48 kHz = 480 samples = 8 blocks of 64 samples.
        await host.renderBlocks(16);
        await Future<void>.delayed(Duration.zero);

        expect(received.length, greaterThanOrEqualTo(2));
        final s = host.latestStats!;
        expect(s.budgetMicros, closeTo(64 * 1e6 / 48000, 1e-6));
        expect(s.blockCount, greaterThan(0));
        expect(s.avgBlockMicros, greaterThanOrEqualTo(0.0));
        expect(s.peakBlockMicros, greaterThanOrEqualTo(s.avgBlockMicros));
        expect(s.avgLoad, greaterThanOrEqualTo(0.0));
        expect(s.peakLoad, greaterThanOrEqualTo(s.avgLoad));
        expect(s.overruns, greaterThanOrEqualTo(0));

        await sub.cancel();
        await host.dispose();
      },
    );

    test(
      'IsolateAudioHost streams EngineStats across isolate boundary',
      () async {
        final host = await IsolateAudioHost.spawn(
          context: context,
          telemetryInterval: const Duration(milliseconds: 5),
        );
        try {
          final osc = SawtoothOscillator(frequency: const .value(220));
          expect(host.setGraph(root: Out.mono(osc.outlet)), isEmpty);

          final firstStats = Completer<EngineStats>();
          final sub = host.stats.listen((s) {
            if (!firstStats.isCompleted) firstStats.complete(s);
          });

          await host.renderBlocks(16);
          final stats = await firstStats.future.timeout(
            const Duration(seconds: 2),
          );

          expect(stats.blockCount, greaterThan(0));
          expect(stats.budgetMicros, closeTo(64 * 1e6 / 48000, 1e-6));
          expect(host.latestStats, isNotNull);

          await sub.cancel();
        } finally {
          await host.dispose();
        }
      },
    );
  });
}
