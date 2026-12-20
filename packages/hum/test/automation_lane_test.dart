import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

class _RampNode({required final double start, required final double end})
    extends AudioNode<_RampProcessor> {
  @override
  List<Inlet> get inlets => const [];

  @override
  late final List<Outlet> outlets = [Outlet(node: this, index: 0)];

  Outlet get outlet => outlets[0];

  @override
  _RampProcessor createProcessor() => _RampProcessor(start: start, end: end);

  @override
  Object get params => (start, end);

  @override
  List<Object?> get fixedProps => const [];

  @override
  List<Object?> get dynamicProps => [start, end];
}

class _RampProcessor({required final double start, required final double end})
    implements AudioProcessor {
  @override
  void update(Object params) {}

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final int size = context.vectorSize;
    final Float32List out = outputs[0];
    final double step = (end - start) / (size - 1);
    for (int i = 0; i < size; i++) {
      out[i] = start + i * step;
    }
  }
}

void main() {
  // At 120 BPM and 48000 Hz: 1 quarter-note beat = 24000 frames.
  const context = ProcessContext(sampleRate: 48000, vectorSize: 64);

  group('NoteValue & Tempo beat helpers', () {
    test('returns expected beat durations and bar conversions', () {
      expect(NoteValue.whole.beats, equals(4.0));
      expect(NoteValue.half.beats, equals(2.0));
      expect(NoteValue.quarter.beats, equals(1.0));
      expect(NoteValue.eighth.beats, equals(0.5));
      expect(NoteValue.sixteenth.beats, equals(0.25));
      expect(NoteValue.thirtySecond.beats, equals(0.125));
      expect(NoteValue.eighth.dottedBeats, equals(0.75));
      expect(NoteValue.quarter.tripletBeats, closeTo(2.0 / 3.0, 1e-12));

      expect(const Tempo(120, (4, 4)).beatsFor(bars: 2, beats: 0.5), 8.5);
      expect(const Tempo(120, (3, 4)).beatsFor(bars: 2), 6.0);
      expect(const Tempo(120, (7, 8)).beatsFor(bars: 2), 7.0);
    });
  });

  group('AutomationLane', () {
    test(
      'handles empty points, out-of-range holding, and stationary scrubbing',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        // Empty -> outputs defaultValue.
        final empty = AutomationLane(defaultValue: 0.42);
        host.setGraph(root: Out.mono(empty.outlet));
        final emptyBlock = (await host.renderBlocks(1)).single;
        expect(emptyBlock[0], closeTo(0.42, 1e-5));

        // Non-empty with stationary playhead scrubbing while paused.
        final lane = AutomationLane(
          points: const [.pt(1.0, 100.0), .pt(3.0, 300.0)],
        );
        host.setGraph(root: Out.mono(lane.outlet));

        // Before first point (beat 0) -> holds 100.
        host.transport.seekToBeat(0.0);
        expect((await host.renderBlocks(1)).single[0], closeTo(100.0, 1e-4));

        // Midpoint (beat 2) while paused -> scrubs to 200.
        host.transport.seekToBeat(2.0);
        expect((await host.renderBlocks(1)).single[0], closeTo(200.0, 1e-4));

        // Past last point (beat 5) -> holds 300.
        host.transport.seekToBeat(5.0);
        expect((await host.renderBlocks(1)).single[0], closeTo(300.0, 1e-4));
      },
    );

    test(
      'evaluates hold, linear, smoothstep, easeIn, easeOut, and tension',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        Future<double> evalAt(AutomationPoint p0, double beat) async {
          final lane = AutomationLane(points: [p0, const .pt(1.0, 1.0)]);
          host.setGraph(root: Out.mono(lane.outlet));
          host.transport.seekToBeat(beat);
          return (await host.renderBlocks(1)).single[0];
        }

        // hold: stays 0.0 at t=0.5, jumps to 1.0 at t=1.0
        expect(
          await evalAt(const .pt(0.0, 0.0, curve: .hold), 0.5),
          closeTo(0.0, 1e-5),
        );
        expect(
          await evalAt(const .pt(0.0, 0.0, curve: .hold), 1.0),
          closeTo(1.0, 1e-5),
        );

        // linear: 0.25 at t=0.25
        expect(await evalAt(const .pt(0.0, 0.0), 0.25), closeTo(0.25, 1e-5));

        // smoothstep: 3(0.25)^2 - 2(0.25)^3 = 0.15625
        expect(
          await evalAt(const .pt(0.0, 0.0, curve: .smoothstep), 0.25),
          closeTo(0.15625, 1e-5),
        );

        // easeIn: 0.5^2 = 0.25
        expect(
          await evalAt(const .pt(0.0, 0.0, curve: .easeIn), 0.5),
          closeTo(0.25, 1e-5),
        );

        // easeOut: 1 - (1 - 0.5)^2 = 0.75
        expect(
          await evalAt(const .pt(0.0, 0.0, curve: .easeOut), 0.5),
          closeTo(0.75, 1e-5),
        );

        // tension: midpoint at t=0.5 equals (1 + tension) / 2
        expect(
          await evalAt(const .pt(0.0, 0.0, tension: 0.5), 0.5),
          closeTo(0.75, 1e-5),
        );
        expect(
          await evalAt(const .pt(0.0, 0.0, tension: -0.5), 0.5),
          closeTo(0.25, 1e-5),
        );
      },
    );

    test(
      'supports vertical jumps at identical beats and sorts unsorted points',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        // Intentionally out-of-order with a vertical step from 0.2 -> 0.8 at beat 1.
        final lane = AutomationLane(
          points: const [
            .pt(2.0, 1.0),
            .pt(1.0, 0.2),
            .pt(1.0, 0.8),
            .pt(0.0, 0.0),
          ],
        );
        host.setGraph(root: Out.mono(lane.outlet));

        // Halfway through [0..1] -> approaches 0.2 (value 0.1).
        host.transport.seekToBeat(0.5);
        expect((await host.renderBlocks(1)).single[0], closeTo(0.1, 1e-5));

        // Exactly at beat 1 -> jumps to 0.8.
        host.transport.seekToBeat(1.0);
        expect((await host.renderBlocks(1)).single[0], closeTo(0.8, 1e-5));

        // Halfway through [1..2] -> 0.9.
        host.transport.seekToBeat(1.5);
        expect((await host.renderBlocks(1)).single[0], closeTo(0.9, 1e-5));
      },
    );

    test('tracks mid-block transport loop wraps sample-accurately', () async {
      final host = SyncAudioHost(context: context);
      addTearDown(host.dispose);

      final lane = AutomationLane(
        points: const [.pt(0.0, 0.0), .pt(1.0, 1.0)],
      );
      host.setGraph(root: Out.mono(lane.outlet));

      // Loop [0..24000) (1 beat). Seek to 23980 so sample 20 wraps to frame 0!
      host.transport
        ..setTempo(const Tempo(120.0))
        ..setLoop(startFrame: 0, endFrame: 24000)
        ..seek(23980)
        ..play();

      final block = (await host.renderBlocks(1)).single;
      expect(block[0], closeTo(23980 / 24000.0, 1e-5));
      expect(block[19], closeTo(23999 / 24000.0, 1e-5));
      expect(block[20], closeTo(0.0, 1e-5)); // exact wrap to beat 0!
      expect(block[44], closeTo(24 / 24000.0, 1e-5));
    });

    test(
      'supports local modulo looping and offset intro+loop ranges',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        // Intro ramp [0..2]: 0 -> 10, then loops [2..5) (3-beat polymetric ramp 10 -> 40).
        final lane = AutomationLane(
          points: const [.pt(0.0, 0.0), .pt(2.0, 10.0), .pt(5.0, 40.0)],
          loopStartBeat: 2.0,
          loopEndBeat: 5.0,
        );
        host.setGraph(root: Out.mono(lane.outlet));

        // Beat 1.0 (in intro) -> 5.0.
        host.transport.seekToBeat(1.0);
        expect((await host.renderBlocks(1)).single[0], closeTo(5.0, 1e-4));

        // Beat 3.5 (first loop, 1.5 beats into [2..5)) -> 25.0.
        host.transport.seekToBeat(3.5);
        expect((await host.renderBlocks(1)).single[0], closeTo(25.0, 1e-4));

        // Beat 6.5 (second loop, wraps to 3.5) -> 25.0.
        host.transport.seekToBeat(6.5);
        expect((await host.renderBlocks(1)).single[0], closeTo(25.0, 1e-4));

        // Shorthand AutomationLane.looping(loopBeats: 2.0).
        final shortLoop = AutomationLane.looping(
          loopBeats: 2.0,
          points: const [.pt(0.0, 0.0), .pt(2.0, 2.0)],
        );
        host.setGraph(root: Out.mono(shortLoop.outlet));
        host.transport.seekToBeat(5.5); // wraps to 1.5
        expect((await host.renderBlocks(1)).single[0], closeTo(1.5, 1e-5));
      },
    );

    test(
      'supports external position inlet as a custom drawable curve',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        final ramp = _RampNode(start: 0.0, end: 2.0);
        final lane = AutomationLane(
          position: ramp.outlet,
          points: const [.pt(0.0, 0.0), .pt(1.0, 1.0), .pt(2.0, 0.0)],
        );
        host.setGraph(root: Out.mono(lane.outlet));

        // Transport is stopped, yet external position inlet drives the curve!
        final block = (await host.renderBlocks(1)).single;
        expect(block[0], closeTo(0.0, 1e-5));
        expect(block[31], closeTo(1.0 - 1.0 / 63.0, 1e-2));
        expect(block[63], closeTo(0.0, 1e-5));
      },
    );

    test(
      'updates points live across IsolateAudioHost and validates params',
      () async {
        final host = await IsolateAudioHost.spawn(context: context);
        addTearDown(host.dispose);

        AudioNode build(double peak) => Out.mono(
          AutomationLane(points: [const .pt(0.0, 0.0), .pt(1.0, peak)]).outlet,
        );

        host.setGraph(root: build(10.0));
        host.transport.seekToBeat(0.5);
        expect((await host.renderBlocks(1)).single[0], closeTo(5.0, 1e-4));

        // Live-edit points -> updates in place without rebuilding.
        host.setGraph(root: build(20.0));
        expect((await host.renderBlocks(1)).single[0], closeTo(10.0, 1e-4));

        // Mutating a caller-owned list in place still triggers diffGraph update.
        final mutablePoints = <AutomationPoint>[
          const .pt(0.0, 0.0),
          const .pt(1.0, 4.0),
        ];
        host.setGraph(
          root: Out.mono(AutomationLane(points: mutablePoints).outlet),
        );
        expect((await host.renderBlocks(1)).single[0], closeTo(2.0, 1e-4));
        mutablePoints[1] = const .pt(1.0, 12.0);
        host.setGraph(
          root: Out.mono(AutomationLane(points: mutablePoints).outlet),
        );
        expect((await host.renderBlocks(1)).single[0], closeTo(6.0, 1e-4));

        // Validation catches invalid loopEndBeat and out-of-range tension.
        final invalid = AutomationLane(
          loopStartBeat: 4.0,
          loopEndBeat: 2.0,
          points: const [.pt(0.0, 1.0, tension: 2.0)],
        );
        expect(validateGraph([invalid]), isNotEmpty);
      },
    );

    test(
      'sampleAt and sampleRange match audio processor output exactly',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        final lane = AutomationLane(
          points: const [
            .pt(0.0, 0.0, curve: .easeIn),
            .pt(1.0, 1.0, curve: .smoothstep),
            .pt(2.0, 0.25, tension: 0.5),
            .pt(3.0, 0.75, curve: .hold),
            .pt(4.0, 0.0),
          ],
          loopStartBeat: 0.0,
          loopEndBeat: 4.0,
        );
        host.setGraph(root: Out.mono(lane.outlet));

        final range = lane.sampleRange(
          startBeat: 0.0,
          endBeat: 5.0,
          count: 11,
        );
        expect(range.length, equals(11));

        for (int i = 0; i < range.length; i++) {
          final double beat = i * 0.5;
          host.transport.seekToBeat(beat);
          final double audioVal = (await host.renderBlocks(1)).single[0];
          expect(lane.sampleAt(beat), closeTo(audioVal, 1e-5));
          expect(range[i], closeTo(audioVal, 1e-5));
        }
      },
    );
  });
}
