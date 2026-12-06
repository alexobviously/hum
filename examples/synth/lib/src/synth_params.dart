import 'dart:convert';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:hum/hum.dart';

// TODO: consider promoting this into the core library, seems useful

/// A musical note division (straight, dotted, or triplet) ordered from slowest
/// to fastest for tempo-synced LFOs and clocks.
class const SyncDivision({
  required final String label,
  required final NoteValue noteValue,
  final bool dotted = false,
  final bool triplet = false,
}) {
  double frequencyAt(Tempo tempo) =>
      tempo.frequencyOf(noteValue, dotted: dotted, triplet: triplet);
}

/// Standard musical sync divisions ordered from slowest (`1/1`) to fastest (`1/32`).
const List<SyncDivision> syncDivisions = [
  SyncDivision(label: '1/1', noteValue: .whole),
  SyncDivision(label: '1/2.', noteValue: .half, dotted: true),
  SyncDivision(label: '1/2', noteValue: .half),
  SyncDivision(label: '1/2T', noteValue: .half, triplet: true),
  SyncDivision(label: '1/4.', noteValue: .quarter, dotted: true),
  SyncDivision(label: '1/4', noteValue: .quarter),
  SyncDivision(label: '1/4T', noteValue: .quarter, triplet: true),
  SyncDivision(label: '1/8.', noteValue: .eighth, dotted: true),
  SyncDivision(label: '1/8', noteValue: .eighth),
  SyncDivision(label: '1/8T', noteValue: .eighth, triplet: true),
  SyncDivision(label: '1/16.', noteValue: .sixteenth, dotted: true),
  SyncDivision(label: '1/16', noteValue: .sixteenth),
  SyncDivision(label: '1/16T', noteValue: .sixteenth, triplet: true),
  SyncDivision(label: '1/32', noteValue: .thirtySecond),
];

SyncDivision syncDivisionAt(double indexValue) {
  final idx = indexValue.round().clamp(0, syncDivisions.length - 1);
  return syncDivisions[idx];
}

/// Scaling curve mapping a normalized `[0.0, 1.0]` MIDI CC value onto
/// `[min, max]`.
enum ParamCurve { linear, exponential }

/// A single controllable synth parameter with range, curve, and formatting.
class SynthParam({
  required final String id,
  required final String group,
  required final String label,
  required final double min,
  required final double max,
  required final double defaultValue,
  final ParamCurve curve = .linear,
  final int? steps,
  required final String Function(double value) format,
}) {
  late double _value = defaultValue;

  double get value => _value;

  set value(double v) => _value = v.clamp(min, max);

  /// Current value mapped back to `[0.0, 1.0]`.
  double get normalized {
    if (max <= min) return 0.0;
    return switch (curve) {
      .linear => ((_value - min) / (max - min)).clamp(0.0, 1.0),
      .exponential => (math.log(_value / min) / math.log(max / min)).clamp(
        0.0,
        1.0,
      ),
    };
  }

  /// Sets [value] from a normalized `[0.0, 1.0]` control value (e.g. MIDI CC).
  void setNormalized(double norm) {
    final t = norm.clamp(0.0, 1.0);
    _value = switch (curve) {
      .linear => min + (max - min) * t,
      .exponential => min * math.pow(max / min, t).toDouble(),
    };
  }

  /// Nudges [value] by one discrete step (when [steps] is set) or by
  /// [deltaNorm] in normalized `[0.0, 1.0]` space.
  void nudge(double deltaNorm) {
    if (steps != null && steps! > 1) {
      final dir = deltaNorm >= 0 ? 1.0 : -1.0;
      setNormalized(normalized + dir / (steps! - 1));
    } else {
      setNormalized(normalized + deltaNorm);
    }
  }

  /// Resets [value] to [defaultValue].
  void reset() => _value = defaultValue;

  String get formatted => format(_value);
}

/// Complete mutable parameter state for the synth, LFOs, and FX rack.
class SynthState {
  // OSC
  final SynthParam oscShape = SynthParam(
    id: 'osc.shape',
    group: 'OSC',
    label: 'Osc Shape',
    min: 0.0,
    max: 1.0,
    defaultValue: 0.67,
    format: _fmtPct,
  );
  final SynthParam fmRatio = SynthParam(
    id: 'osc.fmRatio',
    group: 'OSC',
    label: 'FM Ratio',
    min: 0.5,
    max: 8.0,
    defaultValue: 2.0,
    curve: .exponential,
    format: (v) => '${v.toStringAsFixed(2)}x',
  );
  final SynthParam fmAmount = SynthParam(
    id: 'osc.fmAmount',
    group: 'OSC',
    label: 'FM Amount',
    min: 0.0,
    max: 6.0,
    defaultValue: 0.0,
    format: (v) => v.toStringAsFixed(2),
  );
  final SynthParam subLevel = SynthParam(
    id: 'osc.subLevel',
    group: 'OSC',
    label: 'Sub Level',
    min: 0.0,
    max: 1.0,
    defaultValue: 0.35,
    format: _fmtPct,
  );
  final SynthParam detune = SynthParam(
    id: 'osc.detune',
    group: 'OSC',
    label: 'Saw Detune',
    min: 0.0,
    max: 25.0,
    defaultValue: 6.0,
    format: (v) => '${v.toStringAsFixed(1)} ct',
  );

