import 'package:hum/hum.dart';
import 'package:hum/src/dsl/stage.dart';

/// A chainable audio signal carrying one or more [Outlet]s through a DSL
/// pipeline.
///
/// Tracks its channel count dynamically (`numChannels`) and supports piping
/// into [Stage]s via `>>`, terminating into a [Sink] via `>>>`, summing via
/// `+`, and multiplying/modulating via `*`.
class Signal(@override final List<Outlet> outlets) with MultiChannelOut {
  /// Creates a 1-channel [Signal] from any [MonoOut] (including an [Outlet]).
  factory Signal.mono(MonoOut source) => Signal([source.outlet]);

  /// Creates a 2-channel [Signal] from any [StereoOut].
  factory Signal.stereo(StereoOut source) =>
      Signal([source.left, source.right]);

  /// Creates a [Signal] from any [ChannelOut].
  factory Signal.from(ChannelOut source) => Signal(source.audioOutlets);

  /// Pipes this signal into [stage].
  Signal operator >>(Stage stage) => stage.apply(this);

  /// Terminates this signal into [sink] (e.g. `signal >>> out`).
  TerminalNode operator >>>(Sink sink) => sink.apply(this);

  /// Sums this signal channel-wise with [other].
  ///
  /// Both signals must have the same channel count.
  Signal operator +(ChannelOut other) {
    final rhs = other.audioOutlets;
    if (outlets.length != rhs.length) {
      throw StateError(
        'Cannot sum signals with different channel counts '
        '(${outlets.length} vs ${rhs.length}).',
      );
    }
    return Signal([
      for (int i = 0; i < outlets.length; i++)
        Sum(inputs: [outlets[i], rhs[i]]).outlet,
    ]);
  }

  /// Multiplies this signal by [other] (VCA / ring modulation).
  ///
  /// Accepts either a 1-channel modulator (applied across all channels of this
  /// signal) or a signal with the same channel count (channel-wise multiply).
  Signal operator *(ChannelOut other) {
    final rhs = other.audioOutlets;
    if (rhs.length == 1) {
      return Signal(
        Mult(channels: outlets, value: .signal(rhs.first)).audioOutlets,
      );
    }
    if (outlets.length == rhs.length) {
      return Signal([
        for (int i = 0; i < outlets.length; i++)
          Mult.mono(value: .signal(rhs[i]), input: outlets[i]).outlet,
      ]);
    }
    throw StateError(
      'Cannot multiply ${outlets.length}-channel signal by '
      '${rhs.length}-channel signal (expected 1 or ${outlets.length} channels).',
    );
  }

  /// Wraps this signal's channels in a terminal [Out] node ready for
  /// [AudioHost.setGraph] or [compilePipeline].
  Out get out => Out(channels: outlets);
}

/// Pipe and conversion helpers for any [ChannelOut] node or [Outlet].
extension ChannelOutDsl on ChannelOut {
  /// Wraps this node's audio outlets as a [Signal].
  Signal get signal => Signal(audioOutlets);

  /// Pipes this node directly into [stage].
  Signal operator >>(Stage stage) => stage.apply(Signal(audioOutlets));

  /// Terminates this node directly into [sink] (e.g. `node >>> out`).
  TerminalNode operator >>>(Sink sink) => sink.apply(Signal(audioOutlets));
}
