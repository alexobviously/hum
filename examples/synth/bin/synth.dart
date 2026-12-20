import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, IOSink, Platform, exit, stderr, stdout;

import 'package:args/args.dart';
import 'package:hum/hum.dart';
import 'package:hum/io.dart';
import 'package:hum_cpal/hum_cpal.dart';
import 'package:hum_midi/hum_midi.dart';
import 'package:synth/src/ansi.dart';
import 'package:synth/src/midi_picker.dart';
import 'package:synth/src/presets.dart';
import 'package:synth/src/synth_graph.dart';
import 'package:synth/src/synth_params.dart';
import 'package:synth/src/terminal.dart';

enum _UiMode { play, bindings, presets }

ArgParser _buildParser() => ArgParser()
  ..addOption(
    'voices',
    abbr: 'v',
    defaultsTo: '6',
    help: 'Number of synth voices (1 = mono legato, >1 = polyphonic).',
  )
  ..addOption(
    'buffer',
    abbr: 'b',
    defaultsTo: '512',
    help: 'CPAL ring-buffer size in frames (lower = less latency).',
  )
  ..addFlag(
    'log',
    abbr: 'l',
    negatable: false,
    help: 'Log DSP stats and MIDI events to examples/synth/temp/log.txt.',
  )
  ..addFlag(
    'help',
    abbr: 'h',
    negatable: false,
    help: 'Show this help message.',
  );

Directory _tempDir() {
  // Store under examples/synth/temp/ regardless of CWD.
  final scriptDir = File.fromUri(Platform.script).parent;
  final synthRoot = scriptDir.uri.pathSegments.contains('bin')
      ? scriptDir.parent
      : scriptDir;
  return Directory('${synthRoot.path}/temp');
}

File _tempFile(String filename) => File('${_tempDir().path}/$filename');

