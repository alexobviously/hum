import 'package:flutter/widgets.dart';

/// Visual styling for [MeterPainter] and [MeterWidget].
class const MeterStyle({
  /// Background track colour behind each channel bar.
  final Color backgroundColour = const Color(0xFF1A1D24),

  /// Colour for nominal signal levels (below [warnDb]).
  final Color lowColour = const Color(0xFF22C55E),

  /// Colour for warning signal levels (between [warnDb] and [hotDb]).
  final Color midColour = const Color(0xFFEAB308),

  /// Colour for hot / near-clipping signal levels (at or above [hotDb]).
  final Color highColour = const Color(0xFFEF4444),

  /// Colour of the peak-hold marker line.
  final Color peakHoldColour = const Color(0xFFF8FAFC),

  /// Colour of the latched clip indicator when active.
  final Color clipColour = const Color(0xFFFF3B30),

  /// Colour of the clip indicator slot when not clipped.
  ///
  /// Defaults to [backgroundColour] when `null`.
  final Color? clipInactiveColour,

  /// Threshold in dBFS where the meter transitions from [lowColour] to
  /// [midColour].
  final double warnDb = -12.0,

  /// Threshold in dBFS where the meter transitions from [midColour] to
  /// [highColour].
  final double hotDb = -3.0,

  /// Spacing in logical pixels between adjacent channel bars.
  final double channelGap = 3.0,

  /// Corner radius in logical pixels for channel tracks and bars.
  final double borderRadius = 3.0,

  /// Thickness in logical pixels of the peak-hold line.
  final double peakHoldThickness = 2.0,

  /// Length in logical pixels of the clip indicator along the meter axis.
  final double clipIndicatorSize = 4.0,

  /// Gap in logical pixels between the clip indicator and the level bar.
  final double clipIndicatorGap = 2.0,

  /// Optional segment count for an LED-style segmented meter.
  ///
  /// When `null` (default), renders a continuous bar.
  final int? segments,

  /// Gap in logical pixels between adjacent segments when [segments] is set.
  final double segmentGap = 2.0,

  /// Whether to render the smoothed peak level.
  final bool showPeak = true,

  /// Whether to render the smoothed RMS level.
  final bool showRms = true,

  /// Whether to render the peak-hold marker.
  final bool showPeakHold = true,

  /// Whether to render the latched clip indicator at the top/right end.
  final bool showClipIndicator = true,

  /// Opacity applied to the peak bar when [showRms] is also enabled so the RMS
  /// body stands out clearly inside the peak envelope.
  ///
  /// Ignored (drawn at full opacity) when [showRms] is `false`.
  final double peakOpacity = 0.45,
}) {
  /// Returns a copy of this style with the given fields overridden.
  MeterStyle copyWith({
    Color? backgroundColour,
    Color? lowColour,
    Color? midColour,
    Color? highColour,
    Color? peakHoldColour,
    Color? clipColour,
    Color? clipInactiveColour,
    double? warnDb,
    double? hotDb,
    double? channelGap,
    double? borderRadius,
    double? peakHoldThickness,
    double? clipIndicatorSize,
    double? clipIndicatorGap,
    int? segments,
    double? segmentGap,
    bool? showPeak,
    bool? showRms,
    bool? showPeakHold,
    bool? showClipIndicator,
    double? peakOpacity,
  }) => MeterStyle(
    backgroundColour: backgroundColour ?? this.backgroundColour,
    lowColour: lowColour ?? this.lowColour,
    midColour: midColour ?? this.midColour,
    highColour: highColour ?? this.highColour,
    peakHoldColour: peakHoldColour ?? this.peakHoldColour,
    clipColour: clipColour ?? this.clipColour,
    clipInactiveColour: clipInactiveColour ?? this.clipInactiveColour,
    warnDb: warnDb ?? this.warnDb,
    hotDb: hotDb ?? this.hotDb,
    channelGap: channelGap ?? this.channelGap,
    borderRadius: borderRadius ?? this.borderRadius,
    peakHoldThickness: peakHoldThickness ?? this.peakHoldThickness,
    clipIndicatorSize: clipIndicatorSize ?? this.clipIndicatorSize,
    clipIndicatorGap: clipIndicatorGap ?? this.clipIndicatorGap,
    segments: segments ?? this.segments,
    segmentGap: segmentGap ?? this.segmentGap,
    showPeak: showPeak ?? this.showPeak,
    showRms: showRms ?? this.showRms,
    showPeakHold: showPeakHold ?? this.showPeakHold,
    showClipIndicator: showClipIndicator ?? this.showClipIndicator,
    peakOpacity: peakOpacity ?? this.peakOpacity,
  );

  @override
  bool operator ==(Object other) =>
      other is MeterStyle &&
      other.backgroundColour == backgroundColour &&
      other.lowColour == lowColour &&
      other.midColour == midColour &&
      other.highColour == highColour &&
      other.peakHoldColour == peakHoldColour &&
      other.clipColour == clipColour &&
      other.clipInactiveColour == clipInactiveColour &&
      other.warnDb == warnDb &&
      other.hotDb == hotDb &&
      other.channelGap == channelGap &&
      other.borderRadius == borderRadius &&
      other.peakHoldThickness == peakHoldThickness &&
      other.clipIndicatorSize == clipIndicatorSize &&
      other.clipIndicatorGap == clipIndicatorGap &&
      other.segments == segments &&
      other.segmentGap == segmentGap &&
      other.showPeak == showPeak &&
      other.showRms == showRms &&
      other.showPeakHold == showPeakHold &&
      other.showClipIndicator == showClipIndicator &&
      other.peakOpacity == peakOpacity;

  @override
  int get hashCode => Object.hashAll([
    backgroundColour,
    lowColour,
    midColour,
    highColour,
    peakHoldColour,
    clipColour,
    clipInactiveColour,
    warnDb,
    hotDb,
    channelGap,
    borderRadius,
    peakHoldThickness,
    clipIndicatorSize,
    clipIndicatorGap,
    segments,
    segmentGap,
    showPeak,
    showRms,
    showPeakHold,
    showClipIndicator,
    peakOpacity,
  ]);
}
