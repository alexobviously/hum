import 'dart:async';
import 'dart:io' show exit, stderr, stdin, stdout;

import 'package:args/args.dart';
import 'package:hum/hum.dart';
import 'package:hum/io.dart';

import '../harness.dart' show AudioPlayerMode, resolvePlayer;

// You need SoX (`play`) or ffmpeg (`ffplay`) installed in PATH.
// Run from `packages/hum`:
//   dart run example/interactive/transport.dart

const _meters = <TimeSignature>[(4, 4), (3, 4), (7, 8)];

final _parser = ArgParser()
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

/// Builds a transport-locked groove (drums + acid bass + metronome) driven
/// entirely by [TransportClock] and [Metronome].
AudioNode _buildGraph({required double clickGain}) {
  final clock = TransportClock(pulsesPerBeat: 4.0); // 16th-note subdivisions
  // Reset patterns on seek/loop wrap AND on every bar downbeat so odd meters
  // (like 3/4 or 7/8) stay aligned to bar 1 instead of phasing across bars.
  final barOrSeekReset = Add.mono(
    input: clock.reset,
    value: .signal(clock.barTrigger),
  );

  // 16-step drum patterns (value = trigger velocity, 0 = rest).
  final kickSeq = StepSequencer(
    clock: clock.trigger,
    reset: barOrSeekReset.outlet,
    steps: const .value([1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0.7, 0]),
  );
  final snareSeq = StepSequencer(
    clock: clock.trigger,
    reset: barOrSeekReset.outlet,
    steps: const .value([0, 0, 0, 0, 0.9, 0, 0, 0, 0, 0, 0, 0, 0.9, 0, 0, 0.4]),
  );
  final hatSeq = StepSequencer(
    clock: clock.trigger,
    reset: barOrSeekReset.outlet,
    steps: const .value([
      0.5, 0.25, 0.7, 0.25, //
      0.5, 0.25, 0.7, 0.25,
      0.5, 0.25, 0.7, 0.25,
      0.5, 0.25, 0.9, 0.3,
    ]),
  );

  // Pulse each step sequencer's velocity only on the 1-sample clock trigger.
  final kickTrig = Mult.mono(
    input: clock.trigger,
    value: .signal(kickSeq.outlet),
  );
  final snareTrig = Mult.mono(
    input: clock.trigger,
    value: .signal(snareSeq.outlet),
  );
  final hatTrig = Mult.mono(
    input: clock.trigger,
    value: .signal(hatSeq.outlet),
  );

  final kick = Kick(trigger: kickTrig.outlet, drive: const .value(1.5));
  final snare = Snare(trigger: snareTrig.outlet);
  final hat = HiHat(trigger: hatTrig.outlet);

  // 16-step minor bassline (Hz).
  final a1 = Note.parse('A1').hz;
  final c2 = Note.parse('C2').hz;
  final d2 = Note.parse('D2').hz;
  final e2 = Note.parse('E2').hz;
  final g2 = Note.parse('G2').hz;
  final bassPitch = StepSequencer(
    clock: clock.trigger,
    reset: barOrSeekReset.outlet,
    steps: .value([
      a1, a1, a1, c2, //
      a1, d2, a1, e2,
      a1, a1, g2, e2,
      d2, c2, g2, e2,
    ]),
  );
  final bassEnv = Decay.pure(trigger: clock.trigger, time: const .value(0.14));
  final bassCutoffSweep = AutomationLane.looping(
    loopBeats: 8.0,
    points: const [
      .pt(0, 160, curve: .smoothstep),
      .pt(4, 1400, curve: .easeIn),
      .pt(8, 160),
    ],
  );
  final bassOsc = SawtoothOscillator(frequency: .signal(bassPitch.outlet));
  final bassFilter = SvfFilter(
    input: bassOsc.outlet,
    cutoff: .signal(
      Add.mono(
        input: Mult.mono(
          input: bassEnv.outlet,
          value: const .value(900.0),
        ).outlet,
        value: .signal(bassCutoffSweep.outlet),
      ).outlet,
    ),
    resonance: const .value(0.35),
  );
  final bassAmp = Mult.mono(
    input: bassFilter.lowpass,
    value: .signal(
      Mult.mono(input: bassEnv.outlet, value: const .value(0.28)).outlet,
    ),
  );

  final metronome = Metronome(gain: .value(clickGain));

  final drumsMix = Sum(
    inputs: [
      Mult.mono(input: kick.outlet, value: const .value(0.55)).outlet,
      Mult.mono(input: snare.outlet, value: const .value(0.35)).outlet,
      Mult.mono(input: hat.outlet, value: const .value(0.18)).outlet,
    ],
  );

  final masterMono = Sum(
    inputs: [
      drumsMix.outlet,
      bassAmp.outlet,
      metronome.outlet,
    ],
  );
  final gated = Mult.mono(
    input: masterMono.outlet,
    value: .signal(clock.playing),
  );
  final limited = Limiter.mono(gated.outlet);

  return Out.stereo(left: limited.outlet, right: limited.outlet);
}