Future<void> main(List<String> args) async {
  final parser = _buildParser();
  final ArgResults results;
  try {
    results = parser.parse(args);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    stderr.writeln(parser.usage);
    exit(64);
  }

  if (results.flag('help')) {
    stdout.writeln('Hum Interactive MIDI Synth (CPAL + MIDI + MIDI Learn)');
    stdout.writeln(parser.usage);
    exit(0);
  }

  final voiceCount = (int.tryParse(results.option('voices') ?? '') ?? 6).clamp(
    1,
    16,
  );
  final bufferFrames = int.tryParse(results.option('buffer') ?? '') ?? 512;
  final enableLog = results.flag('log');

  final midiInputs = await HumMidi.listInputs();
  if (midiInputs.isEmpty) {
    stdout.writeln(
      'No MIDI input devices found. Connect a MIDI controller and try again.',
    );
    exit(0);
  }

  final cpalSnapshot = CpalHostSnapshot.probe();
  final defaultOut = cpalSnapshot.defaultOutputDevice;
  final sampleRate = defaultOut?.defaultOutput?.sampleRate ?? 48000;
  final outName = defaultOut?.name ?? 'Default Output';

  final state = SynthState();
  final bindingsFile = _tempFile('bindings.json');
  final patchFile = _tempFile('patch.json');
  final presetStore = PresetStore(Directory('${_tempDir().path}/presets'));
  final bindings = MidiBindings()..loadFromFile(bindingsFile, state);
  final savedWavetableName = state.loadFromFile(patchFile);

  final terminal = TerminalSession.enter();

  MidiInputConnection? midiConn;
  IsolateAudioHost? host;
  StreamSubscription<MidiInputEvent>? midiSub;
  StreamSubscription<List<int>>? keySub;
  StreamSubscription<MeterReading>? meterSub;
  StreamSubscription<EngineStats>? statsSub;
  IOSink? logSink;

  if (enableLog) {
    final logFile = _tempFile('log.txt');
    logFile.parent.createSync(recursive: true);
    logSink = logFile.openWrite();
    logSink.writeln(
      '# hum synth log started ${DateTime.now().toIso8601String()} '
      '(voices=$voiceCount, buffer=$bufferFrames, sr=$sampleRate)',
    );
  }

  void writeLog(String category, String message) {
    if (logSink == null) return;
    final ts = DateTime.now().toIso8601String();
    logSink.writeln('$ts [$category] $message');
  }

  try {
    final selectedPort = await pickMidiInput(
      midiInputs,
      input: terminal.input,
    );
    if (selectedPort == null) return;

    const vectorSize = 64;
    host = await IsolateAudioHost.spawn(
      context: ProcessContext(sampleRate: sampleRate, vectorSize: vectorSize),
      telemetryInterval: const Duration(milliseconds: 33),
    );

    final wavetables = <(String name, WavetableHandle handle)>[
      ('Basic Shapes', host.loadWavetable(Wavetable.basicShapes())),
      ('Formants', host.loadWavetable(Wavetable.formants())),
      ('Organ', host.loadWavetable(Wavetable.organ())),
    ];
    int wavetableIdx = savedWavetableName != null
        ? wavetables.indexWhere((w) => w.$1 == savedWavetableName)
        : 0;
    if (wavetableIdx < 0) wavetableIdx = 0;

    final patch = SynthPatch(
      state: state,
      wavetable: wavetables[wavetableIdx].$2,
      voiceCount: voiceCount,
    );
    final diagnostics = host.setGraph(root: patch.buildGraph());
    if (diagnostics.isNotEmpty) {
      await terminal.dispose();
      for (final d in diagnostics) {
        stderr.writeln(d);
      }
      exit(1);
    }

    final midiChannel = patch.voices.events(host)!;
    final meterChannel = host.telemetryOf(patch.meter);
    midiConn = await HumMidi.openInput(selectedPort);

    await host.startPlayback(
      output: CpalAudioOutput(
        numChannels: 2,
        vectorSize: vectorSize,
        bufferFrames: bufferFrames < vectorSize ? vectorSize : bufferFrames,
      ),
    );

    Timer? saveTimer;
    void savePatchNow() {
      saveTimer?.cancel();
      saveTimer = null;
      state.saveToFile(patchFile, wavetableName: wavetables[wavetableIdx].$1);
    }

    void schedulePatchSave() {
      saveTimer?.cancel();
      saveTimer = Timer(const Duration(milliseconds: 250), savePatchNow);
    }

    void updateGraph() {
      writeLog('GRAPH', 'setGraph (wavetable=${wavetables[wavetableIdx].$1})');
      host!.setGraph(root: patch.buildGraph());
      schedulePatchSave();
    }

    var mode = _UiMode.play;
    int selectedParamIdx = 0;
    List<SynthPreset> presets = presetStore.listAll();
    int selectedPresetIdx = 0;
    bool isNamingPreset = false;
    String presetNameBuffer = '';
    String? activePresetName;
    String? statusBanner;
    const maxLogLines = 12;
    final logLines = <String>[];
    final heldNotes = <int>{};
    final sustainedNotes = <int>{};
    bool sustainDown = false;
    MeterReading? latestMeter;
    final dspSmoother = _DspDisplaySmoother();

    void renderPlay(StringBuffer buf) {
      void line(String text) => buf.writeln('$text$ansiClearToEndOfLine');

      final voiceLabel = voiceCount <= 1
          ? 'Mono Legato'
          : '$voiceCount-Voice Poly';
      final patchTag = activePresetName != null
          ? '  $ansiGray($activePresetName)$ansiReset'
          : '';
      line(
        ' $ansiBold$ansiCyan♫ HUM SYNTH$ansiReset  $ansiGray─  $voiceLabel  '
        '$ansiMagenta[${wavetables[wavetableIdx].$1}]$ansiReset$patchTag  '
        '$ansiGreen[PLAY]$ansiReset',
      );
      line(' ${'─' * 68}');
      line(' ${ansiGray}MIDI In:$ansiReset  ${selectedPort.name}');
      line(
        ' ${ansiGray}Audio:$ansiReset    $outName '
        '$ansiGray($sampleRate Hz · $bufferFrames frames · ${cpalSnapshot.hostName})$ansiReset',
      );
      line(' ${ansiGray}Output:$ansiReset   ${_meterBar(latestMeter)}');
      line(' ${ansiGray}DSP:$ansiReset      ${_formatDspStats(dspSmoother)}');
      line(
        ' ${ansiGray}Notes:$ansiReset    '
        '${_formatActiveNotes(heldNotes, sustainedNotes, sustainDown)}',
      );
      line(' ${'─' * 68}');

      // Bound controls summary
      final boundCount = bindings.entries.length;
      line(
        ' ${ansiDim}Bound Controls ($boundCount)$ansiReset'
        '${statusBanner != null ? '   $ansiYellow$statusBanner$ansiReset' : ''}',
      );
      if (boundCount == 0) {
        line(
          '   $ansiGray(none yet — press [m] to bind dials & sliders)$ansiReset',
        );
      } else {
        for (final p in state.all) {
          final cc = bindings.ccForParam(p.id);
          if (cc == null) continue;
          final ccTag = 'CC ${cc.toString().padLeft(3)}';
          line(
            '   $ansiGreen[$ccTag]$ansiReset  ${p.label.padRight(18)} '
            '${_paramBar(p.normalized)}  ${p.formatted}',
          );
        }
      }

      line(' ${'─' * 68}');
      line(' ${ansiDim}MIDI Log$ansiReset');
      if (logLines.isEmpty) {
        line('   $ansiGray(play a note or move a dial/slider...)$ansiReset');
      } else {
        for (final entry in logLines) {
          line('   $entry');
        }
      }
      for (int i = logLines.length; i < maxLogLines; i++) {
        line('');
      }

      line(' ${'─' * 68}');
      line(
        ' $ansiGray[m] Bindings   [p] Presets   [w] Wavetable   [q] or [Ctrl+C] Quit$ansiReset',
      );
    }

    void renderBindings(StringBuffer buf) {
      void line(String text) => buf.writeln('$text$ansiClearToEndOfLine');

      line(
        ' $ansiBold$ansiCyan♫ HUM SYNTH$ansiReset  $ansiGray─  Control Bindings  '
        '$ansiYellow$ansiBold[MIDI LEARN]$ansiReset',
      );
      line(' ${'─' * 68}');
      line(
        ' ${ansiGray}Scroll to a param and touch any dial/slider to bind it.$ansiReset'
        '${statusBanner != null ? '  $ansiYellow$statusBanner$ansiReset' : ''}',
      );
      line(' ${'─' * 68}');

      String? lastGroup;
      for (int i = 0; i < state.all.length; i++) {
        final p = state.all[i];
        if (p.group != lastGroup) {
          lastGroup = p.group;
          line(' $ansiDim${p.group}$ansiReset');
        }
        final isSel = i == selectedParamIdx;
        final cc = bindings.ccForParam(p.id);
        final ccBadge = cc != null
            ? '$ansiGreen[CC ${cc.toString().padLeft(3)}]$ansiReset'
            : '$ansiGray[  --  ]$ansiReset';
        final bar = _paramBar(p.normalized);
        final val = p.formatted.padLeft(8);

        if (isSel) {
          line(
            ' $ansiCyan$ansiBold▸ ${p.label.padRight(18)}$ansiReset '
            '$bar $ansiBold$val$ansiReset  $ccBadge',
          );
        } else {
          line(
            '   ${p.label.padRight(18)} $bar $ansiGray$val$ansiReset  $ccBadge',
          );
        }
      }

      line(' ${'─' * 68}');
      line(
        ' $ansiGray[↑/↓] Move   [←/→] Adjust   [Touch CC] Bind   '
        '[x] Unbind   [r] Reset   [m/Esc] Done$ansiReset',
      );
    }

    void renderPresets(StringBuffer buf) {
      void line(String text) => buf.writeln('$text$ansiClearToEndOfLine');

      line(
        ' $ansiBold$ansiCyan♫ HUM SYNTH$ansiReset  $ansiGray─  Presets  '
        '$ansiMagenta$ansiBold[PATCHES]$ansiReset',
      );
      line(' ${'─' * 68}');
      if (isNamingPreset) {
        line(
          ' $ansiYellow$ansiBold Save preset name:$ansiReset $presetNameBuffer$ansiCyan▌$ansiReset',
        );
      } else {
        line(
          ' ${ansiGray}Select a preset and press [Enter] to load, or [s] to save current.$ansiReset'
          '${statusBanner != null ? '  $ansiYellow$statusBanner$ansiReset' : ''}',
        );
      }
      line(' ${'─' * 68}');

      for (int i = 0; i < presets.length; i++) {
        final p = presets[i];
        final isSel = i == selectedPresetIdx;
        final isActive = p.name == activePresetName;
        final badge = p.isFactory
            ? '$ansiGray[FACTORY]$ansiReset'
            : '$ansiGreen[ USER  ]$ansiReset';
        final wt = '$ansiMagenta${p.wavetable.padRight(13)}$ansiReset';
        final activeMark = isActive ? ' $ansiGreen●$ansiReset' : '';

        if (isSel) {
          line(
            ' $ansiCyan$ansiBold▸ ${p.name.padRight(24)}$ansiReset '
            '$wt $badge$activeMark',
          );
        } else {
          line(
            '   ${p.name.padRight(24)} $wt $badge$activeMark',
          );
        }
      }

      line('');
      line(' ${'─' * 68}');
      if (isNamingPreset) {
        line(' $ansiGray[Enter] Save   [Esc] Cancel$ansiReset');
      } else {
        line(
          ' $ansiGray[↑/↓] Move   [Enter] Load   [s] Save Current   '
          '[d] Delete   [p/Esc] Done$ansiReset',
        );
      }
    }

    void render() {
      final buf = StringBuffer()..write(ansiCursorHome);
      switch (mode) {
        case .play:
          renderPlay(buf);
        case .bindings:
          renderBindings(buf);
        case .presets:
          renderPresets(buf);
      }
      buf.write(ansiClearToEndOfScreen);
      stdout.write(buf.toString());
    }

    render();

    meterSub = meterChannel?.stream.listen((reading) {
      latestMeter = reading;
      if (mode == .play) render();
    });

    statsSub = host.stats.listen((s) {
      dspSmoother.add(s);
      if (logSink != null) {
        final flag = s.overruns > 0
            ? ' OVERRUN(${s.overruns})'
            : s.peakPercent >= 55.0
            ? ' SPIKE'
            : '';
        writeLog(
          'DSP',
          'avg=${s.avgPercent.toStringAsFixed(1)}% '
              'peak=${s.peakPercent.toStringAsFixed(1)}% '
              'avgUs=${s.avgBlockMicros.toStringAsFixed(1)} '
              'peakUs=${s.peakBlockMicros.toStringAsFixed(1)} '
              'budgetUs=${s.budgetMicros.toStringAsFixed(1)} '
              'blocks=${s.blockCount}$flag',
        );
      }
    });

    midiSub = midiConn.events.listen((event) {
      final msg = event.message;
      if (msg != null) {
        writeLog('MIDI', 'ts=${event.timestampMicros}us $msg');
        midiChannel.send(msg);

        if (msg case NoteOn(:final note, :final velocity)) {
          if (velocity == 0) {
            heldNotes.remove(note);
            if (sustainDown) sustainedNotes.add(note);
          } else {
            heldNotes.add(note);
            sustainedNotes.remove(note);
          }
        } else if (msg case NoteOff(:final note)) {
          heldNotes.remove(note);
          if (sustainDown) sustainedNotes.add(note);
        } else if (msg case ControlChange(
          :final controller,
          :final value,
          :final valueNorm,
        )) {
          if (controller == ControlChange.sustain) {
            sustainDown = value >= 64;
            if (!sustainDown) sustainedNotes.clear();
          } else if (controller == ControlChange.allNotesOff ||
              controller == ControlChange.allSoundOff) {
            heldNotes.clear();
            sustainedNotes.clear();
            sustainDown = false;
          }

          if (mode == .bindings) {
            final target = state.all[selectedParamIdx];
            if (bindings.paramIdForCc(controller) != target.id) {
              bindings.bind(controller, target.id);
              bindings.saveToFile(bindingsFile);
              statusBanner = 'Bound CC $controller → ${target.label}';
            }
            target.setNormalized(valueNorm);
            updateGraph();
          } else {
            final paramId = bindings.paramIdForCc(controller);
            if (paramId != null) {
              final param = state.byId(paramId);
              if (param != null) {
                param.setNormalized(valueNorm);
                updateGraph();
              }
            }
          }
        }

        logLines.add(
          '$ansiGray[${event.timestampMicros} us]$ansiReset $msg',
        );
      } else {
        logLines.add(
          '$ansiGray[${event.timestampMicros} us]$ansiReset raw: ${event.rawBytes}',
        );
      }
      if (logLines.length > maxLogLines) {
        logLines.removeAt(0);
      }
      render();
    });

    final done = Completer<void>();
    keySub = terminal.input.listen((bytes) {
      if (done.isCompleted) return;
      final text = utf8.decode(bytes, allowMalformed: true);

      if (text == '\x03') {
        done.complete();
        return;
      }

      if (mode == .play) {
        if (text == 'q' || text == 'Q' || text == '\x1b') {
          done.complete();
          return;
        }
        if (text == 'm' || text == 'M' || text == '\t') {
          mode = .bindings;
          statusBanner = null;
          render();
          return;
        }
        if (text == 'p' || text == 'P') {
          presets = presetStore.listAll();
          selectedPresetIdx = selectedPresetIdx.clamp(0, presets.length - 1);
          isNamingPreset = false;
          mode = .presets;
          statusBanner = null;
          render();
          return;
        }
        if (text == 'w' || text == 'W') {
          wavetableIdx = (wavetableIdx + 1) % wavetables.length;
          patch.wavetable = wavetables[wavetableIdx].$2;
          activePresetName = null;
          statusBanner = 'Wavetable: ${wavetables[wavetableIdx].$1}';
          updateGraph();
          render();
          return;
        }
      } else if (mode == .presets) {
        if (isNamingPreset) {
          if (text == '\x1b') {
            isNamingPreset = false;
            presetNameBuffer = '';
            render();
            return;
          }
          if (text == '\r' || text == '\n') {
            final trimmed = presetNameBuffer.trim();
            if (trimmed.isNotEmpty) {
              final saved = presetStore.save(
                trimmed,
                state,
                wavetables[wavetableIdx].$1,
              );
              presets = presetStore.listAll();
              final idx = presets.indexWhere((p) => p.name == saved.name);
              if (idx >= 0) selectedPresetIdx = idx;
              activePresetName = saved.name;
              statusBanner = 'Saved "${saved.name}"';
            }
            isNamingPreset = false;
            presetNameBuffer = '';
            render();
            return;
          }
          if (text == '\x7f' || text == '\b') {
            if (presetNameBuffer.isNotEmpty) {
              presetNameBuffer = presetNameBuffer.substring(
                0,
                presetNameBuffer.length - 1,
              );
              render();
            }
            return;
          }
          // Accept printable ASCII characters for preset names.
          final printable = text.replaceAll(RegExp(r'[^\x20-\x7E]'), '');
          if (printable.isNotEmpty && presetNameBuffer.length < 24) {
            presetNameBuffer += printable;
            render();
          }
          return;
        }

        if (text == 'p' || text == 'P' || text == '\x1b') {
          mode = .play;
          statusBanner = null;
          render();
          return;
        }
        if (text == 'q' || text == 'Q') {
          done.complete();
          return;
        }
        if (text.contains('\x1b[A') || text == 'k' || text == 'K') {
          selectedPresetIdx =
              (selectedPresetIdx - 1 + presets.length) % presets.length;
          statusBanner = null;
          render();
          return;
        }
        if (text.contains('\x1b[B') || text == 'j' || text == 'J') {
          selectedPresetIdx = (selectedPresetIdx + 1) % presets.length;
          statusBanner = null;
          render();
          return;
        }
        if (text == '\r' || text == '\n') {
          final preset = presets[selectedPresetIdx];
          state.applyValues(preset.params);
          final wtIdx = wavetables.indexWhere((w) => w.$1 == preset.wavetable);
          if (wtIdx >= 0) {
            wavetableIdx = wtIdx;
            patch.wavetable = wavetables[wavetableIdx].$2;
          }
          activePresetName = preset.name;
          statusBanner = 'Loaded "${preset.name}"';
          updateGraph();
          render();
          return;
        }
        if (text == 's' || text == 'S') {
          isNamingPreset = true;
          presetNameBuffer = '';
          statusBanner = null;
          render();
          return;
        }
        if (text == 'd' || text == 'D' || text == 'x' || text == 'X') {
          final target = presets[selectedPresetIdx];
          if (target.isFactory) {
            statusBanner = 'Factory presets cannot be deleted';
          } else if (presetStore.delete(target)) {
            if (activePresetName == target.name) activePresetName = null;
            presets = presetStore.listAll();
            selectedPresetIdx = selectedPresetIdx.clamp(0, presets.length - 1);
            statusBanner = 'Deleted "${target.name}"';
          }
          render();
          return;
        }
      } else {
        // Bindings / MIDI Learn mode
        if (text == 'm' || text == 'M' || text == '\t' || text == '\x1b') {
          mode = .play;
          statusBanner = null;
          render();
          return;
        }
        if (text == 'q' || text == 'Q') {
          done.complete();
          return;
        }
        if (text.contains('\x1b[A') || text == 'k' || text == 'K') {
          selectedParamIdx =
              (selectedParamIdx - 1 + state.all.length) % state.all.length;
          statusBanner = null;
          render();
          return;
        }
        if (text.contains('\x1b[B') || text == 'j' || text == 'J') {
          selectedParamIdx = (selectedParamIdx + 1) % state.all.length;
          statusBanner = null;
          render();
          return;
        }
        if (text.contains('\x1b[C')) {
          state.all[selectedParamIdx].nudge(0.03);
          updateGraph();
          render();
          return;
        }
        if (text.contains('\x1b[D')) {
          state.all[selectedParamIdx].nudge(-0.03);
          updateGraph();
          render();
          return;
        }
        if (text == 'x' || text == 'X' || text == '\x7f' || text == '\b') {
          final target = state.all[selectedParamIdx];
          bindings.unbindParam(target.id);
          bindings.saveToFile(bindingsFile);
          statusBanner = 'Unbound ${target.label}';
          render();
          return;
        }
        if (text == 'r' || text == 'R') {
          final target = state.all[selectedParamIdx];
          target.reset();
          updateGraph();
          statusBanner = 'Reset ${target.label}';
          render();
          return;
        }
      }
    });

    await done.future;
    savePatchNow();
  } finally {
    await keySub?.cancel();
    await midiSub?.cancel();
    await meterSub?.cancel();
    await statsSub?.cancel();
    await midiConn?.close();
    if (host != null) {
      if (host.isPlaying) {
        await host.stopPlayback();
      }
      await host.dispose();
    }
    await logSink?.flush();
    await logSink?.close();
    await terminal.dispose();
  }
}

