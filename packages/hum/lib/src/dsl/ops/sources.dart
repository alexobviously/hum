import 'package:hum/hum.dart';
import 'package:hum/src/dsl/signal.dart';
import 'package:hum/src/dsl/stage.dart';

/// Sine wave oscillator at [freq] Hz (static or modulated).
Signal sine([Param freq = 440.0]) =>
    Signal.mono(SineOscillator(frequency: Stage.param(freq, 'freq')));

/// Band-limited sawtooth wave oscillator at [freq] Hz (static or modulated).
Signal saw([Param freq = 440.0]) =>
    Signal.mono(SawtoothOscillator(frequency: Stage.param(freq, 'freq')));

/// Band-limited square wave oscillator at [freq] Hz (static or modulated).
Signal square([Param freq = 440.0]) =>
    Signal.mono(SquareOscillator(frequency: Stage.param(freq, 'freq')));

/// Band-limited triangle wave oscillator at [freq] Hz (static or modulated).
Signal tri([Param freq = 440.0]) =>
    Signal.mono(TriangleOscillator(frequency: Stage.param(freq, 'freq')));

/// Noise generator (defaults to [NoiseType.white]).
Signal noise({NoiseType type = .white, int? seed}) =>
    Signal.mono(NoiseGenerator(type: type, seed: seed));

/// Multi-oscillator detuned stereo cluster (supersaw / drone).
Signal swarm(
  Param freq, {
  SwarmWaveform waveform = .sawtooth,
  int voices = 7,
  double detuneCents = 20.0,
  double stereoSpread = 0.8,
}) => Signal.stereo(
  Swarm(
    frequency: Stage.param(freq, 'freq'),
    waveform: waveform,
    voices: voices,
    detuneCents: detuneCents,
    stereoSpread: stereoSpread,
  ),
);

/// Synthesised kick drum triggered by [trigger] (positive trigger height
/// scales hit velocity).
Signal kick(
  MonoOut trigger, {
  Param frequency = 45.0,
  Param sweep = 120.0,
  Param pitchDecay = 0.045,
  Param decay = 0.22,
  Param? drive,
}) => Signal.mono(
  Kick(
    trigger: trigger.outlet,
    frequency: Stage.param(frequency, 'frequency'),
    sweep: Stage.param(sweep, 'sweep'),
    pitchDecay: Stage.param(pitchDecay, 'pitchDecay'),
    decay: Stage.param(decay, 'decay'),
    drive: drive == null ? null : Stage.param(drive, 'drive'),
  ),
);
