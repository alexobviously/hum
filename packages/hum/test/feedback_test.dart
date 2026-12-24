import 'dart:typed_data';

import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:test/test.dart';

/// Emits a 1.0 impulse on the very first sample of block 0, then silence.
class _ImpulseNode extends AudioNode<_ImpulseProcessor> with MonoOut {
  @override
  List<Inlet> get inlets => const [];

  @override
  List<Outlet> get outlets => [Outlet(node: this, index: 0)];

  @override
  Outlet get outlet => outlets.first;

  @override
  _ImpulseProcessor createProcessor() => _ImpulseProcessor();

  @override
  List<Object?> get fixedProps => const [];

  @override
  List<Object?> get dynamicProps => const [];

  @override
  Object get params => ();
}

class _ImpulseProcessor implements AudioProcessor {
  bool _fired = false;

  @override
  void update(Object params) {}

  @override
  void process(
    ProcessContext context,
    List<Float32List> inputs,
    List<Float32List> outputs,
  ) {
    final out = outputs[0];
    out.fillRange(0, context.vectorSize, 0.0);
    if (!_fired) {
      out[0] = 1.0;
      _fired = true;
    }
  }
}

void main() {
  const context = ProcessContext(sampleRate: 48000, vectorSize: 16);

  group('FeedbackSend / FeedbackReceive', () {
    test('introduces an exact 1-block delay via AudioPipeline', () {
      const bus = FeedbackBus.mono('delay1');
      final impulse = _ImpulseNode();
      final recv = FeedbackReceive(bus: bus);
      final fbGain = Mult.mono(input: recv.outlet, value: const .value(0.5));
      final sum = Sum(inputs: [impulse.outlet, fbGain.outlet]);
      final send = FeedbackSend(bus: bus, inputs: [sum.outlet]);
      final out = Out.mono(send.outlet);

      final pipeline = compilePipeline(root: out, context: context).pipeline!;
      expect(pipeline.numChannels, equals(1));

      // Block 0: impulse only (feedback buffer starts at zero).
      pipeline.process();
      expect(pipeline.outputs[0][0], equals(1.0));
      expect(pipeline.outputs[0][1], equals(0.0));

      // Block 1: feedback delivers 0.5 at sample 0.
      pipeline.process();
      expect(pipeline.outputs[0][0], closeTo(0.5, 1e-6));
      expect(pipeline.outputs[0][1], equals(0.0));

      // Block 2: feedback delivers 0.25 at sample 0.
      pipeline.process();
      expect(pipeline.outputs[0][0], closeTo(0.25, 1e-6));
    });

    test('works as a side-branch via taps without changing numChannels', () {
      const bus = FeedbackBus.mono('tap_fb');
      final impulse = _ImpulseNode();
      final recv = FeedbackReceive(bus: bus);
      final send = FeedbackSend(bus: bus, inputs: [impulse.outlet]);
      // Output reads only recv; send is discovered solely via taps.
      final out = Out.mono(recv.outlet);

      final host = SyncAudioHost(context: context);
      expect(host.setGraph(root: out, taps: [send]), isEmpty);
      expect(host.numChannels, equals(1));

      host.process();
      expect(host.outputs[0][0], equals(0.0));

      host.process();
      expect(host.outputs[0][0], equals(1.0));

      host.process();
      expect(host.outputs[0][0], equals(0.0));
    });

    test('FeedbackSend.loop builds a reachable loop without taps', () {
      final impulse = _ImpulseNode();
      final loop = FeedbackSend.loop(
        bus: const .mono('loop_helper'),
        build: (fb) => [
          Sum(
            inputs: [
              impulse.outlet,
              Mult.mono(input: fb.outlet, value: const .value(0.5)).outlet,
            ],
          ).outlet,
        ],
      );
      final out = Out.mono(loop.outlet);

      final host = SyncAudioHost(context: context);
      expect(host.setGraph(root: out), isEmpty);

      host.process();
      expect(host.outputs[0][0], equals(1.0));

      host.process();
      expect(host.outputs[0][0], closeTo(0.5, 1e-6));

      host.process();
      expect(host.outputs[0][0], closeTo(0.25, 1e-6));
    });

    test('supports cross-coupled stereo ping-pong buses without cycles', () {
      const busA = FeedbackBus.mono('ping');
      const busB = FeedbackBus.mono('pong');

      final impulse = _ImpulseNode();
      final recvA = FeedbackReceive(bus: busA);
      final recvB = FeedbackReceive(bus: busB);

      // A injects impulse + half of B; B takes half of A.
      final sendA = FeedbackSend(
        bus: busA,
        inputs: [
          Sum(
            inputs: [
              impulse.outlet,
              Mult.mono(input: recvB.outlet, value: const .value(0.5)).outlet,
            ],
          ).outlet,
        ],
      );
      final sendB = FeedbackSend(
        bus: busB,
        inputs: [
          Mult.mono(input: recvA.outlet, value: const .value(0.5)).outlet,
        ],
      );
      final out = Out.stereo(left: sendA.outlet, right: sendB.outlet);

      final pipeline = compilePipeline(root: out, context: context).pipeline!;

      // Block 0: L=1.0, R=0.0
      pipeline.process();
      expect(pipeline.outputs[0][0], equals(1.0));
      expect(pipeline.outputs[1][0], equals(0.0));

      // Block 1: L=0.0, R=0.5 (from A)
      pipeline.process();
      expect(pipeline.outputs[0][0], equals(0.0));
      expect(pipeline.outputs[1][0], closeTo(0.5, 1e-6));

      // Block 2: L=0.25 (from B), R=0.0
      pipeline.process();
      expect(pipeline.outputs[0][0], closeTo(0.25, 1e-6));
      expect(pipeline.outputs[1][0], equals(0.0));
    });

    test('preserves tail across GraphDiff updates and clears on send removal', () {
      const bus = FeedbackBus.mono('persist');
      final impulse = _ImpulseNode();
      final recv = FeedbackReceive(bus: bus);
      final gain = Mult.mono(
        input: recv.outlet,
        value: const .value(0.8),
        interpTime: 0.0,
      );
      final sum = Sum(inputs: [impulse.outlet, gain.outlet]);
      final send = FeedbackSend(bus: bus, inputs: [sum.outlet]);
      final out = Out.mono(send.outlet);

      final host = SyncAudioHost(context: context);
      expect(host.setGraph(root: out), isEmpty);

      host.process(); // Block 0: 1.0 written to bus
      expect(host.outputs[0][0], equals(1.0));

      // Rebuild graph updating gain inside loop (same bus id) — tail survives.
      final updatedGain = Mult.mono(
        input: recv.outlet,
        value: const .value(0.5),
        interpTime: 0.0,
      );
      final updatedSum = Sum(inputs: [impulse.outlet, updatedGain.outlet]);
      final updatedSend = FeedbackSend(bus: bus, inputs: [updatedSum.outlet]);
      expect(host.setGraph(root: Out.mono(updatedSend.outlet)), isEmpty);

      host.process(); // Block 1: reads 1.0 from preserved bus * 0.5
      expect(host.outputs[0][0], closeTo(0.5, 1e-6));

      // Remove sender while keeping receiver — bus clears to silence instead of freezing.
      expect(host.setGraph(root: Out.mono(recv.outlet)), isEmpty);
      host.process();
      expect(host.outputs[0][0], equals(0.0));
    });

    test('sums multiple FeedbackSend nodes targeting the same bus', () {
      const bus = FeedbackBus.mono('summed');
      final impA = _ImpulseNode();
      final impB = _ImpulseNode();
      final scaledB = Mult.mono(
        input: impB.outlet,
        value: const .value(0.5),
        interpTime: 0.0,
      );
      final sendA = FeedbackSend(bus: bus, inputs: [impA.outlet]);
      final sendB = FeedbackSend(bus: bus, inputs: [scaledB.outlet]);
      final recv = FeedbackReceive(bus: bus);
      final out = Out(channels: [sendA.outlet, sendB.outlet, recv.outlet]);

      final host = SyncAudioHost(context: context);
      expect(host.setGraph(root: out), isEmpty);

      // Block 0: each send passes only its own input; receiver is silent.
      host.process();
      expect(host.outputs[0][0], equals(1.0));
      expect(host.outputs[1][0], closeTo(0.5, 1e-6));
      expect(host.outputs[2][0], equals(0.0));

      // Block 1: receiver gets sum (1.0 + 0.5 = 1.5); sends pass 0.0.
      host.process();
      expect(host.outputs[0][0], equals(0.0));
      expect(host.outputs[1][0], equals(0.0));
      expect(host.outputs[2][0], closeTo(1.5, 1e-6));

      // Block 2: write buffer cleared after swap -> receiver returns to 0.0.
      host.process();
      expect(host.outputs[2][0], equals(0.0));
    });

    test('validates channel mismatches across a shared bus', () {
      final imp = _ImpulseNode();
      final recvStereo = FeedbackReceive.stereo('mismatch');
      final sendMono = FeedbackSend.mono(id: 'mismatch', input: imp.outlet);
      final mismatchResult = compileGraph(
        root: Out.mono(sendMono.outlet),
        taps: [recvStereo],
      );
      expect(mismatchResult.isFailure, isTrue);
      expect(
        mismatchResult.diagnostics.any(
          (d) => d.errors.any((e) => e.message.contains('channel mismatch')),
        ),
        isTrue,
      );

      final badInputs = FeedbackSend(
        bus: const FeedbackBus.stereo('bad'),
        inputs: [imp.outlet],
      );
      expect(compileGraph(root: badInputs).isFailure, isTrue);
    });

    test('works across IsolateAudioHost', () async {
      final host = await IsolateAudioHost.spawn(context: context);
      try {
        final impulse = _ImpulseNode();
        final loop = FeedbackSend.loop(
          bus: const .mono('iso_fb'),
          build: (fb) => [
            Sum(
              inputs: [
                impulse.outlet,
                Mult.mono(input: fb.outlet, value: const .value(0.5)).outlet,
              ],
            ).outlet,
          ],
        );
        expect(host.setGraph(root: Out.mono(loop.outlet)), isEmpty);

        final blocks = await host.renderBlocks(3);
        expect(blocks[0][0], equals(1.0));
        expect(blocks[1][0], closeTo(0.5, 1e-6));
        expect(blocks[2][0], closeTo(0.25, 1e-6));
      } finally {
        await host.dispose();
      }
    });
  });
}
