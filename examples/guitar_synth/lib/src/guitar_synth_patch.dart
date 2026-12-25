import 'dart:math' as math;

import 'package:hum/hum.dart';

/// Available chord voicings built on top of the detected guitar root note.
const List<ChordPattern> chordPatterns = [
  .major9,
  .major7,
  .minor7,
  .dominant7,
  .major,
  .minor,
  .sus4,
  ChordPattern('Unison', '', [0]),
];

/// Compiled graph outputs and telemetry taps produced by [GuitarSynthPatch].
typedef BuiltGuitarSynthGraph = ({
  TerminalNode root,
  PitchDetector pitch,
  OnsetDetector onset,
  VoiceBank voiceBank,
  Meter meter,
});

/// Mutable patch state and DSP graph builder for the guitar chord synth.
class GuitarSynthPatch({
  required final int inputChannels,
  required final int outputChannels,
}) {
  static const int maxVoices = 8;

  int patternIndex = 0;
  int octaveShift = 0;
  double decaySeconds = 2.2;
  OnsetMode onsetMode = .energy;
  double onsetThreshold = 1.6;
  double dryMix = 0.0;
  int inputChannel = 0;

  ChordPattern get pattern => chordPatterns[patternIndex];

  BuiltGuitarSynthGraph buildGraph() {
    final guitarIn = In(channels: [inputChannel]);
    final guitar = guitarIn.outlets.first;

    // Condition DI input for pitch & onset detection.
    final hpf = SvfFilter(input: guitar, cutoff: const .value(70.0)).highpass;
    final pitchLpf = SvfFilter(
      input: hpf,
      cutoff: const .value(1200.0),
    ).lowpass;

    // Match tuna's proven DI guitar settings (1024-sample window, 0.15
    // threshold, -50 dB gate) so low notes lock reliably without holding the
    // previous pitch.
    final pitch = PitchDetector(
      input: pitchLpf,
      windowSize: 1024,
      hopSize: 128,
      minFrequency: 70.0,
      maxFrequency: 1000.0,
      threshold: 0.15,
      minRms: (-50).db,
    );

    final onset = OnsetDetector(
      input: hpf,
      mode: onsetMode,
      threshold: onsetThreshold,
      lockout: 0.14,
      minRms: (-36).db,
    );

    // Widen the 1-sample onset impulse into a 12 ms pulse before delaying so
    // fractional-sample Delay interpolation can never attenuate it below
    // VoiceBank's 0.5 rising-edge trigger threshold (with damp = 0.0).
    // Align delay to YIN's ~35 ms full-buffer fill time (+1 hop margin) so the
    // very first pluck latches the settled new pitch without octave errors.
    final widenedTrigger = Decay.pure(
      trigger: onset.trigger,
      time: const .value(0.012),
      curve: .linear,
    );
    final double alignDelay = onsetMode == .energy ? 0.038 : 0.022;
    final delayedTrigger = Delay.mono(
      input: widenedTrigger.outlet,
      time: .value(alignDelay),
      feedback: const .value(0.0),
      mix: const .value(1.0),
      damp: const .value(0.0),
      maxDelay: 0.1,
    );

    final double octaveMult = math.pow(2.0, octaveShift).toDouble();
    final intervals = pattern.intervals;
    final double chordGain = 0.25 / math.sqrt(intervals.length);
    final double decay = decaySeconds;

    // Up to 4 independent overlapping chords, with idle voices sleeping at 0% CPU.
    final voiceBank = VoiceBank.mono(
      voices: maxVoices,
      trigger: delayedTrigger.outlet,
      frequency: pitch.frequency,
      stealMode: .quietest,
      buildVoice: (v) {
        final rawBodyEnv = Decay.pure(
          trigger: v.trigger,
          time: .value(decay),
          curve: .exponential,
        );
        // Short 6 ms attack slew prevents clicks when a new chord blooms.
        final bodyEnv = Slew.mono(
          input: rawBodyEnv.outlet,
          rise: const .value(0.006),
          fall: const .value(0.0),
        );
        final tineEnv = Decay.pure(
          trigger: v.trigger,
          time: const .value(0.22),
          curve: .exponential,
        );

        final voiceOutlets = <Outlet>[];
        for (final semitones in intervals) {
          final double ratio = octaveMult * math.pow(2.0, semitones / 12.0);
          final voiceFreq = Mult.mono(
            input: v.frequency,
            value: .value(ratio),
          );

          final body = SineOscillator(frequency: .signal(voiceFreq.outlet));
          final tineFreq = Mult.mono(
            input: voiceFreq.outlet,
            value: const .value(2.0),
          );
          final tine = Mult.mono(
            input: SineOscillator(frequency: .signal(tineFreq.outlet)).outlet,
            value: .signal(tineEnv.outlet),
          ).outlet.mult(0.22);

          voiceOutlets.add(body.outlet + tine.outlet);
        }

        final chordSum = Sum(inputs: voiceOutlets);
        return Mult.mono(
          input: chordSum.outlet.mult(chordGain).outlet,
          value: .signal(bodyEnv.outlet),
        ).outlet;
      },
    );

    // Warm electric-piano FX chain (inspired by vinyl_noise_demo.dart).
    final chorus = Chorus(
      channels: [voiceBank.outlet],
      outputsCount: 2,
      rate: const .value(0.4),
      depth: const .value(0.002),
      mix: const .value(0.45),
    );

    final saturated = Saturator.stereo(
      chorus.left,
      chorus.right,
      mode: .atan,
      drive: const .value(1.4),
      mix: const .value(1.0),
    );

    final reverb = Freeverb.stereo(
      left: saturated.left,
      right: saturated.right,
      roomSize: const .value(0.7),
      damp: const .value(0.5),
      mix: const .value(0.28),
    );

    final dry = Mult.mono(input: guitar, value: .value(dryMix));
    final mixL = reverb.left + dry.outlet;
    final mixR = reverb.right + dry.outlet;

    final limited = Limiter.stereo(mixL, mixR);
    final meter = Meter.stereo(left: limited.left, right: limited.right);

    final outCh = outputChannels == 1
        ? [meter.left]
        : [
            meter.left,
            meter.right,
            for (int c = 2; c < outputChannels; c++) meter.left,
          ];

    return (
      root: Out(channels: outCh),
      pitch: pitch,
      onset: onset,
      voiceBank: voiceBank,
      meter: meter,
    );
  }
}
