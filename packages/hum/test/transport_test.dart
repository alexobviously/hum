import 'dart:async';
import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

/// Test node that writes the exact integer timeline frame (modulo 65536) for
/// every active transport span sample, and `-1.0` when stopped.
class _FrameProbe extends AudioNode<_FrameProbeProcessor> {
  @override
  List<Inlet> get inlets => const [];

  @override
  late final List<Outlet> outlets = [Outlet(node: this, index: 0)];

  Outlet get outlet => outlets[0];

  @override
  _FrameProbeProcessor createProcessor() => _FrameProbeProcessor();

  @override
  Object get params => ();

  @override
  List<Object?> get fixedProps => const [];

  @override
  List<Object?> get dynamicProps => const [];
}

class _FrameProbeProcessor implements AudioProcessor {
  @override
  void update(Object params) {}

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final out = outputs[0];
    final t = context.transport;
    if (!t.isPlaying) {
      out.fillRange(0, context.vectorSize, -1.0);
      return;
    }
    for (int s = 0; s < t.spanCount; s++) {
      final offset = t.spanOffset(s);
      final length = t.spanLength(s);
      final startFrame = t.spanStartFrame(s);
      for (int i = 0; i < length; i++) {
        out[offset + i] = (startFrame + i).toDouble();
      }
    }
  }
}

