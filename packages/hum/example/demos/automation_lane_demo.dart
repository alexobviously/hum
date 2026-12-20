import 'package:hum/hum.dart';

import '../harness.dart';

/// Demonstrates [AutomationLane] with an 8-bar build-up & drop:
///
/// - **Bars 1–4 (beats 0..16):** Filter cutoff rises (`.easeIn`), reverb mix
///   swells (`.smoothstep`), and drums stay muted (`.hold`) until the bar 4
///   tease.
/// - **Bar 5 downbeat (beat 16):** Vertical jump snaps reverb dry and drops the
///   full 4-on-the-floor kick/snare/hat groove in.
/// - **Bars 5–8 (beats 16..32):** An offset polymetric 3-beat loop
///   (`loopStartBeat: 16, loopEndBeat: 19`) wobbles the filter cutoff across
///   the 4/4 drop.
void main(List<String> args) => runDemo(
  name: 'automation_lane_demo',
  tempo: const Tempo(126),
  bars: 8,
  description: 'AutomationLane: 4-bar filter/reverb build-up -> vertical drop -> polymetric 3-beat wobble',
  args: args,
  builder: (context, tempo, _) {
    final clock = TransportClock(pulsesPerBeat: 4.0); // 16th-note pulses

    // 1. Cutoff lane: 4-bar ease-in build, then polymetric 3-beat wobble on the drop.
    final cutoffLane = AutomationLane(
      points: const [
        .pt(0, 220, curve: .easeIn),
        .pt(15.5, 4200, curve: .hold),
        .pt(16, 3600, curve: .easeOut),
        .pt(17.5, 550, curve: .easeIn),
        .pt(19, 3600),
      ],
      loopStartBeat: 16,
      loopEndBeat: 19,
    );

    // 2. Reverb mix lane: washes up into the break, then vertical-jumps dry on beat 16.
    final reverbMixLane = AutomationLane(
      points: const [
        .pt(0, 0.15, curve: .smoothstep),
        .pt(12, 0.45, curve: .easeIn),
        .pt(16, 0.72),
        .pt(16, 0.16, curve: .hold),
      ],
    );

    // 3. Drum gate lane: silent for bars 1-4, slams in on beat 16.
    final kickLevelLane = AutomationLane(
      points: const [
        .pt(0, 0.0, curve: .hold),
        .pt(16, 1.0, curve: .hold),
      ],
    );

    // 4. Driving 16th-note synth riff + supersaw pad filtered by cutoffLane.
    final notes = [
      'A2', 'A2', 'C3', 'A2', //
      'D3', 'A2', 'E3', 'D3',
      'F2', 'F2', 'A2', 'C3',
      'G2', 'G2', 'B2', 'D3',
    ].map((n) => Note.parse(n).hz).toList(growable: false);

    final pitchSeq = StepSequencer(
      clock: clock.trigger,
      reset: clock.reset,
      steps: .value(notes),
    );
    final synthEnv = Decay.pure(
      trigger: clock.trigger,
      time: const .value(0.18),
    );
    final swarm = Swarm.sawtooth(
      frequency: .signal(pitchSeq.outlet),
      voices: 5,
      detuneCents: 16.0,
      stereoSpread: 0.75,
    );

    final filtL = SvfFilter(
      input: swarm.left,
      cutoff: .signal(cutoffLane.outlet),
      resonance: const .value(0.42),
    );
    final filtR = SvfFilter(
      input: swarm.right,
      cutoff: .signal(cutoffLane.outlet),
      resonance: const .value(0.42),
    );

    final synthL = Mult.mono(
      input: filtL.lowpass,
      value: .signal(synthEnv.outlet.mult(0.32).outlet),
    ).outlet;
    final synthR = Mult.mono(
      input: filtR.lowpass,
      value: .signal(synthEnv.outlet.mult(0.32).outlet),
    ).outlet;

    final reverb = Freeverb.stereo(
      left: synthL,
      right: synthR,
      roomSize: const .value(0.82),
      damp: const .value(0.35),
      mix: .signal(reverbMixLane.outlet),
    );

    // 5. Drums gated in on beat 16 by kickLevelLane.
    final kickSeq = StepSequencer(
      clock: clock.trigger,
      reset: clock.reset,
      steps: const .value([1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]),
    );
    final hatSeq = StepSequencer(
      clock: clock.trigger,
      reset: clock.reset,
      steps: const .value([
        0, 0, 0.6, 0, //
        0, 0, 0.6, 0.25,
        0, 0, 0.6, 0,
        0, 0.25, 0.8, 0.3,
      ]),
    );
    final kick = Kick(
      trigger: Mult.mono(
        input: clock.trigger,
        value: .signal(kickSeq.outlet),
      ).outlet,
      drive: const .value(1.6),
    );
    final hat = HiHat(
      trigger: Mult.mono(
        input: clock.trigger,
        value: .signal(hatSeq.outlet),
      ).outlet,
    );

    final drums = Mult.mono(
      input: (kick.outlet.mult(0.6).outlet + hat.outlet.mult(0.22).outlet),
      value: .signal(kickLevelLane.outlet),
    ).outlet;

    final limited = Limiter.stereo(
      reverb.left + drums,
      reverb.right + drums,
    );

    return Out.stereo(left: limited.left, right: limited.right);
  },
);
