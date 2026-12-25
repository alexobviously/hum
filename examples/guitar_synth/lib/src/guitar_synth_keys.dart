import 'package:hum/hum.dart';

import 'guitar_synth_patch.dart';

/// Action returned by [handleGuitarSynthKey] after mutating [GuitarSynthPatch].
enum GuitarSynthKeyAction {
  /// Key had no effect.
  none,

  /// Patch parameters changed; rebuild the audio graph and re-render.
  rebuild,

  /// User requested exit.
  quit,
}

/// Applies raw terminal key [bytes] to [patch] and returns the resulting
/// [GuitarSynthKeyAction].
GuitarSynthKeyAction handleGuitarSynthKey(
  List<int> bytes,
  GuitarSynthPatch patch, {
  required int inputChannels,
}) {
  switch (bytes) {
    case [113] || [81] || [3]: // q / Q / Ctrl+C
      return .quit;
    case [27, 91, 67]: // → next chord
      patch.patternIndex = (patch.patternIndex + 1) % chordPatterns.length;
      return .rebuild;
    case [27, 91, 68]: // ← prev chord
      patch.patternIndex =
          (patch.patternIndex - 1 + chordPatterns.length) %
          chordPatterns.length;
      return .rebuild;
    case [final n] when n >= 49 && n <= 56: // 1-8 chord quick pick
      final idx = n - 49;
      if (idx < chordPatterns.length) {
        patch.patternIndex = idx;
        return .rebuild;
      }
      return .none;
    case [27, 91, 65]: // ↑ octave +1
      patch.octaveShift = (patch.octaveShift + 1).clamp(-2, 2);
      return .rebuild;
    case [27, 91, 66]: // ↓ octave -1
      patch.octaveShift = (patch.octaveShift - 1).clamp(-2, 2);
      return .rebuild;
    case [114]: // r: decay +0.2s
      patch.decaySeconds = (patch.decaySeconds + 0.2).clamp(0.4, 6.0);
      return .rebuild;
    case [102]: // f: decay -0.2s
      patch.decaySeconds = (patch.decaySeconds - 0.2).clamp(0.4, 6.0);
      return .rebuild;
    case [109] || [77]: // m / M: cycle onset mode
      patch.onsetMode = OnsetMode
          .values[(patch.onsetMode.index + 1) % OnsetMode.values.length];
      return .rebuild;
    case [61] || [43]: // = / +: onset threshold +0.1 (less sensitive)
      patch.onsetThreshold = (patch.onsetThreshold + 0.1).clamp(0.8, 5.0);
      return .rebuild;
    case [45] || [95]: // - / _: onset threshold -0.1 (more sensitive)
      patch.onsetThreshold = (patch.onsetThreshold - 0.1).clamp(0.8, 5.0);
      return .rebuild;
    case [100]: // d: dry guitar +5%
      patch.dryMix = (patch.dryMix + 0.05).clamp(0.0, 1.0);
      return .rebuild;
    case [99]: // c: dry guitar -5%
      patch.dryMix = (patch.dryMix - 0.05).clamp(0.0, 1.0);
      return .rebuild;
    case [105] || [73]: // i: cycle input channel
      if (inputChannels > 1) {
        patch.inputChannel = (patch.inputChannel + 1) % inputChannels;
        return .rebuild;
      }
      return .none;
    default:
      return .none;
  }
}
