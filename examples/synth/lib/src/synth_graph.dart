import 'dart:math' as math;

import 'package:hum/hum.dart';

import 'synth_params.dart';

/// Builds a MIDI-driven synthesizer graph with dual detuned saws + sub osc,
/// vibrato & filter LFOs, ADSR envelope, and a full stereo FX rack.
class SynthPatch({
  required final SynthState state,
  required var WavetableHandle wavetable,
  final int voiceCount = 6,
}) {
  MidiReceiver? _midi;
  Meter? _meter;

  MidiReceiver get midi => _midi!;
  Meter get meter => _meter!;

  TerminalNode buildGraph() {
    final midi = MidiReceiver(
      voiceCount: voiceCount,
      notePriority: .last,
      retrigger: false,
      bendSemitones: 2.0,
    );
    _midi = midi;

    final tempo = Tempo(state.bpm.value);
    final vibratoHz = syncDivisionAt(state.vibratoRate.value).frequencyAt(tempo);
    final filterLfoHz = syncDivisionAt(
      state.filterLfoRate.value,
    ).frequencyAt(tempo);

    // LFO 1: Tempo-synced vibrato pitch multiplier (1.0 +/- vibratoDepth semitones).
    // 1 semitone ~ 5.946% frequency ratio.
    final vibSpan = state.vibratoDepth.value * 0.059463;
    final vibMult = SineOscillator(
      frequency: .value(vibratoHz),
    ).outlet.mapRange(1.0 - vibSpan, 1.0 + vibSpan).outlet;

    // LFO 2: Tempo-synced filter cutoff modulation (cutoff +/- filterLfoDepth Hz).
    final baseCut = state.cutoff.value;
    final lfoDepth = state.filterLfoDepth.value;
    final cutLow = (baseCut - lfoDepth).clamp(40.0, 18000.0);
    final cutHigh = (baseCut + lfoDepth).clamp(40.0, 18000.0);
    final cutoffSignal = SineOscillator(
      frequency: .value(filterLfoHz),
    ).outlet.mapRange(cutLow, cutHigh).outlet;

    // Dual saw detune ratio from cents (2^(cents / 1200)).
    final detuneRatio = math.pow(2.0, state.detune.value / 1200.0).toDouble();
    final voiceGain = 0.45 / voiceCount;

    final voiceOutlets = <Outlet>[
      for (final v in midi.voices)
        _buildVoice(v, vibMult, cutoffSignal, detuneRatio, voiceGain),
    ];

    final mixed = voiceOutlets.length == 1
        ? voiceOutlets.first
        : Sum(inputs: voiceOutlets).outlet;

    // FX Rack: Saturator -> Chorus -> Stereo Delay -> Stereo Reverb -> Meter
    final saturated = Saturator.mono(
      mixed,
      drive: .value(state.drive.value),
    ).outlet;

    final chorused = Chorus.mono(
      input: saturated,
      rate: const .value(0.85),
      depth: const .value(0.0035),
      mix: .value(state.chorusMix.value),
    );

    final delayed = Delay.stereo(
      leftInput: chorused.outlet,
      rightInput: chorused.outlet,
      time: .value(state.delayTime.value),
      feedback: .value(state.delayFeedback.value),
      mix: .value(state.delayMix.value),
    );

    final reverb = Freeverb.stereo(
      left: delayed.left,
      right: delayed.right,
      roomSize: .value(state.reverbSize.value),
      damp: const .value(0.45),
      mix: .value(state.reverbMix.value),
    );

    final meter = Meter.stereo(left: reverb.left, right: reverb.right);
    _meter = meter;

    return Out.stereo(left: meter.left, right: meter.right);
  }

  Outlet _buildVoice(
    MidiVoice v,
    Outlet vibMult,
    Outlet cutoffSignal,
    double detuneRatio,
    double gain,
  ) {
    final freq = Mult.mono(
      input: v.frequency,
      value: .signal(vibMult),
    ).outlet;

    // 2-op audio-rate FM: modulator tracks `freq * fmRatio` with deviation
    // scaled by `freq * fmAmount` (constant modulation index across octaves).
    final fmOsc = SineOscillator(
      frequency: .signal(freq.mult(state.fmRatio.value).outlet),
    ).outlet;
    final fmMod = Mult.mono(
      input: fmOsc,
      value: .signal(freq.mult(state.fmAmount.value).outlet),
    ).outlet;
    final carrierFreq = freq + fmMod;

    final oscA = WavetableOscillator(
      wavetable: wavetable,
      frequency: .signal(carrierFreq),
      position: .value(state.oscShape.value),
    ).outlet;
    final oscB = WavetableOscillator(
      wavetable: wavetable,
      frequency: .signal(carrierFreq.mult(detuneRatio).outlet),
      position: .value(state.oscShape.value),
    ).outlet;
    final sub = SineOscillator(
      frequency: .signal(freq.mult(0.5).outlet),
    ).outlet.mult(state.subLevel.value).outlet;

    final oscMix = ((oscA + oscB).mult(0.55).outlet + sub).clip(1.0);

    final filter = SvfFilter(
      input: oscMix,
      cutoff: .signal(cutoffSignal),
      resonance: .value(state.resonance.value),
    );

    final env = Adsr(
      gate: v.gate,
      attack: .value(state.attack.value),
      decay: .value(state.decay.value),
      sustain: .value(state.sustain.value),
      release: .value(state.release.value),
      curve: .exponential,
    );

    final amp = Mult.mono(
      input: env.outlet,
      value: .signal(v.velocity),
    ).outlet;

    return Mult.mono(
      input: filter.lowpass,
      value: .signal(amp),
    ).outlet.mult(gain).outlet;
  }
}