String _formatActiveNotes(
  Set<int> held,
  Set<int> sustained,
  bool sustainDown,
) {
  final all = <int>{...held, ...sustained}.toList()..sort();
  if (all.isEmpty) {
    return sustainDown
        ? '$ansiYellow[SUS]$ansiReset $ansiGray—$ansiReset'
        : '$ansiGray—$ansiReset';
  }
  final chips = [
    for (final n in all)
      held.contains(n)
          ? '$ansiCyan$ansiBold${midiToNote(n)}$ansiReset'
          : '$ansiYellow${midiToNote(n)}$ansiReset',
  ].join('  ');
  final chord = _identifyChord(all);
  final chordTag = chord != null
      ? '   $ansiMagenta$ansiBold[$chord]$ansiReset'
      : '';
  final susTag = sustainDown ? '  $ansiYellow[SUS]$ansiReset' : '';
  return '$chips$chordTag$susTag';
}

// TODO: promote to `Chord.identify(List<Note>)` in `package:hum` (`chord.dart`).
const List<String> _pcNames = [
  'C', 'C#', 'D', 'D#', 'E', 'F', //
  'F#', 'G', 'G#', 'A', 'A#', 'B',
];

const List<(String abbr, List<int> intervals)> _chordTemplates = [
  // Core ChordPattern shapes from package:hum
  ('', [0, 4, 7]),
  ('m', [0, 3, 7]),
  ('dim', [0, 3, 6]),
  ('aug', [0, 4, 8]),
  ('sus2', [0, 2, 7]),
  ('sus4', [0, 5, 7]),
  ('7', [0, 4, 7, 10]),
  ('maj7', [0, 4, 7, 11]),
  ('m7', [0, 3, 7, 10]),
  ('dim7', [0, 3, 6, 9]),
  ('m7b5', [0, 3, 6, 10]),
  ('maj9', [0, 2, 4, 7, 11]),
  // Common extras
  ('5', [0, 7]),
  ('6', [0, 4, 7, 9]),
  ('m6', [0, 3, 7, 9]),
  ('add9', [0, 2, 4, 7]),
  ('madd9', [0, 2, 3, 7]),
  ('9', [0, 2, 4, 7, 10]),
  ('m9', [0, 2, 3, 7, 10]),
  ('7sus4', [0, 5, 7, 10]),
];

