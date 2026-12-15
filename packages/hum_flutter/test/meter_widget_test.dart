import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hum/hum.dart';
import 'package:hum_flutter/hum_flutter.dart';

class const _TestMemoryOutput({
  @override required final int numChannels,
  @override required final int vectorSize,
}) extends AudioOutput {
  @override
  bool get isIsolateSendable => false;

  @override
  AudioOutputDriver createDriver() =>
      _TestMemoryOutputDriver(numChannels: numChannels, vectorSize: vectorSize);
}

class _TestMemoryOutputDriver({
  @override required final int numChannels,
  @override required final int vectorSize,
}) extends AudioOutputDriver {
  @override
  void start(ProcessContext context) {}

  @override
  void write(List<Float32List> channels) {}

  @override
  Future<void> close({bool waitForExit = true}) async {}
}

class _SpyMeterPainter(
  final MeterBallistics ballistics,
  Listenable repaint,
  final void Function(MeterBallistics ballistics) onPaint,
) extends CustomPainter {
  this : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    onPaint(ballistics);
  }

  @override
  bool shouldRepaint(covariant _SpyMeterPainter oldDelegate) => false;
}

void main() {
  group('TelemetryBuilder', () {
    testWidgets('renders initialData when channel is null and updates live', (
      tester,
    ) async {
      const context = ProcessContext(sampleRate: 48000, vectorSize: 64);
      final host = AudioHost.sync(
        context: context,
        telemetryInterval: const Duration(milliseconds: 5),
      );
      addTearDown(host.dispose);

      final osc = SineOscillator(frequency: const .value(440));
      final meter = Meter.mono(input: osc.outlet);
      final out = Out.mono(meter.outlet);
      expect(host.setGraph(root: out), isEmpty);

      final channel = host.telemetryOf(meter);
      expect(channel, isNotNull);

      MeterReading? latestSeen;
      await tester.pumpWidget(
        Directionality(
          textDirection: .ltr,
          child: TelemetryBuilder<MeterReading>(
            channel: null,
            initialData: const MeterReading([
              ChannelLevel(peak: 0.0, rms: 0.0),
            ]),
            builder: (_, value, _) {
              latestSeen = value;
              return Text(value?.peak.toStringAsFixed(2) ?? 'none');
            },
          ),
        ),
      );
      expect(find.text('0.00'), findsOneWidget);
      expect(latestSeen?.peak, 0.0);

      // Attach live channel and start playback.
      await tester.pumpWidget(
        Directionality(
          textDirection: .ltr,
          child: TelemetryBuilder<MeterReading>(
            channel: channel,
            builder: (_, value, _) {
              latestSeen = value;
              return Text(value == null ? 'waiting' : 'got-reading');
            },
          ),
        ),
      );

      await tester.runAsync(() async {
        await host.startPlayback(
          output: const _TestMemoryOutput(numChannels: 1, vectorSize: 64),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await host.stopPlayback();
      });
      await tester.pump();

      expect(find.text('got-reading'), findsOneWidget);
      expect(latestSeen, isNotNull);
      expect(latestSeen!.peak, greaterThan(0.5));
    });
  });

  group('MeterWidget', () {
    testWidgets('renders idle vertical, horizontal, and segmented meters', (
      tester,
    ) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: .ltr,
          child: Row(
            children: [
              SizedBox(
                width: 24,
                height: 120,
                child: MeterWidget(channel: null),
              ),
              SizedBox(
                width: 120,
                height: 24,
                child: MeterWidget(
                  channel: null,
                  orientation: .horizontal,
                  style: MeterStyle(segments: 16),
                ),
              ),
            ],
          ),
        ),
      );

      // Idle meter tickers stay stopped so pumpAndSettle completes cleanly.
      await tester.pumpAndSettle();
      expect(find.byType(MeterWidget), findsNWidgets(2));
    });

    testWidgets('MeterWidget.value displays reading and tap clears clip', (
      tester,
    ) async {
      int clearCount = 0;
      MeterBallistics? paintedBallistics;

      await tester.pumpWidget(
        Directionality(
          textDirection: .ltr,
          child: SizedBox(
            width: 32,
            height: 120,
            child: MeterWidget.value(
              reading: const MeterReading([
                ChannelLevel(peak: 1.0, rms: 0.7),
                ChannelLevel(peak: 0.5, rms: 0.35),
              ]),
              onClipCleared: () => clearCount++,
              painterBuilder: (ballistics, repaint) => _SpyMeterPainter(
                ballistics,
                repaint,
                (b) => paintedBallistics = b,
              ),
            ),
          ),
        ),
      );

      expect(paintedBallistics, isNotNull);
      expect(paintedBallistics!.channelCount, 2);
      expect(paintedBallistics!.clipped, isTrue);

      await tester.tap(find.byType(MeterWidget));
      await tester.pump();

      expect(clearCount, 1);
      expect(paintedBallistics!.clipped, isFalse);
    });

    testWidgets('receives live telemetry from SyncAudioHost without rebuilds', (
      tester,
    ) async {
      const context = ProcessContext(sampleRate: 48000, vectorSize: 64);
      final host = AudioHost.sync(
        context: context,
        telemetryInterval: const Duration(milliseconds: 5),
      );
      addTearDown(host.dispose);

      final osc = SineOscillator(frequency: const .value(440));
      final meter = Meter.stereo(left: osc.outlet, right: osc.outlet);
      final out = Out.stereo(left: meter.left, right: meter.right);
      expect(host.setGraph(root: out), isEmpty);

      final channel = host.telemetryOf(meter);
      MeterBallistics? paintedBallistics;

      await tester.pumpWidget(
        Directionality(
          textDirection: .ltr,
          child: SizedBox(
            width: 28,
            height: 140,
            child: MeterWidget(
              channel: channel,
              painterBuilder: (ballistics, repaint) => _SpyMeterPainter(
                ballistics,
                repaint,
                (b) => paintedBallistics = b,
              ),
            ),
          ),
        ),
      );

      await tester.runAsync(() async {
        await host.startPlayback(
          output: const _TestMemoryOutput(numChannels: 2, vectorSize: 64),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await host.stopPlayback();
      });

      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));

      expect(paintedBallistics, isNotNull);
      expect(paintedBallistics!.channelCount, 2);
      expect(paintedBallistics!.channels[0].peakDb, greaterThan(-6.0));
      expect(paintedBallistics!.channels[1].peakDb, greaterThan(-6.0));
    });
  });
}
