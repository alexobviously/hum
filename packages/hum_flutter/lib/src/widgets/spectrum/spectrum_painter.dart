import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:hum/hum.dart';

import 'spectrum_style.dart';

/// Default [CustomPainter] for [SpectrumWidget].
///
/// Renders smoothed log-frequency spectrum bands from [ballistics] as either
/// discrete gradient bars ([SpectrumRenderMode.bars]) or a filled smooth curve
/// ([SpectrumRenderMode.curve]), with optional peak-hold markers and dB grid
/// lines.
class SpectrumPainter({
  /// Headless ballistics state providing smoothed per-band levels.
  required final SpectrumBallistics ballistics,

  /// Visual styling configuration.
  final SpectrumStyle style = const SpectrumStyle(),

  super.repaint,
}) extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final outerRect = Offset.zero & size;
    final outerRadius = Radius.circular(style.borderRadius);
    final outerRRect = RRect.fromRectAndRadius(outerRect, outerRadius);
    canvas.drawRRect(outerRRect, Paint()..color = style.backgroundColour);

    final plotRect = style.padding.deflateRect(outerRect);
    if (plotRect.width <= 0.0 || plotRect.height <= 0.0) return;

    final int count = ballistics.bandCount;
    if (count <= 0) return;

    canvas.save();
    canvas.clipRRect(outerRRect);

    if (style.showGrid && style.gridLines > 1) {
      _paintGrid(canvas, plotRect);
    }

    final double warnStop = ballistics.normaliseDb(style.warnDb);
    final double hotStop = math.max(
      warnStop,
      ballistics.normaliseDb(style.hotDb),
    );
    final gradient = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [style.lowColour, style.midColour, style.highColour],
      stops: [warnStop, hotStop, 1.0],
    );

    switch (style.mode) {
      case .bars:
        _paintBars(canvas, plotRect, gradient);
      case .curve:
        _paintCurve(canvas, plotRect, gradient);
    }

    canvas.restore();
  }

  void _paintGrid(Canvas canvas, Rect plotRect) {
    final gridPaint = Paint()
      ..color = style.gridColour
      ..strokeWidth = 1.0;
    final int divisions = style.gridLines;
    for (int i = 1; i < divisions; i++) {
      final double y = plotRect.top + (plotRect.height * i) / divisions;
      canvas.drawLine(
        Offset(plotRect.left, y),
        Offset(plotRect.right, y),
        gridPaint,
      );
    }
  }

  void _paintBars(Canvas canvas, Rect plotRect, LinearGradient gradient) {
    final int count = ballistics.bandCount;
    final levels = ballistics.levels;
    final peakHold = ballistics.peakHold;

    final double totalGap = style.barGap * (count - 1);
    final double barWidth = (plotRect.width - totalGap) / count;
    if (barWidth <= 0.0) return;

    final barPaint = Paint()..shader = gradient.createShader(plotRect);
    final holdPaint = Paint()..color = style.peakHoldColour;
    final barRadius = Radius.circular(
      math.min(style.borderRadius, barWidth * 0.5),
    );
    final double holdThickness = style.peakHoldThickness;

    for (int b = 0; b < count; b++) {
      final double x = plotRect.left + b * (barWidth + style.barGap);
      final double norm = levels[b];
      if (norm > 0.0) {
        final double h = plotRect.height * norm;
        final rect = Rect.fromLTWH(x, plotRect.bottom - h, barWidth, h);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            rect,
            topLeft: barRadius,
            topRight: barRadius,
          ),
          barPaint,
        );
      }

      if (style.showPeakHold) {
        final double hold = peakHold[b];
        if (hold > 0.0) {
          final double y = (plotRect.bottom - plotRect.height * hold).clamp(
            plotRect.top,
            plotRect.bottom - holdThickness,
          );
          canvas.drawRect(
            Rect.fromLTWH(x, y, barWidth, holdThickness),
            holdPaint,
          );
        }
      }
    }
  }

  void _paintCurve(Canvas canvas, Rect plotRect, LinearGradient gradient) {
    final int count = ballistics.bandCount;
    final levels = ballistics.levels;
    final peakHold = ballistics.peakHold;

    double bandX(int b) => count == 1
        ? plotRect.center.dx
        : plotRect.left + (plotRect.width * b) / (count - 1);

    double levelY(double norm) => plotRect.bottom - plotRect.height * norm;

    final curvePath = _buildSmoothPath(count, bandX, (b) => levelY(levels[b]));

    // Filled area under curve.
    final fillPath = Path.from(curvePath)
      ..lineTo(bandX(count - 1), plotRect.bottom)
      ..lineTo(bandX(0), plotRect.bottom)
      ..close();
    final fillPaint = Paint()
      ..shader = gradient.createShader(plotRect)
      ..color = Color.fromRGBO(
        255,
        255,
        255,
        style.curveFillOpacity.clamp(0.0, 1.0),
      );
    canvas.drawPath(fillPath, fillPaint);

    // Top stroke.
    final strokePaint = Paint()
      ..shader = gradient.createShader(plotRect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = style.curveStrokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(curvePath, strokePaint);

    // Optional peak-hold envelope line.
    if (style.showPeakHold) {
      bool anyPeak = false;
      for (int b = 0; b < count; b++) {
        if (peakHold[b] > 0.0) {
          anyPeak = true;
          break;
        }
      }
      if (anyPeak) {
        final holdPath = _buildSmoothPath(
          count,
          bandX,
          (b) => levelY(peakHold[b]),
        );
        final holdPaint = Paint()
          ..color = style.peakHoldColour.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = style.peakHoldThickness * 0.75
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        canvas.drawPath(holdPath, holdPaint);
      }
    }
  }

  Path _buildSmoothPath(
    int count,
    double Function(int) xOf,
    double Function(int) yOf,
  ) {
    final path = Path()..moveTo(xOf(0), yOf(0));
    if (count == 1) return path;
    for (int b = 1; b < count; b++) {
      final double prevX = xOf(b - 1);
      final double prevY = yOf(b - 1);
      final double currX = xOf(b);
      final double currY = yOf(b);
      final double midX = (prevX + currX) * 0.5;
      final double midY = (prevY + currY) * 0.5;
      path.quadraticBezierTo(prevX, prevY, midX, midY);
    }
    path.lineTo(xOf(count - 1), yOf(count - 1));
    return path;
  }

  @override
  bool shouldRepaint(covariant SpectrumPainter oldDelegate) =>
      oldDelegate.ballistics != ballistics || oldDelegate.style != style;
}