void main() {
  group('TransportEngineState', () {
    test('idle state produces zero spans and does not advance', () {
      final state = TransportEngineState();
      expect(state.isPlaying, isFalse);
      expect(state.frame, equals(0));
      expect(state.bpm, equals(120.0));
      expect(state.timeSignature, equals((4, 4)));

      state.beginBlock(64);
      expect(state.spanCount, equals(0));
      state.endBlock();
      expect(state.frame, equals(0));
    });

    test('advances linearly and splits mid-block loop wraps accurately', () {
      final state = TransportEngineState()
        ..setLoop(startFrame: 100, endFrame: 150)
        ..seek(60)
        ..play();
      final initialDiscontinuity = state.discontinuityCount;

      // Block 1: [60..124) — crosses loopStart (100) cleanly without wrapping.
      state.beginBlock(64);
      expect(state.spanCount, equals(1));
      expect(state.spanOffset(0), equals(0));
      expect(state.spanLength(0), equals(64));
      expect(state.spanStartFrame(0), equals(60));
      expect(state.discontinuityCount, equals(initialDiscontinuity));
      state.endBlock();
      expect(state.frame, equals(124));

      // Block 2: [124..150) (26 frames) wraps to [100..138) (38 frames).
      state.beginBlock(64);
      expect(state.spanCount, equals(2));
      expect(state.spanOffset(0), equals(0));
      expect(state.spanLength(0), equals(26));
      expect(state.spanStartFrame(0), equals(124));
      expect(state.spanOffset(1), equals(26));
      expect(state.spanLength(1), equals(38));
      expect(state.spanStartFrame(1), equals(100));
      expect(state.discontinuityCount, equals(initialDiscontinuity + 1));
      state.endBlock();
      expect(state.frame, equals(138));
    });

    test('supports negative count-in frames rolling across 0 into loop', () {
      final state = TransportEngineState()
        ..setLoop(startFrame: 0, endFrame: 64)
        ..seek(-32)
        ..play();

      // Block 1: [-32..32) linear across 0.
      state.beginBlock(64);
      expect(state.spanCount, equals(1));
      expect(state.spanStartFrame(0), equals(-32));
      state.endBlock();
      expect(state.frame, equals(32));

      // Block 2: [32..64) wraps to [0..32).
      state.beginBlock(64);
      expect(state.spanCount, equals(2));
      expect(state.spanStartFrame(0), equals(32));
      expect(state.spanLength(0), equals(32));
      expect(state.spanStartFrame(1), equals(0));
      expect(state.spanLength(1), equals(32));
      state.endBlock();
      expect(state.frame, equals(32));
    });

    test('handles tiny loops that wrap multiple times in one block', () {
      final state = TransportEngineState()
        ..setLoop(startFrame: 0, endFrame: 16)
        ..play();

      state.beginBlock(64);
      expect(state.spanCount, equals(4));
      for (int s = 0; s < 4; s++) {
        expect(state.spanOffset(s), equals(s * 16));
        expect(state.spanLength(s), equals(16));
        expect(state.spanStartFrame(s), equals(0));
      }
      state.endBlock();
      expect(state.frame, equals(0));
    });

    test('seeking past loopEnd plays linearly without snapping back', () {
      final state = TransportEngineState()
        ..setLoop(startFrame: 0, endFrame: 64)
        ..seek(100)
        ..play();

      state.beginBlock(64);
      expect(state.spanCount, equals(1));
      expect(state.spanStartFrame(0), equals(100));
      state.endBlock();
      expect(state.frame, equals(164));
    });

    test('validates tempo and loop range', () {
      final state = TransportEngineState();
      expect(() => state.setBpm(0), throwsArgumentError);
      expect(() => state.setBpm(-120), throwsArgumentError);
      expect(() => state.setBpm(double.nan), throwsArgumentError);
      expect(() => state.setTempo(const Tempo(0)), throwsArgumentError);
      expect(
        () => state.setTempo(const Tempo(120, (4, 3))),
        throwsArgumentError,
      );
      expect(
        () => state.setLoop(startFrame: 100, endFrame: 100),
        throwsArgumentError,
      );
      expect(
        () => state.setLoop(startFrame: 200, endFrame: 100),
        throwsArgumentError,
      );
    });

    test('exposes beatAtFrame and spanStartBeat on TransportView', () {
      // At 120 BPM, 48000 Hz: 1 quarter-note beat = 24000 frames.
      final state = TransportEngineState(sampleRate: 48000)
        ..setLoop(startFrame: 24000, endFrame: 48000)
        ..seek(47968)
        ..play();

      expect(state.beatAtFrame(0), equals(0.0));
      expect(state.beatAtFrame(24000), closeTo(1.0, 1e-12));
      expect(state.beatAtFrame(-12000), closeTo(-0.5, 1e-12));

      // Block [47968..48000) (32 frames) wraps to [24000..24032) (32 frames).
      state.beginBlock(64);
      expect(state.spanCount, equals(2));
      expect(state.spanStartBeat(0), closeTo(47968 / 24000.0, 1e-12));
      expect(state.spanStartBeat(1), closeTo(1.0, 1e-12));
      state.endBlock();
    });
  });

  group('TransportSnapshot', () {
    test('computes beat, bar, position, and meter-aware barBeatTick', () {
      // 4/4 at 120 BPM, 48000 Hz: 1 quarter = 24000 frames, 1 bar = 96000 frames.
      const start = TransportSnapshot(
        frame: 0,
        sampleRate: 48000,
        tempo: Tempo(120.0),
      );
      expect(start.beat, equals(0.0));
      expect(start.bar, equals(0.0));
      expect(start.position, equals(Duration.zero));
      expect(start.barBeatTick(), equals((bar: 1, beat: 1, tick: 0)));

      // 1 bar + 1.5 beats = 132000 frames -> Bar 2, Beat 2, Tick 480.
      const midBar2 = TransportSnapshot(
        frame: 132000,
        sampleRate: 48000,
        tempo: Tempo(120.0),
      );
      expect(midBar2.beat, closeTo(5.5, 1e-12));
      expect(midBar2.bar, closeTo(1.375, 1e-12));
      expect(midBar2.position, equals(const Duration(milliseconds: 2750)));
      expect(midBar2.barBeatTick(), equals((bar: 2, beat: 2, tick: 480)));

      // Negative count-in: 1 beat before bar 1 -> Bar -1, Beat 4, Tick 0.
      const countIn = TransportSnapshot(
        frame: -24000,
        sampleRate: 48000,
        tempo: Tempo(120.0),
      );
      expect(countIn.barBeatTick(), equals((bar: -1, beat: 4, tick: 0)));

      // 7/8 at 120 BPM, 48000 Hz: 1 eighth = 12000 frames, 1 bar = 84000 frames.
      const seventhEighth = TransportSnapshot(
        frame: 72000, // 6 eighths into bar 1 -> beat 7/7
        sampleRate: 48000,
        tempo: Tempo(120.0, (7, 8)),
      );
      expect(seventhEighth.barBeatTick(), equals((bar: 1, beat: 7, tick: 0)));

      const bar2SevenEight = TransportSnapshot(
        frame: 84000,
        sampleRate: 48000,
        tempo: Tempo(120.0, (7, 8)),
      );
      expect(bar2SevenEight.barBeatTick(), equals((bar: 2, beat: 1, tick: 0)));
    });
  });

  group('AudioHost.transport (Sync & Isolate)', () {
    const context = ProcessContext(sampleRate: 48000, vectorSize: 64);

    test(
      'SyncAudioHost renders exact timeline frames and preserves state across setGraph',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        final probe = _FrameProbe();
        host.setGraph(root: Out.mono(probe.outlet));

        // Stopped by default -> -1.0
        final idleBlock = (await host.renderBlocks(1)).single;
        expect(idleBlock[0], equals(-1.0));
        expect(host.transport.latestState.frame, equals(0));

        host.transport
          ..setTempo(const Tempo(128.0, (3, 4)))
          ..setLoop(startFrame: 10, endFrame: 100)
          ..seek(60)
          ..play();

        expect(host.transport.latestState.isPlaying, isTrue);
        expect(
          host.transport.latestState.tempo,
          equals(const Tempo(128, (3, 4))),
        );
        expect(host.transport.latestState.bpm, equals(128.0));
        expect(host.transport.latestState.timeSignature.$1, equals(3));

        // Block 1: [60..100) (40 samples) + [10..34) (24 samples)
        final block1 = (await host.renderBlocks(1)).single;
        expect(block1[0], equals(60.0));
        expect(block1[39], equals(99.0));
        expect(block1[40], equals(10.0));
        expect(block1[63], equals(33.0));

        // Rebuild graph: transport position must survive untouched.
        final probe2 = _FrameProbe();
        host.setGraph(root: Out.mono(probe2.outlet));
        final block2 = (await host.renderBlocks(1)).single;
        expect(block2[0], equals(34.0));

        host.transport.stop();
        expect(host.transport.latestState.isPlaying, isFalse);
        expect(host.transport.latestState.frame, equals(0));
      },
    );

    test(
      'IsolateAudioHost propagates commands and matches SyncAudioHost rendering',
      () async {
        final host = await IsolateAudioHost.spawn(context: context);
        addTearDown(host.dispose);

        host.setGraph(root: Out.mono(_FrameProbe().outlet));

        final snapshots = <TransportSnapshot>[];
        final sawPlaying = Completer<void>();
        final sub = host.transport.state.listen((snap) {
          snapshots.add(snap);
          if (snap.isPlaying && snap.bpm == 135.0 && !sawPlaying.isCompleted) {
            sawPlaying.complete();
          }
        });
        addTearDown(sub.cancel);

        host.transport
          ..setBpm(135.0)
          ..setLoop(startFrame: 10, endFrame: 100)
          ..seek(60)
          ..play();

        await sawPlaying.future.timeout(const Duration(seconds: 2));
        expect(host.transport.latestState.isPlaying, isTrue);
        expect(host.transport.latestState.bpm, equals(135.0));

        final block1 = (await host.renderBlocks(1)).single;
        expect(block1[0], equals(60.0));
        expect(block1[39], equals(99.0));
        expect(block1[40], equals(10.0));
        expect(block1[63], equals(33.0));
      },
    );

    test(
      'musical seek/loop helpers resolve FIFO against updated Tempo on IsolateAudioHost',
      () async {
        final host = await IsolateAudioHost.spawn(context: context);
        addTearDown(host.dispose);

        host.setGraph(root: Out.mono(_FrameProbe().outlet));

        final ready = Completer<TransportSnapshot>();
        final sub = host.transport.state.listen((snap) {
          if (snap.isPlaying && !ready.isCompleted) {
            ready.complete(snap);
          }
        });
        addTearDown(sub.cancel);

        // At 120 BPM in 3/4 (48000 Hz): 1 beat = 24000 frames, 1 bar = 72000 frames.
        host.transport
          ..setTempo(const Tempo(120.0, (3, 4)))
          ..setLoopBars(startBar: 0, endBar: 2)
          ..seekToBar(-1)
          ..play();

        final snap = await ready.future.timeout(const Duration(seconds: 2));
        expect(snap.sampleRate, equals(48000));
        expect(snap.tempo, equals(const Tempo(120.0, (3, 4))));
        expect(snap.loopEnabled, isTrue);
        expect(snap.loopStartFrame, equals(0));
        expect(snap.loopEndFrame, equals(144000));
        expect(snap.frame, equals(-72000));
        expect(snap.bar, closeTo(-1.0, 1e-9));
        expect(snap.beat, closeTo(-3.0, 1e-9));
        expect(snap.position, equals(const Duration(milliseconds: -1500)));
        expect(snap.barBeatTick(), equals((bar: -1, beat: 1, tick: 0)));

        // Verify seekToDuration and setLoopBeats on SyncAudioHost as well.
        final syncHost = SyncAudioHost(context: context);
        addTearDown(syncHost.dispose);
        syncHost.setGraph(root: Out.mono(_FrameProbe().outlet));
        syncHost.transport
          ..setTempo(const Tempo(120.0))
          ..setLoopBeats(startBeat: 1, endBeat: 3)
          ..seekToDuration(const Duration(milliseconds: 500));
        expect(syncHost.transport.latestState.frame, equals(24000));
        expect(syncHost.transport.latestState.loopStartFrame, equals(24000));
        expect(syncHost.transport.latestState.loopEndFrame, equals(72000));
      },
    );
  });

  group('TransportClock', () {
    test('emits sample-accurate triggers, bar downbeats, and loop resets', () async {
      // At 48000 Hz and 120 BPM (2 beats/sec), 4 pulses/beat = 8 pulses/sec
      // => exactly 6000 samples per 16th-note pulse, 96000 samples per 4/4 bar.
      const context = ProcessContext(sampleRate: 48000, vectorSize: 64);
      final host = SyncAudioHost(context: context);
      addTearDown(host.dispose);

      final clock = TransportClock(pulsesPerBeat: 4.0);
      host.setGraph(
        targetOutputs: [
          clock.trigger,
          clock.barTrigger,
          clock.reset,
          clock.playing,
          clock.bpm,
        ],
      );

      // Stopped: no triggers, playing == 0.
      final stopped = await host.renderBlocks(1);
      expect(stopped[0].every((v) => v == 0.0), isTrue);
      expect(stopped[3].every((v) => v == 0.0), isTrue);
      expect(stopped[4][0], equals(120.0));

      // Start at frame 0: sample 0 fires trigger, barTrigger, and reset.
      host.transport
        ..setBpm(120.0)
        ..seek(0)
        ..play();

      final first = await host.renderBlocks(1);
      expect(first[0][0], equals(1.0)); // trigger at frame 0
      expect(first[1][0], equals(1.0)); // barTrigger at frame 0
      expect(first[2][0], equals(1.0)); // reset on start
      expect(first[3][0], equals(1.0)); // playing == 1
      expect(first[0][1], equals(0.0));

      // Seek to frame 5990 (10 samples before next 16th note at frame 6000).
      host.transport.seek(5990);
      final aroundPulse = await host.renderBlocks(1);
      expect(aroundPulse[2][0], equals(1.0)); // reset at sample 0 due to seek
      expect(aroundPulse[0][0], equals(0.0)); // mid-subdivision: no bogus pulse
      expect(aroundPulse[0][10], equals(1.0)); // exact pulse at frame 6000!
      expect(aroundPulse[1][10], equals(0.0)); // not a bar boundary

      // Loop wrap at sample 20 of a block ([5980..6000) -> [0..44)).
      host.transport
        ..setLoop(startFrame: 0, endFrame: 6000)
        ..seek(5980);
      final wrapBlock = await host.renderBlocks(1);
      expect(wrapBlock[2][20], equals(1.0)); // reset at exact loop wrap sample
      expect(wrapBlock[0][20], equals(1.0)); // trigger at wrapped frame 0
      expect(wrapBlock[1][20], equals(1.0)); // barTrigger at wrapped frame 0
    });

    test('default pulsesPerBeat follows time signature denominator (7/8)', () async {
      // At 120 BPM, 48000 Hz: 1 quarter = 24000 frames, 1 eighth = 12000 frames.
      // In 7/8, 1 bar = 7 eighths = 84000 frames.
      const context = ProcessContext(sampleRate: 48000, vectorSize: 64);
      final host = SyncAudioHost(context: context);
      addTearDown(host.dispose);

      final clock =
          TransportClock(); // null -> follows denominator (eighth notes in 7/8)
      host.setGraph(targetOutputs: [clock.trigger, clock.barTrigger]);

      host.transport
        ..setTempo(const Tempo(120.0, (7, 8)))
        ..seek(0)
        ..play();

      // Render 2 full bars (168000 frames = 2625 blocks of 64).
      final blocks = await host.renderBlocks(2625);
      final triggerFrames = <int>[];
      final barFrames = <int>[];
      for (int b = 0; b < 2625; b++) {
        final trig = blocks[b * 2];
        final bar = blocks[b * 2 + 1];
        for (int i = 0; i < 64; i++) {
          final frame = b * 64 + i;
          if (trig[i] > 0.5) triggerFrames.add(frame);
          if (bar[i] > 0.5) barFrames.add(frame);
        }
      }

      expect(
        triggerFrames,
        equals([for (int k = 0; k < 14; k++) k * 12000]),
      );
      expect(barFrames, equals([0, 84000]));
    });
  });

  group('Metronome', () {
    test(
      'produces silence while stopped and clicks on downbeat and beat',
      () async {
        const context = ProcessContext(sampleRate: 48000, vectorSize: 64);
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        final click = Metronome(gain: const .value(0.5));
        host.setGraph(root: Out.mono(click.outlet));

        // Stopped: completely silent.
        final silent = (await host.renderBlocks(2)).expand((b) => b);
        expect(silent.every((s) => s == 0.0), isTrue);

        // Start at frame 0 (downbeat): produces audible click energy.
        host.transport
          ..setTempo(const Tempo(120.0))
          ..seek(0)
          ..play();
        final downbeat = (await host.renderBlocks(2)).expand((b) => b);
        final downbeatPeak = downbeat.fold<double>(
          0.0,
          (max, s) => s.abs() > max ? s.abs() : max,
        );
        expect(downbeatPeak, greaterThan(0.1));

        // Seek to beat 2 (frame 24000 at 120 BPM, 48 kHz): produces audible click.
        host.transport.seekToBeat(1.0);
        final beat2 = (await host.renderBlocks(2)).expand((b) => b);
        final beat2Peak = beat2.fold<double>(
          0.0,
          (max, s) => s.abs() > max ? s.abs() : max,
        );
        expect(beat2Peak, greaterThan(0.1));
      },
    );
  });
}