String? _identifyChord(List<int> sortedMidiNotes) {
  if (sortedMidiNotes.length < 2) return null;

  final bassPc = ((sortedMidiNotes.first % 12) + 12) % 12;
  final pcs = <int>{
    for (final n in sortedMidiNotes) ((n % 12) + 12) % 12,
  };
  if (pcs.length < 2) return null;

  // Try bass pitch class first so root-position chords win ties (e.g. Am7 vs C6).
  final candidates = [
    bassPc,
    for (final pc in pcs)
      if (pc != bassPc) pc,
  ];

  for (final root in candidates) {
    final rel = [
      for (final pc in pcs) (pc - root + 12) % 12,
    ]..sort();

    for (final (abbr, intervals) in _chordTemplates) {
      if (rel.length != intervals.length) continue;
      bool match = true;
      for (int i = 0; i < rel.length; i++) {
        if (rel[i] != intervals[i]) {
          match = false;
          break;
        }
      }
      if (match) {
        final name = '${_pcNames[root]}$abbr';
        return root == bassPc ? name : '$name/${_pcNames[bassPc]}';
      }
    }
  }
  return null;
}

/// Smooths fast 30 Hz [EngineStats] updates into a readable UI readout:
/// EMA on average load + 1.5 s peak-hold on worst-case single-block load.
class _DspDisplaySmoother {
  double? _avgPercent;
  double? _avgMicros;
  double _budgetMicros = 0.0;
  double _heldPeakPercent = 0.0;
  DateTime _peakAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _totalOverruns = 0;

