import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';

import '../harness.dart';

/// Demonstrates explicit 1-block feedback loops with both [feedback] (stage)
/// and [busIn] / [busOut] (named cross-coupled buses):
void main(List<String> args) => runDemo(
  name: 'feedback_demo',
  tempo: const Tempo(104),
  bars: 8,
  description: '',
  args: args,
  builder: (context, tempo, _) {
    // 8th note arp feeding two independent panned feedback loops.
    final clock = Clock(
      frequency: .value(1 / tempo.eighth),
      pulseWidth: const .value(0.2),
    );
    final trigger = clock.trigger;

    final arpNotes = [
      'A3', 'E4', 'G4', 'B4', 'F3', 'C4', 'E4', 'A4', //
    ].map(noteToHz).toList();

    final gateSeq = seq(trigger, const [
      1.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 0.0, //
      1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 1.0, 0.0,
    ]);

    final pluckTrig = trigger.signal * gateSeq;
    final pitch = seq(pluckTrig, arpNotes);
    final env = Decay(
      trigger: pluckTrig.outlet,
      decay: const .value(0.18),
      curve: .exponential,
    );

    final dry =
        (saw(pitch) >> svfLp(1800, resonance: 1.5)) * env.outlet * 0.35 >>
        pan(
          sine(1 / (tempo.bar * 2)) >> range(-0.45, 0.45),
        );

    final stereoDelay =
        delay(tempo.dottedEighth, feedback: 0.0, mix: 1.0) |
        delay(tempo.quarter, feedback: 0.0, mix: 1.0);

    final wetLoop =
        dry >>
        feedback(
          const .stereo('shimmer_dub'),
          0.6,
          stereoDelay >>
              svfLp(1500, resonance: 1.2) >>
              pitchShift(3, windowSize: 0.06, mix: 0.32) >>
              saturate(drive: 1.6, dcBlock: true),
        );

    // Pingpong delay bell sound thing, bounces L->R->L->R, decaying each bounce.
    final bellClock = Clock(
      frequency: .value(1 / tempo.bar),
      pulseWidth: const .value(0.08),
    );

    final bellNotes = ['E5', 'A5', 'G5', 'C6'].map(noteToHz).toList();
    final bellPitch = seq(bellClock.trigger, bellNotes);

    final bellEnv = Decay(
      trigger: bellClock.trigger,
      decay: const .value(0.16),
      curve: .exponential,
    );

    final bell = (tri(bellPitch) + sine(bellPitch * 2) * 0.35) * bellEnv.outlet;

    final ping =
        (bell * 0.5 + busIn('pong') * 0.8) >>
        delay(tempo.dottedEighth, feedback: 0.0, mix: 1.0) >>
        lpf(3800) >>
        busOut('ping');

    final pong =
        (busIn('ping') * 0.8) >>
        delay(tempo.dottedEighth, feedback: 0.0, mix: 1.0) >>
        lpf(2800) >>
        busOut('pong');

    final pingPong = (ping | pong) >> width(0.6);

    final mixed = dry * 0.25 + wetLoop * 0.15 + pingPong * 0.7;
    return mixed >>> out;
  },
);
