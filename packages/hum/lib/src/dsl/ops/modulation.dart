import 'package:hum/hum.dart';
import 'package:hum/src/dsl/signal.dart';
import 'package:hum/src/dsl/stage.dart';

/// Step sequencer advancing through [steps] on each rising edge of [clock].
Signal seq(MonoOut clock, List<double> steps, {MonoOut? reset}) => Signal.mono(
  StepSequencer.fromList(
    clock: clock.outlet,
    steps: steps,
    reset: reset?.outlet,
  ),
);

/// Maps a mono control signal from `[inLow, inHigh]` (default bipolar
/// `[-1.0, 1.0]`, e.g. an oscillator LFO) to `[outLow, outHigh]`.
Stage range(
  double outLow,
  double outHigh, {
  double inLow = -1.0,
  double inHigh = 1.0,
}) => Stage.mono(
  (x) => MapRange(
    input: x,
    inLow: .value(inLow),
    inHigh: .value(inHigh),
    outLow: .value(outLow),
    outHigh: .value(outHigh),
  ),
);

/// Slew-rate limiter / portamento stage (`time` in seconds per 1.0 unit step;
/// pass [rise] and [fall] to override asymmetrically).
Stage slew(
  Param time, {
  Param? rise,
  Param? fall,
  double? initialValue,
}) {
  final riseParam = Stage.param(rise ?? time, 'rise');
  final fallParam = Stage.param(fall ?? time, 'fall');
  return Stage.channels(
    (ch) => Slew(
      channels: ch,
      rise: riseParam,
      fall: fallParam,
      initialValue: initialValue,
    ),
  );
}