  // FILTER
  final SynthParam cutoff = SynthParam(
    id: 'filter.cutoff',
    group: 'FILTER',
    label: 'Cutoff',
    min: 80.0,
    max: 14000.0,
    defaultValue: 1400.0,
    curve: .exponential,
    format: _fmtHz,
  );
  final SynthParam resonance = SynthParam(
    id: 'filter.resonance',
    group: 'FILTER',
    label: 'Resonance',
    min: 0.5,
    max: 8.0,
    defaultValue: 1.5,
    format: (v) => v.toStringAsFixed(2),
  );

  // LFO (tempo-synced)
  final SynthParam bpm = SynthParam(
    id: 'lfo.bpm',
    group: 'LFO',
    label: 'Tempo',
    min: 40.0,
    max: 240.0,
    defaultValue: 120.0,
    format: (v) => '${v.round()} BPM',
  );
  final SynthParam filterLfoRate = SynthParam(
    id: 'lfo.filterRate',
    group: 'LFO',
    label: 'Filter LFO Div',
    min: 0.0,
    max: (syncDivisions.length - 1).toDouble(),
    defaultValue: 8.0, // 1/8
    steps: syncDivisions.length,
    format: (v) => syncDivisionAt(v).label,
  );
  final SynthParam filterLfoDepth = SynthParam(
    id: 'lfo.filterDepth',
    group: 'LFO',
    label: 'Filter LFO Depth',
    min: 0.0,
    max: 4000.0,
    defaultValue: 0.0,
    format: (v) => '${v.toStringAsFixed(0)} Hz',
  );
  final SynthParam vibratoRate = SynthParam(
    id: 'lfo.vibratoRate',
    group: 'LFO',
    label: 'Vibrato Div',
    min: 0.0,
    max: (syncDivisions.length - 1).toDouble(),
    defaultValue: 11.0, // 1/16
    steps: syncDivisions.length,
    format: (v) => syncDivisionAt(v).label,
  );
  final SynthParam vibratoDepth = SynthParam(
    id: 'lfo.vibratoDepth',
    group: 'LFO',
    label: 'Vibrato Depth',
    min: 0.0,
    max: 1.0,
    defaultValue: 0.0,
    format: (v) => '${(v * 100).toStringAsFixed(0)} ct',
  );

  // ENV
  final SynthParam attack = SynthParam(
    id: 'env.attack',
    group: 'ENV',
    label: 'Attack',
    min: 0.002,
    max: 2.0,
    defaultValue: 0.005,
    curve: .exponential,
    format: _fmtSec,
  );
  final SynthParam decay = SynthParam(
    id: 'env.decay',
    group: 'ENV',
    label: 'Decay',
    min: 0.01,
    max: 2.0,
    defaultValue: 0.22,
    curve: .exponential,
    format: _fmtSec,
  );
  final SynthParam sustain = SynthParam(
    id: 'env.sustain',
    group: 'ENV',
    label: 'Sustain',
    min: 0.0,
    max: 1.0,
    defaultValue: 0.65,
    format: _fmtPct,
  );
  final SynthParam release = SynthParam(
    id: 'env.release',
    group: 'ENV',
    label: 'Release',
    min: 0.01,
    max: 3.0,
    defaultValue: 0.30,
    curve: .exponential,
    format: _fmtSec,
  );

  // FX RACK
  final SynthParam drive = SynthParam(
    id: 'fx.drive',
    group: 'FX',
    label: 'Drive',
    min: 1.0,
    max: 8.0,
    defaultValue: 1.2,
    curve: .exponential,
    format: (v) => '${v.toStringAsFixed(2)}x',
  );
  final SynthParam chorusMix = SynthParam(
    id: 'fx.chorusMix',
    group: 'FX',
    label: 'Chorus Mix',
    min: 0.0,
    max: 1.0,
    defaultValue: 0.20,
    format: _fmtPct,
  );
  final SynthParam delayTime = SynthParam(
    id: 'fx.delayTime',
    group: 'FX',
    label: 'Delay Time',
    min: 0.04,
    max: 0.80,
    defaultValue: 0.28,
    curve: .exponential,
    format: _fmtSec,
  );
  final SynthParam delayFeedback = SynthParam(
    id: 'fx.delayFeedback',
    group: 'FX',
    label: 'Delay Feedback',
    min: 0.0,
    max: 0.85,
    defaultValue: 0.35,
    format: _fmtPct,
  );
  final SynthParam delayMix = SynthParam(
    id: 'fx.delayMix',
    group: 'FX',
    label: 'Delay Mix',
    min: 0.0,
    max: 0.85,
    defaultValue: 0.15,
    format: _fmtPct,
  );
  final SynthParam reverbSize = SynthParam(
    id: 'fx.reverbSize',
    group: 'FX',
    label: 'Reverb Size',
    min: 0.10,
    max: 0.95,
    defaultValue: 0.55,
    format: _fmtPct,
  );
  final SynthParam reverbMix = SynthParam(
    id: 'fx.reverbMix',
    group: 'FX',
    label: 'Reverb Mix',
    min: 0.0,
    max: 1.0,
    defaultValue: 0.25,
    format: _fmtPct,
  );

