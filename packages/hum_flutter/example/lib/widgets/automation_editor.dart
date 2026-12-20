import 'package:hum/hum.dart';
import 'package:material_ui/material_ui.dart';

import '../sequencer_state.dart';

/// Interactive breakpoint curve editor for [SequencerState.automations].
///
/// Tap empty space to insert a point, drag any handle to reshape the curve
/// live, and double-tap a handle to remove it.
class const AutomationEditor({
  super.key,
  required final SequencerState state,
  required final TransportController? transport,
  required final VoidCallback onChanged,
}) extends StatefulWidget {
  @override
  State<AutomationEditor> createState() => _AutomationEditorState();
}

class _AutomationEditorState extends State<AutomationEditor> {
  int? _selectedPointIndex;
  int? _draggingPointIndex;

  static const double _hitRadius = 18.0;
  static const double _canvasHeight = 148.0;

  AutomatableParam? get _param => widget.state.selectedAutomation;

  List<AutomationPoint>? get _points {
    final AutomatableParam? p = _param;
    return p == null ? null : widget.state.automations[p];
  }

  Offset _pointToOffset(
    AutomationPoint pt,
    AutomatableParam param,
    Size size,
  ) {
    final double nx = (pt.beat / SequencerState.loopBeats).clamp(0.0, 1.0);
    final double span = param.max - param.min;
    final double ny = span > 0
        ? ((pt.value - param.min) / span).clamp(0.0, 1.0)
        : 0.5;
    return Offset(nx * size.width, (1.0 - ny) * size.height);
  }

  (double beat, double value) _offsetToBeatValue(
    Offset pos,
    AutomatableParam param,
    Size size,
  ) {
    final double nx = (pos.dx / size.width).clamp(0.0, 1.0);
    final double ny = (1.0 - (pos.dy / size.height)).clamp(0.0, 1.0);
    final double beat = nx * SequencerState.loopBeats;
    final double value = param.min + ny * (param.max - param.min);
    return (beat, value);
  }

  int? _hitTestPoint(
    Offset pos,
    List<AutomationPoint> points,
    AutomatableParam param,
    Size size,
  ) {
    int? closest;
    double bestDistSq = _hitRadius * _hitRadius;
    for (int i = 0; i < points.length; i++) {
      final Offset p = _pointToOffset(points[i], param, size);
      final double dx = p.dx - pos.dx;
      final double dy = p.dy - pos.dy;
      final double dSq = dx * dx + dy * dy;
      if (dSq <= bestDistSq) {
        bestDistSq = dSq;
        closest = i;
      }
    }
    return closest;
  }

  void _handleTapUp(TapUpDetails details, Size size) {
    final AutomatableParam? param = _param;
    final List<AutomationPoint>? points = _points;
    if (param == null || points == null) return;

    final int? hit = _hitTestPoint(details.localPosition, points, param, size);
    if (hit != null) {
      setState(() => _selectedPointIndex = hit);
      return;
    }

    final (double beat, double value) = _offsetToBeatValue(
      details.localPosition,
      param,
      size,
    );
    points.add(.pt(beat, value, curve: .smoothstep));
    points.sort((a, b) => a.beat.compareTo(b.beat));
    _selectedPointIndex = points.indexWhere(
      (p) => p.beat == beat && p.value == value,
    );
    widget.onChanged();
  }

  void _handleDoubleTapDown(TapDownDetails details, Size size) {
    final AutomatableParam? param = _param;
    final List<AutomationPoint>? points = _points;
    if (param == null || points == null || points.length <= 1) return;

    final int? hit = _hitTestPoint(details.localPosition, points, param, size);
    if (hit != null) {
      points.removeAt(hit);
      _selectedPointIndex = null;
      widget.onChanged();
    }
  }

  void _handlePanStart(DragStartDetails details, Size size) {
    final AutomatableParam? param = _param;
    final List<AutomationPoint>? points = _points;
    if (param == null || points == null) return;

    final int? hit = _hitTestPoint(details.localPosition, points, param, size);
    setState(() {
      _draggingPointIndex = hit;
      if (hit != null) _selectedPointIndex = hit;
    });
  }

