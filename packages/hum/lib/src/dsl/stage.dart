import 'package:hum/hum.dart';
import 'package:hum/src/dsl/signal.dart';

/// A modulatable DSL parameter accepting a static [num], a 1-channel
/// [Signal] / [MonoOut] (e.g. an LFO or envelope), or a [ControlParam<double>].
typedef Param = Object;

/// A composable processing stage transforming an input [Signal] into an output
/// [Signal].
///
/// Apply a stage to a signal with `signal >> stage`, or compose stages into
/// reusable chains with `stageA >> stageB`.
class Stage(final Signal Function(Signal input) apply) {
  /// Creates a mono-to-mono stage (`1 -> 1`).
  ///
  /// The [build] lambda's return type is statically checked to be [MonoOut].
  static Stage mono(MonoOut Function(Outlet x) build) => Stage((input) {
    _expectChannels(input, 1, 'Stage.mono');
    return Signal.mono(build(input.outlet));
  });

  /// Creates a stereo-to-stereo stage (`2 -> 2`).
  ///
  /// The [build] lambda's return type is statically checked to be [StereoOut].
  static Stage stereo(StereoOut Function(Outlet l, Outlet r) build) =>
      Stage((input) {
        _expectChannels(input, 2, 'Stage.stereo');
        return Signal.stereo(build(input.left, input.right));
      });

  /// Creates a mono-to-stereo stage (`1 -> 2`), e.g. panning or stereo split.
  ///
  /// The [build] lambda's return type is statically checked to be [StereoOut].
  static Stage monoToStereo(StereoOut Function(Outlet x) build) =>
      Stage((input) {
        _expectChannels(input, 1, 'Stage.monoToStereo');
        return Signal.stereo(build(input.outlet));
      });

  /// Creates a stereo-to-mono stage (`2 -> 1`), e.g. mono sum or envelope
  /// following.
  ///
  /// The [build] lambda's return type is statically checked to be [MonoOut].
  static Stage stereoToMono(MonoOut Function(Outlet l, Outlet r) build) =>
      Stage((input) {
        _expectChannels(input, 2, 'Stage.stereoToMono');
        return Signal.mono(build(input.left, input.right));
      });

  /// Creates an N-channel stage (`N -> M`, typically channel-preserving).
  static Stage channels(ChannelOut Function(List<Outlet> channels) build) =>
      Stage((input) => Signal.from(build(input.outlets)));

  /// Converts a DSL [Param] (`num`, 1-channel [Signal]/[MonoOut], or
  /// [ControlParam<double>]) into a [ControlParam<double>].
  ///
  /// Throws [ArgumentError] on unsupported types and [StateError] if a
  /// multi-channel [ChannelOut] is passed as a modulation signal.
  static ControlParam<double> param(Param value, [String name = 'param']) =>
      switch (value) {
        final num n => .value(n.toDouble()),
        final ControlParam<double> p => p,
        final ChannelOut c when c.numChannels == 1 => .signal(
          c.audioOutlets.first,
        ),
        final ChannelOut c => throw StateError(
          '$name expects a 1-channel modulation signal, '
          'but got ${c.numChannels} channels.',
        ),
        _ => throw ArgumentError.value(
          value,
          name,
          'expected a num, 1-channel Signal/MonoOut, or ControlParam<double>',
        ),
      };

  /// Composes this stage with [next], producing a combined stage.
  Stage operator >>(Stage next) => Stage((input) => next.apply(apply(input)));

  /// Runs this stage and [other] in parallel and stacks their output channels:
  /// - If the input has **1 channel**, broadcasts it to every branch
  ///   (e.g. `sine(440) >> (lpf(500) | hpf(500))` produces stereo).
  /// - If the input has **N channels** matching the number of branches, routes
  ///   channel `i` to branch `i`
  ///   (e.g. `stereo >> (delay(0.375) | delay(0.5))` processes L and R separately).
  ///
  /// Throws [StateError] if the input channel count is neither `1` nor the
  /// number of parallel branches.
  Stage operator |(Stage other) => _ParallelStage([
    ..._parallelBranches(this),
    ..._parallelBranches(other),
  ]);

  static List<Stage> _parallelBranches(Stage stage) =>
      stage is _ParallelStage ? stage._stages : [stage];

  static void _expectChannels(Signal input, int expected, String stageName) {
    if (input.numChannels != expected) {
      throw StateError(
        '$stageName expected $expected input channel(s), '
        'but received ${input.numChannels}.',
      );
    }
  }
}

final class _ParallelStage extends Stage {
  final List<Stage> _stages;

  _ParallelStage(this._stages)
    : super((input) {
        if (input.numChannels == 1) {
          return Signal([
            for (final stage in _stages) ...stage.apply(input).outlets,
          ]);
        }
        if (input.numChannels == _stages.length) {
          return Signal([
            for (int i = 0; i < _stages.length; i++)
              ..._stages[i].apply(input[i]).outlets,
          ]);
        }
        throw StateError(
          'Parallel stage (|) expected 1 or ${_stages.length} input '
          'channel(s), but received ${input.numChannels}.',
        );
      });
}

/// A terminal sink consuming a [Signal] via `>>>` and returning a
/// [TerminalNode] (such as [Out]).
///
/// ```dart
/// final graph = sine(220) >> lpf(800) >> pan(0.2) >> verb() >>> out;
/// ```
class Sink(final TerminalNode Function(Signal input) apply) {
  /// Applies this sink directly to [source] (e.g. `out(signal)`).
  TerminalNode call(ChannelOut source) => apply(Signal.from(source));
}
