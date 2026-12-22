import 'package:hum/hum.dart';
import 'package:hum/src/dsl/signal.dart';
import 'package:hum/src/dsl/stage.dart';

/// Low-pass biquad filter at [cutoff] Hz (static or modulated).
Stage lpf(Param cutoff, {Param q = 0.7071067811865476}) {
  final freqParam = Stage.param(cutoff, 'cutoff');
  final qParam = Stage.param(q, 'q');
  return Stage.channels(
    (ch) => BiquadFilter(
      channels: ch,
      frequency: freqParam,
      q: qParam,
      mode: .lowpass,
    ),
  );
}

/// High-pass biquad filter at [cutoff] Hz (static or modulated).
Stage hpf(Param cutoff, {Param q = 0.7071067811865476}) {
  final freqParam = Stage.param(cutoff, 'cutoff');
  final qParam = Stage.param(q, 'q');
  return Stage.channels(
    (ch) => BiquadFilter(
      channels: ch,
      frequency: freqParam,
      q: qParam,
      mode: .highpass,
    ),
  );
}

/// State-variable low-pass filter (`SvfFilter`) at [cutoff] Hz (12 dB/oct,
/// audio-rate modulation safe). Applied per channel to preserve channel count.
Stage svfLp(Param cutoff, {Param resonance = 0.7071}) {
  final cutoffParam = Stage.param(cutoff, 'cutoff');
  final resParam = Stage.param(resonance, 'resonance');
  return Stage.channels(
    (ch) => Signal([
      for (final x in ch)
        SvfFilter(input: x, cutoff: cutoffParam, resonance: resParam).lowpass,
    ]),
  );
}
