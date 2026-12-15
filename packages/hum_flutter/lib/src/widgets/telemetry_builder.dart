import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:hum/hum.dart';

/// Builder signature for [TelemetryBuilder].
typedef TelemetryWidgetBuilder<T> = Widget Function(
  BuildContext context,
  T? value,
  Widget? child,
);

/// Predicate used by [TelemetryBuilder] to decide whether an incoming reading
/// should trigger a widget rebuild.
typedef TelemetryBuildWhen<T> = bool Function(T? previous, T next);

/// A lifecycle-safe widget that subscribes to a [TelemetryChannel] and rebuilds
/// when new readings arrive.
///
/// Best suited for discrete or low-frequency telemetry (such as step sequencer
/// playheads, beat counters, detected pitch, or engine stats). For continuous
/// 60+ fps visualisers (such as level meters or scopes), prefer
/// [TelemetryCanvas] so updates repaint a [CustomPainter] without rebuilding
/// the widget tree.
class const TelemetryBuilder<T>({
  super.key,

  /// The telemetry channel to observe, or `null` when idle/stopped.
  required final TelemetryChannel<T>? channel,

  /// Builds the subtree for the latest telemetry value (or `null` before the
  /// first reading arrives).
  required final TelemetryWidgetBuilder<T> builder,

  /// Fallback value used before [channel] has produced a reading.
  final T? initialData,

  /// Optional filter to skip rebuilds when a new reading does not affect UI.
  final TelemetryBuildWhen<T>? buildWhen,

  /// Optional static child widget forwarded to [builder].
  final Widget? child,
}) extends StatefulWidget {
  @override
  State<TelemetryBuilder<T>> createState() => _TelemetryBuilderState<T>();
}

class _TelemetryBuilderState<T> extends State<TelemetryBuilder<T>> {
  StreamSubscription<T>? _sub;
  T? _value;

  @override
  void initState() {
    super.initState();
    _value = widget.channel?.latest ?? widget.initialData;
    _subscribe(widget.channel);
  }

  @override
  void didUpdateWidget(covariant TelemetryBuilder<T> oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.channel != widget.channel) {
      unawaited(_sub?.cancel());
      _sub = null;
      _value = widget.channel?.latest ?? widget.initialData;
      _subscribe(widget.channel);
    }
  }

  void _subscribe(TelemetryChannel<T>? channel) {
    if (channel == null || channel.isClosed) return;
    _sub = channel.stream.listen(_onTelemetry);
  }

  void _onTelemetry(T reading) {
    if (!mounted) return;

    final buildWhen = widget.buildWhen;
    if (buildWhen != null && !buildWhen(_value, reading)) {
      _value = reading;
      return;
    }

    setState(() => _value = reading);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _sub = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _value, widget.child);
}
