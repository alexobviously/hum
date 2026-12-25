import 'package:hum/hum.dart';

import 'guitar_synth_patch.dart';

/// Renders the live guitar chord synth TUI frame as an ANSI string.
String renderGuitarSynth({
  required GuitarSynthPatch patch,
  required String inputDeviceName,
  required String outputDeviceName,
  required int sampleRate,
  required int inputChannels,
  required PitchReading? lastPitch,
  required OnsetReading? lastOnset,
  required DateTime? lastOnsetAt,
  required VoiceBankReading? lastVoices,
  required MeterReading? lastMeter,
  required EngineStats? lastStats,
}) {
  final buf = StringBuffer();
  buf.write('\x1b[H');
  void line(String text) => buf.writeln('$text\x1b[K');

  final pattern = patch.pattern;
  final statsStr = lastStats != null
      ? 'DSP ${lastStats.avgPercent.toStringAsFixed(1)}% '
            '(peak ${lastStats.peakPercent.toStringAsFixed(1)}%)'
      : '';
  line(
    '  \x1b[1m\x1b[36m♫ GUITAR CHORD SYNTH\x1b[0m  \x1b[2m$statsStr\x1b[0m',
  );
  line(
    '  \x1b[2mIn: $inputDeviceName (ch ${patch.inputChannel + 1}/$inputChannels)  '
    'Out: $outputDeviceName @ $sampleRate Hz\x1b[0m',
  );
  line('');

  final rootNote = lastPitch?.note;
  final activeChordName = rootNote != null
      ? Chord(
          rootNote.transpose(patch.octaveShift * 12),
          pattern,
        ).name
      : '--';
  final flashing =
      lastOnsetAt != null &&
      DateTime.now().difference(lastOnsetAt) <
          const Duration(milliseconds: 140);
  final onsetDot = flashing ? '\x1b[1m\x1b[32m●\x1b[0m' : '\x1b[2m○\x1b[0m';

  line(
    '  Root:        ${rootNote?.name ?? '--'} '
    '${lastPitch != null ? '(${lastPitch.frequency.toStringAsFixed(1)} Hz)' : ''}',
  );
  line('  Chord:       \x1b[1m$activeChordName\x1b[0m  $onsetDot');
  final soundingVoices =
      (lastVoices?.activeVoices ?? 0) + (lastVoices?.releasingVoices ?? 0);
  line(
    '  Voices:      $soundingVoices / ${GuitarSynthPatch.maxVoices}  '
    '\x1b[2m(onsets: ${lastOnset?.count ?? 0})\x1b[0m',
  );
  line('');
  line(
    '  ${'(←/→, 1-8) Voicing'.padRight(24)}${pattern.name} (${pattern.intervals})',
  );
  line(
    '  ${'(↑/↓)      Octave'.padRight(24)}${patch.octaveShift >= 0 ? '+${patch.octaveShift}' : '${patch.octaveShift}'}',
  );
  line(
    '  ${'(r/f)      Decay'.padRight(24)}${patch.decaySeconds.toStringAsFixed(1)} s',
  );
  line(
    '  ${'(m)        Onset Mode'.padRight(24)}${patch.onsetMode.name}',
  );
  line(
    '  ${'(+/-)      Onset Thr'.padRight(24)}${patch.onsetThreshold.toStringAsFixed(2)}',
  );
  line(
    '  ${'(d/c)      Dry Guitar'.padRight(24)}${(patch.dryMix * 100).round()}%',
  );
  if (inputChannels > 1) {
    line(
      '  ${'(i)        Input Ch'.padRight(24)}${patch.inputChannel + 1} / $inputChannels',
    );
  }
  line('');

  final db = lastMeter?.peakDb ?? -60.0;
  final norm = ((db + 60.0) / 60.0).clamp(0.0, 1.0);
  final barLen = (norm * 30).round();
  line(
    '  Output:      [${'█' * barLen}${'·' * (30 - barLen)}] '
    '${db.toStringAsFixed(1)} dB',
  );
  buf.write('\x1b[J');

  return buf.toString();
}
