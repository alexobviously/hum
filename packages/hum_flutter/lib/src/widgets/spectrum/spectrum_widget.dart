import 'package:flutter/widgets.dart';
import 'package:hum/hum.dart';

import 'spectrum_painter.dart';
import 'spectrum_style.dart';
import '../telemetry_canvas.dart';

/// Custom painter factory escape hatch for [SpectrumWidget].
typedef SpectrumPainterBuilder = CustomPainter Function(
  SpectrumBallistics ballistics,
  Listenable repaint,
);

class _SpectrumTrigger extends ChangeNotifier {
  void trigger() => notifyListeners();
}

/// A drop-in, zero-rebuild FFT spectrum visualiser widget backed by a
/// [SpectrumAnalyser] node's [TelemetryChannel].
///
/// Renders logarithmically spaced frequency bands with frame-rate-independent
/// attack/release ballistics and peak-hold markers. Built strictly on
/// `package:flutter/widgets.dart` so it integrates cleanly into Material,
/// Cupertino, or custom audio UIs.
///
/// Use [SpectrumWidget.value] to render a static or externally controlled
/// [SpectrumReading] (for example in widget previews or golden tests).
class const SpectrumWidget._({
  super.key,

  /// Live [SpectrumReading] telemetry channel from `host.telemetryOf(analyser)`
  /// or `controller.telemetryOf(analyser)`, or `null` when stopped/idle.
  required final TelemetryChannel<SpectrumReading>? channel,

  required SpectrumReading? staticReading,
  required bool isStatic,

  /// Visual styling for the default [SpectrumPainter].
  final SpectrumStyle style = const SpectrumStyle(),

  /// Log-frequency binning, dBFS scaling, and ballistics parameters.
  final SpectrumBallisticsConfig ballistics = const SpectrumBallisticsConfig(),

  /// Optional custom painter factory replacing the default [SpectrumPainter].
  final SpectrumPainterBuilder? painterBuilder,

  /// Accessibility label announced by screen readers.
  final String semanticsLabel = 'Audio spectrum analyser',
}) extends StatefulWidget {
  /// Creates a live [SpectrumWidget] observing [channel].
  const new({
    Key? key,
    required TelemetryChannel<SpectrumReading>? channel,
    SpectrumStyle style = const SpectrumStyle(),
    SpectrumBallisticsConfig ballistics = const SpectrumBallisticsConfig(),
    SpectrumPainterBuilder? painterBuilder,
    String semanticsLabel = 'Audio spectrum analyser',
  }) : this._(
         key: key,
         channel: channel,
         staticReading: null,
         isStatic: false,
         style: style,
         ballistics: ballistics,
         painterBuilder: painterBuilder,
         semanticsLabel: semanticsLabel,
       );

  /// Creates a [SpectrumWidget] displaying a static or externally controlled
  /// [SpectrumReading] snapshot without a live [TelemetryChannel].
  const new value({
    Key? key,
    required SpectrumReading? reading,
    SpectrumStyle style = const SpectrumStyle(),
    SpectrumBallisticsConfig ballistics = const SpectrumBallisticsConfig(),
    SpectrumPainterBuilder? painterBuilder,
    String semanticsLabel = 'Audio spectrum analyser',
  }) : this._(
         key: key,
         channel: null,
         staticReading: reading,
         isStatic: true,
         style: style,
         ballistics: ballistics,
         painterBuilder: painterBuilder,
         semanticsLabel: semanticsLabel,
       );

  final SpectrumReading? _staticReading = staticReading;
  final bool _isStatic = isStatic;

  @override
  State<SpectrumWidget> createState() => _SpectrumWidgetState();
}

class _SpectrumWidgetState extends State<SpectrumWidget> {
  late final SpectrumBallistics _ballistics = SpectrumBallistics(
    config: widget.ballistics,
  );
  final _SpectrumTrigger _trigger = _SpectrumTrigger();

  @override
  void initState() {
    super.initState();
    if (widget._isStatic) {
      _applyStaticReading(widget._staticReading);
    }
  }

  @override
  void didUpdateWidget(covariant SpectrumWidget oldWidget) {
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
      _trigger.trigger();
    }
  }

  void _applyStaticReading(SpectrumReading? reading) {
    if (reading == null) {
      _ballistics.reset();
    } else {
      _ballistics.setImmediate(reading);
    }
  }

  CustomPainter _buildPainter(Listenable repaint) {
    final customBuilder = widget.painterBuilder;
    if (customBuilder != null) {
      return customBuilder(_ballistics, repaint);
    }
    return SpectrumPainter(
      ballistics: _ballistics,
      style: widget.style,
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
    return Semantics(
      label: widget.semanticsLabel,
      child: switch (widget._isStatic) {
        true => RepaintBoundary(
          child: CustomPaint(painter: _buildPainter(_trigger)),
        ),
        false => TelemetryCanvas<SpectrumReading>(
          channel: widget.channel,
          onReading: _ballistics.ingest,
          onTick: (_, dt) => _ballistics.tick(dt),
          painterBuilder: _buildPainter,
          repaintTrigger: _trigger,
        ),
      },
    );
  }
}