  static const double _alpha = 0.12;
  static const Duration _peakHold = Duration(milliseconds: 1500);

  bool get hasData => _avgPercent != null;
  double get avgPercent => _avgPercent ?? 0.0;
  double get avgMicros => _avgMicros ?? 0.0;
  double get budgetMicros => _budgetMicros;
  double get heldPeakPercent => _heldPeakPercent;
  int get totalOverruns => _totalOverruns;

  void add(EngineStats s) {
    _budgetMicros = s.budgetMicros;
    _totalOverruns += s.overruns;
    if (_avgPercent == null) {
      _avgPercent = s.avgPercent;
      _avgMicros = s.avgBlockMicros;
    } else {
      _avgPercent = _avgPercent! + _alpha * (s.avgPercent - _avgPercent!);
      _avgMicros = _avgMicros! + _alpha * (s.avgBlockMicros - _avgMicros!);
    }

    final now = DateTime.now();
    if (s.peakPercent >= _heldPeakPercent ||
        now.difference(_peakAt) > _peakHold) {
      _heldPeakPercent = s.peakPercent;
      _peakAt = now;
    }
  }
}

String _formatDspStats(_DspDisplaySmoother dsp) {
  if (!dsp.hasData) return '$ansiGray--$ansiReset';
  final avg = dsp.avgPercent;
  final peak = dsp.heldPeakPercent;
  final colour = peak >= 85.0
      ? ansiRed
      : peak >= 55.0
      ? ansiYellow
      : ansiGreen;
  final overrunTag = dsp.totalOverruns > 0
      ? '  $ansiRed$ansiBold(${dsp.totalOverruns} overruns)$ansiReset'
      : '';
  return '$colour${avg.toStringAsFixed(1)}%$ansiReset '
      '$ansiGray(peak ${peak.toStringAsFixed(1)}% · '
      '${dsp.avgMicros.toStringAsFixed(0)}/${dsp.budgetMicros.toStringAsFixed(0)} µs)$ansiReset'
      '$overrunTag';
}

String _paramBar(double normalized) {
  const width = 16;
  final filled = (normalized.clamp(0.0, 1.0) * width).round();
  final buf = StringBuffer();
  for (int i = 0; i < width; i++) {
    if (i < filled) {
      buf.write('$ansiCyan█$ansiReset');
    } else {
      buf.write('$ansiGray·$ansiReset');
    }
  }
  return buf.toString();
}

String _meterBar(MeterReading? reading) {
  const width = 28;
  const minDb = -48.0;
  final db = reading?.peakDb ?? -120.0;
  final norm = ((db - minDb) / -minDb).clamp(0.0, 1.0);
  final filled = (norm * width).round();
  final bar = StringBuffer();
  for (int i = 0; i < width; i++) {
    if (i < filled) {
      final frac = i / width;
      final colour = frac > 0.88
          ? ansiRed
          : frac > 0.70
          ? ansiYellow
          : ansiGreen;
      bar.write('$colour█$ansiReset');
    } else {
      bar.write('$ansiGray·$ansiReset');
    }
  }
  final label = db <= -60.0
      ? '  -∞ dB'
      : '${db.toStringAsFixed(1).padLeft(5)} dB';
  return '$bar $ansiGray$label$ansiReset';
}
