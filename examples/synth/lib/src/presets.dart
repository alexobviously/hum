import 'dart:convert';
import 'dart:io' show Directory, File;

import 'synth_params.dart';

/// A named synthesizer patch (wavetable selection + parameter values).
class const SynthPreset({
  required final String name,
  required final String wavetable,
  required final Map<String, double> params,
  final bool isFactory = false,
  final File? file,
});

/// Built-in factory presets showcasing the synth's wavetable, FM, LFO, and FX range.
const List<SynthPreset> factoryPresets = [
  SynthPreset(
    name: 'Init Saw',
    wavetable: 'Basic Shapes',
    isFactory: true,
    params: {
      'osc.shape': 0.67,
      'osc.fmRatio': 2.0,
      'osc.fmAmount': 0.0,
      'osc.subLevel': 0.35,
      'osc.detune': 6.0,
      'filter.cutoff': 1800.0,
      'filter.resonance': 1.4,
      'env.attack': 0.005,
      'env.decay': 0.22,
      'env.sustain': 0.65,
      'env.release': 0.30,
      'fx.drive': 1.2,
      'fx.chorusMix': 0.20,
      'fx.delayMix': 0.12,
      'fx.reverbMix': 0.22,
    },
  ),
  SynthPreset(
    name: 'DX7 Bell',
    wavetable: 'Basic Shapes',
    isFactory: true,
    params: {
      'osc.shape': 0.0, // pure sine carrier
      'osc.fmRatio': 3.5,
      'osc.fmAmount': 2.4,
      'osc.subLevel': 0.05,
      'osc.detune': 3.0,
      'filter.cutoff': 6500.0,
      'filter.resonance': 0.9,
      'env.attack': 0.003,
      'env.decay': 0.65,
      'env.sustain': 0.12,
      'env.release': 1.1,
      'fx.drive': 1.0,
      'fx.chorusMix': 0.25,
      'fx.delayTime': 0.34,
      'fx.delayFeedback': 0.42,
      'fx.delayMix': 0.28,
      'fx.reverbSize': 0.72,
      'fx.reverbMix': 0.40,
    },
  ),
  SynthPreset(
    name: 'Formant Pad',
    wavetable: 'Formants',
    isFactory: true,
    params: {
      'osc.shape': 0.35,
      'osc.fmRatio': 1.0,
      'osc.fmAmount': 0.15,
      'osc.subLevel': 0.30,
      'osc.detune': 12.0,
      'filter.cutoff': 2200.0,
      'filter.resonance': 1.2,
      'lfo.bpm': 110.0,
      'lfo.filterRate': 2.0, // 1/2
      'lfo.filterDepth': 450.0,
      'lfo.vibratoRate': 8.0, // 1/8
      'lfo.vibratoDepth': 0.15,
      'env.attack': 0.45,
      'env.decay': 0.50,
      'env.sustain': 0.80,
      'env.release': 1.40,
      'fx.drive': 1.1,
      'fx.chorusMix': 0.50,
      'fx.delayTime': 0.42,
      'fx.delayFeedback': 0.45,
      'fx.delayMix': 0.25,
      'fx.reverbSize': 0.82,
      'fx.reverbMix': 0.55,
    },
  ),
  SynthPreset(
    name: 'Wobble Bass',
    wavetable: 'Basic Shapes',
    isFactory: true,
    params: {
      'osc.shape': 0.85,
      'osc.fmRatio': 0.5,
      'osc.fmAmount': 0.9,
      'osc.subLevel': 0.75,
      'osc.detune': 8.0,
      'filter.cutoff': 700.0,
      'filter.resonance': 3.4,
      'lfo.bpm': 130.0,
      'lfo.filterRate': 8.0, // 1/8
      'lfo.filterDepth': 1100.0,
      'env.attack': 0.004,
      'env.decay': 0.18,
      'env.sustain': 0.85,
      'env.release': 0.15,
      'fx.drive': 3.0,
      'fx.chorusMix': 0.15,
      'fx.delayMix': 0.05,
      'fx.reverbMix': 0.10,
    },
  ),
  SynthPreset(
    name: 'Warm Organ',
    wavetable: 'Organ',
    isFactory: true,
    params: {
      'osc.shape': 0.45,
      'osc.fmRatio': 2.0,
      'osc.fmAmount': 0.25,
      'osc.subLevel': 0.45,
      'osc.detune': 4.0,
      'filter.cutoff': 3200.0,
      'filter.resonance': 0.8,
      'lfo.vibratoRate': 11.0, // 1/16
      'lfo.vibratoDepth': 0.08,
      'env.attack': 0.004,
      'env.decay': 0.10,
      'env.sustain': 0.90,
      'env.release': 0.18,
      'fx.drive': 1.6,
      'fx.chorusMix': 0.45,
      'fx.delayTime': 0.22,
      'fx.delayFeedback': 0.25,
      'fx.delayMix': 0.15,
      'fx.reverbSize': 0.60,
      'fx.reverbMix': 0.35,
    },
  ),
];

/// Manages factory presets and user-saved JSON presets in [directory].
class PresetStore(final Directory directory) {
  /// Returns all factory presets followed by user presets sorted by name.
  List<SynthPreset> listAll() {
    final user = <SynthPreset>[];
    if (directory.existsSync()) {
      for (final entity in directory.listSync()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        final preset = _readPresetFile(entity);
        if (preset != null) user.add(preset);
      }
      user.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    return [...factoryPresets, ...user];
  }

  /// Saves the current [state] and [wavetableName] as a user preset named [name].
  SynthPreset save(String name, SynthState state, String wavetableName) {
    final cleanName = name.trim();
    final slug = _slugify(cleanName);
    directory.createSync(recursive: true);
    final file = File('${directory.path}/$slug.json');

    final json = <String, Object?>{
      'name': cleanName,
      ...state.toJson(wavetableName: wavetableName),
    };
    file.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(json)}\n');

    return SynthPreset(
      name: cleanName,
      wavetable: wavetableName,
      params: {for (final p in state.all) p.id: p.value},
      file: file,
    );
  }

  /// Deletes a user preset file (no-op for factory presets).
  bool delete(SynthPreset preset) {
    if (preset.isFactory || preset.file == null) return false;
    if (preset.file!.existsSync()) {
      preset.file!.deleteSync();
      return true;
    }
    return false;
  }

  SynthPreset? _readPresetFile(File file) {
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, Object?>) return null;
      final name = decoded['name'] is String
          ? decoded['name']! as String
          : _basenameWithoutExt(file);
      final wavetable = decoded['wavetable'] is String
          ? decoded['wavetable']! as String
          : 'Basic Shapes';
      final rawParams = decoded['params'];
      final params = <String, double>{};
      if (rawParams is Map<String, Object?>) {
        for (final MapEntry(:key, :value) in rawParams.entries) {
          if (value is num) params[key] = value.toDouble();
        }
      }
      return SynthPreset(
        name: name,
        wavetable: wavetable,
        params: params,
        file: file,
      );
    } catch (_) {
      return null;
    }
  }

  static String _basenameWithoutExt(File file) {
    final seg = file.uri.pathSegments.last;
    return seg.endsWith('.json') ? seg.substring(0, seg.length - 5) : seg;
  }

  static String _slugify(String name) {
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return slug.isEmpty ? 'preset' : slug;
  }
}
