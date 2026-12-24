import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';
import 'package:test/test.dart';

void main() {
  const context = ProcessContext(sampleRate: 44100, vectorSize: 128);

  group('hum/dsl', () {
    test('pipes mono source through channel-preserving and stereo stages', () {
      final graph =
          sine(220) >>
          lpf(800) >>
          gain(0.5) >>
          pan(0.2) >>
          delay(0.25) >>
          verb();

      expect(graph.numChannels, 2);

      final pipeline = compilePipeline(
        root: graph.out,
        context: context,
      ).pipeline!;
      pipeline.process();

      expect(pipeline.outputs.length, 2);
      final peak = pipeline.outputs[0].fold<double>(
        0.0,
        (maxVal, s) => s.abs() > maxVal ? s.abs() : maxVal,
      );
      expect(peak, greaterThan(0.0));
    });

    test('composes reusable Stage chains with >>', () {
      final warmChain =
          lpf(2400) >>
          saturate(drive: 2.0) >>
          pan(-0.3) >>
          delay(0.15) >>
          verb(mix: 0.25);

      final result = saw(110) >> warmChain;
      expect(result.numChannels, 2);

      final pipeline = compilePipeline(
        root: out(result),
        context: context,
      ).pipeline!;
      pipeline.process();

      expect(pipeline.outputs.length, 2);
      expect(pipeline.outputs[0].any((s) => s != 0.0), isTrue);
      expect(pipeline.outputs[1].any((s) => s != 0.0), isTrue);
    });

    test('supports +, *, mix, stereo, and mono conversions', () {
      final chord = mix([sine(220), tri(330), square(440)]);
      final mod = sine(2.0);
      final wide = (chord + (noise() >> gain(0.05))) >> stereo();
      final modulated = wide * mod;
      final collapsed = modulated >> mono();

      expect(collapsed.numChannels, 1);

      final summedStereo = mix([
        sine(220) >> pan(-0.5),
        saw(330) >> pan(0.5),
      ]);
      expect(summedStereo.numChannels, 2);

      final pipeline = compilePipeline(
        root: summedStereo.out,
        context: context,
      ).pipeline!;
      pipeline.process();
      expect(pipeline.outputs[0].any((s) => s != 0.0), isTrue);
      expect(pipeline.outputs[1].any((s) => s != 0.0), isTrue);
    });

    test('interoperates with raw MonoOut, StereoOut, and MultiChannelOut', () {
      final fromRawMono =
          SineOscillator(frequency: const .value(440)) >> lpf(1200) >> pan(0.0);
      expect(fromRawMono.numChannels, 2);

      final fromRawStereo =
          Swarm(frequency: const .value(110)) >> delay(0.1) >> verb();
      expect(fromRawStereo.numChannels, 2);

      final fromMulti = Delay.mono(input: sine(220).outlet) >> gain(0.5);
      expect(fromMulti.numChannels, 1);
    });

    test('modulates parameters with signals via Param and range()', () {
      final cutoffLfo = sine(0.5) >> range(300, 2400);
      final delayLfo = sine(0.2) >> range(0.05, 0.3);
      final panLfo = sine(0.4);

      final graph =
          saw(110) >>
          lpf(cutoffLfo, q: 2.0) >>
          delay(delayLfo, feedback: 0.4) >>
          pan(panLfo) >>
          verb(mix: 0.25);

      expect(graph.numChannels, 2);

      final pipeline = compilePipeline(
        root: graph.out,
        context: context,
      ).pipeline!;
      pipeline.process();

      expect(pipeline.outputs[0].any((s) => s != 0.0), isTrue);
      expect(pipeline.outputs[1].any((s) => s != 0.0), isTrue);
    });

    test('throws clear error on invalid or multi-channel Param', () {
      expect(() => sine('not a number'), throwsArgumentError);
      expect(() => lpf(sine(220) >> pan(0.0)), throwsStateError);
    });

    test('terminates pipes with >>> out and captures nodes with tap<T>', () {
      Meter? meterNode;
      BiquadFilter? filterNode;

      final graph =
          sine(220) >>
          lpf(800) >>
          tap<BiquadFilter>((f) => filterNode = f) >>
          pan(0.2) >>
          meter() >>
          tap<Meter>((m) => meterNode = m) >>>
          out;

      expect(graph, isA<Out>());
      expect((graph as Out).channels.length, 2);
      expect(filterNode, isA<BiquadFilter>());
      expect(meterNode, isA<Meter>());
      expect(meterNode!.numChannels, 2);

      expect(() => sine(440) >> tap<Meter>((_) {}), throwsStateError);
    });

    test('supports | channel stacking, -, scalar */, and []', () {
      // Channel stacking (|) across chains with zero parens around either side
      final stereoChains = sine(220) >> lpf(800) | sine(224) >> hpf(400);
      expect(stereoChains.numChannels, 2);

      // Channel indexing ([]) and swapping L/R with |
      final binaural = sine(220) | sine(224);
      expect(binaural.numChannels, 2);
      final swapped = binaural[1] | binaural[0];
      expect(swapped.numChannels, 2);
      expect(swapped.left, binaural.right);
      expect(swapped.right, binaural.left);

      // Parallel stage broadcast from mono (|)
      final splitBands = sine(440) >> (lpf(500) | hpf(500));
      expect(splitBands.numChannels, 2);

      // Parallel stage channel-wise routing from stereo (|)
      final dualStereo = (sine(220) | sine(440)) >> (gain(0.0) | gain(1.0));
      final refRight = compilePipeline(
        root: sine(440) >>> out,
        context: context,
      ).pipeline!;
      expect(dualStereo.numChannels, 2);
      final dualPipeline = compilePipeline(
        root: dualStereo >>> out,
        context: context,
      ).pipeline!;
      dualPipeline.process();
      refRight.process();
      expect(dualPipeline.outputs[0], everyElement(equals(0.0)));
      expect(dualPipeline.outputs[1], equals(refRight.outputs[0]));

      // Channel count mismatch throws clearly
      expect(
        () => (sine(220) | sine(440)) >> (gain(1.0) | gain(0.5) | gain(0.25)),
        throwsStateError,
      );

      // Unary/binary -, scalar *, scalar /
      final inverted = -sine(440);
      final cancelled = sine(440) + inverted;
      final scaled = (sine(220) * 0.5 - 0.1) / 2;
      expect(scaled.numChannels, 1);

      final pipeline = compilePipeline(
        root: (binaural + swapped) >>> out,
        context: context,
      ).pipeline!;
      pipeline.process();
      expect(pipeline.outputs.length, 2);
      expect(pipeline.outputs[0].any((s) => s != 0.0), isTrue);

      final cancelPipe = compilePipeline(
        root: cancelled >>> out,
        context: context,
      ).pipeline!;
      cancelPipe.process();
      expect(cancelPipe.outputs[0].every((s) => s.abs() < 1e-6), isTrue);

      expect(() => sine(440) / 0, throwsArgumentError);
    });

    test('throws clear StateError on channel-count mismatch', () {
      expect(() => sine(440) >> verb(), throwsStateError);
      expect(() => (sine(440) >> pan(0.0)) >> pan(0.5), throwsStateError);
      expect(() => sine(440) >> width(0.5), throwsStateError);
      expect(() => sine(440) + (saw(220) >> pan(0.0)), throwsStateError);
      expect(() => mix([sine(440), saw(220) >> pan(0.0)]), throwsStateError);
    });

    test('width() narrows a hard-panned stereo signal to mono at 0.0', () {
      final monoFromHardLeft = (sine(440) | (sine(440) * 0.0)) >> width(0.0);
      expect(monoFromHardLeft.numChannels, 2);
      final pipeline = compilePipeline(
        root: monoFromHardLeft >>> out,
        context: context,
      ).pipeline!;
      pipeline.process();
      expect(pipeline.outputs[0], equals(pipeline.outputs[1]));
      expect(pipeline.outputs[0][1].abs(), greaterThan(0.0));
    });

    test('supports busIn and busOut for cross-coupled ping-pong feedback', () {
      const fbContext = ProcessContext(sampleRate: 48000, vectorSize: 16);
      final ping = (sine(440) + busIn('pong') * 0.5) >> busOut('ping');
      final pong = (busIn('ping') * 0.5) >> busOut('pong');
      final compiled = compilePipeline(
        root: (ping | pong) >>> out,
        context: fbContext,
      );
      expect(compiled.isSuccess, isTrue);

      final pipeline = compiled.pipeline!;
      pipeline.process();
      final block0Left = pipeline.outputs[0][1];
      expect(block0Left.abs(), greaterThan(0.0));
      expect(pipeline.outputs[1], everyElement(equals(0.0)));

      // Next block: pong receives half of block 0's ping.
      pipeline.process();
      expect(pipeline.outputs[1][1], closeTo(block0Left * 0.5, 1e-6));
    });
  });
}
