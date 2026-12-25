import 'dart:async';
import 'dart:io' show exit, stderr, stdin, stdout;

import 'package:args/args.dart';
import 'package:hum/hum.dart';
import 'package:hum/io.dart';

import '../harness.dart' show AudioPlayerMode, resolvePlayer;

// You need SoX installed with `play` or ffmpeg installed with `ffplay` in path.

final availableScales = <Scale>[
  .minor(.parse('A3')),
  .dorian(.parse('A3')),
  .phrygian(.parse('A3')),
  .minorPentatonic(.parse('A3')),
  .blues(.parse('A3')),
  .harmonicMinor(.parse('A3')),
  .major(.parse('C4')),
  .majorPentatonic(.parse('C4')),
];

final parser = ArgParser()
  ..addOption(
    'output',
    abbr: 'o',
    allowed: ['auto', 'sox', 'ffplay'],
    defaultsTo: 'auto',
    help: 'Audio output backend (auto prefers sox, falls back to ffplay)',
  )
  ..addFlag(
    'help',
    abbr: 'h',
    negatable: false,
    help: 'Show help message',
  );

void main(List<String> args) async {
  final results = parser.parse(args);

  if (results['help'] == true) {
    stdout.writeln('Interactive Arpeggiator');
    stdout.writeln(parser.usage);
    exit(0);
  }

  final sr = 44100, vs = 64;
  final playerMode = AudioPlayerMode.values.byName(results.option('output')!);
  final PipedAudioOutput output;
  try {
    output = await resolvePlayer(
      mode: playerMode,
      numChannels: 2,
      vectorSize: vs,
      sampleRate: sr,
    );
  } on StateError catch (e) {
    stderr.writeln(e.message);
    exit(1);
  }
  final player = output.executable == 'play' ? 'sox' : output.executable;

  final context = ProcessContext(sampleRate: sr, vectorSize: vs);
  final host = await IsolateAudioHost.spawn(context: context);
  int currentScaleIndex = 0;
  bool showSpectrum = true;
  final synth = Synth(
    scale: availableScales[currentScaleIndex].take(10),
    activeSteps: {for (int i = 0; i < 10; i++) i: true},
  );

  final spectrumBallistics = SpectrumBallistics(
    config: const SpectrumBallisticsConfig(
      bandCount: 40,
      minFrequency: 40.0,
      maxFrequency: 16000.0,
      minDb: -66.0,
      maxDb: 0.0,
      tiltDbPerOctave: 3.0,
      attackSeconds: 0.015,
      releaseDbPerSec: 32.0,
      peakHoldSeconds: 0.8,
      peakHoldDecayDbPerSec: 24.0,
    ),
  );
  StreamSubscription<SpectrumReading>? spectrumSub;
  double avgLoadPct = 0.0;
  double peakLoadPct = 0.0;
  double avgMicros = 0.0;
  double budgetMicros = 0.0;
  int totalOverruns = 0;
  bool hasStats = false;
  int lastStatsRenderMicros = 0;

  void updateGraph() {
    final graph = synth.buildGraph();
    host.setGraph(
      root: graph.root,
      taps: showSpectrum ? [graph.analyser] : const [],
    );

    if (showSpectrum) {
      if (spectrumSub == null) {
        final channel = graph.analyser.telemetry(host);
        spectrumSub = channel?.stream.listen(spectrumBallistics.ingest);
      }
    } else {
      unawaited(spectrumSub?.cancel());
      spectrumSub = null;
      spectrumBallistics.reset();
    }
  }

  updateGraph();

  await host.startPlayback(output: output);

  final oldLineMode = stdin.lineMode;
  final oldEchoMode = stdin.echoMode;
  stdin.lineMode = false;
  stdin.echoMode = false;
  stdout.write('\x1b[?1049h\x1b[?25l');

  final completer = Completer<void>();

  void render() {
    final buf = StringBuffer();
    buf.write('\x1b[H'); // Move cursor to top-left (1, 1)

    void line(String text) =>
        buf.writeln('$text\x1b[K'); // Clear line to the right

    line('♫♫♫♫♫ ARPEGGIATOR [$player]');
    if (hasStats) {
      line(
        '\x1b[2mDSP: avg ${avgLoadPct.toStringAsFixed(1)}%  '
        'peak ${peakLoadPct.toStringAsFixed(1)}%  '
        '(${avgMicros.toStringAsFixed(0)}/${budgetMicros.toStringAsFixed(0)} us)  '
        'overruns $totalOverruns\x1b[0m',
      );
    }
    line('');
    final scaleName =
        '${availableScales[currentScaleIndex].root.name} ${availableScales[currentScaleIndex].pattern.name}';
    line('${'(m)   Scale'.padRight(24)}$scaleName');
    line('${'(+/-) BPM'.padRight(24)}${synth.bpm.toStringAsFixed(0)}');
    line('${'(o/p) Step Mode'.padRight(24)}${synth.stepMode.name}');
    line('${'(←/→) Cutoff'.padRight(24)}${synth.cutoff.toStringAsFixed(0)} Hz');
    line('${'(↑/↓) Reso'.padRight(24)}${synth.reso.toStringAsFixed(2)}');
    line(
      '${'(,/.) Delay Feedback'.padRight(24)}${synth.delayFeedback.toStringAsFixed(2)}',
    );
    line(
      '${'(</>) Delay Mix'.padRight(24)}${synth.delayMix.toStringAsFixed(2)}',
    );
    line('${'(a/z) Sine'.padRight(24)}${_levelToBar(synth.sineLevel)}');
    line('${'(s/x) Square'.padRight(24)}${_levelToBar(synth.squareLevel)}');
    line('${'(d/c) Saw'.padRight(24)}${_levelToBar(synth.sawLevel)}');
    line(
      '${'(v)   Spectrum'.padRight(24)}${showSpectrum ? 'on' : 'off (omitted from taps)'}',
    );

    line('');
    line('Press number keys to toggle steps');
    line('Notes: [ ${_equalSpaceList([1, 2, 3, 4, 5, 6, 7, 8, 9, 0])} ]');
    line(
      'State: [ ${_equalSpaceList([
        for (int i = 0; i < synth.scale.length; i++) synth.isStepActive(i) ? synth.scale[i].name.padRight(2) : '..',
      ])} ]',
    );

    if (showSpectrum) {
      line('');
      for (final row in _renderSpectrum(spectrumBallistics, rows: 7)) {
        line(row);
      }
    }

    line('');
    line('Press [q] or [Ctrl+C] to quit');
    buf.write('\x1b[J'); // Clear any leftover rows below

    stdout.write(buf.toString());
  }

  void handleInput(List<int> codeUnits) {
    if (completer.isCompleted) return;
    switch (codeUnits) {
      case [113] || [81]: // q/Q: exit
        completer.complete();
        return;
      case [61]: // plus: tempo +5 (actually equals)
        synth.bpm = (synth.bpm + 5).clamp(10, 300);
      case [45]: // minus: tempo -5
        synth.bpm = (synth.bpm - 5).clamp(10, 300);
      case [111]: // o: step mode back
        synth.stepMode = StepMode
            .values[(synth.stepMode.index - 1) % StepMode.values.length];
      case [112]: // p: step mode forward
        synth.stepMode = StepMode
            .values[(synth.stepMode.index + 1) % StepMode.values.length];
      case [27, 91, 65]: // ↑: reso + 0.1
        synth.reso = (synth.reso + 0.1).clamp(0, 5);
      case [27, 91, 66]: // ↓: reso - 0.1
        synth.reso = (synth.reso - 0.1).clamp(0, 5);
      case [27, 91, 67]: // →: cutoff + 100
        synth.cutoff = (synth.cutoff + 100).clamp(100, 20000);
      case [27, 91, 68]: // ←: cutoff - 100
        synth.cutoff = (synth.cutoff - 100).clamp(100, 20000);
      case [final n] when n >= 49 && n <= 57: // 1-9: toggle first 9 notes
        synth.toggleStep(n - 49);
      case [48]: // 0: toggle last note (thank mr ascii)
        synth.toggleStep(9);
      case [97]: // a: sine level +0.05
        synth.sineLevel = (synth.sineLevel + 0.05).clamp(0, 1);
      case [122]: // z: sine level -0.05
        synth.sineLevel = (synth.sineLevel - 0.05).clamp(0, 1);
      case [115]: // s: square level +0.05
        synth.squareLevel = (synth.squareLevel + 0.05).clamp(0, 1);
      case [120]: // x: square level -0.05
        synth.squareLevel = (synth.squareLevel - 0.05).clamp(0, 1);
      case [100]: // d: saw level +0.05
        synth.sawLevel = (synth.sawLevel + 0.05).clamp(0, 1);
      case [99]: // c: saw level -0.05
        synth.sawLevel = (synth.sawLevel - 0.05).clamp(0, 1);
      case [44]: // ,: delay feedback -0.05
        synth.delayFeedback = (synth.delayFeedback - 0.05).clamp(0, 1);
      case [46]: // .: delay feedback +0.05
        synth.delayFeedback = (synth.delayFeedback + 0.05).clamp(0, 1);
      case [60]: // <: delay mix: -0.05
        synth.delayMix = (synth.delayMix - 0.05).clamp(0, 1);
      case [62]: // >: delay mix: +0.05
        synth.delayMix = (synth.delayMix + 0.05).clamp(0, 1);
      case [109]: // m: cycle scale mode
        currentScaleIndex = (currentScaleIndex + 1) % availableScales.length;
        synth.scale = availableScales[currentScaleIndex].take(10);
      case [118] || [86]: // v/V: toggle spectrum analyser tap
        showSpectrum = !showSpectrum;
    }

    updateGraph();
    render();
  }

  final frameWatch = Stopwatch()..start();
  int lastFrameMicros = 0;

  final statsSub = host.stats.listen((s) {
    if (!hasStats) {
      avgLoadPct = s.avgPercent;
      peakLoadPct = s.peakPercent;
      avgMicros = s.avgBlockMicros;
      hasStats = true;
    } else {
      avgLoadPct += (s.avgPercent - avgLoadPct) * 0.2;
      peakLoadPct = s.peakPercent > peakLoadPct
          ? s.peakPercent
          : peakLoadPct * 0.92;
      avgMicros += (s.avgBlockMicros - avgMicros) * 0.2;
    }
    budgetMicros = s.budgetMicros;
    totalOverruns += s.overruns;
  });

  final renderTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
    if (completer.isCompleted) return;
    final now = frameWatch.elapsedMicroseconds;
    final dt = (now - lastFrameMicros) / 1000000.0;
    lastFrameMicros = now;

    bool shouldRender = false;
    if (showSpectrum && spectrumBallistics.tick(dt)) {
      shouldRender = true;
    }
    if (hasStats && now - lastStatsRenderMicros >= 200000) {
      lastStatsRenderMicros = now;
      shouldRender = true;
    }
    if (shouldRender) {
      render();
    }
  });

  render();
  final stdinSub = stdin.listen(handleInput);

  try {
    await completer.future;
  } finally {
    renderTimer.cancel();
    await statsSub.cancel();
    await spectrumSub?.cancel();
    stdin.lineMode = oldLineMode;
    stdin.echoMode = oldEchoMode;
    await stdinSub.cancel();
    await host.stopPlayback();
    await host.dispose();
    stdout.write('\x1b[?25h\x1b[?1049l\nBye bye!\n');
    exit(0);
  }
}

