import 'package:hum/hum.dart';
import 'package:hum/src/dsl/stage.dart';

/// Channel-linked downward compressor with optional external [sidechain].
Stage compress({
  MonoOut? sidechain,
  Param threshold = -18.0,
  Param ratio = 4.0,
  Param attack = 0.010,
  Param release = 0.100,
  Param knee = 6.0,
  Param makeupGain = 0.0,
}) {
  final thresholdParam = Stage.param(threshold, 'threshold');
  final ratioParam = Stage.param(ratio, 'ratio');
  final attackParam = Stage.param(attack, 'attack');
  final releaseParam = Stage.param(release, 'release');
  final kneeParam = Stage.param(knee, 'knee');
  final makeupParam = Stage.param(makeupGain, 'makeupGain');
  return Stage.channels(
    (ch) => Compressor(
      channels: ch,
      sidechain: sidechain?.outlet,
      threshold: thresholdParam,
      ratio: ratioParam,
      attack: attackParam,
      release: releaseParam,
      knee: kneeParam,
      makeupGain: makeupParam,
    ),
  );
}

/// Channel-linked noise gate with optional external [sidechain].
Stage noiseGate({
  MonoOut? sidechain,
  Param threshold = -40.0,
  Param hysteresis = 4.0,
  Param range = -80.0,
  Param attack = 0.002,
  Param hold = 0.050,
  Param release = 0.100,
}) {
  final thresholdParam = Stage.param(threshold, 'threshold');
  final hysteresisParam = Stage.param(hysteresis, 'hysteresis');
  final rangeParam = Stage.param(range, 'range');
  final attackParam = Stage.param(attack, 'attack');
  final holdParam = Stage.param(hold, 'hold');
  final releaseParam = Stage.param(release, 'release');
  return Stage.channels(
    (ch) => NoiseGate(
      channels: ch,
      sidechain: sidechain?.outlet,
      threshold: thresholdParam,
      hysteresis: hysteresisParam,
      range: rangeParam,
      attack: attackParam,
      hold: holdParam,
      release: releaseParam,
    ),
  );
}
