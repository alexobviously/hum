import 'package:hum/hum.dart';

import '../harness.dart';

/// Demonstrates graph-driven polyphony with [VoiceBank.stereo].
/// This one shows how to do it with no midi. See the synth exmaple in the top
/// level of the repo for a comprehensive midi input driven demo.
///
/// A 16th-note [Clock] passes through a [Chance] Bernoulli gate (70% density)
/// to drive a stochastic D minor 9 / pentatonic pitch [StepSequencer] and a
/// velocity accent sequencer. Each rising trigger allocates a fresh voice in
/// an 8-voice [VoiceBank.stereo] (Karplus-Strong plucked string + subtle bell
/// overtone), panned across the stereo field by `v.voiceIndex` and modulated
/// by a shared pick-hardness LFO via `v.input('hardness')`.
void main(List<String> args) => runDemo(
  name: 'voice_bank_demo',
  tempo: const Tempo(110),
  bars: 8,
  description:
      'MIDI-free stochastic polyphony: Clock -> Chance '
      '-> StepSequencer -> 8-voice VoiceBank.stereo',
  args: args,
  builder: (context, tempo, _) {
    // 1. Master 8th-note clock filtered through a 70% Bernoulli gate.
    final clock = Clock(
      frequency: .value(1 / tempo.eighth),
      pulseWidth: const .value(0.25),
    );
    final chance = Chance(
      input: clock.trigger,
      probability: const .value(0.70),
      seed: 17,
    );

    final notes = [
      'D3',
      'A3',
      'C4',
      'D4',
      'E4',
      'F4',
      'A4',
      'C5',
      'D5',
      'E5',
      'F5',
      'A5',
    ].map((n) => Note.parse(n).hz).toList(growable: false);

    final pitchSeq = StepSequencer(
      clock: chance.a,
      steps: .value(notes),
      mode: .random,
      seed: 42,
    );
    final velSeq = StepSequencer(
      clock: chance.a,
      steps: const .value([0.95, 0.55, 0.78, 0.45, 0.88, 0.62, 0.72]),
    );

    final hardnessLfo = SineOscillator(
      frequency: .value(0.25 / tempo.bar),
    ).outlet.mapRange(0.25, 0.85).outlet;

    const int voices = 8;
    final bank = VoiceBank.stereo(
      voices: voices,
      trigger: chance.a,
      frequency: pitchSeq.outlet,
      velocity: velSeq.outlet,
      gain: const .value(0.32),
      stealMode: .quietest,
      inputs: {'hardness': hardnessLfo},
      buildVoice: (v) {
        final pluck = KarplusStrong(
          gate: v.trigger,
          frequency: .signal(v.frequency),
          feedback: const .value(0.996),
          pickHardness: .signal(v.input('hardness')),
          pickPosition: const .value(0.28),
          damping: const .value(0.22),
        ).outlet;

        final bellEnv = Decay.pure(
          trigger: v.trigger,
          time: const .value(0.9),
          curve: .exponential,
        ).outlet;
        final bell = Mult.mono(
          input: SineOscillator(
            frequency: .signal(v.frequency.mult(2.0).outlet),
          ).outlet,
          value: .signal(bellEnv.mult(0.14).outlet),
        ).outlet;

        final voiced = Mult.mono(
          input: pluck + bell,
          value: .signal(v.velocity),
        ).outlet;

        // Spread voices evenly across [-0.75, +0.75] using v.voiceIndex (0..7).
        final panPos = Add.mono(
          input: v.voiceIndex.mult(1.5 / (voices - 1)).outlet,
          value: const .value(-0.75),
        ).outlet;
        final panned = StereoPan(input: voiced, pan: .signal(panPos));
        return (panned.left, panned.right);
      },
    );

    final reverb = Freeverb.stereo(
      left: bank.left,
      right: bank.right,
      roomSize: const .value(0.78),
      damp: const .value(0.42),
      mix: const .value(0.38),
    );

    final limited = Limiter.stereo(reverb.left, reverb.right);

    return Out.stereo(left: limited.left, right: limited.right);
  },
);