class Synth({
  required var List<Note> scale,
  required var Map<int, bool> activeSteps,
  var double bpm = 120,
  var double cutoff = 2000,
  var double reso = 2.5,
  var double sineLevel = 0.5,
  var double squareLevel = 0.2,
  var double sawLevel = 0.3,
  var double delayFeedback = 0.4,
  var double delayMix = 0.1,
  var StepMode stepMode = .forward,
}) {
  bool isStepActive(int index) => activeSteps[index] ?? false;

  void toggleStep(int index) {
    final currentlyActive = activeSteps[index] ?? false;
    if (currentlyActive) {
      final activeCount = activeSteps.values.where((v) => v).length;
      if (activeCount <= 1) return; // Prevent disabling all notes
      activeSteps[index] = false;
    } else {
      activeSteps[index] = true;
    }
  }

  List<Note> get activeNotes => [
    for (int i = 0; i < scale.length; i++)
      if (activeSteps[i] ?? false) scale[i],
  ];

  ({TerminalNode root, SpectrumAnalyser analyser}) buildGraph() {
    final notes = activeNotes;
    final tempo = Tempo(bpm);
    final clock = Clock(
      frequency: .value(1 / tempo.sixteenth),
      pulseWidth: const .value(0.5),
    );

    final seq = StepSequencer.fromList(
      clock: clock.trigger,
      steps: [
        for (final n in notes) n.hz,
      ],
      mode: stepMode,
    );

    final pitch = seq; //.slew(0.015, notes.first.hz);

    final sine = SineOscillator(
      frequency: .signal(pitch.outlet),
    ).outlet.mult(sineLevel);

    final square = SquareOscillator(
      frequency: .signal(pitch.outlet),
    ).outlet.mult(squareLevel);

    final saw = SawtoothOscillator(
      frequency: .signal(pitch.outlet),
    ).outlet.mult(sawLevel);

    final summed = sine.outlet + square.outlet + saw.outlet;
    final clamped = summed.clip(1);

    final env = Adsr(
      gate: clock.gate,
      attack: const .value(0.005),
      decay: .value(tempo.sixteenth * 0.9),
      sustain: const .value(0.1),
      release: const .value(0.02),
      curve: .exponential,
    );

    final filter = SvfFilter(
      input: clamped,
      cutoff: .value(cutoff),
      resonance: .value(reso),
    );

    final voiced = Mult.mono(
      value: .signal(env.outlet),
      input: filter.lowpass,
    );

    final delay = Delay.mono(
      input: voiced.outlet,
      time: .value(tempo.dottedSixteenth),
      feedback: .value(delayFeedback),
      mix: .value(delayMix),
    );

    final reverb = Freeverb.mono(input: delay.outlet);
    final analyser = SpectrumAnalyser.stereo(
      left: reverb.left,
      right: reverb.right,
      fftSize: 2048,
      hopSize: 512,
    );

    return (root: Out(channels: reverb.outlets), analyser: analyser);
  }
}

