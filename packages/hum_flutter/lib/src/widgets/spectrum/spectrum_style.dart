import 'package:flutter/widgets.dart';

/// Rendering style for [SpectrumPainter] and [SpectrumWidget].
enum SpectrumRenderMode {
  /// Discrete vertical bars, one per log-frequency band.
  bars,

  /// Continuous filled frequency-response curve across bands.
  curve,
}

/// Visual styling for [SpectrumPainter] and [SpectrumWidget].
class const SpectrumStyle({
  /// Background colour behind the spectrum plot.
  final Color backgroundColour = const Color(0xFF1A1D24),

  /// Colour for low / nominal spectrum energy (below [warnDb]).
  final Color lowColour = const Color(0xFF38BDF8),

  /// Colour for mid / elevated spectrum energy (between [warnDb] and [hotDb]).
  final Color midColour = const Color(0xFF22C55E),

  /// Colour for hot spectrum peaks (at or above [hotDb]).
  final Color highColour = const Color(0xFFEF4444),

  /// Colour of peak-hold markers.
  final Color peakHoldColour = const Color(0xFFF8FAFC),

  /// Colour of horizontal reference grid lines when [showGrid] is enabled.
  final Color gridColour = const Color(0x1FFFFFFF),

  /// Threshold in dBFS where the vertical gradient transitions from [lowColour]
  /// to [midColour].
  final double warnDb = -18.0,

  /// Threshold in dBFS where the vertical gradient transitions from [midColour]
  /// to [highColour].
  final double hotDb = -6.0,

  /// Whether to render discrete [SpectrumRenderMode.bars] or a continuous
  /// [SpectrumRenderMode.curve].
  final SpectrumRenderMode mode = .bars,

  /// Horizontal gap in logical pixels between adjacent bars in
  /// [SpectrumRenderMode.bars] mode.
  final double barGap = 2.0,

  /// Corner radius in logical pixels for the outer container and bar tops.
  final double borderRadius = 4.0,

  /// Stroke width in logical pixels for the curve line in
  /// [SpectrumRenderMode.curve] mode.
  final double curveStrokeWidth = 2.0,

  /// Fill opacity (`0.0..1.0`) under the curve in [SpectrumRenderMode.curve]
  /// mode.
  final double curveFillOpacity = 0.25,

  /// Thickness in logical pixels of peak-hold markers.
  final double peakHoldThickness = 2.0,

  /// Whether to render per-band peak-hold markers.
  final bool showPeakHold = true,

  /// Whether to draw subtle horizontal dB reference lines.
  final bool showGrid = false,

  /// Number of horizontal grid divisions when [showGrid] is `true`.
  final int gridLines = 4,

  /// Inner padding around the spectrum plot area.
  final EdgeInsets padding = const EdgeInsets.all(4),
}) {
  /// Returns a copy of this style with the given fields overridden.
  SpectrumStyle copyWith({
    Color? backgroundColour,
    Color? lowColour,
    Color? midColour,
    Color? highColour,
    Color? peakHoldColour,
    Color? gridColour,
    double? warnDb,
    double? hotDb,
    SpectrumRenderMode? mode,
    double? barGap,
    double? borderRadius,
    double? curveStrokeWidth,
    double? curveFillOpacity,
    double? peakHoldThickness,
    bool? showPeakHold,
    bool? showGrid,
    int? gridLines,
    EdgeInsets? padding,
  }) => SpectrumStyle(
    backgroundColour: backgroundColour ?? this.backgroundColour,
    lowColour: lowColour ?? this.lowColour,
    midColour: midColour ?? this.midColour,
    highColour: highColour ?? this.highColour,
    peakHoldColour: peakHoldColour ?? this.peakHoldColour,
    gridColour: gridColour ?? this.gridColour,
    warnDb: warnDb ?? this.warnDb,
    hotDb: hotDb ?? this.hotDb,
    mode: mode ?? this.mode,
    barGap: barGap ?? this.barGap,
    borderRadius: borderRadius ?? this.borderRadius,
    curveStrokeWidth: curveStrokeWidth ?? this.curveStrokeWidth,
    curveFillOpacity: curveFillOpacity ?? this.curveFillOpacity,
    peakHoldThickness: peakHoldThickness ?? this.peakHoldThickness,
    showPeakHold: showPeakHold ?? this.showPeakHold,
    showGrid: showGrid ?? this.showGrid,
    gridLines: gridLines ?? this.gridLines,
    padding: padding ?? this.padding,
  );

  @override
  bool operator ==(Object other) =>
      other is SpectrumStyle &&
      other.backgroundColour == backgroundColour &&
      other.lowColour == lowColour &&
      other.midColour == midColour &&
      other.highColour == highColour &&
      other.peakHoldColour == peakHoldColour &&
      other.gridColour == gridColour &&
      other.warnDb == warnDb &&
      other.hotDb == hotDb &&
      other.mode == mode &&
      other.barGap == barGap &&
      other.borderRadius == borderRadius &&
      other.curveStrokeWidth == curveStrokeWidth &&
      other.curveFillOpacity == curveFillOpacity &&
      other.peakHoldThickness == peakHoldThickness &&
      other.showPeakHold == showPeakHold &&
      other.showGrid == showGrid &&
      other.gridLines == gridLines &&
      other.padding == padding;

  @override
  int get hashCode => Object.hashAll([
    backgroundColour,
    lowColour,
    midColour,
    highColour,
    peakHoldColour,
    gridColour,
    warnDb,
    hotDb,
    mode,
    barGap,
    borderRadius,
    curveStrokeWidth,
    curveFillOpacity,
    peakHoldThickness,
    showPeakHold,
    showGrid,
    gridLines,
    padding,
  ]);
}