  void _handlePanUpdate(DragUpdateDetails details, Size size) {
    final int? idx = _draggingPointIndex;
    final AutomatableParam? param = _param;
    final List<AutomationPoint>? points = _points;
    if (idx == null ||
        param == null ||
        points == null ||
        idx >= points.length) {
      return;
    }

    final (double beat, double value) = _offsetToBeatValue(
      details.localPosition,
      param,
      size,
    );
    final AutomationPoint old = points[idx];
    points[idx] = .pt(
      beat,
      value,
      curve: old.curve,
      tension: old.tension,
    );
    widget.onChanged();
  }

  void _handlePanEnd(DragEndDetails _) {
    final List<AutomationPoint>? points = _points;
    if (points != null && _draggingPointIndex != null) {
      final AutomationPoint dragged = points[_draggingPointIndex!];
      points.sort((a, b) => a.beat.compareTo(b.beat));
      _selectedPointIndex = points.indexOf(dragged);
    }
    setState(() => _draggingPointIndex = null);
  }

  @override
  Widget build(BuildContext context) {
    final AutomatableParam? param = _param;
    final List<AutomationPoint>? points = _points;
    if (param == null || points == null) {
      return const SizedBox.shrink();
    }

    final ColorScheme scheme = Theme.of(context).colorScheme;
    final int? selIdx =
        _selectedPointIndex != null && _selectedPointIndex! < points.length
        ? _selectedPointIndex
        : null;
    final AutomationPoint? selectedPoint = selIdx != null
        ? points[selIdx]
        : null;

    final AutomationLane lane = AutomationLane.looping(
      loopBeats: SequencerState.loopBeats,
      points: points,
      defaultValue: widget.state.valueOf(param),
    );
    final samples = lane.sampleRange(
      startBeat: 0.0,
      endBeat: SequencerState.loopBeats,
      count: 160,
    );

    final TransportController? transport = widget.transport;

    return Card(
      margin: const .fromLTRB(16, 0, 16, 16),
      elevation: 0,
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: .circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const .all(14),
        child: Column(
          crossAxisAlignment: .start,
          mainAxisSize: .min,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: .center,
              children: [
                for (final AutomatableParam p in widget.state.automations.keys)
                  InputChip(
                    label: Text(p.label),
                    selected: p == param,
                    onSelected: (_) {
                      setState(() {
                        widget.state.selectedAutomation = p;
                        _selectedPointIndex = null;
                      });
                    },
                    onDeleted: () {
                      widget.state.removeAutomation(p);
                      _selectedPointIndex = null;
                      widget.onChanged();
                    },
                    visualDensity: .compact,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final Size canvasSize = Size(
                  constraints.maxWidth,
                  _canvasHeight,
                );
                return GestureDetector(
                  behavior: .opaque,
                  onTapUp: (d) => _handleTapUp(d, canvasSize),
                  onDoubleTapDown: (d) => _handleDoubleTapDown(d, canvasSize),
                  onDoubleTap: () {},
                  onPanStart: (d) => _handlePanStart(d, canvasSize),
                  onPanUpdate: (d) => _handlePanUpdate(d, canvasSize),
                  onPanEnd: _handlePanEnd,
                  child: ClipRRect(
                    borderRadius: .circular(10),
                    child: StreamBuilder<TransportSnapshot>(
                      stream: transport?.state,
                      initialData: transport?.latestState,
                      builder: (context, snap) {
                        final TransportSnapshot? t = snap.data;
                        final double? playheadNorm = (t != null && t.isPlaying)
                            ? ((t.beat % SequencerState.loopBeats) /
                                      SequencerState.loopBeats)
                                  .clamp(0.0, 1.0)
                            : null;
                        return CustomPaint(
                          size: canvasSize,
                          painter: _AutomationCurvePainter(
                            param: param,
                            points: points,
                            samples: samples,
                            selectedIndex: selIdx,
                            playheadNorm: playheadNorm,
                            scheme: scheme,
                          ),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (selectedPoint != null) ...[
                  Text(
                    'Curve:',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final AutomationCurve c in AutomationCurve.values)
                          ChoiceChip(
                            label: Text(
                              c.name,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                            selected: selectedPoint.curve == c,
                            visualDensity: .compact,
                            materialTapTargetSize: .shrinkWrap,
                            onSelected: (_) {
                              points[selIdx!] = .pt(
                                selectedPoint.beat,
                                selectedPoint.value,
                                curve: c,
                                tension: selectedPoint.tension,
                              );
                              widget.onChanged();
                            },
                          ),
                      ],
                    ),
                  ),
                ] else
                  Expanded(
                    child: Text(
                      'Tap to add point · Drag to move · Double-tap point to remove',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AutomationCurvePainter({
  required final AutomatableParam param,
  required final List<AutomationPoint> points,
  required final List<double> samples,
  required final int? selectedIndex,
  required final double? playheadNorm,
  required final ColorScheme scheme,
}) extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double span = param.max - param.min;
    double valueToY(double v) {
      final double ny = span > 0
          ? ((v - param.min) / span).clamp(0.0, 1.0)
          : 0.5;
      return (1.0 - ny) * size.height;
    }

    // Background
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = scheme.surfaceContainerLow,
    );

    // 8-step vertical grid + midline
    final Paint gridPaint = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;
    for (int s = 1; s < SequencerState.numSteps; s++) {
      final double x = (s / SequencerState.numSteps) * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    canvas.drawLine(
      Offset(0, size.height * 0.5),
      Offset(size.width, size.height * 0.5),
      gridPaint,
    );

    // Sampled curve path + fill
    if (samples.length >= 2) {
      final Path linePath = Path();
      for (int i = 0; i < samples.length; i++) {
        final double x = (i / (samples.length - 1)) * size.width;
        final double y = valueToY(samples[i]);
        if (i == 0) {
          linePath.moveTo(x, y);
        } else {
          linePath.lineTo(x, y);
        }
      }
      final Path fillPath = Path.from(linePath)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();

      canvas.drawPath(
        fillPath,
        Paint()..color = scheme.primary.withValues(alpha: 0.14),
      );
      canvas.drawPath(
        linePath,
        Paint()
          ..color = scheme.primary
          ..style = .stroke
          ..strokeWidth = 2.2
          ..strokeJoin = .round,
      );
    }

    // Live transport playhead
    if (playheadNorm case final double norm) {
      final double px = norm * size.width;
      canvas.drawLine(
        Offset(px, 0),
        Offset(px, size.height),
        Paint()
          ..color = scheme.tertiary.withValues(alpha: 0.85)
          ..strokeWidth = 1.6,
      );
    }

    // Point handles
    for (int i = 0; i < points.length; i++) {
      final AutomationPoint pt = points[i];
      final double x =
          (pt.beat / SequencerState.loopBeats).clamp(0.0, 1.0) * size.width;
      final double y = valueToY(pt.value);
      final bool isSelected = i == selectedIndex;

      canvas.drawCircle(
        Offset(x, y),
        isSelected ? 7.0 : 5.5,
        Paint()..color = scheme.surface,
      );
      canvas.drawCircle(
        Offset(x, y),
        isSelected ? 5.5 : 4.0,
        Paint()..color = isSelected ? scheme.tertiary : scheme.primary,
      );
    }

    // Min/max corner labels
    _drawLabel(canvas, param.formatValue(param.max), const Offset(6, 4));
    _drawLabel(
      canvas,
      param.formatValue(param.min),
      Offset(6, size.height - 16),
    );
  }

  void _drawLabel(Canvas canvas, String text, Offset offset) {
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 10,
          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
        ),
      ),
      textDirection: .ltr,
    )..layout();
    tp.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(_AutomationCurvePainter oldDelegate) => true;
}
