import 'package:hum/hum.dart';

/// A synthesised transport-locked metronome click: plays an accented tone on
/// bar downbeats and a softer, lower-pitched tone on every other beat while
/// `AudioHost.transport` is playing.
///
/// Built as a composite over [TransportClock], [Decay], and [SineOscillator].
/// Use [outlet] to mix it into your graph, and adjust [level] (or [gain]) to
/// mute or unmute the click at runtime.
class Metronome._({
  required final TransportClock clock,
  required final Mult invertBar,
  required final Add beatOnlyTrigger,
  required final Decay accentEnv,
  required final SineOscillator accentOsc,
  required final Mult accentSignal,
  required final Decay beatEnv,
  required final SineOscillator beatOsc,
  required final Mult beatSignal,
  required final Add mix,
  required final Mult level,
}) with MonoOut {
  /// Mono audio output of the metronome click.
  @override
  Outlet get outlet => level.outlet;

  /// Creates a transport-locked [Metronome].
  ///
  /// - [pulsesPerBeat] defaults to `null`, following the active time
  ///   signature's beat unit (quarter notes in `4/4` & `3/4`, eighth notes in
  ///   `6/8` & `7/8`). Pass an explicit value to override the click subdivision.
  /// - [accentFrequency] is the downbeat click pitch in Hz (default `1320 Hz`).
  /// - [beatFrequency] is the non-downbeat click pitch in Hz (default `880 Hz`).
  /// - [decay] is the click envelope decay time in seconds (default `0.025 s`).
  /// - [gain] scales the overall click volume (default `0.35`, `0.0` mutes).
  factory Metronome({
    double? pulsesPerBeat,
    ControlParam<double> accentFrequency = const .value(1320.0),
    ControlParam<double> beatFrequency = const .value(880.0),
    ControlParam<double> decay = const .value(0.025),
    ControlParam<double> gain = const .value(0.35),
  }) {
    final clock = TransportClock(pulsesPerBeat: pulsesPerBeat);
    // Suppress the regular beat trigger on downbeats where barTrigger fires.
    final invertBar = Mult.mono(
      input: clock.barTrigger,
      value: const .value(-1.0),
    );
    final beatOnlyTrigger = Add.mono(
      input: clock.trigger,
      value: .signal(invertBar.outlet),
    );

    final accentEnv = Decay.pure(trigger: clock.barTrigger, time: decay);
    final accentOsc = SineOscillator(frequency: accentFrequency);
    final accentSignal = Mult.mono(
      input: accentOsc.outlet,
      value: .signal(accentEnv.outlet),
    );

    final beatEnv = Decay.pure(trigger: beatOnlyTrigger.outlet, time: decay);
    final beatOsc = SineOscillator(frequency: beatFrequency);
    final beatSignal = Mult.mono(
      input: beatOsc.outlet,
      value: .signal(beatEnv.outlet),
    );

    final mix = Add.mono(
      input: accentSignal.outlet,
      value: .signal(beatSignal.outlet),
    );
    final level = Mult.mono(input: mix.outlet, value: gain);

    return Metronome._(
      clock: clock,
      invertBar: invertBar,
      beatOnlyTrigger: beatOnlyTrigger,
      accentEnv: accentEnv,
      accentOsc: accentOsc,
      accentSignal: accentSignal,
      beatEnv: beatEnv,
      beatOsc: beatOsc,
      beatSignal: beatSignal,
      mix: mix,
      level: level,
    );
  }
}
