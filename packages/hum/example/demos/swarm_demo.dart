import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';

import '../harness.dart';

void main(List<String> args) => runDemo(
  name: 'swarm_demo',
  tempo: const Tempo(100),
  bars: 2,
  description: 'bzzzzz',
  args: args,
  builder: (context, tempo, _) {
    final lfo = sine(0.2) >> range(noteToHz('A3'), noteToHz('C3'));
    final clock = Clock(frequency: .value(1 / tempo.quarter));
    final pulse = Decay(trigger: clock.trigger, decay: const .value(0.1));

    return swarm(lfo, waveform: .square, voices: 20) >>
        saturate(drive: 1.8, mode: .cubic, dcBlock: true) >>
        svfLp(500) >>
        compress(
          sidechain: pulse,
          threshold: -28.0,
          ratio: 3.0,
          attack: 0.002,
          release: 0.180,
          knee: 4.0,
          makeupGain: 12.0,
        ) >>>
        out;
  },
);
