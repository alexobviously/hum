import 'package:hum/hum.dart';
import 'package:hum/src/dsl/stage.dart';

/// A chainable audio signal carrying one or more [Outlet]s through a DSL
/// pipeline.
///
/// Tracks its channel count dynamically (`numChannels`) and supports:
/// - `>>` — pipe into a [Stage]
/// - `>>>` — terminate into a [Sink]
/// - `|` — parallel mix (channel-wise sum, lower precedence than `>>`)
/// - `&` — channel stacking (concatenate channels, e.g. `left & right`)
/// - `+` / `-` — channel-wise add / subtract (and unary `-` for phase invert)
/// - `*` / `/` — VCA / ring modulation or scalar gain scaling
/// - `[]` — extract a single channel as a mono [Signal]
class Signal(@override final List<Outlet> outlets) with MultiChannelOut {
  /// Creates a 1-channel [Signal] from any [MonoOut] (including an [Outlet]).
  factory Signal.mono(MonoOut source) => Signal([source.outlet]);

  /// Creates a 2-channel [Signal] from any [StereoOut].
  factory Signal.stereo(StereoOut source) =>
      Signal([source.left, source.right]);

  /// Creates a [Signal] from any [ChannelOut].
  factory Signal.from(ChannelOut source) => Signal(source.audioOutlets);

  /// Extracts channel [index] as a 1-channel [Signal].
  Signal operator [](int index) => Signal([outlets[index]]);

  /// Pipes this signal into [stage].
  Signal operator >>(Stage stage) => stage.apply(this);

  /// Terminates this signal into [sink] (e.g. `signal >>> out`).
  TerminalNode operator >>>(Sink sink) => sink.apply(this);

  /// Sums this signal channel-wise with [other] (parallel mix).
  ///
  /// Has lower precedence than `>>`, so two chains can be mixed without
  /// wrapping each side in parentheses:
  /// `sine(220) >> lpf(800) | saw(110) >> hpf(400)`.
  Signal operator |(ChannelOut other) => this + other;

  /// Concatenates this signal's channels with [other]'s channels
  /// (e.g. `left & right` creates a 2-channel stereo [Signal]).
  Signal operator &(ChannelOut other) => Signal([
    ...outlets,
    ...other.audioOutlets,
  ]);

  /// Inverts polarity (`-x`) on all channels.
  Signal operator -() => Signal(Invert(channels: outlets).audioOutlets);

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

  /// Subtracts [other] from this signal (`this - other`).
  ///
  /// Accepts a static [num], a 1-channel signal (broadcast across all
  /// channels), or a signal with the same channel count.
  Signal operator -(Param other) => switch (other) {
    final num n => Signal(
      Subtract(channels: outlets, value: .value(n.toDouble())).audioOutlets,
    ),
    final ControlParam<double> p => Signal(
      Subtract(channels: outlets, value: p).audioOutlets,
    ),
    final ChannelOut c when c.numChannels == 1 => Signal(
      Subtract(
        channels: outlets,
        value: .signal(c.audioOutlets.first),
      ).audioOutlets,
    ),
    final ChannelOut c when c.numChannels == outlets.length => Signal([
      for (int i = 0; i < outlets.length; i++)
        Subtract.mono(
          value: .signal(c.audioOutlets[i]),
          input: outlets[i],
        ).outlet,
    ]),
    final ChannelOut c => throw StateError(
      'Cannot subtract ${c.numChannels}-channel signal from '
      '${outlets.length}-channel signal (expected 1 or ${outlets.length} channels).',
    ),
    _ => throw ArgumentError.value(
      other,
      'other',
      'expected a num, Signal/ChannelOut, or ControlParam<double>',
    ),
  };

  /// Multiplies this signal by [other] (scalar gain, VCA, or ring modulation).
  ///
  /// Accepts a static [num], a [ControlParam<double>], a 1-channel modulator
  /// (applied across all channels), or a signal with the same channel count.
  Signal operator *(Param other) => switch (other) {
    final num n => Signal(
      Mult(channels: outlets, value: .value(n.toDouble())).audioOutlets,
    ),
    final ControlParam<double> p => Signal(
      Mult(channels: outlets, value: p).audioOutlets,
    ),
    final ChannelOut c when c.numChannels == 1 => Signal(
      Mult(
        channels: outlets,
        value: .signal(c.audioOutlets.first),
      ).audioOutlets,
    ),
    final ChannelOut c when c.numChannels == outlets.length => Signal([
      for (int i = 0; i < outlets.length; i++)
        Mult.mono(
          value: .signal(c.audioOutlets[i]),
          input: outlets[i],
        ).outlet,
    ]),
    final ChannelOut c => throw StateError(
      'Cannot multiply ${outlets.length}-channel signal by '
      '${c.numChannels}-channel signal (expected 1 or ${outlets.length} channels).',
    ),
    _ => throw ArgumentError.value(
      other,
      'other',
      'expected a num, Signal/ChannelOut, or ControlParam<double>',
    ),
  };

  /// Divides this signal's amplitude by a non-zero scalar [divisor].
  Signal operator /(num divisor) {
    if (divisor == 0) {
      throw ArgumentError.value(divisor, 'divisor', 'must not be zero');
    }
    return Signal(
      Mult(channels: outlets, value: .value(1.0 / divisor)).audioOutlets,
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

  /// Sums this node channel-wise with [other] (parallel mix).
  Signal operator |(ChannelOut other) => Signal(audioOutlets) | other;

  /// Concatenates this node's channels with [other]'s channels.
  Signal operator &(ChannelOut other) => Signal(audioOutlets) & other;
}
