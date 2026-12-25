import 'package:flutter/widgets.dart';
import 'package:hum/hum.dart';

import 'meter_painter.dart';
import 'meter_style.dart';
import '../telemetry_canvas.dart';

/// Custom painter factory escape hatch for [MeterWidget].
typedef MeterPainterBuilder = CustomPainter Function(
  MeterBallistics ballistics,
  Listenable repaint,
);

class _MeterTrigger extends ChangeNotifier {
  void trigger() => notifyListeners();
}

/// A drop-in, zero-rebuild audio level meter widget backed by a [Meter] node's
/// [TelemetryChannel].
///
/// Renders multi-channel Peak + RMS levels with frame-rate-independent
/// ballistics, peak-hold, and tap-to-clear clip latching. Built strictly on
/// `package:flutter/widgets.dart` so it integrates cleanly into Material,
/// Cupertino, or custom audio UIs.
///
/// Use [MeterWidget.value] to render a static or externally controlled
/// [MeterReading] (for example in widget previews or golden tests).
class const MeterWidget._({
  super.key,

  /// Live [MeterReading] telemetry channel from `host.telemetryOf(meter)` or
  /// `controller.telemetryOf(meter)`, or `null` when stopped/idle.
  required final TelemetryChannel<MeterReading>? channel,

  required MeterReading? staticReading,
  required bool isStatic,

  /// Axis along which meter bars grow (`.vertical` bottom-to-top or
  /// `.horizontal` left-to-right).
  final Axis orientation = .vertical,

  /// Number of empty channel tracks shown before the first reading arrives.
  final int channels = 2,

  /// Visual styling for the default [MeterPainter].
  final MeterStyle style = const MeterStyle(),

  /// Ballistics and dBFS scaling parameters.
  final MeterBallisticsConfig ballistics = const MeterBallisticsConfig(),

  /// Whether tapping the meter clears latched clip indicators.
  final bool tapToClearClip = true,

  /// Optional callback invoked when clip indicators are cleared via tap.
  final VoidCallback? onClipCleared,

  /// Optional custom painter factory replacing the default [MeterPainter].
  final MeterPainterBuilder? painterBuilder,

  /// Accessibility label announced by screen readers.
  final String semanticsLabel = 'Audio level meter',
}) extends StatefulWidget {
  /// Creates a live [MeterWidget] observing [channel].
  const new({
    Key? key,
    required TelemetryChannel<MeterReading>? channel,
    Axis orientation = .vertical,
    int channels = 2,
    MeterStyle style = const MeterStyle(),
    MeterBallisticsConfig ballistics = const MeterBallisticsConfig(),
    bool tapToClearClip = true,
    VoidCallback? onClipCleared,
    MeterPainterBuilder? painterBuilder,
    String semanticsLabel = 'Audio level meter',
  }) : this._(
         key: key,
         channel: channel,
         staticReading: null,
         isStatic: false,
         orientation: orientation,
         channels: channels,
         style: style,
         ballistics: ballistics,
         tapToClearClip: tapToClearClip,
         onClipCleared: onClipCleared,
         painterBuilder: painterBuilder,
         semanticsLabel: semanticsLabel,
       );

  /// Creates a [MeterWidget] displaying a static or externally controlled
  /// [MeterReading] snapshot without a live [TelemetryChannel].
  const new value({
    Key? key,
    required MeterReading? reading,
    Axis orientation = .vertical,
    int channels = 2,
    MeterStyle style = const MeterStyle(),
    MeterBallisticsConfig ballistics = const MeterBallisticsConfig(),
    bool tapToClearClip = true,
    VoidCallback? onClipCleared,
    MeterPainterBuilder? painterBuilder,
    String semanticsLabel = 'Audio level meter',
  }) : this._(
         key: key,
         channel: null,
         staticReading: reading,
         isStatic: true,
         orientation: orientation,
         channels: channels,
         style: style,
         ballistics: ballistics,
         tapToClearClip: tapToClearClip,
         onClipCleared: onClipCleared,
         painterBuilder: painterBuilder,
         semanticsLabel: semanticsLabel,
       );

  final MeterReading? _staticReading = staticReading;
  final bool _isStatic = isStatic;

  @override
  State<MeterWidget> createState() => _MeterWidgetState();
}

class _MeterWidgetState extends State<MeterWidget> {
  late final MeterBallistics _ballistics = MeterBallistics(
    config: widget.ballistics,
    initialChannels: widget.channels,
  );
  final _MeterTrigger _trigger = _MeterTrigger();

  @override
  void initState() {
    super.initState();
    if (widget._isStatic) {
      _applyStaticReading(widget._staticReading);
    }
  }

  @override
  void didUpdateWidget(covariant MeterWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ballistics != widget.ballistics) {
      _ballistics.config = widget.ballistics;
      _trigger.trigger();
    }
    if (widget._isStatic && oldWidget._staticReading != widget._staticReading) {
      _applyStaticReading(widget._staticReading);
      _trigger.trigger();
    }
    if (!widget._isStatic && oldWidget.channel != widget.channel) {
      if (widget.channel == null) {
        _ballistics.clearClip();
      }
      _trigger.trigger();
    }
  }

  void _applyStaticReading(MeterReading? reading) {
    if (reading == null) {
      _ballistics.reset();
    } else {
      _ballistics.setImmediate(reading);
    }
  }

  void _handleTap() {
    if (!_ballistics.clipped) return;
    _ballistics.clearClip();
    _trigger.trigger();
    widget.onClipCleared?.call();
  }

  CustomPainter _buildPainter(Listenable repaint) {
    final customBuilder = widget.painterBuilder;
    if (customBuilder != null) {
      return customBuilder(_ballistics, repaint);
    }
    return MeterPainter(
      ballistics: _ballistics,
      style: widget.style,
      orientation: widget.orientation,
      fallbackChannels: widget.channels,
      repaint: repaint,
    );
  }

  @override
  void dispose() {
    _trigger.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: widget.tapToClearClip ? .opaque : null,
      onTap: widget.tapToClearClip ? _handleTap : null,
      child: Semantics(
        label: widget.semanticsLabel,
        child: switch (widget._isStatic) {
          true => RepaintBoundary(
            child: CustomPaint(painter: _buildPainter(_trigger)),
          ),
          false => TelemetryCanvas<MeterReading>(
            channel: widget.channel,
            onReading: _ballistics.ingest,
            onTick: (_, dt) => _ballistics.tick(dt),
            painterBuilder: _buildPainter,
            repaintTrigger: _trigger,
          ),
        },
      ),
    );
  }
}
