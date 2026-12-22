import 'dart:math' as math;

import 'package:hum/dsl.dart';
import 'package:hum/hum.dart';

import 'synth_params.dart';

/// Builds a MIDI-driven synthesizer graph with dual detuned saws + sub osc,
/// vibrato & filter LFOs, ADSR envelope, and a full stereo FX rack.
class SynthPatch({
  required final SynthState state,
  required var WavetableHandle wavetable,
  final int voiceCount = 6,
}) {
  VoiceBank? _voices;
  Meter? _meter;

  VoiceBank get voices => _voices!;
  Meter get meter => _meter!;

  TerminalNode buildGraph() {
    final tempo = Tempo(state.bpm.value);
    final vibratoHz = syncDivisionAt(state.vibratoRate.value)
        .frequencyAt(tempo);
    final filterLfoHz = syncDivisionAt(
      state.filterLfoRate.value,
    ).frequencyAt(tempo);

    // LFO 1: Tempo-synced vibrato pitch multiplier (1.0 +/- vibratoDepth semitones).
    // 1 semitone ~ 5.946% frequency ratio.
    final vibSpan = state.vibratoDepth.value * 0.059463;
    final vibMult = sine(vibratoHz) >> range(1.0 - vibSpan, 1.0 + vibSpan);

    // LFO 2: Tempo-synced filter cutoff modulation (cutoff +/- filterLfoDepth Hz).
    final baseCut = state.cutoff.value;
    final lfoDepth = state.filterLfoDepth.value;
    final cutLow = (baseCut - lfoDepth).clamp(40.0, 18000.0);
    final cutHigh = (baseCut + lfoDepth).clamp(40.0, 18000.0);
    final cutoffSignal = sine(filterLfoHz) >> range(cutLow, cutHigh);

    // Dual saw detune ratio from cents (2^(cents / 1200)).
    final detuneRatio = math.pow(2.0, state.detune.value / 1200.0).toDouble();
    final voiceGain = 0.45 / voiceCount;

    final voiceBank = VoiceBank.mono(
      voices: voiceCount,
      gain: .value(voiceGain),
      bendSemitones: 2.0,
      stealMode: .quietest,
      inputs: {'vib': vibMult.outlet, 'cutoff': cutoffSignal.outlet},
      buildVoice: (v) => _buildVoice(v, detuneRatio),
    );
    _voices = voiceBank;

    // FX Rack: Saturator -> Chorus -> Stereo Delay -> Stereo Reverb -> Meter
    return voiceBank >>
        saturate(drive: state.drive.value) >>
        chorus(rate: 0.85, depth: 0.0035, mix: state.chorusMix.value) >>
        stereo() >>
        delay(
          state.delayTime.value,
          feedback: state.delayFeedback.value,
          mix: state.delayMix.value,
        ) >>
        verb(
          roomSize: state.reverbSize.value,
          damp: 0.45,
          mix: state.reverbMix.value,
        ) >>
        Stage.channels((ch) => Meter(inputs: ch)) >>
        tap<Meter>((m) => _meter = m) >>>
        out;
  }

  Outlet _buildVoice(VoiceContext v, double detuneRatio) {
    final freq = v.frequency.signal * v.input('vib');

    // 2-op audio-rate FM: modulator tracks `freq * fmRatio` with deviation
    // scaled by `freq * fmAmount` (constant modulation index across octaves).
    final fmMod =
        sine(freq >> gain(state.fmRatio.value)) *
        (freq >> gain(state.fmAmount.value));
    final carrierFreq = freq + fmMod;

    final oscA = WavetableOscillator(
      wavetable: wavetable,
      frequency: .signal(carrierFreq.outlet),
      position: .value(state.oscShape.value),
    );
    final oscB = WavetableOscillator(
      wavetable: wavetable,
      frequency: .signal((carrierFreq >> gain(detuneRatio)).outlet),
      position: .value(state.oscShape.value),
    );
    final sub = sine(freq >> gain(0.5)) >> gain(state.subLevel.value);

    final oscMix = (((oscA.signal + oscB) >> gain(0.55)) + sub) >> clip(1.0);

    final env = Adsr(
      gate: v.gate,
      attack: .value(state.attack.value),
      decay: .value(state.decay.value),
      sustain: .value(state.sustain.value),
      release: .value(state.release.value),
      curve: .exponential,
    );

    return ((oscMix >>
                svfLp(v.input('cutoff'), resonance: state.resonance.value)) *
            (env.signal * v.velocity))
        .outlet;
  }
}
