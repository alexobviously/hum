import 'package:hum/hum.dart';
import 'package:hum/src/dsl/stage.dart';

/// Quadrature chorus stage.
Stage chorus({
  Param rate = 1.2,
  Param depth = 0.003,
  Param baseDelay = 0.015,
  Param feedback = 0.0,
  Param mix = 0.5,
}) {
  final rateParam = Stage.param(rate, 'rate');
  final depthParam = Stage.param(depth, 'depth');
  final baseDelayParam = Stage.param(baseDelay, 'baseDelay');
  final feedbackParam = Stage.param(feedback, 'feedback');
  final mixParam = Stage.param(mix, 'mix');
  return Stage.channels(
    (ch) => Chorus(
      channels: ch,
      rate: rateParam,
      depth: depthParam,
      baseDelay: baseDelayParam,
      feedback: feedbackParam,
      mix: mixParam,
    ),
  );
}

/// Feedback delay stage with [time] in seconds (all params static or
/// modulated).
Stage delay(
  Param time, {
  Param feedback = 0.4,
  Param mix = 0.35,
  Param damp = 0.0,
}) {
  final timeParam = Stage.param(time, 'time');
  final feedbackParam = Stage.param(feedback, 'feedback');
  final mixParam = Stage.param(mix, 'mix');
  final dampParam = Stage.param(damp, 'damp');
  return Stage.channels(
    (ch) => Delay(
      channels: ch,
      time: timeParam,
      feedback: feedbackParam,
      mix: mixParam,
      damp: dampParam,
    ),
  );
}

/// Soft-clipping saturator stage (static or modulated [drive] and [mix]).
Stage saturate({
  Param drive = 2.0,
  Param mix = 1.0,
  SaturationMode mode = .tanh,
  bool dcBlock = false,
}) {
  final driveParam = Stage.param(drive, 'drive');
  final mixParam = Stage.param(mix, 'mix');
  return Stage.channels(
    (ch) => Saturator(
      channels: ch,
      drive: driveParam,
      mix: mixParam,
      mode: mode,
      dcBlock: dcBlock,
    ),
  );
}

/// Stereo Freeverb algorithmic reverb stage (`2 -> 2`).
Stage verb({
  Param roomSize = 0.5,
  Param damp = 0.5,
  Param width = 1.0,
  Param mix = 0.3,
}) {
  final roomSizeParam = Stage.param(roomSize, 'roomSize');
  final dampParam = Stage.param(damp, 'damp');
  final widthParam = Stage.param(width, 'width');
  final mixParam = Stage.param(mix, 'mix');
  return Stage.stereo(
    (l, r) => Freeverb.stereo(
      left: l,
      right: r,
      roomSize: roomSizeParam,
      damp: dampParam,
      width: widthParam,
      mix: mixParam,
    ),
  );
}
