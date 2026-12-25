import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:hum/hum.dart';

import 'meter_style.dart';

/// Default [CustomPainter] for [MeterWidget].
///
/// Renders one track per audio channel in either vertical (bottom-to-top) or
/// horizontal (left-to-right) orientation, supporting continuous gradient bars
/// or segmented LED bars, RMS + Peak layering, peak-hold markers, and latched
/// clip indicators.
class MeterPainter({
  /// Headless ballistics state providing smoothed per-channel levels.
  required final MeterBallistics ballistics,

  /// Visual styling configuration.
  final MeterStyle style = const MeterStyle(),

  /// Axis along which levels grow (`.vertical` bottom-to-top, `.horizontal`
  /// left-to-right).
  final Axis orientation = .vertical,

  /// Number of empty channel tracks rendered before the first reading arrives.
  final int fallbackChannels = 2,

  super.repaint,
}) extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final int count = ballistics.channelCount > 0
        ? ballistics.channelCount
        : math.max(1, fallbackChannels);

    final bool isVertical = orientation == .vertical;
    final double crossExtent = isVertical ? size.width : size.height;
    final double totalGap = style.channelGap * (count - 1);
    final double channelExtent = (crossExtent - totalGap) / count;
    if (channelExtent <= 0.0) return;

    final double clipReserve = style.showClipIndicator
        ? style.clipIndicatorSize + style.clipIndicatorGap
        : 0.0;
    final double mainExtent =
        (isVertical ? size.height : size.width) - clipReserve;
    if (mainExtent <= 0.0) return;

    final double warnStop = ballistics.normaliseDb(style.warnDb);
    final double hotStop = math.max(
      warnStop,
      ballistics.normaliseDb(style.hotDb),
    );

    final bgPaint = Paint()..color = style.backgroundColour;
    final radius = Radius.circular(style.borderRadius);

    for (int ch = 0; ch < count; ch++) {
      final double crossStart = ch * (channelExtent + style.channelGap);
      final ChannelMeterState? state = ch < ballistics.channelCount
          ? ballistics.channels[ch]
          : null;

      final Rect trackRect;
      final Rect? clipRect;
      if (isVertical) {
        trackRect = Rect.fromLTWH(
          crossStart,
          clipReserve,
          channelExtent,
          mainExtent,
        );
        clipRect = style.showClipIndicator
            ? Rect.fromLTWH(
                crossStart,
                0.0,
                channelExtent,
                style.clipIndicatorSize,
              )
            : null;
      } else {
        trackRect = Rect.fromLTWH(
          0.0,
          crossStart,
          mainExtent,
          channelExtent,
        );
        clipRect = style.showClipIndicator
            ? Rect.fromLTWH(
                mainExtent + style.clipIndicatorGap,
                crossStart,
                style.clipIndicatorSize,
                channelExtent,
              )
            : null;
      }

      if (clipRect != null) {
        final clipPaint = Paint()
          ..color = (state?.clipped ?? false)
              ? style.clipColour
              : (style.clipInactiveColour ?? style.backgroundColour);
        canvas.drawRRect(RRect.fromRectAndRadius(clipRect, radius), clipPaint);
      }

      final double normPeak = state == null
          ? 0.0
          : ballistics.normaliseDb(state.peakDb);
      final double normRms = state == null
          ? 0.0
          : ballistics.normaliseDb(state.rmsDb);
      final double normHold = state == null
          ? 0.0
          : ballistics.normaliseDb(state.peakHoldDb);

      final int? segments = style.segments;
      if (segments != null && segments > 0) {
        _paintSegmentedTrack(
          canvas: canvas,
          trackRect: trackRect,
          isVertical: isVertical,
          segments: segments,
          normPeak: normPeak,
          normRms: normRms,
          normHold: normHold,
          warnStop: warnStop,
          hotStop: hotStop,
          bgPaint: bgPaint,
        );
      } else {
        _paintContinuousTrack(
          canvas: canvas,
          trackRect: trackRect,
          radius: radius,
          isVertical: isVertical,
          normPeak: normPeak,
          normRms: normRms,
          normHold: normHold,
          warnStop: warnStop,
          hotStop: hotStop,
          bgPaint: bgPaint,
        );
      }
    }
  }

  void _paintContinuousTrack({
    required Canvas canvas,
    required Rect trackRect,
    required Radius radius,
    required bool isVertical,
    required double normPeak,
    required double normRms,
    required double normHold,
    required double warnStop,
    required double hotStop,
    required Paint bgPaint,
  }) {
    final trackRRect = RRect.fromRectAndRadius(trackRect, radius);
    canvas.drawRRect(trackRRect, bgPaint);

    final gradient = LinearGradient(
      begin: isVertical ? Alignment.bottomCenter : Alignment.centerLeft,
      end: isVertical ? Alignment.topCenter : Alignment.centerRight,
      colors: [style.lowColour, style.midColour, style.highColour],
      stops: [warnStop, hotStop, 1.0],
    );

    canvas.save();
    canvas.clipRRect(trackRRect);

    if (style.showPeak && normPeak > 0.0) {
      final peakRect = _levelRect(trackRect, normPeak, isVertical);
      final double opacity = style.showRms ? style.peakOpacity : 1.0;
      final peakPaint = Paint()
        ..shader = gradient.createShader(trackRect)
        ..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0));
      canvas.drawRect(peakRect, peakPaint);
    }

    if (style.showRms && normRms > 0.0) {
      final rmsRect = _levelRect(trackRect, normRms, isVertical);
      final rmsPaint = Paint()..shader = gradient.createShader(trackRect);
      canvas.drawRect(rmsRect, rmsPaint);
    }

    if (style.showPeakHold && normHold > 0.0) {
      final holdPaint = Paint()..color = style.peakHoldColour;
      final double t = style.peakHoldThickness;
      final Rect holdRect;
      if (isVertical) {
        final double y = (trackRect.bottom - trackRect.height * normHold).clamp(
          trackRect.top,
          trackRect.bottom - t,
        );
        holdRect = Rect.fromLTWH(trackRect.left, y, trackRect.width, t);
      } else {
        final double x = (trackRect.left + trackRect.width * normHold - t)
            .clamp(trackRect.left, trackRect.right - t);
        holdRect = Rect.fromLTWH(x, trackRect.top, t, trackRect.height);
      }
      canvas.drawRect(holdRect, holdPaint);
    }

    canvas.restore();
  }

  void _paintSegmentedTrack({
    required Canvas canvas,
    required Rect trackRect,
    required bool isVertical,
    required int segments,
    required double normPeak,
    required double normRms,
    required double normHold,
    required double warnStop,
    required double hotStop,
    required Paint bgPaint,
  }) {
    final double mainExtent = isVertical ? trackRect.height : trackRect.width;
    final double totalSegGap = style.segmentGap * (segments - 1);
    final double segExtent = (mainExtent - totalSegGap) / segments;
    if (segExtent <= 0.0) return;

    final segRadius = Radius.circular(
      math.min(style.borderRadius, segExtent * 0.5),
    );
    final int holdSegment = style.showPeakHold && normHold > 0.0
        ? math.min(segments - 1, (normHold * segments).floor())
        : -1;

    for (int i = 0; i < segments; i++) {
      final double segCentre = (i + 0.5) / segments;
      final Rect segRect;
      if (isVertical) {
        final double bottom =
            trackRect.bottom - i * (segExtent + style.segmentGap);
        segRect = Rect.fromLTWH(
          trackRect.left,
          bottom - segExtent,
          trackRect.width,
          segExtent,
        );
      } else {
        final double left = trackRect.left + i * (segExtent + style.segmentGap);
        segRect = Rect.fromLTWH(
          left,
          trackRect.top,
          segExtent,
          trackRect.height,
        );
      }

      final segRRect = RRect.fromRectAndRadius(segRect, segRadius);

      if (i == holdSegment) {
        canvas.drawRRect(segRRect, Paint()..color = style.peakHoldColour);
        continue;
      }

      final Color zoneColour = _colourForLevel(segCentre, warnStop, hotStop);
      final bool rmsLit = style.showRms && normRms >= segCentre;
      final bool peakLit = style.showPeak && normPeak >= segCentre;

      if (rmsLit) {
        canvas.drawRRect(segRRect, Paint()..color = zoneColour);
      } else if (peakLit) {
        final double opacity = style.showRms ? style.peakOpacity : 1.0;
        canvas.drawRRect(
          segRRect,
          Paint()
            ..color = zoneColour.withValues(alpha: opacity.clamp(0.0, 1.0)),
        );
      } else {
        canvas.drawRRect(segRRect, bgPaint);
      }
    }
  }

  Rect _levelRect(Rect track, double normalised, bool isVertical) {
    if (isVertical) {
      final h = track.height * normalised;
      return Rect.fromLTWH(track.left, track.bottom - h, track.width, h);
    }
    final w = track.width * normalised;
    return Rect.fromLTWH(track.left, track.top, w, track.height);
  }

  Color _colourForLevel(double level, double warnStop, double hotStop) {
    if (level >= hotStop) return style.highColour;
    if (level >= warnStop) return style.midColour;
    return style.lowColour;
  }

  @override
  bool shouldRepaint(covariant MeterPainter oldDelegate) =>
      oldDelegate.ballistics != ballistics ||
      oldDelegate.style != style ||
      oldDelegate.orientation != orientation ||
      oldDelegate.fallbackChannels != fallbackChannels;
}