void main(List<String> args) async {
  final results = _parser.parse(args);
  if (results['help'] == true) {
    stdout.writeln('Interactive Transport Demo');
    stdout.writeln(_parser.usage);
    exit(0);
  }

  const sampleRate = 48000;
  const vectorSize = 64;
  final playerMode = AudioPlayerMode.values.byName(results.option('output')!);
  final PipedAudioOutput output;
  try {
    output = await resolvePlayer(
      mode: playerMode,
      numChannels: 2,
      vectorSize: vectorSize,
      sampleRate: sampleRate,
    );
  } on StateError catch (e) {
    stderr.writeln(e.message);
    exit(1);
  }
  final player = output.executable == 'play' ? 'sox' : output.executable;

  final host = await IsolateAudioHost.spawn(
    context: const ProcessContext(
      sampleRate: sampleRate,
      vectorSize: vectorSize,
    ),
    telemetryInterval: const Duration(milliseconds: 30),
  );

  bool clickEnabled = true;
  int meterIndex = 0;
  double bpm = 120.0;
  bool loopEnabled = false;
  TransportSnapshot latest = host.transport.latestState;

  host.setGraph(root: _buildGraph(clickGain: 0.35));
  await host.startPlayback(output: output);

  // Start rolling right away so the user hears the groove immediately.
  host.transport
    ..setTempo(Tempo(bpm, _meters[meterIndex]))
    ..play();

  final oldLineMode = stdin.lineMode;
  final oldEchoMode = stdin.echoMode;
  stdin.lineMode = false;
  stdin.echoMode = false;
  stdout.write('\x1b[?1049h\x1b[?25l');

  void render() {
    final buf = StringBuffer()..write('\x1b[H');
    void line(String text) => buf.writeln('$text\x1b[K');

    final (:bar, :beat, :tick) = latest.barBeatTick();
    final (numerator, denominator) = latest.timeSignature;
    final quarterBeatsPerBar = numerator * (4.0 / denominator);
    final barFloor = latest.bar.floor();
    final quarterBeatInBar = latest.beat - (barFloor * quarterBeatsPerBar);
    final stepsPerBar = (quarterBeatsPerBar * 4.0).round();
    final stepInBar = (quarterBeatInBar * 4.0).floor().clamp(
      0,
      stepsPerBar - 1,
    );

    final status = !latest.isPlaying
        ? 'PAUSED'
        : (latest.frame < 0 ? 'COUNT-IN' : 'PLAYING');

    line('HUM TRANSPORT DEMO [$player]');
    line('');
    line('${'Status'.padRight(16)}$status');
    line(
      '${'Position'.padRight(16)}'
      'Bar $bar  Beat $beat.${tick.toString().padLeft(3, '0')}/$numerator  '
      '(frame ${latest.frame})',
    );
    line(
      '${'Tempo'.padRight(16)}'
      '${latest.bpm.toStringAsFixed(0)} BPM  '
      '$numerator/$denominator',
    );
    line(
      '${'Loop'.padRight(16)}'
      '${latest.loopEnabled ? 'ON  [bars 1..3)' : 'OFF'}',
    );
    line('${'Click'.padRight(16)}${clickEnabled ? 'ON' : 'OFF'}');
    line('');

    final stepRow = StringBuffer('Steps: [ ');
    final stepsPerMeterBeat = (stepsPerBar / numerator).round();
    for (int i = 0; i < stepsPerBar; i++) {
      final active = latest.isPlaying && i == stepInBar;
      final isBeat = stepsPerMeterBeat > 0 && i % stepsPerMeterBeat == 0;
      stepRow.write(active ? '● ' : (isBeat ? '· ' : '. '));
    }
    stepRow.write(']');
    line(stepRow.toString());
    line('');
    line('[space] Play/Pause   [s] Stop (bar 1)   [c] 1-bar count-in');
    line('[1-4]   Seek bar     [l] Toggle 2-bar loop   [k] Toggle click');
    line('[+/-]   BPM ±5       [m] Cycle meter (4/4, 3/4, 7/8)   [q] Quit');

    stdout.write(buf.toString());
  }

  final transportSub = host.transport.state.listen((snap) {
    latest = snap;
    render();
  });

  final completer = Completer<void>();
  final stdinSub = stdin.listen((codes) {
    for (final code in codes) {
      if (code == 3 || code == 113 || code == 81) {
        // Ctrl+C or q/Q
        if (!completer.isCompleted) completer.complete();
        return;
      }
      switch (code) {
        case 32: // space
          if (latest.isPlaying) {
            host.transport.pause();
          } else {
            host.transport.play();
          }
        case 115: // s
          host.transport.stop();
        case 99: // c (1-bar count-in)
          host.transport
            ..seekToBar(-1)
            ..play();
        case 49: // 1
          host.transport.seekToBar(0);
        case 50: // 2
          host.transport.seekToBar(1);
        case 51: // 3
          host.transport.seekToBar(2);
        case 52: // 4
          host.transport.seekToBar(3);
        case 108: // l
          loopEnabled = !loopEnabled;
          if (loopEnabled) {
            host.transport.setLoopBars(startBar: 0, endBar: 2);
          } else {
            host.transport.clearLoop();
          }
        case 43 || 61: // + or =
          bpm = (bpm + 5.0).clamp(40.0, 240.0);
          host.transport.setBpm(bpm);
        case 45 || 95: // - or _
          bpm = (bpm - 5.0).clamp(40.0, 240.0);
          host.transport.setBpm(bpm);
        case 109: // m
          meterIndex = (meterIndex + 1) % _meters.length;
          host.transport.setTimeSignature(_meters[meterIndex]);
          if (loopEnabled) {
            host.transport.setLoopBars(startBar: 0, endBar: 2);
          }
        case 107: // k
          clickEnabled = !clickEnabled;
          host.setGraph(
            root: _buildGraph(clickGain: clickEnabled ? 0.35 : 0.0),
          );
          render();
      }
    }
  });

  render();
  await completer.future;

  // Restore terminal modes BEFORE cancelling stdin subscription (avoids EBADF).
  stdin.lineMode = oldLineMode;
  stdin.echoMode = oldEchoMode;
  stdout.write('\x1b[?25h\x1b[?1049l');
  await stdinSub.cancel();
  await transportSub.cancel();
  await host.dispose();
  exit(0);
}
