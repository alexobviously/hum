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

class _SpySpectrumPainter(
  final SpectrumBallistics ballistics,
  Listenable repaint,
  final void Function(SpectrumBallistics ballistics) onPaint,
) extends CustomPainter {
  this : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    onPaint(ballistics);
  }

  @override
  bool shouldRepaint(covariant _SpySpectrumPainter oldDelegate) => false;
}

void main() {
  group('SpectrumWidget', () {
    testWidgets('renders idle bars and curve modes without ticking', (
      tester,
    ) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: .ltr,
          child: Column(
            children: [
              SizedBox(
                width: 240,
                height: 60,
                child: SpectrumWidget(
                  channel: null,
                  style: SpectrumStyle(mode: .bars, showGrid: true),
                ),
              ),
              SizedBox(
                width: 240,
                height: 60,
                child: SpectrumWidget(
                  channel: null,
                  style: SpectrumStyle(mode: .curve, showGrid: true),
                ),
              ),
            ],
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.byType(SpectrumWidget), findsNWidgets(2));
    });

    testWidgets('SpectrumWidget.value snaps static reading immediately', (
      tester,
    ) async {
      const sampleRate = 48000;
      const fftSize = 1024;
      final bins = Float32List(fftSize ~/ 2 + 1);
      bins[(1000 * fftSize / sampleRate).round()] = 1.0;

      SpectrumBallistics? paintedBallistics;

      await tester.pumpWidget(
        Directionality(
          textDirection: .ltr,
          child: SizedBox(
            width: 240,
            height: 60,
            child: SpectrumWidget.value(
              reading: SpectrumReading(
                magnitudes: bins,
                sampleRate: sampleRate,
                fftSize: fftSize,
              ),
              ballistics: const SpectrumBallisticsConfig(bandCount: 16),
              painterBuilder: (ballistics, repaint) => _SpySpectrumPainter(
                ballistics,
                repaint,
                (b) => paintedBallistics = b,
              ),
            ),
          ),
        ),
      );

      expect(paintedBallistics, isNotNull);
      expect(paintedBallistics!.bandCount, equals(16));
      final maxLevel = paintedBallistics!.levels.reduce(
        (a, b) => a > b ? a : b,
      );
      expect(maxLevel, closeTo(1.0, 1e-3));
    });

    testWidgets('receives live telemetry from SyncAudioHost without rebuilds', (
      tester,
    ) async {
      const context = ProcessContext(sampleRate: 48000, vectorSize: 128);
      final host = AudioHost.sync(
        context: context,
        telemetryInterval: const Duration(milliseconds: 5),
      );
      addTearDown(host.dispose);

      final osc = SineOscillator(frequency: const .value(1000));
      final analyser = SpectrumAnalyser.mono(
        input: osc.outlet,
        fftSize: 512,
        hopSize: 128,
      );
      final out = Out.mono(analyser.outlet);
      expect(host.setGraph(root: out), isEmpty);

      final channel = host.telemetryOf(analyser);
      SpectrumBallistics? paintedBallistics;

      await tester.pumpWidget(
        Directionality(
          textDirection: .ltr,
          child: SizedBox(
            width: 240,
            height: 60,
            child: SpectrumWidget(
              channel: channel,
              ballistics: const SpectrumBallisticsConfig(
                bandCount: 16,
                attackSeconds: 0.0,
              ),
              painterBuilder: (ballistics, repaint) => _SpySpectrumPainter(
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
          output: const _TestMemoryOutput(numChannels: 1, vectorSize: 128),
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await host.stopPlayback();
      });

      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));

      expect(paintedBallistics, isNotNull);
      final maxLevel = paintedBallistics!.levels.reduce(
        (a, b) => a > b ? a : b,
      );
      expect(maxLevel, greaterThan(0.7));
    });
  });
}
