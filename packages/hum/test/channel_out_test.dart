import 'package:hum/hum.dart';
import 'package:test/test.dart';

void main() {
  group('ChannelOut / MonoOut / StereoOut / MultiChannelOut', () {
    test('Outlet implements MonoOut and ChannelOut', () {
      final osc = SineOscillator(frequency: const .value(440));
      final outlet = osc.outlet;

      expect(outlet, isA<MonoOut>());
      expect(outlet, isA<ChannelOut>());
      expect(outlet, isNot(isA<StereoOut>()));
      expect(outlet.outlet, same(outlet));
      expect(outlet.audioOutlets, [outlet]);
      expect(outlet.numChannels, 1);
    });

    test('always-mono nodes implement MonoOut and not StereoOut', () {
      final osc = SineOscillator(frequency: const .value(440));
      final saw = SawtoothOscillator(frequency: const .value(220));
      final kick = Kick(trigger: osc.outlet);
      final adsr = Adsr(gate: osc.outlet);
      final lane = AutomationLane(points: const [.pt(0, 0), .pt(4, 1)]);
      final env = EnvelopeFollower.stereo(osc.outlet, saw.outlet);
      final sum = Sum(inputs: [osc.outlet, saw.outlet]);

      for (final node in <MonoOut>[osc, saw, kick, adsr, lane, env, sum]) {
        expect(node, isA<ChannelOut>());
        expect(node, isNot(isA<StereoOut>()));
        expect(node.numChannels, 1);
        expect(node.audioOutlets, [node.outlet]);
      }
    });

    test('always-stereo nodes implement StereoOut and not MonoOut', () {
      final osc = SineOscillator(frequency: const .value(440));
      final split = StereoSplit(input: osc.outlet);
      final pan = StereoPan(input: osc.outlet);
      final verb = Freeverb.stereo(left: split.left, right: split.right);
      final swarm = Swarm(frequency: const .value(110));
      final vinyl = VinylNoise();

      for (final node in <StereoOut>[split, pan, verb, swarm, vinyl]) {
        expect(node, isA<ChannelOut>());
        expect(node, isNot(isA<MonoOut>()));
        expect(node.numChannels, 2);
        expect(node.audioOutlets, [node.left, node.right]);
      }
    });

    test('StereoWidth implements ChannelOut with 2 audio outlets', () {
      final osc = SineOscillator(frequency: const .value(440));
      final width = StereoWidth(left: osc.outlet, right: osc.outlet);

      expect(width, isA<ChannelOut>());
      expect(width.numChannels, 2);
      expect(width.audioOutlets, [width.outLeft, width.outRight]);
    });

    test('MultiChannelOut nodes implement MonoOut, StereoOut, and ChannelOut '
        'with accurate dynamic numChannels', () {
      final osc = SineOscillator(frequency: const .value(440));

      final monoDelay = Delay.mono(input: osc.outlet);
      expect(monoDelay, isA<MultiChannelOut>());
      expect(monoDelay, isA<MonoOut>());
      expect(monoDelay, isA<StereoOut>());
      expect(monoDelay.numChannels, 1);
      expect(monoDelay.audioOutlets, [monoDelay.outlet]);

      final stereoDelay = Delay.stereo(
        leftInput: osc.outlet,
        rightInput: osc.outlet,
      );
      expect(stereoDelay, isA<MultiChannelOut>());
      expect(stereoDelay.numChannels, 2);
      expect(stereoDelay.audioOutlets, [stereoDelay.left, stereoDelay.right]);

      final quadGain = Mult(
        value: const .value(0.5),
        channels: [osc.outlet, osc.outlet, osc.outlet, osc.outlet],
      );
      expect(quadGain, isA<MultiChannelOut>());
      expect(quadGain.numChannels, 4);
      expect(quadGain.audioOutlets.length, 4);

      final monoVoices = VoiceBank.mono(
        voices: 4,
        buildVoice: (v) =>
            SineOscillator(frequency: .signal(v.frequency)).outlet,
      );
      expect(monoVoices, isA<MultiChannelOut>());
      expect(monoVoices.numChannels, 1);
      expect(monoVoices.audioOutlets, [monoVoices.outlet]);

      final stereoVoices = VoiceBank.stereo(
        voices: 4,
        buildVoice: (v) {
          final pan = StereoPan(
            input: SineOscillator(frequency: .signal(v.frequency)).outlet,
          );
          return (pan.left, pan.right);
        },
      );
      expect(stereoVoices, isA<MultiChannelOut>());
      expect(stereoVoices.numChannels, 2);
      expect(stereoVoices.audioOutlets, [
        stereoVoices.left,
        stereoVoices.right,
      ]);
    });

    test('multi-function nodes do not implement ChannelOut', () {
      final osc = SineOscillator(frequency: const .value(440));
      final svf = SvfFilter(input: osc.outlet, cutoff: const .value(1000));
      final clock = Clock();
      final tClock = TransportClock();
      final pitch = PitchDetector(input: osc.outlet);

      expect(svf, isNot(isA<ChannelOut>()));
      expect(clock, isNot(isA<ChannelOut>()));
      expect(tClock, isNot(isA<ChannelOut>()));
      expect(pitch, isNot(isA<ChannelOut>()));
    });
  });
}