const _blocks = [' ', '▁', '▂', '▃', '▄', '▅', '▆', '▇', '█'];

List<String> _renderSpectrum(SpectrumBallistics ballistics, {int rows = 7}) {
  final levels = ballistics.levels;
  final peaks = ballistics.peakHold;
  final count = ballistics.bandCount;
  final lines = <String>[];

  for (int row = rows - 1; row >= 0; row--) {
    final rowBuf = StringBuffer('  ');
    final color = switch (row) {
      final r when r >= rows - 1 => '\x1b[31m', // red top
      final r when r >= rows - 2 => '\x1b[33m', // yellow upper
      _ => '\x1b[36m', // cyan body
    };
    rowBuf.write(color);

    for (int b = 0; b < count; b++) {
      final levelRows = levels[b] * rows;
      final peakRow = (peaks[b] * rows).floor();
      if (levelRows >= row + 1) {
        rowBuf.write('█');
      } else if (levelRows > row) {
        final frac = ((levelRows - row) * 8).round().clamp(1, 8);
        rowBuf.write(_blocks[frac]);
      } else if (peaks[b] > 0.0 && peakRow.clamp(0, rows - 1) == row) {
        rowBuf.write('\x1b[97m▁$color');
      } else {
        rowBuf.write(' ');
      }
    }
    rowBuf.write('\x1b[0m');
    lines.add(rowBuf.toString());
  }

  // Frequency axis ticks matching the 40..16kHz log span.
  final axis = StringBuffer('  ');
  const labels = [
    (0, '40Hz'),
    (10, '180'),
    (20, '800'),
    (30, '3.6k'),
    (36, '16k'),
  ];
  int col = 0;
  for (final (pos, text) in labels) {
    if (pos > col) {
      axis.write(' ' * (pos - col));
      col = pos;
    }
    axis.write(text);
    col += text.length;
  }
  lines.add('\x1b[2m$axis\x1b[0m');
  return lines;
}

String _levelToBar(double level) => [
  ...List.filled((level * 100) ~/ 5, '█'),
].join();

String _equalSpaceList(Iterable items, [int spacing = 4]) => [
  for (final x in items) '$x'.padRight(spacing),
].join();
