import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

/// Outputs a constant `1.0` when gate is high (or `velocity` scaled) so tests
/// can inspect exact voice levels without oscillator phase cancellation.
class _ConstantNode({required final double value})
    extends AudioNode<_ConstantProcessor> {
  @override
  List<Inlet> get inlets => const [];

  @override
  late final List<Outlet> outlets = [Outlet(node: this, index: 0)];

  Outlet get outlet => outlets[0];

  @override
  _ConstantProcessor createProcessor() => _ConstantProcessor(value: value);

  @override
  Object get params => value;

  @override
  List<Object?> get fixedProps => const [];

  @override
  List<Object?> get dynamicProps => [value];
}

class _ConstantProcessor({double value = 1.0}) implements AudioProcessor {
  double _value = value;

  @override
  void update(Object params) {
    _value = params as double;
  }

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    outputs[0].fillRange(0, context.vectorSize, _value);
  }
}

void main() {
  const context = ProcessContext(sampleRate: 48000, vectorSize: 64);

  group('VoiceBank (MIDI & lifecycle)', () {
    test(
      'allocates polyphonic voices, sums output, and sleeps idle voices',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        final bank = VoiceBank.mono(
          voices: 4,
          gain: const .value(1.0),
          sleepThreshold: 1e-4,
          sleepHoldSeconds: 0.005,
          stealFadeSeconds: 0.0,
          buildVoice: (v) {
            final env = Adsr(
              gate: v.gate,
              attack: const .value(0.0001),
              decay: const .value(0.0001),
              sustain: const .value(1.0),
              release: const .value(0.005),
              curve: .linear,
            );
            return Mult.mono(
              input: env.outlet,
              value: .signal(v.velocity),
            ).outlet;
          },
        );

        host.setGraph(root: Out.mono(bank.outlet));
        final channel = bank.events(host)!;

        // Idle: silent.
        final silent = (await host.renderBlocks(2)).expand((b) => b);
        expect(silent.every((s) => s == 0.0), isTrue);

        // Play 3 notes at full velocity -> sum approaches 3.0.
        channel.send(const NoteOn(note: 60, velocity: 127));
        channel.send(const NoteOn(note: 64, velocity: 127));
        channel.send(const NoteOn(note: 67, velocity: 127));

        final held = await host.renderBlocks(4);
        expect(held.last[63], closeTo(3.0, 0.05));

        // Release all 3 notes -> decays to silence and sleeps.
        channel.send(const NoteOff(note: 60));
        channel.send(const NoteOff(note: 64));
        channel.send(const NoteOff(note: 67));

        // 20 blocks (~26 ms) is well past 5 ms release + 5 ms sleep hold.
        final afterRelease = await host.renderBlocks(20);
        expect(afterRelease.last.every((s) => s == 0.0), isTrue);
      },
    );

    test('steals quietest voice when stealMode is quietest', () async {
      final host = SyncAudioHost(context: context);
      addTearDown(host.dispose);

      // Output velocity directly when gate is high so amplitude == velocity.
      final bank = VoiceBank.mono(
        voices: 2,
        stealMode: .quietest,
        stealFadeSeconds: 0.0,
        buildVoice: (v) =>
            Mult.mono(input: v.gate, value: .signal(v.velocity)).outlet,
      );

      host.setGraph(root: Out.mono(bank.outlet));
      final channel = bank.events(host)!;

      // Voice 0: loud (127/127 = 1.0), Voice 1: quiet (25/127 ~= 0.197).
      channel.send(const NoteOn(note: 60, velocity: 127));
      channel.send(const NoteOn(note: 64, velocity: 25));
      final twoNotes = await host.renderBlocks(2);
      expect(twoNotes.last[63], closeTo(1.0 + 25 / 127.0, 1e-3));

      // 3rd note at velocity 64 (~0.504) should steal the quiet voice (note 64),
      // leaving note 60 (1.0) + note 67 (~0.504) ~= 1.504.
      channel.send(const NoteOn(note: 67, velocity: 64));
      final afterSteal = await host.renderBlocks(2);
      expect(afterSteal.last[63], closeTo(1.0 + 64 / 127.0, 1e-3));
    });

    test(
      'supports PolyPressure per voice and ChannelPressure fallback',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        // Output v.aftertouch directly so we can measure per-voice pressure.
        final bank = VoiceBank.mono(
          voices: 2,
          stealFadeSeconds: 0.0,
          buildVoice: (v) =>
              Mult.mono(input: v.gate, value: .signal(v.aftertouch)).outlet,
        );

        host.setGraph(root: Out.mono(bank.outlet));
        final channel = bank.events(host)!;

        channel.send(const NoteOn(note: 60, velocity: 100));
        channel.send(const NoteOn(note: 64, velocity: 100));
        await host.renderBlocks(1);

        // ChannelPressure 64 (~0.504) affects both voices -> sum ~= 1.008.
        channel.send(const ChannelPressure(pressure: 64));
        final chPress = await host.renderBlocks(2);
        expect(chPress.last[63], closeTo(2 * (64 / 127.0), 1e-3));

        // PolyPressure 127 (1.0) on note 60 only -> 1.0 + 64/127 ~= 1.504.
        channel.send(const PolyPressure(note: 60, pressure: 127));
        final polyPress = await host.renderBlocks(2);
        expect(polyPress.last[63], closeTo(1.0 + 64 / 127.0, 1e-3));
      },
    );

    test('supports sustain pedal (CC 64)', () async {
      final host = SyncAudioHost(context: context);
      addTearDown(host.dispose);

      final bank = VoiceBank.mono(
        voices: 2,
        stealFadeSeconds: 0.0,
        sleepHoldSeconds: 0.002,
        buildVoice: (v) => v.gate,
      );

      host.setGraph(root: Out.mono(bank.outlet));
      final channel = bank.events(host)!;

      channel.send(const ControlChange(controller: 64, value: 127));
      channel.send(const NoteOn(note: 60, velocity: 100));
      channel.send(const NoteOff(note: 60));

      // Still held by sustain pedal.
      final sustained = await host.renderBlocks(3);
      expect(sustained.last[63], closeTo(1.0, 1e-4));

      // Release sustain pedal -> gate drops to 0.
      channel.send(const ControlChange(controller: 64, value: 0));
      final released = await host.renderBlocks(4);
      expect(released.last[63], closeTo(0.0, 1e-4));
    });
  });

  group('VoiceBank (Graph-driven CV polyphony — no MIDI)', () {
    test(
      'allocates overlapping polyphonic voices from trigger + frequency',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        // Fire a pulse every 10 ms (100 Hz) with a 40 ms Decay envelope so
        // multiple voices overlap polyphonically with zero MIDI events.
        final clock = Clock(frequency: const .value(100.0));
        final seq = StepSequencer(
          clock: clock.trigger,
          steps: const .value([220.0, 330.0, 440.0, 550.0]),
        );
        final bank = VoiceBank.mono(
          voices: 4,
          trigger: clock.trigger,
          frequency: seq.outlet,
          gain: const .value(1.0),
          stealFadeSeconds: 0.0,
          buildVoice: (v) =>
              Decay.pure(trigger: v.trigger, time: const .value(0.04)).outlet,
        );

        host.setGraph(root: Out.mono(bank.outlet));

        // Render 25 blocks (~33 ms -> 3+ triggers fired while earlier tails still ring).
        final blocks = await host.renderBlocks(25);
        final peak = blocks
            .expand((b) => b)
            .fold<double>(0.0, (m, s) => s > m ? s : m);
        // A single Decay never exceeds 1.0; > 1.3 proves overlapping polyphonic voices!
        expect(peak, greaterThan(1.3));
      },
    );
  });

  group('VoiceBank (Stereo, named inputs, gain, buffers & Isolate)', () {
    test('VoiceBank.stereo forwards named inputs and voiceIndex', () async {
      final host = SyncAudioHost(context: context);
      addTearDown(host.dispose);

      final mod = _ConstantNode(value: 0.5);
      final bank = VoiceBank.stereo(
        voices: 2,
        gain: const .value(0.5),
        interpTime: 0.0,
        stealFadeSeconds: 0.0,
        inputs: {'mod': mod.outlet},
        buildVoice: (v) {
          // Left = gate * mod (0.5); Right = gate * (voiceIndex + 1).
          final left = Mult.mono(
            input: v.gate,
            value: .signal(v.input('mod')),
          ).outlet;
          final right = Mult.mono(
            input: v.gate,
            value: .signal(
              Add.mono(input: v.voiceIndex, value: const .value(1.0)).outlet,
            ),
          ).outlet;
          return (left, right);
        },
      );

      host.setGraph(
        root: Out.stereo(left: bank.left, right: bank.right),
      );
      final channel = bank.events(host)!;

      // Play 2 notes: voice 0 (idx 0) and voice 1 (idx 1).
      channel.send(const NoteOn(note: 60, velocity: 100));
      channel.send(const NoteOn(note: 64, velocity: 100));

      final blocks = await host.renderBlocks(2);
      // Last block has [left, right].
      final leftOut = blocks[2];
      final rightOut = blocks[3];
      // Left: (0.5 + 0.5) * gain(0.5) = 0.5.
      expect(leftOut[63], closeTo(0.5, 1e-4));
      // Right: ((0 + 1) + (1 + 1)) * gain(0.5) = 1.5.
      expect(rightOut[63], closeTo(1.5, 1e-4));
    });

    test('throws ArgumentError on undeclared named input or CC', () {
      expect(
        () => VoiceBank.mono(
          voices: 2,
          buildVoice: (v) => v.input('missing'),
        ),
        throwsArgumentError,
      );
      expect(
        () => VoiceBank.mono(
          voices: 2,
          buildVoice: (v) => v.cc(74),
        ),
        throwsArgumentError,
      );
    });

    test(
      'forwards BufferAwareProcessor lookup to SamplePlayer inside voices',
      () async {
        final host = SyncAudioHost(context: context);
        addTearDown(host.dispose);

        final samples = Float32List(256)..fillRange(0, 256, 0.75);
        final handle = host.loadBuffer(
          AudioBuffer.mono(samples, sampleRate: context.sampleRate),
        );

        final bank = VoiceBank.mono(
          voices: 2,
          stealFadeSeconds: 0.0,
          buildVoice: (v) =>
              SamplePlayer(buffer: handle, trigger: v.trigger).outlet,
        );

        host.setGraph(root: Out.mono(bank.outlet));
        bank.events(host)!.send(const NoteOn(note: 60, velocity: 127));

        final block = (await host.renderBlocks(1)).single;
        expect(block[10], closeTo(0.75, 1e-4));
      },
    );

    test('crosses IsolateAudioHost and live-diffs template updates', () async {
      final host = await IsolateAudioHost.spawn(context: context);
      addTearDown(host.dispose);

      AudioNode build(double level) => Out.mono(
        VoiceBank.mono(
          voices: 4,
          gain: .value(level),
          interpTime: 0.0,
          stealFadeSeconds: 0.0,
          buildVoice: (v) => v.gate,
        ).outlet,
      );

      final root1 = build(0.5);
      host.setGraph(root: root1);
      final bank1 = (root1 as Out).inlets.first.source!.node as VoiceBank;
      final channel = bank1.events(host)!;

      channel.send(const NoteOn(note: 60, velocity: 100));
      final b1 = (await host.renderBlocks(2)).last;
      expect(b1[63], closeTo(0.5, 1e-4));

      // Live update gain via setGraph -> VoiceBank preserves active voice!
      host.setGraph(root: build(0.25));
      final b2 = (await host.renderBlocks(2)).last;
      expect(b2[63], closeTo(0.25, 1e-4));
    });

    test('surfaces inner voice template diagnostics on VoiceBank.errors', () {
      final badBank = VoiceBank.mono(
        voices: 4,
        buildVoice: (v) => Compressor.mono(
          v.gate,
          ratio: const .value(0.5), // invalid: must be >= 1.0
        ).outlet,
      );
      final diagnostics = validateGraph([badBank]);
      expect(diagnostics, isNotEmpty);
      expect(
        diagnostics.single.errors.any(
          (e) => e.message.contains('voice Compressor'),
        ),
        isTrue,
      );
    });

    test(
      'emits VoiceBankReading telemetry for active and releasing voices',
      () async {
        final host = SyncAudioHost(
          context: context,
          telemetryInterval: const Duration(milliseconds: 1),
        );
        addTearDown(host.dispose);

        final bank = VoiceBank.mono(
          voices: 4,
          sleepThreshold: 1e-4,
          sleepHoldSeconds: 0.005,
          stealFadeSeconds: 0.0,
          buildVoice: (v) => Adsr(
            gate: v.gate,
            attack: const .value(0.0001),
            decay: const .value(0.0001),
            sustain: const .value(1.0),
            release: const .value(0.01),
            curve: .linear,
          ).outlet,
        );

        host.setGraph(root: Out.mono(bank.outlet));
        final channel = bank.events(host)!;
        final telemetry = bank.telemetry(host)!;

        await host.renderBlocks(2);
        expect(
          telemetry.latest,
          equals(
            const VoiceBankReading(
              activeVoices: 0,
              releasingVoices: 0,
              totalVoices: 4,
            ),
          ),
        );

        channel.send(const NoteOn(note: 60, velocity: 100));
        channel.send(const NoteOn(note: 64, velocity: 100));
        await host.renderBlocks(2);
        expect(
          telemetry.latest,
          equals(
            const VoiceBankReading(
              activeVoices: 2,
              releasingVoices: 0,
              totalVoices: 4,
            ),
          ),
        );

        channel.send(const NoteOff(note: 60));
        await host.renderBlocks(2);
        expect(
          telemetry.latest,
          equals(
            const VoiceBankReading(
              activeVoices: 1,
              releasingVoices: 1,
              totalVoices: 4,
            ),
          ),
        );

        channel.send(const NoteOff(note: 64));
        await host.renderBlocks(30);
        expect(
          telemetry.latest,
          equals(
            const VoiceBankReading(
              activeVoices: 0,
              releasingVoices: 0,
              totalVoices: 4,
            ),
          ),
        );
      },
    );
  });
}