  late final List<SynthParam> all = [
    oscShape,
    fmRatio,
    fmAmount,
    subLevel,
    detune,
    cutoff,
    resonance,
    bpm,
    filterLfoRate,
    filterLfoDepth,
    vibratoRate,
    vibratoDepth,
    attack,
    decay,
    sustain,
    release,
    drive,
    chorusMix,
    delayTime,
    delayFeedback,
    delayMix,
    reverbSize,
    reverbMix,
  ];

  late final Map<String, SynthParam> _byId = {
    for (final p in all) p.id: p,
  };

  SynthParam? byId(String id) => _byId[id];

  /// Resets all parameters to defaults, then applies [values].
  void applyValues(Map<String, double> values) {
    for (final p in all) {
      p.reset();
    }
    for (final MapEntry(:key, :value) in values.entries) {
      _byId[key]?.value = value;
    }
  }

  /// Serializes all parameter values (and optional [wavetableName]) to JSON.
  Map<String, Object?> toJson({String? wavetableName}) => {
    'wavetable': ?wavetableName,
    'params': {
      for (final p in all) p.id: p.value,
    },
  };

  /// Restores parameter values from [file] if present, returning any saved
  /// wavetable name.
  String? loadFromFile(File file) {
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, Object?>) return null;
      final params = decoded['params'];
      if (params is Map<String, Object?>) {
        for (final MapEntry(:key, :value) in params.entries) {
          if (value is num) {
            _byId[key]?.value = value.toDouble();
          }
        }
      }
      final wt = decoded['wavetable'];
      return wt is String ? wt : null;
    } catch (_) {
      return null;
    }
  }

  /// Persists current parameter values (and [wavetableName]) to [file].
  void saveToFile(File file, {String? wavetableName}) {
    try {
      file.parent.createSync(recursive: true);
      final encoded = const JsonEncoder.withIndent(
        '  ',
      ).convert(toJson(wavetableName: wavetableName));
      file.writeAsStringSync('$encoded\n');
    } catch (_) {
      // Non-fatal if disk is read-only.
    }
  }
}

/// Persisted 1-to-1 MIDI CC -> [SynthParam.id] bindings.
class MidiBindings {
  final Map<int, String> _ccToParam = {};

  Map<int, String> get entries => Map.unmodifiable(_ccToParam);

  String? paramIdForCc(int cc) => _ccToParam[cc];

  int? ccForParam(String paramId) {
    for (final MapEntry(:key, :value) in _ccToParam.entries) {
      if (value == paramId) return key;
    }
    return null;
  }

  /// Binds [cc] to [paramId], replacing any existing binding on either side.
  void bind(int cc, String paramId) {
    _ccToParam.removeWhere((_, id) => id == paramId);
    _ccToParam[cc] = paramId;
  }

  /// Removes any CC bound to [paramId].
  void unbindParam(String paramId) {
    _ccToParam.removeWhere((_, id) => id == paramId);
  }

  void clear() => _ccToParam.clear();

  /// Loads bindings from [file] if it exists (ignores malformed JSON safely).
  void loadFromFile(File file, SynthState state) {
    if (!file.existsSync()) return;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, Object?>) return;
      _ccToParam.clear();
      for (final MapEntry(:key, :value) in decoded.entries) {
        final cc = int.tryParse(key);
        if (cc != null &&
            cc >= 0 &&
            cc <= 127 &&
            value is String &&
            state.byId(value) != null) {
          _ccToParam[cc] = value;
        }
      }
    } catch (_) {
      // Ignore corrupt/stale bindings file.
    }
  }

  /// Persists current bindings to [file], creating parent directories if needed.
  void saveToFile(File file) {
    try {
      file.parent.createSync(recursive: true);
      final encoded = const JsonEncoder.withIndent('  ').convert({
        for (final MapEntry(:key, :value) in _ccToParam.entries) '$key': value,
      });
      file.writeAsStringSync('$encoded\n');
    } catch (_) {
      // Non-fatal if disk is read-only.
    }
  }
}

String _fmtPct(double v) => '${(v * 100).toStringAsFixed(0)}%';

String _fmtHz(double v) => v >= 1000.0
    ? '${(v / 1000.0).toStringAsFixed(2)} kHz'
    : '${v.toStringAsFixed(0)} Hz';

String _fmtSec(double v) => v < 1.0
    ? '${(v * 1000.0).toStringAsFixed(0)} ms'
    : '${v.toStringAsFixed(2)} s';
