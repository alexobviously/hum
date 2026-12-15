import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:hum/hum.dart';

/// Callback invoked whenever a new telemetry reading arrives on a
/// [TelemetryCanvas]'s channel.
typedef TelemetryReadingCallback<T> = void Function(T reading);

/// Callback invoked on each display vsync frame while a [TelemetryCanvas] is
/// active.
///
/// Return `true` to keep ticking on the next frame, or `false` when visual
/// state has settled and the ticker can sleep until new telemetry arrives.
typedef TelemetryTickCallback<T> = bool Function(T? latest, double dtSeconds);

/// Factory creating the [CustomPainter] for a [TelemetryCanvas], receiving the
/// internal repaint [Listenable].
typedef TelemetryPainterBuilder = CustomPainter Function(Listenable repaint);

class _RepaintNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// A zero-rebuild, vsync-driven [CustomPaint] host for continuous audio
/// telemetry visualisers.
///
/// Subscribes to [channel]'s stream via [onReading] so transient readings
/// between display frames are never missed, advances visual state (such as
/// meter ballistics or decay) in [onTick], and repaints the [CustomPainter]
/// inside a [RepaintBoundary] without rebuilding the widget tree.
///
/// Automatically pauses its [Ticker] whenever [onTick] reports that the visual
/// state has settled, and resumes as soon as new telemetry arrives or
/// [repaintTrigger] notifies.
class const TelemetryCanvas<T>({
  super.key,

  /// The telemetry channel to observe, or `null` when idle/stopped.
  required final TelemetryChannel<T>? channel,

  /// Optional callback invoked for every reading emitted on [channel]'s stream.
  final TelemetryReadingCallback<T>? onReading,

  /// Advances visual state by [dtSeconds] and returns whether another frame is
  /// needed.
  required final TelemetryTickCallback<T> onTick,

  /// Builds the [CustomPainter] using the provided repaint [Listenable].
  required final TelemetryPainterBuilder painterBuilder,

  /// Optional external [Listenable] (e.g. a clip-reset or manual value update)
  /// that wakes the ticker and requests a repaint.
  final Listenable? repaintTrigger,

  /// Size passed to the underlying [CustomPaint].
  final Size size = Size.zero,

  /// Optional child widget rendered inside the [CustomPaint].
  final Widget? child,
}) extends StatefulWidget {
  @override
  State<TelemetryCanvas<T>> createState() => _TelemetryCanvasState<T>();
}

class _TelemetryCanvasState<T> extends State<TelemetryCanvas<T>>
    with SingleTickerProviderStateMixin {
  final _RepaintNotifier _repaint = _RepaintNotifier();
  late final Ticker _ticker;
  StreamSubscription<T>? _sub;
  Duration? _lastElapsed;
  late CustomPainter _painter;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_handleTick);
    _painter = widget.painterBuilder(_repaint);
    widget.repaintTrigger?.addListener(_handleExternalTrigger);
    _attachChannel(widget.channel);
  }

  @override
  void didUpdateWidget(covariant TelemetryCanvas<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _painter = widget.painterBuilder(_repaint);

    if (oldWidget.repaintTrigger != widget.repaintTrigger) {
      oldWidget.repaintTrigger?.removeListener(_handleExternalTrigger);
      widget.repaintTrigger?.addListener(_handleExternalTrigger);
    }

    if (oldWidget.channel != widget.channel) {
      unawaited(_sub?.cancel());
      _sub = null;
      _attachChannel(widget.channel);
    }

    _ensureTicking();
  }

  void _attachChannel(TelemetryChannel<T>? channel) {
    if (channel == null) return;
    final latest = channel.latest;
    if (latest != null) {
      widget.onReading?.call(latest);
      _ensureTicking();
    }
    if (channel.isClosed) return;
    _sub = channel.stream.listen(_onTelemetryUpdate);
  }

  void _onTelemetryUpdate(T reading) {
    if (!mounted) return;
    widget.onReading?.call(reading);
    _ensureTicking();
  }

  void _handleExternalTrigger() {
    if (!mounted) return;
    _repaint.notify();
    _ensureTicking();
  }

  void _ensureTicking() {
    if (!_ticker.isActive) {
      _lastElapsed = null;
      unawaited(_ticker.start());
    }
  }

  void _handleTick(Duration elapsed) {
    final prev = _lastElapsed;
    _lastElapsed = elapsed;
    final double dt = prev == null
        ? 0.0
        : (elapsed - prev).inMicroseconds / 1000000.0;

    final bool keepRunning = widget.onTick(widget.channel?.latest, dt);
    _repaint.notify();

    if (!keepRunning && _ticker.isActive) {
      _ticker.stop();
      _lastElapsed = null;
    }
  }

  @override
  void dispose() {
    widget.repaintTrigger?.removeListener(_handleExternalTrigger);
    unawaited(_sub?.cancel());
    _sub = null;
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: widget.size,
        painter: _painter,
        child: widget.child,
      ),
    );
  }
}
