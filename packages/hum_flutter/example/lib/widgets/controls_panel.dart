import 'package:hum/hum.dart';
import 'package:hum_flutter/hum_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../sequencer_state.dart';

class const ControlsPanel({
  super.key,
  required final HumAudioController audio,
  required final SequencerState state,
  required final TelemetryChannel<MeterReading>? meterChannel,
  required final TelemetryChannel<SpectrumReading>? spectrumChannel,
  required final VoidCallback onTogglePlay,
  required final VoidCallback onRandomizeSettings,
  required final VoidCallback onChanged,
}) extends StatelessWidget {
  void _update(VoidCallback mutate) {
    mutate();
    onChanged();
  }

  Widget _autoSlider(AutomatableParam param) {
    final bool automated = state.isAutomated(param);
    final double val = state.valueOf(param);
    return _ParamSlider(
      label: param.label,
      valueText: automated ? 'Auto' : param.formatValue(val),
      value: val,
      min: param.min,
      max: param.max,
      isAutomated: automated,
      isAutomationSelected: state.selectedAutomation == param,
      onAutomationTap: () => _update(() => state.openOrEnableAutomation(param)),
      onChanged: automated
          ? null
          : (v) => _update(() => state.setValueOf(param, v)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sampleRate = audio.session?.context.sampleRate;

    return Card(
      margin: const .all(16),
      elevation: 0,
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: .circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const .all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: audio.isStarting ? null : onTogglePlay,
                  icon: Icon(audio.isPlaying ? Icons.stop : Icons.play_arrow),
                  label: Text(audio.isPlaying ? 'Stop' : 'Play'),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                onPressed: onRandomizeSettings,
                tooltip: 'Randomize settings',
                icon: const Icon(Icons.casino_outlined),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            audio.lastError != null
                ? 'Error: ${audio.lastError}'
                : audio.isPlaying
                ? 'Playing @ ${sampleRate ?? '-'} Hz'
                : 'Stopped',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: audio.lastError != null
                  ? scheme.error
                  : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 14,
            child: MeterWidget(
              channel: meterChannel,
              orientation: .horizontal,
              style: MeterStyle(
                backgroundColour: scheme.surfaceContainerHighest,
                peakHoldColour: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 8),
          _SpectrumRow(channel: spectrumChannel),
          const Divider(height: 24),
          Row(
            children: [
              SizedBox(
                width: 84,
                child: DropdownButtonFormField<String>(
                  initialValue: state.rootKey,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Key',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final key in availableKeys)
                      DropdownMenuItem(value: key, child: Text(key)),
                  ],
                  onChanged: (v) {
                    if (v != null) _update(() => state.rootKey = v);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<ScalePattern>(
                  initialValue: state.scalePattern,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Scale',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final pattern in availableScales)
                      DropdownMenuItem(
                        value: pattern,
                        child: Text(pattern.name, overflow: .ellipsis),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) _update(() => state.scalePattern = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _ParamSlider(
            label: 'Tempo',
            valueText: '${state.bpm.round()} BPM',
            value: state.bpm,
            min: 60,
            max: 200,
            onChanged: (v) => _update(() => state.bpm = v),
          ),
          const _SectionHeader('Envelope'),
          _autoSlider(.attack),
          _autoSlider(.decay),
          _autoSlider(.sustain),
          _autoSlider(.release),
          const _SectionHeader('Oscillator Mix'),
          _autoSlider(.sineLevel),
          _autoSlider(.squareLevel),
          _autoSlider(.sawLevel),
          const _SectionHeader('Filter & FX'),
          _autoSlider(.cutoff),
          _autoSlider(.resonance),
          _autoSlider(.delayMix),
          _autoSlider(.delayFeedback),
          _autoSlider(.reverbMix),
          Row(
            mainAxisAlignment: .spaceBetween,
            children: [
              const _SectionHeader('Bitcrusher'),
              Transform.scale(
                scale: 0.8,
                child: Switch(
                  value: state.bitcrushEnabled,
                  onChanged: (v) => _update(() => state.bitcrushEnabled = v),
                ),
              ),
            ],
          ),
          if (state.bitcrushEnabled) ...[
            _autoSlider(.bitDepth),
            _autoSlider(.downsample),
            _autoSlider(.bitcrushMix),
          ],
        ],
      ),
    );
  }
}

class const _SectionHeader(final String title) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const .only(top: 12, bottom: 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: .w600,
        ),
      ),
    );
  }
}

class const _ParamSlider({
  required final String label,
  required final String valueText,
  required final double value,
  required final double min,
  required final double max,
  required final ValueChanged<double>? onChanged,
  final bool isAutomated = false,
  final bool isAutomationSelected = false,
  final VoidCallback? onAutomationTap,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: .start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: isAutomated ? scheme.primary : null,
                  fontWeight: isAutomated ? .w600 : null,
                ),
              ),
            ),
            Text(
              valueText,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
                color: isAutomated ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
            if (onAutomationTap != null) ...[
              const SizedBox(width: 4),
              InkWell(
                onTap: onAutomationTap,
                borderRadius: .circular(6),
                child: Tooltip(
                  message: isAutomated
                      ? 'Edit $label automation'
                      : 'Automate $label',
                  child: Container(
                    padding: const .all(3),
                    decoration: BoxDecoration(
                      color: isAutomationSelected
                          ? scheme.primaryContainer
                          : (isAutomated
                                ? scheme.primaryContainer.withValues(alpha: 0.5)
                                : null),
                      borderRadius: .circular(6),
                    ),
                    child: Icon(
                      isAutomated ? Icons.lock_outline : Icons.show_chart,
                      size: 14,
                      color: isAutomated
                          ? scheme.primary
                          : scheme.onSurfaceVariant.withValues(alpha: 0.65),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class const _SpectrumRow({
  required final TelemetryChannel<SpectrumReading>? channel,
}) extends StatefulWidget {
  @override
  State<_SpectrumRow> createState() => _SpectrumRowState();
}

class _SpectrumRowState extends State<_SpectrumRow> {
  SpectrumRenderMode _mode = .bars;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isBars = _mode == .bars;

    return SizedBox(
      height: 52,
      child: Stack(
        children: [
          Positioned.fill(
            child: SpectrumWidget(
              channel: widget.channel,
              ballistics: const SpectrumBallisticsConfig(
                bandCount: 32,
                minFrequency: 40.0,
                maxFrequency: 16000.0,
                minDb: -66.0,
                tiltDbPerOctave: 3.0,
              ),
              style: SpectrumStyle(
                backgroundColour: scheme.surfaceContainerHighest,
                lowColour: scheme.primary,
                midColour: scheme.tertiary,
                highColour: scheme.error,
                peakHoldColour: scheme.onSurface,
                mode: _mode,
              ),
            ),
          ),
          Positioned(
            top: 2,
            left: 2,
            child: Tooltip(
              message: isBars ? 'Switch to curve' : 'Switch to bars',
              child: Material(
                type: .transparency,
                child: InkWell(
                  borderRadius: .circular(4),
                  onTap: () => setState(() => _mode = isBars ? .curve : .bars),
                  child: Padding(
                    padding: const .all(3),
                    child: Icon(
                      isBars ? Icons.show_chart : Icons.bar_chart,
                      size: 14,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
